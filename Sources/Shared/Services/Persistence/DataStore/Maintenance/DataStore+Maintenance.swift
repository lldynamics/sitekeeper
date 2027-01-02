import Foundation

extension DataStore {
    func requireMaintenanceAllowed() throws {
        try requireNoBackupExport()
        guard loadState == .ready, !isApplyingBackup, !StorageCleanupTrashStore.hasActiveRestore else {
            throw PersistenceBlockedError(message: persistenceErrorMessage)
        }
    }

#if DEBUG
    /// Debug/test helper only. Production code must use `clearAllBusinessDataAsync` so
    /// empty metadata commits before stored files are permanently deleted.
    @discardableResult
    func clearAllBusinessData(deleteStoredFiles: Bool = true) -> Bool {
        do {
            try requireMaintenanceAllowed()
            if deleteStoredFiles, try RepositoryWorkspaceMaintenance.summary(beside: storeURL).count > 0 {
                throw PersistenceBlockedError(message: AppLocalization.string("包含试用副本，请通过设置中的清空流程处理。"))
            }
            if deleteStoredFiles { try BusinessDraftStore.scoped(to: storeURL).removeAll() }
        } catch {
            persistenceErrorMessage = error.localizedDescription
            return false
        }
        cancelScheduledSave()
        let inFlightPersistTask = persistTask
        persistTask = nil
        inFlightPersistTask?.cancel()
        clearAllData()
        save(includePhotoFiles: false)
        if deleteStoredFiles {
            DataStoreDeferredFileCleanup.permanentlyDeletePhotoFiles(PhotoStorage.allStoredFileNames())
            DataStoreDeferredFileCleanup.permanentlyDeleteDrawingFiles(DrawingStorage.allStoredFileNames())
            DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(ProjectDocumentStorage.allStoredFileNames())
            DataStoreDeferredFileCleanup.permanentlyDeleteQuickNoteAttachmentFiles(QuickNoteAttachmentStorage.allStoredFileNames())
            DataStoreDeferredFileCleanup.permanentlyDeleteRecoverableStoresAndCaches()
            AppCADViewStateStore.clearAll()
            AppCADMarkupStore.clearAll()
            StorageIssueLog.clear()
            OperationAuditLog.clear()
        }
        return true
    }
#endif

    @discardableResult
    func clearAllBusinessDataAsync(
        deleteStoredFiles: Bool = true,
        expectedVersion: UUID? = nil,
        expectedRepositoryCopyCount: Int? = nil,
        expectedWatermarkDrafts: WatermarkDraftInventory? = nil,
        removeIncrementalStore: IncrementalLocalStoreSummary? = nil,
        onProgress: (@MainActor (String) -> Void)? = nil
    ) async -> Bool {
        await awaitInitialLoad()
        let copyPlan: RepositoryWorkspaceClearPlan?
        do {
            try requireMaintenanceAllowed()
            copyPlan = deleteStoredFiles
                ? try RepositoryWorkspaceMaintenance.prepareClear(beside: storeURL, expectedCount: expectedRepositoryCopyCount)
                : nil
        } catch {
            persistenceErrorMessage = error.localizedDescription
            return false
        }
        defer { withExtendedLifetime(copyPlan) {} }
        await cancelAndDrainInFlightPersistence()
        // This runs after the backup guard is released, including when the
        // empty snapshot was rolled back or cancellation interrupted the clear.
        defer {
            if loadState == .ready, !isApplyingBackup, hasUnpersistedMutations { scheduleSave() }
        }
        do {
            if deleteStoredFiles { try await verifyStoreForClear(removeIncrementalStore, drafts: expectedWatermarkDrafts) }
            try requireMaintenanceAllowed()
        } catch {
            persistenceErrorMessage = error.localizedDescription
            return false
        }
        if let expectedVersion, expectedVersion != dataVersion {
            persistenceErrorMessage = AppLocalization.string("请重新导出完整备份。")
            return false
        }
        guard !Task.isCancelled else {
            persistenceErrorMessage = CancellationError().localizedDescription
            return false
        }
        isApplyingBackup = true
        defer { isApplyingBackup = false }

        guard await persistEmptyStore(onProgress: onProgress) else { return false }

        do {
            if deleteStoredFiles {
                try await clearStoredBusinessFiles(
                    copyPlan: copyPlan, expectedWatermarkDrafts: expectedWatermarkDrafts,
                    removeIncrementalStore: removeIncrementalStore, onProgress: onProgress
                )
            }
            onProgress?(AppLocalization.string("清空完成"))
            return true
        } catch {
            persistenceErrorMessage = error.localizedDescription
            return false
        }
    }

    private func persistEmptyStore(onProgress: (@MainActor (String) -> Void)?) async -> Bool {
        let rollbackSnapshot = makeSnapshot(includePhotoFiles: false)
        onProgress?(AppLocalization.string("正在写入空数据"))
        clearAllData()
        do {
            try await persistAppliedBackup()
            #if os(iOS)
            SitekeeperSpotlightSyncCoordinator.shared.clearPrimaryIndex(for: self)
            #endif
        } catch {
            applyLoadedSnapshot(rollbackSnapshot)
            persistenceErrorMessage = error.localizedDescription
            return false
        }
        return true
    }

