import Darwin
import Foundation

enum IncrementalBlobFamily: String, Codable, CaseIterable, Sendable {
    case photos
    case drawings
    case documents
    case quickNotes

    var archivePrefix: String {
        switch self {
        case .photos: BackupArchiveService.photoPrefix
        case .drawings: BackupArchiveService.drawingPrefix
        case .documents: BackupArchiveService.documentPrefix
        case .quickNotes: BackupArchiveService.quickNotePrefix
        }
    }
}

struct IncrementalBlobReference: Codable, Equatable, Hashable, Sendable {
    let family: IncrementalBlobFamily
    let fileName: String
    let sha256: String
    let byteSize: Int64
}

struct IncrementalSnapshotManifest: Codable, Equatable, Identifiable, Sendable {
    static let currentFormatVersion = 1

    let formatVersion: Int
    let snapshotID: UUID
    let createdAt: Date
    let baseSnapshotID: UUID?
    let backupSchemaVersion: Int
    let metadataSHA256: String
    let metadataByteSize: Int64
    let projectCount: Int
    let recordCount: Int
    let attachments: [IncrementalBlobReference]
    let missingFiles: [String]
    // Optional so manifests from earlier versions remain readable.
    var contentSHA256: String?
    var createdAtSeconds: TimeInterval?

    var id: UUID { snapshotID }

    var totalAttachmentBytes: Int64 {
        attachments.reduce(0) { $0 + $1.byteSize }
    }
}

struct IncrementalBackupDelta: Equatable, Sendable {
    let reusedBlobCount: Int
    let writtenBlobCount: Int
    let reusedBytes: Int64
    let writtenBytes: Int64
    let metadataBytes: Int64
    let metadataReused: Bool

    var totalAttachmentBytes: Int64 { reusedBytes + writtenBytes }

    var deduplicationRatio: Double {
        let total = totalAttachmentBytes + metadataBytes
        guard total > 0 else { return 0 }
        let saved = reusedBytes + (metadataReused ? metadataBytes : 0)
        return Double(saved) / Double(total)
    }
}

struct IncrementalBackupResult: Sendable {
    let manifest: IncrementalSnapshotManifest
    let delta: IncrementalBackupDelta
    let manifestURL: URL
}

struct IncrementalPruneReport: Equatable, Sendable {
    let removedSnapshots: Int
    let reclaimedBlobs: Int
    let reclaimedBytes: Int64
}

struct IncrementalSnapshotList: Sendable {
    var snapshots: [IncrementalSnapshotManifest] = []
    var incomplete = false
    var manifestBytes: Int64 = 0
}

enum IncrementalBackupError: LocalizedError, Equatable {
    case cloudBudgetReached
    case cloudInventoryUnavailable
    case storeUnavailable
    case snapshotNotFound
    case incompleteInventory
    case missingOriginals(Int)
    case changedStore
    case missingBlob(String)
    case corruptedBlob(String)

    var errorDescription: String? {
        switch self {
        case .cloudBudgetReached:
            AppLocalization.string("incremental.cloud.limitReached")
        case .cloudInventoryUnavailable:
            AppLocalization.string("incremental.cloud.inventoryPending")
        case .incompleteInventory:
            AppLocalization.string("部分增量快照尚未下载或无法校验，已暂停清理。请稍后刷新。")
        case .missingOriginals(let count):
            String(format: AppLocalization.string("缺少 %lld 个附件原件，未生成增量快照。请先修复缺失文件。"), Int64(count))
        case .changedStore:
            AppLocalization.string("本机增量快照已变更，请重新确认清空范围。")
        case .storeUnavailable:
            AppLocalization.string("incremental_backup_err_store_unavailable")
        case .snapshotNotFound:
            AppLocalization.string("incremental_backup_err_snapshot_not_found")
        case .missingBlob(let digest):
            String(format: AppLocalization.string("incremental_backup_err_missing_blob_fmt"), String(digest.prefix(12)))
        case .corruptedBlob(let digest):
            String(format: AppLocalization.string("incremental_backup_err_corrupted_blob_fmt"), String(digest.prefix(12)))
        }
    }
}

/// Identity of the regular file opened for this snapshot. In-place edits that
/// restore the mtime still change the ctime. Atomic replacements change the inode.
struct IncrementalSourceVersion: Hashable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    let size: Int64
    private let modifiedSeconds: Int
    private let modifiedNanos: Int
    private let changedSeconds: Int
    private let changedNanos: Int
    private let birthSeconds: Int
    private let birthNanos: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanos = info.st_birthtimespec.tv_nsec
    }

    var allowsReuse: Bool { inode != 0 && changedNanos != 0 }

    func verify(at url: URL) throws {
        var current = stat()
        guard lstat(url.path, &current) == 0, current.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              self == Self(current) else { throw FileStorageError.readFailed(url.lastPathComponent) }
    }
}

/// Only original attachments may use this bounded, process-local cache. Stored
/// blobs, copied bytes and restores always undergo independent integrity checks.
struct IncrementalSourceDigestCache: Sendable {
    static let shared = Self()

    private struct Key: Hashable, Sendable {
        let version: IncrementalSourceVersion
        let window: Int64
    }

    private let entries = BudgetedResourceCache<Key, String>(costLimit: 8192, countLimit: 8192) { _ in 1 }
    private let epoch = ContinuousClock.now
    var hitCount: Int { entries.statistics.hitCount }

    func read(
        _ url: URL, expectedSize: Int64, now: ContinuousClock.Instant = .now
    ) throws -> (digest: String, version: IncrementalSourceVersion) {
        try Task.checkCancellation()
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size == expectedSize else { throw FileStorageError.readFailed(url.lastPathComponent) }
        let version = IncrementalSourceVersion(info)
        // Reread originals at least once every two days of continuous runtime.
        let key = Key(version: version, window: epoch.duration(to: now).components.seconds / (48 * 3600))
        if version.allowsReuse, let digest = entries.cachedValue(for: key) {
            try version.verify(at: url)
            return (digest, version)
        }
        let digest = try BackupArchiveSecurity.sha256Hex(ofOpenedFile: handle)
        try version.verify(at: url)
        if version.allowsReuse { _ = entries.synchronousValue(for: key) { digest } }
        return (digest, version)
    }
}
