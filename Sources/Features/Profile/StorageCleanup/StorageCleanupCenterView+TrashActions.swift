import SwiftUI

extension StorageCleanupCenterView {
    func refreshCleanupTrash() {
        let id = UUID()
        trashRefreshID = id
        Task { @MainActor in
            let result = await Task.detached(priority: .utility) {
                StorageCleanupExecutionService.refreshTrash()
            }.value
            guard id == trashRefreshID else { return }
            cleanupTrashBatches = result.cleanupTrashBatches
            quarantinedFiles = result.quarantinedFiles
        }
    }

    func restoreCleanupTrash(_ batch: StorageCleanupTrashBatch) {
        guard !isChangingFiles else { return }
        isChangingFiles = true
        StorageCleanupAuditService.record(
            StorageCleanupActionResultBuilder.restoreCleanupTrashStarted(batch),
            source: cleanupAuditSource
        )
        Task { @MainActor in
            defer {
                isChangingFiles = false
                refreshCleanupTrash()
            }
            do {
                try await StorageCleanupExecutionService.restoreCleanupTrash(batch, store: store)
                store.runDataHealthScanNow(reason: .manual)
                cleanupStatusMessage = StorageCleanupAuditService.completeSucceeded(
                    StorageCleanupActionResultBuilder.restoreCleanupTrashSucceeded(batch),
                    source: cleanupAuditSource
                )
            } catch {
                cleanupStatusMessage = StorageCleanupAuditService.completeFailed(
                    StorageCleanupActionResultBuilder.restoreCleanupTrashFailed(batch, error: error),
                    source: cleanupAuditSource
                )
            }
        }
    }

    func permanentlyDeleteCleanupTrash(_ batch: StorageCleanupTrashBatch) {
        performTrashAction(
            started: StorageCleanupActionResultBuilder.permanentlyDeleteCleanupTrashStarted(batch),
            success: StorageCleanupActionResultBuilder.permanentlyDeleteCleanupTrashSucceeded(batch),
            failure: { StorageCleanupActionResultBuilder.permanentlyDeleteCleanupTrashFailed(batch, error: $0) }
        ) {
            try StorageCleanupExecutionService.permanentlyDeleteCleanupTrash(batch)
        }
    }

    func restoreQuarantinedFile(_ entry: FileQuarantineEntry) {
        performTrashAction(
            started: StorageCleanupActionResultBuilder.restoreQuarantinedFileStarted(entry),
            success: StorageCleanupActionResultBuilder.restoreQuarantinedFileSucceeded(entry),
            failure: { StorageCleanupActionResultBuilder.restoreQuarantinedFileFailed(entry, error: $0) }
        ) {
            try FileQuarantineStore.restore(entry)
        }
    }

    func permanentlyDeleteQuarantinedFile(_ entry: FileQuarantineEntry) {
        performTrashAction(
            started: StorageCleanupActionResultBuilder.permanentlyDeleteQuarantinedFileStarted(entry),
            success: StorageCleanupActionResultBuilder.permanentlyDeleteQuarantinedFileSucceeded(entry),
            failure: { StorageCleanupActionResultBuilder.permanentlyDeleteQuarantinedFileFailed(entry, error: $0) }
        ) {
            try FileQuarantineStore.permanentlyDelete(entry)
        }
    }

    private func performTrashAction(
        started: StorageCleanupActionResultBuilder.AuditEvent,
        success: StorageCleanupActionResultBuilder.CompletionEvent,
        failure: @escaping (Error) -> StorageCleanupActionResultBuilder.CompletionEvent,
        operation: @escaping @Sendable () throws -> Void
    ) {
        guard !isChangingFiles else { return }
        isChangingFiles = true
        StorageCleanupAuditService.record(started, source: cleanupAuditSource)
        Task { @MainActor in
            defer {
                isChangingFiles = false
                refreshCleanupTrash()
            }
            do {
                try await store.withCleanupLease {
                    try await FileIOTaskRunner.run(priority: .userInitiated) { try operation() }
                }
                store.runDataHealthScanNow(reason: .manual)
                cleanupStatusMessage = StorageCleanupAuditService.completeSucceeded(success, source: cleanupAuditSource)
            } catch {
                cleanupStatusMessage = StorageCleanupAuditService.completeFailed(failure(error), source: cleanupAuditSource)
            }
        }
    }

    func cleanupProjectFiles(_ usage: ProjectStorageUsage, category: ProjectStorageCleanupCategory) {
        guard !isChangingFiles else { return }
        isChangingFiles = true
        pendingCleanupProject = nil

        let context = StorageCleanupActionResultBuilder.projectCleanupContext(
            usage: usage,
            category: category
        )
        StorageCleanupAuditService.record(
            StorageCleanupActionResultBuilder.cleanupProjectFilesStarted(context),
            source: cleanupAuditSource
        )

        Task { @MainActor in
            defer {
                isChangingFiles = false
                refreshCleanupTrash()
            }
            do {
                let retentionDays = normalizedCleanupTrashRetentionDays
                let batch = try await StorageCleanupExecutionService.cleanupProjectFiles(
                    store: store,
                    projectId: usage.projectId,
                    category: category,
                    retentionDays: retentionDays,
                    summary: context.cleanupSummary,
                    videoFileExtensions: videoFileExtensions,
                    drawingSourceFileExtensions: drawingSourceFileExtensions
                )
                cleanupStatusMessage = StorageCleanupAuditService.completeSucceeded(
                    StorageCleanupActionResultBuilder.cleanupProjectFilesSucceeded(
                        context,
                        batch: batch,
                        retentionDays: retentionDays
                    ),
                    source: cleanupAuditSource
                )
            } catch {
                cleanupStatusMessage = StorageCleanupAuditService.completeFailed(
                    StorageCleanupActionResultBuilder.cleanupProjectFilesFailed(context, error: error),
                    source: cleanupAuditSource
                )
            }
        }
    }
}
