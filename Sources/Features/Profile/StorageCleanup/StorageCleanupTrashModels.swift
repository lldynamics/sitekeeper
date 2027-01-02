import Foundation

struct StorageCleanupTrashBatch: Identifiable, Codable, Sendable {
    let id: UUID
    let summary: String
    let createdAt: Date
    let expiresAt: Date
    let snapshot: StorageCleanupUndoSnapshot
    let files: [StorageCleanupTrashFile]

    var interrupted: Bool?
    // Distinguish a cleanup whose metadata has not been confirmed from a restore in progress.
    var awaitingStoreCommit: Bool?
    // Photos shared with another project stay in the live directory. Their
    // names alone cannot identify the same files when this batch is restored.
    private(set) var sharedAcceptancePhotoDigests: [String: String]?
    var fileCount: Int { files.count }

    private var sharedAcceptancePhotos: Set<String> {
        guard let photos = snapshot.delta?.removedAcceptancePhotos, !photos.isEmpty else { return [] }
        let names = Set(photos.values.flatMap { $0.values.flatMap { $0 } })
        let moved = files.filter { $0.kind == .photoOriginal }.map(\.originalFileName)
        return names.excludingFileAliases(in: moved)
    }

    mutating func captureSharedAcceptancePhotos() throws {
        var digests: [String: String] = [:]
        for name in sharedAcceptancePhotos {
            let url = try PhotoStorage.validatedFileURL(for: name)
            digests[name] = try BackupArchiveSecurity.sha256Hex(of: url)
        }
        if !digests.isEmpty { sharedAcceptancePhotoDigests = digests }
    }

    func validateSharedAcceptancePhotos() throws {
        for name in sharedAcceptancePhotos {
            // Older batches without detached acceptance links need no digests.
            guard let expected = sharedAcceptancePhotoDigests?[name] else { throw StorageCleanupRestoreError.legacySnapshot }
            let url = try PhotoStorage.validatedFileURL(for: name)
            let actual = try? BackupArchiveSecurity.sha256Hex(of: url)
            try Task.checkCancellation()
            guard actual == expected else { throw StorageCleanupTrashError.restoreFailed(name) }
        }
    }
}

struct StorageCleanupTrashFile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: StorageCleanupTrashFileKind
    let originalFileName: String
    let trashedFileName: String
}

enum StorageCleanupTrashFileKind: String, Codable, Sendable {
    case photoOriginal
    case photoThumbnail
    case drawing
    case quickNoteAttachment
    case projectDocument

    func validatedOriginalURL(for fileName: String) throws -> URL {
        switch self {
        case .photoOriginal: try PhotoStorage.validatedFileURL(for: fileName)
        case .photoThumbnail: try PhotoStorage.validatedThumbnailFileURL(for: fileName)
        case .drawing: try DrawingStorage.validatedFileURL(for: fileName)
        case .quickNoteAttachment: try QuickNoteAttachmentStorage.validatedFileURL(for: fileName)
        case .projectDocument: try ProjectDocumentStorage.validatedFileURL(for: fileName)
        }
    }

    func originalURL(for fileName: String) -> URL {
        switch self {
        case .photoOriginal:
            return PhotoStorage.fileURL(for: fileName)
        case .photoThumbnail:
            return PhotoStorage.thumbnailStorageURL(for: fileName)
        case .drawing:
            return DrawingStorage.fileURL(for: fileName)
        case .quickNoteAttachment:
            return QuickNoteAttachmentStorage.fileURL(for: fileName)
        case .projectDocument:
            return ProjectDocumentStorage.fileURL(for: fileName)
        }
    }

    func invalidateCache(for fileName: String) {
        switch self {
        case .photoOriginal, .photoThumbnail:
            PhotoCache.shared.invalidate(fileName: fileName)
        case .quickNoteAttachment:
            StorageThumbnailCache.invalidate(resourceURL: originalURL(for: fileName))
        case .drawing, .projectDocument:
            break
        }
    }
}

enum StorageCleanupTrashError: LocalizedError {
    case rootUnavailable
    case manifestWriteFailed
    case manifestReadFailed
    case noFilesToTrash
    case moveToTrashFailed(String)
    case restoreFailed(String)
    case permanentDeleteFailed(String)

    var errorDescription: String? {
        switch self {
        case .rootUnavailable:
            return AppLocalization.string("无法访问清理回收站目录。")
        case .manifestWriteFailed:
            return AppLocalization.string("无法保存清理回收站清单。")
        case .manifestReadFailed:
            return AppLocalization.string("清理回收站清单读取失败，已停止修改并保留原文件。请先恢复清单后重试。")
        case .noFilesToTrash:
            return AppLocalization.string("没有可移入清理回收站的文件。")
        case let .moveToTrashFailed(fileName):
            return String(format: AppLocalization.string("无法移入清理回收站：%@"), fileName)
        case let .restoreFailed(fileName):
            return String(format: AppLocalization.string("无法恢复清理回收站文件：%@"), fileName)
        case let .permanentDeleteFailed(fileName):
            return String(format: AppLocalization.string("无法永久删除清理回收站文件：%@"), fileName)
        }
    }
}

extension StorageCleanupTrashStore {
    static func recoverReferencedFiles(
        in pending: [StorageCleanupTrashBatch], snapshot: BackupSnapshot, activeRestores: [UUID: UUID]
    ) {
        let photoKeys = Set(PhotoStorage.referencedFileNames(logs: snapshot.dailyLogs, todos: snapshot.siteTodos, projects: snapshot.projects)
            .map(AttachmentStoragePath.comparisonKey))
        let noteKeys = Set(QuickNoteAttachmentStorage.referencedFileNames(for: snapshot.quickNotes,
            extraAttachments: snapshot.constructionMethods.flatMap { $0.attachments + $0.tutorialAttachments })
            .map(AttachmentStoragePath.comparisonKey))
        let drawingKeys = Set(snapshot.projectDrawings.map { AttachmentStoragePath.comparisonKey($0.fileName) })
        let documentKeys = Set(snapshot.projectDocuments.map { AttachmentStoragePath.comparisonKey($0.fileName) })
        for batch in pending where activeRestores[batch.id] == nil {
            for file in batch.files {
                let key = AttachmentStoragePath.comparisonKey(file.originalFileName)
                let referenced: Bool
                switch file.kind {
                case .photoOriginal, .photoThumbnail: referenced = photoKeys.contains(key)
                case .quickNoteAttachment: referenced = noteKeys.contains(key)
                case .drawing: referenced = drawingKeys.contains(key)
                case .projectDocument: referenced = documentKeys.contains(key)
                }
                guard referenced else { continue }
                do {
                    let original = try file.kind.validatedOriginalURL(for: file.originalFileName)
                    if !FileManager.default.fileExists(atPath: original.path) {
                        try restore(file: file, batchID: batch.id, keepCopy: true)
                    }
                } catch {
                    StorageIssueLog.recordEvent("storage_cleanup.pending_restore_failed", category: .fileStorage,
                        details: ["batch_id": batch.id.uuidString], error: error)
                }
            }
        }
    }
}
