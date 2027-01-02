import Foundation

enum ImportMode: String, CaseIterable, Sendable { case merge, overwrite }

enum BackupImportCoordinator {
    static func copySelectedBackupToSandbox(_ selectedURL: URL) throws -> URL {
        let hasAccess = selectedURL.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                selectedURL.stopAccessingSecurityScopedResource()
            }
        }

        let ext = selectedURL.pathExtension.isEmpty ? "zip" : selectedURL.pathExtension
        let copiedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-import-\(UUID().uuidString).\(ext)")
        _ = try FileOps.removeIfExists(
            at: copiedURL,
            context: .init(
                event: "backup_import.prepare_temp_file",
                category: .fileStorage,
                source: "BackupImportCoordinator.copySelectedBackupToSandbox"
            )
        )
        let budget = min(BackupArchiveLimits.maximumSourceBytes,
                         try FileOps.availableImportBytes(in: copiedURL.deletingLastPathComponent()))
        try FileOps.copyImportedFile(from: selectedURL, to: copiedURL, maximumBytes: budget)
        _ = BackupArchiveSecurity.applyDataProtection(to: copiedURL)
        return copiedURL
    }

    @MainActor
    static func applyImportMetadata(snapshot: BackupSnapshot, mode: ImportMode, store: DataStore) {
        switch mode {
        case .merge: mergeMetadata(snapshot, into: store)
        case .overwrite: overwriteMetadata(snapshot, in: store)
        }
        store.enforceCalculationHistoryRetention()
        sanitizeMaterialProjectReferences(in: store)
    }

    @MainActor
    private static func mergeMetadata(_ snapshot: BackupSnapshot, into store: DataStore) {
        var seen = Set(store.legacyDateProvenance)
        store.legacyDateProvenance += snapshot.legacyDateProvenance.filter { seen.insert($0).inserted }
        store.projectStore.withBatchUpdates {
            store.mergeMaterialItemsByID(snapshot.materialItems)
            store.mergeQuoteItemsByID(snapshot.quoteItems)
            store.mergeLaborRecordsByID(snapshot.laborRecords)
            store.mergeProjectsByID(snapshot.projects)
            store.mergeDailyLogsByID(snapshot.dailyLogs)
            store.mergeHistoryRecordsByID(snapshot.historyRecords)
            store.mergeProgressTasksByID(snapshot.progressTasks)
            store.mergeSiteTodosByID(snapshot.siteTodos)
            store.mergeProjectDrawingsByID(snapshot.projectDrawings)
            store.mergeProjectContactsByID(snapshot.projectContacts)
            store.mergeProjectFinancialRecordsByID(snapshot.projectFinancialRecords)
            store.mergeProjectDocumentsByID(snapshot.projectDocuments)
            store.mergeQuickNotesByID(snapshot.quickNotes)
            store.mergeProjectWarehouseMovementsByID(snapshot.projectWarehouseMovements)
            store.mergeTemplatesByID(snapshot.templates)
            store.mergeMaterialPriceEntriesByID(snapshot.materialPriceEntries)
            store.mergeMaterialSheetDraftsByID(snapshot.materialSheetDrafts)
            store.mergeSupplierProfilesByID(snapshot.supplierProfiles)
            store.mergeConstructionMethodsByID(snapshot.constructionMethods)
            store.favoriteMaterialKeys = mergeUniqueStrings(existing: store.favoriteMaterialKeys, incoming: snapshot.favoriteMaterialKeys)
            store.recentMaterialKeys = mergeUniqueStrings(existing: store.recentMaterialKeys, incoming: snapshot.recentMaterialKeys)
            store.mergeUserMaterialsByID(snapshot.userMaterials)
            store.mergeDeletedUserMaterialsByID(snapshot.deletedUserMaterials)
            store.hiddenPresetKeys.formUnion(snapshot.hiddenPresetKeys)
        }
    }

    @MainActor
    private static func overwriteMetadata(_ snapshot: BackupSnapshot, in store: DataStore) {
        store.legacyDateProvenance = snapshot.legacyDateProvenance
        store.projectStore.withBatchUpdates {
            store.replaceMaterialItems(snapshot.materialItems)
            store.replaceQuoteItems(snapshot.quoteItems)
            store.replaceLaborRecords(snapshot.laborRecords)
            store.replaceProjects(snapshot.projects)
            store.replaceDailyLogs(snapshot.dailyLogs)
            store.replaceHistoryRecords(snapshot.historyRecords)
            store.replaceProgressTasks(snapshot.progressTasks)
            store.replaceSiteTodos(snapshot.siteTodos)
            store.replaceProjectDrawings(snapshot.projectDrawings)
            store.replaceProjectContacts(snapshot.projectContacts)
            store.replaceProjectFinancialRecords(snapshot.projectFinancialRecords)
            store.replaceProjectDocuments(snapshot.projectDocuments)
            store.replaceQuickNotes(snapshot.quickNotes)
            store.replaceProjectWarehouseMovements(snapshot.projectWarehouseMovements)
            store.replaceTemplates(snapshot.templates)
            store.replaceMaterialPriceEntries(snapshot.materialPriceEntries)
            store.replaceMaterialSheetDrafts(snapshot.materialSheetDrafts)
            store.replaceSupplierProfiles(snapshot.supplierProfiles)
            store.replaceConstructionMethods(snapshot.constructionMethods)
            store.favoriteMaterialKeys = snapshot.favoriteMaterialKeys
            store.recentMaterialKeys = snapshot.recentMaterialKeys
            store.replaceUserMaterials(snapshot.userMaterials)
            store.replaceDeletedUserMaterials(snapshot.deletedUserMaterials)
            store.hiddenPresetKeys = snapshot.hiddenPresetKeys
        }
    }

    @MainActor
    static func commitAndPersistImport(
        restoreTransaction: BackupArchiveService.EmbeddedFileRestoreTransaction,
        importedSnapshot: BackupSnapshot,
        previousSnapshot: BackupSnapshot,
        approvedVersion: UUID? = nil,
        importMode: ImportMode,
        store: DataStore,
        sourceFileName: String,
        onPersistingMetadata: @MainActor () -> Void = {}
    ) async throws -> BackupEmbeddedRestoreCounts {
        var handedOff = false
        defer { if !handedOff { restoreTransaction.cancel() } }
        try importedSnapshot.validateRecordIdentifiers()
        try importedSnapshot.validateAttachmentReferences()
        await store.awaitInitialLoad()
        try validateImportState(store: store, approvedVersion: approvedVersion, importMode: importMode)
        store.isApplyingBackup = true
        #if os(iOS)
        SitekeeperSpotlightSyncCoordinator.shared.clearPrimaryIndex(for: store)
        #endif
        await store.cancelAndDrainInFlightPersistence()
        defer {
            store.isApplyingBackup = false
            store.cancelScheduledSave()
            if store.hasUnpersistedMutations && store.loadState == .ready { store.scheduleSave() }
        }
        try validateDraftBudget(
            store: store, importedSnapshot: importedSnapshot, importMode: importMode
        )

        let overwritesExistingFiles = importMode == .overwrite
        let preparation = try await FileIOTaskRunner.run(priority: .userInitiated) {
            try prepareImport(
                importedSnapshot: importedSnapshot,
                previousSnapshot: previousSnapshot,
                overwritesExistingFiles: overwritesExistingFiles
            )
        }
        applyImportMetadata(snapshot: preparation.snapshot, mode: importMode, store: store)
        if importMode == .merge {
            do {
                // Include Base64 expansion and the rest of the actual exporter input.
                let candidate = store.makeSnapshot(includePhotoFiles: false)
                try await FileIOTaskRunner.run { _ = try BackupArchiveService.encodeMetadata(candidate) }
            } catch {
                applyImportMetadata(snapshot: previousSnapshot, mode: .overwrite, store: store)
                throw error
            }
        }

        handedOff = true
        return try await commitAppliedImport(
            restoreTransaction: restoreTransaction, restorePolicy: preparation.restorePolicy,
            previousSnapshot: previousSnapshot, importMode: importMode, store: store,
            sourceFileName: sourceFileName, onPersistingMetadata: onPersistingMetadata
        )
    }

    @MainActor
    private static func validateImportState(store: DataStore, approvedVersion: UUID?, importMode: ImportMode) throws {
        if let approvedVersion, approvedVersion != store.dataVersion {
            throw BackupArchiveError.restoreFailed(AppLocalization.string("备份预览后数据已变更，请重新预览。"))
        }
        try store.requireNoBackupExport()
        guard !store.isApplyingBackup else {
            throw DataStore.PersistenceBlockedError(message: nil)
        }
        if importMode == .merge {
            try store.makeSnapshot(includePhotoFiles: false).validateRecordIdentifiers()
        }
    }

    @MainActor
    private static func validateDraftBudget(
        store: DataStore, importedSnapshot: BackupSnapshot, importMode: ImportMode
    ) throws {
        let incomingDrafts = importedSnapshot.materialSheetDrafts
        let currentDrafts = store.materialSheetDrafts
        let existingDraftIDs = Set(currentDrafts.map(\.id))
        let insertedDrafts = incomingDrafts.filter { !existingDraftIDs.contains($0.id) }
        let projectedDrafts = importMode == .overwrite ? incomingDrafts : currentDrafts + insertedDrafts
        let addsPhotoData = importMode == .overwrite || insertedDrafts.contains {
            $0.items.contains { ($0.attachmentData?.count ?? 0) > 0 }
        }
        // Older versions embedded original photo bytes. Every valid archive fits
        // this ceiling even when its photos exceed today's capture limits. Apply
        // the same ceiling to the merged result so repeated imports cannot grow it.
        let legacyByteLimit = Int(BackupArchiveLimits.backup.maximumMetadataBytes / 4 * 3)
        guard !addsPhotoData || MaterialSheetPhotoBudget.permitsLegacyRestore(projectedDrafts, limit: legacyByteLimit) else {
            throw BackupArchiveError.restoreFailed(MaterialSheetPhotoBudget.limitMessage)
        }
    }
}