    private func clearStoredBusinessFiles(
        copyPlan: RepositoryWorkspaceClearPlan?, expectedWatermarkDrafts: WatermarkDraftInventory?,
        removeIncrementalStore: IncrementalLocalStoreSummary?,
        onProgress: (@MainActor (String) -> Void)?
    ) async throws {
        let url = storeURL
        try await FileIOTaskRunner.run(priority: .userInitiated) {
            try WatermarkCameraDraftStorage.withStableDrafts {
                try expectedWatermarkDrafts?.verify(beside: url)
                try BusinessDraftStore.scoped(to: url).removeAll()
            }
            ConstructionMethodPackOfflineCacheStore.clear()
        }
        WatermarkCameraSettingsStore.clearPreferences()
        await WatermarkCameraImageLoader.shared.clear()
        AppCADViewStateStore.clearAll()
        AppCADMarkupStore.clearAll()
        try await deleteBusinessFiles(onProgress: onProgress)
        onProgress?(AppLocalization.string("正在清理试用副本"))
        try await SerialFileIO.incremental.run {
            try copyPlan?.removeAll()
            if let expected = removeIncrementalStore {
                try IncrementalBackupStore.clearLocalStore(expected: expected)
                guard try IncrementalBackupStore.localStoreSummary().isEmpty else {
                    throw PersistenceBlockedError(message: AppLocalization.string("clear.remaining.files"))
                }
            }
        }
    }

    private func verifyStoreForClear(_ expected: IncrementalLocalStoreSummary?, drafts: WatermarkDraftInventory?) async throws {
        if let drafts {
            let url = storeURL
            try await FileIOTaskRunner.run(priority: .userInitiated) {
                try WatermarkCameraDraftStorage.withStableDrafts { try drafts.verify(beside: url) }
            }
        }
        if let expected {
            let unchanged = try await SerialFileIO.incremental.run {
                try IncrementalBackupStore.localStoreSummary() == expected
            }
            guard unchanged else { throw PersistenceBlockedError(message: AppLocalization.string("快照已变化，请重新确认清空范围。")) }
        }
    }

    private func deleteBusinessFiles(onProgress: (@MainActor (String) -> Void)?) async throws {
        let photoNames = PhotoStorage.allStoredFileNames()
        let drawingNames = DrawingStorage.allStoredFileNames()
        let documentNames = ProjectDocumentStorage.allStoredFileNames()
        let attachmentNames = QuickNoteAttachmentStorage.allStoredFileNames()

        onProgress?(AppLocalization.string("正在并行删除照片/图纸/资料/附件"))
        await withTaskGroup(of: Void.self) { group in
            group.addTask(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                DataStoreDeferredFileCleanup.permanentlyDeletePhotoFiles(photoNames)
            }
            group.addTask(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                DataStoreDeferredFileCleanup.permanentlyDeleteDrawingFiles(drawingNames)
            }
            group.addTask(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(documentNames)
            }
            group.addTask(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                DataStoreDeferredFileCleanup.permanentlyDeleteQuickNoteAttachmentFiles(attachmentNames)
            }
            group.addTask(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                DataStoreDeferredFileCleanup.permanentlyDeleteRecoverableStoresAndCaches()
            }
            await group.waitForAll()
        }

        let directory = storeURL.deletingLastPathComponent()
        let isPrimary = directory.standardizedFileURL.path == Self.defaultDocumentsDirectory.standardizedFileURL.path
        try await FileIOTaskRunner.run(priority: .userInitiated) {
            if isPrimary { try IncomingExternalFileService.clearInboxes(documentsDirectory: directory) }
            try DataStoreDeferredFileCleanup.verifyClearAndRemoveCopies(in: directory)
        }
        onProgress?(AppLocalization.string("正在清理日志"))
        await withTaskGroup(of: Void.self) { group in
            group.addTask(priority: .utility) {
                guard !Task.isCancelled else { return }
                StorageIssueLog.clear()
                OperationAuditLog.clear()
            }
            await group.waitForAll()
        }
    }

    func refreshSearchIndexVersion() {
        searchIndexVersion &+= 1
    }

    private func clearAllData() {
        legacyDateProvenance = []
        lastMutationTimestamp = Formatters.now()
        projectStore.withBatchUpdates {
            replaceMaterialItems([])
            replaceQuoteItems([])
            replaceLaborRecords([])
            replaceProjects([])
            replaceDailyLogs([])
            replaceHistoryRecords([])
            replaceProgressTasks([])
            replaceSiteTodos([])
            replaceProjectDrawings([])
            replaceProjectContacts([])
            replaceProjectFinancialRecords([])
            replaceProjectDocuments([])
            replaceQuickNotes([])
            replaceProjectWarehouseMovements([])
            replaceTemplates([])
            replaceMaterialPriceEntries([])
            replaceMaterialSheetDrafts([])
            replaceSupplierProfiles([])
            replaceConstructionMethods([])
            favoriteMaterialKeys = []
            recentMaterialKeys = []
            replaceUserMaterials([])
            replaceDeletedUserMaterials([])
            hiddenPresetKeys = []
        }
        refreshSearchIndexVersion()
        dataVersion = UUID()
        publishWidgetData()
    }
}
