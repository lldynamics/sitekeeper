import CryptoKit
import UIKit
import Foundation

/// 照片独立文件存储，模型只存文件名。
///
/// 存储边界约定：
/// - 原图 (`Photos/`) 是业务源文件，缩略图 (`PhotoThumbnails/`) 是可重建缓存。
/// - 写入采用“原图 + 缩略图”成对事务：任一环节失败都回滚，不留半成品。
/// - 删除采用“原图 + 缩略图”成对隔离：若中途失败，已隔离项会尽量恢复。
enum PhotoStorage {
    static func logIssue(
        _ event: String,
        fileName: String? = nil,
        error: Error? = nil,
        details: [String: String] = [:]
    ) {
        var payload = details
        if let fileName, !fileName.isEmpty {
            payload["file"] = fileName
        }
        StorageIssueLog.recordEvent(
            "photo.\(event)",
            category: .fileStorage,
            details: payload,
            error: error
        )
    }

    private static let cachedBaseDirectory: URL = {
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            return dir
        }
        logIssue(
            "base_directory_unavailable",
            details: ["fallback": "temporary-directory"]
        )
        return FileManager.default.temporaryDirectory
    }()

    private static var baseDirectory: URL { cachedBaseDirectory }

    static let photoDir: URL = cachedBaseDirectory.appendingPathComponent("Photos")

    static let thumbnailDir: URL = cachedBaseDirectory.appendingPathComponent("PhotoThumbnails")

    private static let canonicalPhotoDirPrefix: String = {
        let canonical = ThumbnailCachePath.canonicalPath(for: photoDir)
        return canonical.hasSuffix("/") ? canonical : canonical + "/"
    }()

    /// Pure in-memory canonical cache path for safe leaf names (avoids main-thread `lstat`/`realpath`).
    static func cacheCanonicalPath(for fileName: String) -> String {
        guard AttachmentStoragePath.isSafeLeaf(fileName) else {
            return AttachmentStoragePath.unavailableURL.absoluteString
        }
        return canonicalPhotoDirPrefix + fileName
    }

    static func saveOrThrow(original: Data, logId: UUID, index: Int = 0) throws -> String {
        let suffix = index == 0 ? "" : "-\(index)"
        return try saveOrThrow(original: original, fileName: "\(logId.uuidString)\(suffix).jpg")
    }

    static func saveOrThrow(original: Data, fileName: String) throws -> String {
        try saveBatchOrThrow(originals: [original], fileNames: [fileName], directory: baseDirectory)
        return fileName
    }

    static func saveManyOrThrow(originals: [Data], logId: UUID) throws -> [String] {
        try saveManyOrThrow(originals: originals, logId: logId, directory: baseDirectory)
    }

    /// 图片解码、缩略图生成和磁盘事务均在后台执行。
    /// 提交前或提交中取消会回滚；最后一项提交完成后始终返回文件名，供调用方接管已保存文件。
    static func saveManyAsyncOrThrow(originals: [Data], logId: UUID) async throws -> [String] {
        try await FileIOTaskRunner.run(
            logContext: .init(event: "photo.save_batch", source: "PhotoStorage.saveManyAsyncOrThrow")
        ) {
            try saveManyOrThrow(originals: originals, logId: logId)
        }
    }

    /// 读取缩略图
    static func thumbnail(for fileName: String?) -> UIImage? {
        guard let name = fileName else { return nil }
        return PhotoCache.shared.thumbnail(for: name)
    }

    static func thumbnailAsync(for fileName: String?, maxPixelSize: CGFloat = 512) async -> UIImage? {
        guard let name = fileName else { return nil }
        return await PhotoCache.shared.thumbnailAsync(for: name, maxPixelSize: maxPixelSize)
    }

    /// 公开文件 URL（供缓存使用）
    static func thumbnailURL(for fileName: String) -> URL {
        let url = thumbnailFileURL(for: fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return fileURL(for: fileName)
        }
        return url
    }

    /// 原始照片文件 URL（供备份、交付包和文件浏览使用）。
    static func fileURL(for fileName: String) -> URL {
        (try? validatedFileURL(for: fileName)) ?? AttachmentStoragePath.unavailableURL
    }

    static func validatedFileURL(for fileName: String) throws -> URL {
        try AttachmentStoragePath.fileURL(for: fileName, in: photoDir)
    }

    static func validatedThumbnailFileURL(for fileName: String) throws -> URL {
        try AttachmentStoragePath.fileURL(for: fileName, in: thumbnailDir)
    }

    /// 缩略图文件 URL（供清理回收站成对隔离/恢复）。
    static func thumbnailStorageURL(for fileName: String) -> URL {
        thumbnailFileURL(for: fileName)
    }

    /// 删除照片文件
    static func delete(fileName: String?) {
        guard let name = fileName else { return }
        do {
            try deleteOrThrow(fileName: name)
        } catch {
            logIssue("delete_failed", fileName: name, error: error)
        }
        PhotoCache.shared.invalidate(fileName: name)
    }

    static func deleteOrThrow(fileName: String) throws {
        defer { PhotoCache.shared.invalidate(fileName: fileName) }
        let requests = [
            FileQuarantineStore.QuarantineRequest(
                sourceURL: try validatedFileURL(for: fileName),
                category: .photoOriginal,
                originalFileName: fileName
            ),
            FileQuarantineStore.QuarantineRequest(
                sourceURL: try validatedThumbnailFileURL(for: fileName),
                category: .photoThumbnail,
                originalFileName: fileName
            )
        ]
        do {
            let result = try FileQuarantineStore.quarantineGroupAtomically(requests)
            guard !result.movedEntries.isEmpty || result.deferredCount > 0 else {
                throw FileStorageError.deleteFailed(fileName)
            }
        } catch {
            throw FileStorageError.deleteFailed(fileName)
        }
    }

    static func delete(fileNames: [String]) {
        guard !fileNames.isEmpty else { return }
        defer {
            for fileName in fileNames {
                PhotoCache.shared.invalidate(fileName: fileName)
            }
        }
        var requests: [FileQuarantineStore.QuarantineRequest] = []
        requests.reserveCapacity(fileNames.count * 2)
        for fileName in fileNames {
            do {
                let originalURL = try validatedFileURL(for: fileName)
                let thumbnailURL = try validatedThumbnailFileURL(for: fileName)
                requests.append(.init(sourceURL: originalURL, category: .photoOriginal, originalFileName: fileName))
                requests.append(.init(sourceURL: thumbnailURL, category: .photoThumbnail, originalFileName: fileName))
            } catch {
                logIssue("delete_failed", fileName: fileName, error: error)
            }
        }
        let outcome = FileQuarantineStore.quarantineBatch(requests)
        for failure in outcome.failures {
            logIssue("delete_failed", fileName: failure.request.originalFileName ?? failure.request.sourceURL.lastPathComponent, error: failure.error)
        }
    }

    static func deletePermanently(fileNames: [String]) {
        for fileName in fileNames {
            defer { PhotoCache.shared.invalidate(fileName: fileName) }
            do {
                _ = try FileOps.removeIfExists(
                    at: validatedFileURL(for: fileName),
                    strategy: .permanent,
                    context: .init(
                        event: "photo.permanent_delete",
                        category: .fileStorage,
                        source: "PhotoStorage.deletePermanently"
                    )
                )
                _ = try FileOps.removeIfExists(
                    at: validatedThumbnailFileURL(for: fileName),
                    strategy: .permanent,
                    context: .init(
                        event: "photo_thumbnail.permanent_delete",
                        category: .fileStorage,
                        source: "PhotoStorage.deletePermanently"
                    )
                )
            } catch {
                logIssue("permanent_delete_failed", fileName: fileName, error: error)
            }
        }
    }

    static func data(for fileName: String) -> Data? {
        do {
            return try Data(contentsOf: validatedFileURL(for: fileName))
        } catch let cocoaError as CocoaError where cocoaError.code == .fileReadNoSuchFile {
            return nil
        } catch {
            logIssue("read_failed", fileName: fileName, error: error)
            return nil
        }
    }

    static func dataAsync(for fileName: String) async -> Data? {
        do {
            return try await FileIOTaskRunner.run(
                priority: .utility,
                logContext: .init(
                    event: "photo.read",
                    source: "PhotoStorage.dataAsync",
                    category: .fileStorage,
                    details: ["file": fileName]
                )
            ) {
                do {
                    let data = try Data(contentsOf: validatedFileURL(for: fileName), options: .mappedIfSafe)
                    guard !Task.isCancelled else { return nil }
                    return data
                } catch let cocoaError as CocoaError where cocoaError.code == .fileReadNoSuchFile {
                    return nil
                }
            }
        } catch {
            return nil
        }
    }

    static func exists(fileName: String) -> Bool {
        guard let url = try? validatedFileURL(for: fileName) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func fileSize(for fileName: String) -> Int {
        do {
            let url = try validatedFileURL(for: fileName)
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
            return values.fileSize ?? values.totalFileAllocatedSize ?? 0
        } catch let cocoaError as CocoaError where cocoaError.code == .fileReadNoSuchFile {
            return 0
        } catch {
            logIssue("file_size_failed", fileName: fileName, error: error)
            return 0
        }
    }
}

