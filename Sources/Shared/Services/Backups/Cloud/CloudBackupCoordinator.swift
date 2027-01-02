import Foundation

actor CloudBackupCoordinator {
    static let shared = CloudBackupCoordinator()
    private var isBackingUp = false

    func performExclusive<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        guard !isBackingUp else {
            throw CloudBackupPreparationError.backupAlreadyInProgress
        }
        isBackingUp = true
        defer { isBackingUp = false }
        return try await operation()
    }

    func backupToCloud(
        snapshot: BackupSnapshot,
        scope: CloudBackupScope,
        automaticRequest: CloudAutoBackupRequest? = nil,
        progress: (@Sendable (BackupArchiveProgress) -> Void)? = nil
    ) async throws -> CloudBackupExecutionResult {
        try await performExclusive {
            try await self.runBackupToCloud(snapshot: snapshot, scope: scope, automaticRequest: automaticRequest, progress: progress)
        }
    }

    private func runBackupToCloud(
        snapshot: BackupSnapshot,
        scope: CloudBackupScope,
        automaticRequest: CloudAutoBackupRequest?,
        progress: (@Sendable (BackupArchiveProgress) -> Void)? = nil
    ) async throws -> CloudBackupExecutionResult {
        var archiveFileURL: URL?
        let retentionCount = CloudBackupSettingsStore.loadRetentionCount()
        do {
            let archive = try await FileIOTaskRunner.runWithRelay(
                priority: .userInitiated,
                logContext: .init(
                    event: "cloud_backup.make_archive",
                    source: "CloudBackupCoordinator.backupToCloud",
                    category: .zipArchive,
                    details: ["retention_count": "\(retentionCount)"]
                )
            ) { relay in
                try BackupArchiveService.makeArchive(
                    from: snapshot,
                    progress: progress,
                    shouldCancel: { relay.isCancelled() || Task.isCancelled },
                    cloudBackupScope: scope
                )
            }
            archiveFileURL = archive.fileURL
            guard archive.missingFiles.isEmpty else {
                throw CloudBackupPreparationError.missingFiles(archive.missingFiles.count)
            }

            let records = snapshot.cloudRecordCount
            let counts = [snapshot.projects.count, records, archive.includedFileCount]
            let savedFile = try await saveArchiveToCloud(
                archive.fileURL, retentionCount: retentionCount, counts: counts, automaticRequest: automaticRequest
            )

            let files = try await FileIOTaskRunner.run(
                priority: .utility,
                logContext: .init(
                    event: "cloud_backup.list_after_upload",
                    source: "CloudBackupCoordinator.backupToCloud",
                    category: .cloudBackup
                )
            ) {
                try Task.checkCancellation()
                return try CloudBackupService.refreshUploadStatusAndPrune(keepMostRecent: retentionCount)
            }
            cleanupTemporaryArchive(archive.fileURL, source: "CloudBackupCoordinator.backupToCloud.afterUpload")
            archiveFileURL = nil
            return CloudBackupExecutionResult(savedFile: files.first { $0.id == savedFile.id } ?? savedFile, allBackups: files)
        } catch {
            if let archiveFileURL {
                cleanupTemporaryArchive(archiveFileURL, source: "CloudBackupCoordinator.backupToCloud.failureCleanup")
            }
            throw error
        }
    }

    private func saveArchiveToCloud(
        _ archiveURL: URL, retentionCount: Int, counts: [Int], automaticRequest: CloudAutoBackupRequest?
    ) async throws -> CloudBackupFile {
        return try await FileIOTaskRunner.run(
            priority: .utility,
            logContext: .init(
                event: "cloud_backup.save_archive",
                source: "CloudBackupCoordinator.backupToCloud",
                category: .cloudBackup,
                details: ["retention_count": "\(retentionCount)"]
            )
        ) {
            try Task.checkCancellation()
            if let automaticRequest {
                try await automaticRequest.authorizeUpload(lock: CloudAutoBackupScheduler.lockCoordinator)
            }
            let file = try CloudBackupService.saveArchiveToCloud(
                archiveFileURL: archiveURL, counts: counts, automaticRequest: automaticRequest
            )
            CloudBackupSettingsStore.savePendingFileName(file.fileName)
            return file
        }
    }

    private func cleanupTemporaryArchive(_ url: URL, source: String) {
        do {
            _ = try FileOps.removeIfExists(at: url, context: .init(
                event: "cloud_backup.temp_archive_cleanup", category: .cloudBackup, source: source
            ))
        } catch {
            // FileOps records cleanup errors; preserve the upload result or original error.
        }
    }
}

enum CloudBackupPreparationError: LocalizedError, Equatable {
    case missingFiles(Int)
    case backupAlreadyInProgress

    var errorDescription: String? {
        switch self {
        case let .missingFiles(count):
            String(format: AppLocalization.string("云备份未上传：有 %lld 个附件原文件缺失，请修复后重试。"), Int64(count))
        case .backupAlreadyInProgress:
            AppLocalization.string("云备份正在进行中，请稍候完成。")
        }
    }
}

private extension BackupSnapshot {
    var cloudRecordCount: Int {
        let business = materialItems.count + quoteItems.count + laborRecords.count + projectFinancialRecords.count
        let field = dailyLogs.count + historyRecords.count + progressTasks.count + siteTodos.count
        let files = projectDrawings.count + projectContacts.count + projectDocuments.count + quickNotes.count
        return business + field + files + projectWarehouseMovements.count
    }
}
