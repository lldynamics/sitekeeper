import Foundation

struct BackupRuntimeState {
    var isExportingArchive: Bool
    var isImportingBackup: Bool
    var isUploadingCloudBackup: Bool
    var isRefreshingCloudBackups: Bool

    var isBusy: Bool {
        isExportingArchive || isImportingBackup || isUploadingCloudBackup
    }
}

struct BackupEstimateState {
    var backupEstimate = BackupArchiveEstimate(
        metadataBytes: 0,
        rawFilesBytes: 0,
        missingFiles: []
    )
    var isEstimatingBackup = false
    var backupEstimateTask: Task<Void, Never>?
    var lastBackupEstimateSignature: UUID?
}

struct BackupCloudState {
    var cloudBackups: [CloudBackupFile] = []
    var cloudStatusMessage = ""
    var isRefreshingCloudBackups = false
    var isUploadingCloudBackup = false
    var cloudBackupTask: Task<Void, Never>?
    var pendingCloudRestore: CloudBackupFile?
    var showCloudRestoreConfirm = false
}

/// Export history belongs to this data library. A partial ZIP or an upload waiting
/// for iCloud must never advance the most recent complete backup.
struct BackupZIPHistory: Equatable {
    enum Location { case files, iCloud }

    struct Entry: Equatable {
        let timestamp: TimeInterval
        let location: Location

        var date: Date { Date(timeIntervalSince1970: timestamp) }
    }

    let latest: Entry?
    let complete: Entry?

    init(exportedAt: TimeInterval, verifiedAt: TimeInterval, uploadedAt: TimeInterval, completeUploadAt: TimeInterval) {
        func newest(_ exports: [TimeInterval], _ uploads: [TimeInterval]) -> Entry? {
            let files = exports.filter { $0.isFinite && $0 > 0 }.max() ?? 0
            let cloud = uploads.filter { $0.isFinite && $0 > 0 }.max() ?? 0
            if cloud > files { return Entry(timestamp: cloud, location: .iCloud) }
            if files > 0 { return Entry(timestamp: files, location: .files) }
            return nil
        }
        latest = newest([exportedAt, verifiedAt], [uploadedAt, completeUploadAt])
        complete = newest([verifiedAt], [completeUploadAt])
    }
}