extension BackupImportCoordinator {
    static func previewWithLocalImpact(_ preview: BackupImportPreview, previous: BackupSnapshot) -> BackupImportPreview {
        BackupImportPreview(
            snapshot: preview.snapshot,
            manifest: preview.manifest,
            incomingFiles: preview.incomingFiles,
            overwrittenLocalFiles: overwrittenLocalFiles(previous: previous, imported: preview.snapshot),
            mergeFilePlan: Result { try plannedRestoreFiles(from: preview, previous: previous, mode: .merge) },
            overwriteFilePlan: Result { try plannedRestoreFiles(from: preview, previous: previous, mode: .overwrite) }
        )
    }

    static func overwrittenLocalFiles(previous: BackupSnapshot, imported: BackupSnapshot) -> BackupFileImpactSummary {
        let oldPhotoNames = photoFileNames(in: previous)
        let newPhotoNames = photoFileNames(in: imported)
        let oldDrawingNames = Set(previous.projectDrawings.map(\.fileName).filter { !$0.isEmpty })
        let newDrawingNames = Set(imported.projectDrawings.map(\.fileName).filter { !$0.isEmpty })
        let oldDocumentNames = Set(previous.projectDocuments.map(\.fileName).filter { !$0.isEmpty })
        let newDocumentNames = Set(imported.projectDocuments.map(\.fileName).filter { !$0.isEmpty })
        let oldQuickNoteAttachmentNames = quickNoteAttachmentFileNames(in: previous)
        let newQuickNoteAttachmentNames = quickNoteAttachmentFileNames(in: imported)

        func removed(_ old: Set<String>, _ new: Set<String>, exists: (String) -> Bool) -> [String] {
            let retained = Set(new.map(AttachmentStoragePath.comparisonKey))
            return old.filter { !retained.contains(AttachmentStoragePath.comparisonKey($0)) && exists($0) }
        }
        return BackupFileImpactSummary(
            photoFileNames: removed(oldPhotoNames, newPhotoNames, exists: PhotoStorage.exists(fileName:)),
            drawingFileNames: removed(oldDrawingNames, newDrawingNames, exists: DrawingStorage.exists(fileName:)),
            documentFileNames: removed(oldDocumentNames, newDocumentNames, exists: ProjectDocumentStorage.exists(fileName:)),
            quickNoteAttachmentFileNames: removed(oldQuickNoteAttachmentNames, newQuickNoteAttachmentNames, exists: QuickNoteAttachmentStorage.exists(fileName:))
        )
    }

