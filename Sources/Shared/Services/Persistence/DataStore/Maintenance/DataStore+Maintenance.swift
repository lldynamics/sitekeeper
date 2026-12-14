import Foundation

extension DataStore {
    func requireMaintenanceAllowed() throws {
        try requireNoBackupExport()
        guard loadState == .ready, !isApplyingBackup else {
            throw PersistenceBlockedError(message: persistenceErrorMessage)
        }
    }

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
            StorageIssueLog.clear()
        }
        return true
    }

    @discardableResult
    func clearAllBusinessDataAsync(
        deleteStoredFiles: Bool = true,
        expectedRepositoryCopyCount: Int? = nil,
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
        cancelScheduledSave()
        let inFlightPersistTask = persistTask
        persistTask = nil
        inFlightPersistTask?.cancel()
        _ = await inFlightPersistTask?.result
        guard !Task.isCancelled else {
            persistenceErrorMessage = CancellationError().localizedDescription
            return false
        }
        isApplyingBackup = true
        defer { isApplyingBackup = false }

        let rollbackSnapshot = makeSnapshot(includePhotoFiles: false)
        onProgress?(AppLocalization.string("正在写入空数据"))
        clearAllData()
        do {
            try await persistAppliedBackup()
        } catch {
            applyLoadedSnapshot(rollbackSnapshot)
            persistenceErrorMessage = error.localizedDescription
            return false
        }

        do {
            if deleteStoredFiles {
                try BusinessDraftStore.scoped(to: storeURL).removeAll()
                AppCADViewStateStore.clearAll()
                await deleteBusinessFiles(onProgress: onProgress)
                onProgress?(AppLocalization.string("正在清理试用副本"))
                try await FileIOTaskRunner.run(priority: .userInitiated) { try copyPlan?.removeAll() }
            }
            onProgress?(AppLocalization.string("清空完成"))
            return true
        } catch {
            persistenceErrorMessage = error.localizedDescription
            return false
        }
    }

    private func deleteBusinessFiles(onProgress: (@MainActor (String) -> Void)?) async {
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

        onProgress?(AppLocalization.string("正在清理日志"))
        await withTaskGroup(of: Void.self) { group in
            group.addTask(priority: .utility) {
                guard !Task.isCancelled else { return }
                StorageIssueLog.clear()
            }
            await group.waitForAll()
        }
    }

    func refreshSearchIndexVersion() {
        searchIndexVersion &+= 1
    }

    private func clearAllData() {
        legacyDateProvenance = []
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
        refreshSearchIndexVersion()
        dataVersion = UUID()
        publishWidgetData()
    }
}