extension PhotoStorage {
    static func referencedFileNames(logs: [DailyLog], todos: [SiteTodo], projects: [Project]) -> Set<String> {
        var names = Set(logs.flatMap(\.allPhotoFileNames))
        names.formUnion(todos.compactMap(\.rectificationBeforePhotoFileName))
        names.formUnion(todos.compactMap(\.rectificationAfterPhotoFileName))
        // Acceptance records retain their own references even after a source log is removed.
        for project in projects {
            for record in project.acceptanceRecords {
                names.formUnion(record.photoFileNames)
            }
        }
        return names
    }

    static func orphanFileNames(logs: [DailyLog], todos: [SiteTodo], projects: [Project]) -> [String] {
        let referencedKeys = Set(
            referencedFileNames(logs: logs, todos: todos, projects: projects).map(AttachmentStoragePath.comparisonKey)
        )
        return allStoredFileNames().filter { !referencedKeys.contains(AttachmentStoragePath.comparisonKey($0)) }
    }

    static func excludeThumbnailsFromBackup(_ directory: URL) {
        var cache = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cache.setResourceValues(values)
    }

    static func ensureDirectoryExists() throws {
        do {
            try AttachmentStoragePath.validateDirectory(photoDir)
            try AttachmentStoragePath.validateDirectory(thumbnailDir)
            try FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: thumbnailDir, withIntermediateDirectories: true)
            excludeThumbnailsFromBackup(thumbnailDir)
        } catch {
            throw FileStorageError.directoryCreationFailed("Photos")
        }
    }

    static func thumbnailFileURL(for fileName: String) -> URL {
        (try? validatedThumbnailFileURL(for: fileName)) ?? AttachmentStoragePath.unavailableURL
    }
}

struct PhotoBackupFile: Identifiable, Codable, Sendable {
    var id: String { fileName }
    var fileName: String
    var data: Data
}

extension DailyLog {
    var photoAttachments: [LogPhoto] {
        var attachments = photos
        if let legacy = photoFileName, !attachments.contains(where: { $0.fileName == legacy }) {
            // A legacy image has no stored photo ID. Keep it distinct from both
            // the owning log and structured images when rebuilding the viewer.
            let bytes = SHA256.hash(data: Data("legacy-photo/\(id.uuidString)/\(legacy)".utf8))
            let key = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            attachments.insert(LogPhoto(id: key, fileName: legacy), at: 0)
        }
        return attachments
    }

    var allPhotoFileNames: [String] {
        photoAttachments.map(\.fileName)
    }
}