    @discardableResult
    static func cleanupOverwrittenFiles(previous: BackupSnapshot, imported: BackupSnapshot) -> BackupFileImpactSummary {
        let impact = overwrittenLocalFiles(previous: previous, imported: imported)
        DataStoreDeferredFileCleanup.quarantineOverwrittenFiles(impact)
        return impact
    }

    private static func mergeUniqueStrings(existing: [String], incoming: [String]) -> [String] {
        var seen = Set(existing)
        var merged = existing
        for key in incoming where !key.isEmpty && !seen.contains(key) {
            merged.append(key)
            seen.insert(key)
        }
        return merged
    }

    @MainActor
    private static func sanitizeMaterialProjectReferences(in store: DataStore) {
        let validProjectIds = Set(store.projects.map(\.id))
        var materialItems = store.materialItems
        var didChange = false
        for index in materialItems.indices {
            guard let projectId = materialItems[index].projectId,
                  !validProjectIds.contains(projectId) else { continue }
            materialItems[index].projectId = nil
            didChange = true
        }
        if didChange {
            store.replaceMaterialItems(materialItems)
        }
    }

    static func photoFileNames(in snapshot: BackupSnapshot) -> Set<String> {
        Set(BackupArchiveService.photoFileNames(from: snapshot).filter { !$0.isEmpty })
    }

