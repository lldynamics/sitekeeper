import Foundation

@MainActor
enum StorageCleanupExecutionService {
    struct RefreshTrashResult: Sendable {
        let cleanupTrashBatches: [StorageCleanupTrashBatch]
        let quarantinedFiles: [FileQuarantineEntry]
        let purgedCleanupBatchCount: Int
        let purgedQuarantineFileCount: Int
    }

    nonisolated static func refreshTrash(now: Date = Date()) -> RefreshTrashResult {
        let purgedCleanupBatchCount = StorageCleanupTrashStore.purgeExpiredBatches(now: now)
        let purgedQuarantineFileCount = FileQuarantineStore.purgeExpiredEntries(now: now)
        let cleanupTrashBatches = StorageCleanupTrashStore.loadBatches()
        let quarantinedFiles = FileQuarantineStore.loadEntries()

        if purgedCleanupBatchCount > 0 {
            StorageIssueLog.recordEvent(
                "storage_cleanup.cleanup_trash_batches_purged",
                category: .dataStore,
                details: [
                    "source": "StorageCleanupExecutionService.refreshTrash",
                    "purged_count": "\(purgedCleanupBatchCount)"
                ]
            )
        }
        if purgedQuarantineFileCount > 0 {
            StorageIssueLog.recordEvent(
                "storage_cleanup.quarantined_files_purged",
                category: .fileStorage,
                details: [
                    "source": "StorageCleanupExecutionService.refreshTrash",
                    "purged_count": "\(purgedQuarantineFileCount)"
                ]
            )
        }

        return RefreshTrashResult(
            cleanupTrashBatches: cleanupTrashBatches,
            quarantinedFiles: quarantinedFiles,
            purgedCleanupBatchCount: purgedCleanupBatchCount,
            purgedQuarantineFileCount: purgedQuarantineFileCount
        )
    }

    static func restoreCleanupTrash(_ batch: StorageCleanupTrashBatch, store: DataStore) async throws {
        try await store.withCleanupLease {
            guard let delta = batch.snapshot.delta else { throw StorageCleanupRestoreError.legacySnapshot }
            let version = store.dataVersion
            let epoch = store.persistenceEpoch
            let source = StorageCleanupUndoSnapshot.capture(from: store)
            let (restored, prepared) = try await FileIOTaskRunner.run(priority: .userInitiated) {
                try batch.validateSharedAcceptancePhotos()
                let restored = delta.restoring(source)
                try Task.checkCancellation()
                return (restored, try StorageCleanupTrashStore.prepareRestore(batch))
            }
            defer { StorageCleanupTrashStore.releaseRestore(prepared) }
            try Task.checkCancellation()
            try requireCurrent(store, version: version, epoch: epoch)
            delta.apply(restored, to: store)
            let restoredVersion = store.dataVersion
            try await store.flushSaveOrThrow()
            try requireCurrent(store, version: restoredVersion, epoch: epoch)
            try await FileIOTaskRunner.run(priority: .userInitiated) {
                try StorageCleanupTrashStore.finishRestore(prepared)
            }
        }
    }

    private static func requireCurrent(_ store: DataStore, version: UUID, epoch: UInt64) throws {
        guard store.canEditBusinessData, store.dataVersion == version, store.persistenceEpoch == epoch else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("数据已变化，请重新核对清理范围。"))
        }
    }

    nonisolated static func permanentlyDeleteCleanupTrash(_ batch: StorageCleanupTrashBatch) throws {
        try StorageCleanupTrashStore.permanentlyDelete(batch)
    }

    static func cleanupProjectFiles(
        store: DataStore,
        projectId: UUID,
        category: ProjectStorageCleanupCategory,
        retentionDays: Int,
        summary: String,
        videoFileExtensions: Set<String>,
        drawingSourceFileExtensions: Set<String>,
        beforeSave: (@MainActor () throws -> Void)? = nil
    ) async throws -> StorageCleanupTrashBatch {
        try await store.withCleanupLease {
            let source = ProjectFileCleanupMutation(store: store)
            let version = store.dataVersion
            let epoch = store.persistenceEpoch
            let (mutation, plan, snapshot) = try await FileIOTaskRunner.run(priority: .userInitiated) {
                var mutation = source
                let plan = cleanupPlan(store: &mutation, projectId: projectId, category: category,
                    videoFileExtensions: videoFileExtensions, drawingSourceFileExtensions: drawingSourceFileExtensions)
                let snapshot = try source.snapshot.scopedForRestoration(after: mutation.snapshot)
                return (mutation, plan, snapshot)
            }
            try requireCurrent(store, version: version, epoch: epoch)
            let pending = try await FileIOTaskRunner.run(priority: .userInitiated) {
                try StorageCleanupTrashStore.quarantine(plan: plan, snapshot: snapshot, summary: summary, retentionDays: retentionDays)
            }
            var appliedVersion: UUID?
            do {
                try Task.checkCancellation()
                try requireCurrent(store, version: version, epoch: epoch)
                mutation.apply(to: store)
                appliedVersion = store.dataVersion
                try beforeSave?()
                try await store.flushSaveOrThrow()
            } catch {
                // A cancelled save may already be durable. Keep the protected batch
                // until a user-confirmed restore succeeds; do not erase later edits.
                if store.persistenceEpoch == epoch, store.canEditBusinessData, let appliedVersion {
                    if store.dataVersion == appliedVersion {
                        source.snapshot.rollback(into: store)
                    } else {
                        snapshot.delta?.restore(into: store)
                    }
                }
                let unapplied = appliedVersion == nil
                await Task.detached(priority: .userInitiated) {
                    if unapplied {
                        StorageCleanupTrashStore.rollbackUnappliedCleanup(pending)
                    } else {
                        StorageCleanupTrashStore.copyBackAfterFailedCleanup(pending)
                    }
                }.value
                throw error
            }
            guard let appliedVersion else { throw StorageCleanupTrashError.manifestWriteFailed }
            try requireCurrent(store, version: appliedVersion, epoch: epoch)
            return try await FileIOTaskRunner.run(priority: .userInitiated) {
                try StorageCleanupTrashStore.finishCleanup(pending)
            }
        }
    }

    private nonisolated static func cleanupPlan(
        store: inout ProjectFileCleanupMutation,
        projectId: UUID,
        category: ProjectStorageCleanupCategory,
        videoFileExtensions: Set<String>,
        drawingSourceFileExtensions: Set<String>
    ) -> DeferredProjectFileCleanupPlan {
        var result = DeferredProjectFileCleanupPlan()
        if category == .photos || category == .all {
            result.merge(.init(store.clearProjectPhotoReferences(projectId: projectId)))
        }
        if category == .videos || category == .all {
            result.merge(.init(store.clearProjectVideoReferences(projectId: projectId, videoFileExtensions: videoFileExtensions)))
        }
        if category == .drawings || category == .all {
            result.merge(.init(store.clearProjectDrawingSourceReferences(projectId: projectId, drawingFileExtensions: drawingSourceFileExtensions)))
        }
        if category == .tickets || category == .all {
            result.merge(.init(store.clearProjectTicketDocumentReferences(projectId: projectId)))
        }
        return result
    }
}
