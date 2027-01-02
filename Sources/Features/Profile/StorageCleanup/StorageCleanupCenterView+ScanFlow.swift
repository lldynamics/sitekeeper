import SwiftUI

extension StorageCleanupCenterView {
    var categorySummaries: [StorageCategorySummary] {
        scanResult.categorySummaries
    }

    var largeFileItems: [StorageLargeFileItem] {
        scanResult.largeFileItems
    }

    var projectUsages: [ProjectStorageUsage] {
        scanResult.projectUsages
    }

    func normalizeLargeFileThresholdPreference() {
        let normalized = StorageCleanupLargeFileThresholdOption.normalizedMegabytes(largeFileThresholdMB)
        if largeFileThresholdMB != normalized {
            largeFileThresholdMB = normalized
        }
    }

    func normalizeCleanupTrashRetentionPreference() {
        let normalized = StorageCleanupTrashRetentionOption.normalizedDays(cleanupTrashRetentionDays)
        if cleanupTrashRetentionDays != normalized {
            cleanupTrashRetentionDays = normalized
        }
    }

    struct ScanRevision: Equatable {
        let version: UUID
        let trashRefresh: UUID
        let threshold: Int
        let ready: Bool
        let backups: [CloudBackupFile]
    }

    var scanRevision: ScanRevision {
        ScanRevision(version: store.dataVersion, trashRefresh: trashRefreshID,
            threshold: largeFileThresholdMB, ready: hasLoadedCloudBackups && !isChangingFiles, backups: cloudBackups)
    }

    func refreshScanResult() async {
        let revision = scanRevision
        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        let video = videoFileExtensions
        let drawings = drawingSourceFileExtensions
        do {
            let result = try await FileIOTaskRunner.run(priority: .utility) {
                let estimates = StorageCleanupScanService.projectBackupEstimates(
                    baseSnapshot: snapshot, projectIDs: snapshot.projects.map(\.id)
                )
                try Task.checkCancellation()
                return StorageCleanupScanService.scanResult(
                    store: snapshot, cloudBackups: revision.backups, projectBackupEstimateByID: estimates,
                    largeFileThresholdMegabytes: revision.threshold, videoFileExtensions: video,
                    drawingSourceFileExtensions: drawings
                )
            }
            guard !Task.isCancelled, scanRevision == revision else { return }
            scanResult = result
        } catch {
            if !Task.isCancelled { cleanupStatusMessage = error.localizedDescription }
        }
    }

    func refreshCloudBackups() async {
        do {
            let backups = try await FileIOTaskRunner.run(
                priority: .utility,
                logContext: .init(
                    event: "storage_cleanup.cloud_backup_list",
                    source: "StorageCleanupCenterView.refreshCloudBackups",
                    category: .cloudBackup
                )
            ) {
                try CloudBackupService.listBackups()
            }
            guard !Task.isCancelled else { return }
            cloudBackups = backups
            cloudBackupError = nil
        } catch {
            guard !Task.isCancelled else { return }
            let errorMessage = error.localizedDescription
            cloudBackups = []
            cloudBackupError = errorMessage
        }
        hasLoadedCloudBackups = true
    }

    func cleanupPreview(for projectId: UUID, category: ProjectStorageCleanupCategory) -> CleanupImpactSummary {
        StorageCleanupScanService.cleanupPreview(
            store: store,
            projectId: projectId,
            category: category,
            videoFileExtensions: videoFileExtensions,
            drawingSourceFileExtensions: drawingSourceFileExtensions
        )
    }
}