    static func quickNoteAttachmentFileNames(in snapshot: BackupSnapshot) -> Set<String> {
        Set(
            (
                snapshot.quickNotes.flatMap { $0.attachments.map(\.fileName) }
                    + snapshot.constructionMethods.flatMap(\.attachments).map(\.fileName)
                    + snapshot.constructionMethods.flatMap(\.tutorialAttachments).map(\.fileName)
            ).filter { !$0.isEmpty }
        )
    }
}

extension BackupImportPreview {
    var allowsReplacement: Bool {
        guard manifest.cloudBackupScope == nil || manifest.scope == .complete else { return false }
        guard BackupImportCoordinator.hasValidAcceptanceDocuments(snapshot) else { return false }
        func covered(_ required: [String], by actual: [String]) -> Bool {
            let keys = Set(actual.map(AttachmentStoragePath.comparisonKey))
            return required.allSatisfy { $0.isEmpty || keys.contains(AttachmentStoragePath.comparisonKey($0)) }
        }
        return covered(Array(BackupImportCoordinator.photoFileNames(in: snapshot)), by: incomingFiles.photoFileNames)
            && covered(snapshot.projectDrawings.map(\.fileName), by: incomingFiles.drawingFileNames)
            && covered(snapshot.projectDocuments.map(\.fileName), by: incomingFiles.documentFileNames)
            && covered(Array(BackupImportCoordinator.quickNoteAttachmentFileNames(in: snapshot)), by: incomingFiles.quickNoteAttachmentFileNames)
    }
}
