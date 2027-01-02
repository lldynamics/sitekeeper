import AVFoundation
import Foundation
import UIKit

struct QuickNoteAttachmentBackupFile: Identifiable, Codable, Sendable {
    var id: String { fileName }
    var fileName: String
    var data: Data
}

enum QuickNoteAttachmentStorage {
    private static let fileFamily = DocumentStorageFileFamily(
        directoryName: "QuickNoteAttachments",
        eventPrefix: "quick_note_attachment"
    )

    private static let canonicalAttachmentDirPrefix: String = {
        let canonical = ThumbnailCachePath.canonicalPath(for: fileFamily.directoryURL)
        return canonical.hasSuffix("/") ? canonical : canonical + "/"
    }()

    static var attachmentDir: URL {
        fileFamily.directoryURL
    }

    /// Pure in-memory canonical cache path for safe leaf names (avoids main-thread `lstat`/`realpath`).
    static func cacheCanonicalPath(for fileName: String) -> String {
        guard AttachmentStoragePath.isSafeLeaf(fileName) else {
            return AttachmentStoragePath.unavailableURL.absoluteString
        }
        return canonicalAttachmentDirPrefix + fileName
    }

    static func thumbnailCacheKey(for fileName: String, maxPixelSize: CGFloat, isVideo: Bool = false) -> ThumbnailCacheKey {
        ThumbnailCacheKey(
            canonicalPath: cacheCanonicalPath(for: fileName),
            maxPixelSize: isVideo ? 512 : Double(maxPixelSize),
            variant: isVideo ? "video" : "image"
        )
    }

    static func makeFileName(extension ext: String) -> String {
        "quick-note-\(UUID().uuidString).\(ext)"
    }

    static func saveImageOrThrow(_ image: UIImage, compressionQuality: CGFloat = 0.78) throws -> String {
        let resized = image.resizedForQuickNote(longEdge: 1800)
        guard let data = resized.jpegData(compressionQuality: compressionQuality) else {
            throw FileStorageError.imageEncodingFailed
        }
        return try saveDataOrThrow(data, fileName: makeFileName(extension: "jpg"))
    }

    static func saveDataOrThrow(_ data: Data, fileName: String) throws -> String {
        defer { StorageThumbnailCache.invalidate(resourceURL: fileURL(for: fileName)) }
        try fileFamily.writeDataOrThrow(data, fileName: fileName)
        return fileName
    }

    static func importFileOrThrow(from source: URL) throws -> QuickNoteAttachment {
        let ext = source.pathExtension.isEmpty ? "bin" : source.pathExtension.lowercased()
        let fileName = makeFileName(extension: ext)
        let target = try validatedFileURL(for: fileName)
        try ensureDirectoryExists()
        try FileOps.copyImportedFile(from: source, to: target, maximumBytes: TransferLimitPolicy.maxImportBytes)
        return QuickNoteAttachment(kind: .file, fileName: fileName, originalName: source.lastPathComponent)
    }

    static func importVideoOrThrow(from source: URL) async throws -> (fileName: String, originalName: String, byteSize: Int, durationSeconds: Double?) {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let fileName = makeFileName(extension: ext)
        let target = try validatedFileURL(for: fileName)
        try ensureDirectoryExists()
        try FileOps.copyImportedFile(from: source, to: target, maximumBytes: TransferLimitPolicy.maxImportBytes)
        let byteSize = fileSize(for: fileName)
        let durationSeconds: Double? = await {
            let asset = AVURLAsset(url: target)
            do {
                let duration = try await asset.load(.duration)
                let seconds = CMTimeGetSeconds(duration)
                guard seconds.isFinite, seconds > 0 else { return nil }
                return seconds
            } catch {
                DocumentStorageIssueLogger.record("quick_note_attachment.video_duration_failed", fileName: source.lastPathComponent, error: error)
                return nil
            }
        }()
        return (fileName, source.lastPathComponent, byteSize, durationSeconds)
    }

    static func validatedFileURL(for fileName: String) throws -> URL {
        try fileFamily.validatedFileURL(for: fileName)
    }

    static func fileURL(for fileName: String) -> URL {
        fileFamily.fileURL(for: fileName)
    }

    static func data(for fileName: String) -> Data? {
        fileFamily.data(for: fileName, failureEvent: "quick_note_attachment.read_failed")
    }

    static func dataAsync(for fileName: String) async -> Data? {
        await fileFamily.dataAsync(for: fileName, failureEvent: "quick_note_attachment.read_failed")
    }

    static func thumbnailAsync(for fileName: String, maxPixelSize: CGFloat) async -> UIImage? {
        let cacheKey = thumbnailCacheKey(for: fileName, maxPixelSize: maxPixelSize, isVideo: false)
        return await StorageThumbnailCache.image(for: cacheKey) {
            let sourceURL = fileURL(for: fileName)
            return ThumbnailImageDecoder.decode(at: sourceURL, maxPixelSize: cacheKey.pixelSize)
        }
    }

    static func exists(fileName: String) -> Bool {
        fileFamily.exists(fileName: fileName)
    }

    static func fileSize(for fileName: String) -> Int {
        fileSize(at: fileURL(for: fileName))
    }

    static func fileSize(at url: URL) -> Int {
        fileFamily.fileSize(at: url, failureEvent: "quick_note_attachment.file_size_failed")
    }

    static func formattedFileSize(for fileName: String) -> String? {
        let size = fileSize(for: fileName)
        guard size > 0 else { return nil }
        return formattedFileSize(size)
    }

    static func formattedFileSize(_ size: Int) -> String {
        Formatters.fileSize(Int64(size))
    }

    static func delete(fileName: String) {
        do {
            try deleteOrThrow(fileName: fileName)
        } catch {
            DocumentStorageIssueLogger.record("quick_note_attachment.delete_failed", fileName: fileName, error: error)
        }
    }

    static func deleteOrThrow(fileName: String) throws {
        defer { StorageThumbnailCache.invalidate(resourceURL: fileURL(for: fileName)) }
        try fileFamily.deleteOrThrow(
            fileName: fileName,
            quarantineCategory: .quickNoteAttachment,
            event: "quick_note_attachment.delete",
            source: "QuickNoteAttachmentStorage.deleteOrThrow"
        )
    }

    static func delete(fileNames: [String]) {
        defer {
            for fileName in fileNames {
                StorageThumbnailCache.invalidate(resourceURL: fileURL(for: fileName))
            }
        }
        fileFamily.deleteBatch(
            fileNames: fileNames,
            quarantineCategory: .quickNoteAttachment,
            failureEvent: "quick_note_attachment.delete_failed"
        )
    }

    static func deletePermanently(fileNames: [String]) {
        for fileName in fileNames {
            defer { StorageThumbnailCache.invalidate(resourceURL: fileURL(for: fileName)) }
            do {
                try fileFamily.deletePermanentlyOrThrow(
                    fileName: fileName,
                    event: "quick_note_attachment.permanent_delete",
                    source: "QuickNoteAttachmentStorage.deletePermanently"
                )
            } catch {
                DocumentStorageIssueLogger.record("quick_note_attachment.permanent_delete_failed", fileName: fileName, error: error)
            }
        }
    }

    static func backupFiles(
        for notes: [QuickNote],
        extraAttachments: [QuickNoteAttachment] = []
    ) -> [QuickNoteAttachmentBackupFile] {
        var seen = Set<String>()
        let allAttachments = notes.flatMap(\.attachments) + extraAttachments
        return allAttachments.compactMap { attachment in
            guard !seen.contains(attachment.fileName),
                  let data = data(for: attachment.fileName) else { return nil }
            seen.insert(attachment.fileName)
            return QuickNoteAttachmentBackupFile(fileName: attachment.fileName, data: data)
        }
    }

    static func allStoredFileNames() -> [String] {
        fileFamily.allStoredFileNames(failureEvent: "quick_note_attachment.directory_list_failed")
    }

    static func referencedFileNames(
        for notes: [QuickNote],
        extraAttachments: [QuickNoteAttachment] = []
    ) -> Set<String> {
        var names = Set((notes.flatMap { $0.attachments.map(\.fileName) }) + extraAttachments.map(\.fileName))
        names.formUnion(draftReferencedFileNames())
        let videoAttachments = notes.flatMap(\.attachments).filter { $0.attachmentKind == .video }
            + extraAttachments.filter { $0.attachmentKind == .video }
        for attachment in videoAttachments {
            names.insert(videoThumbnailFileName(for: attachment.fileName))
        }
        return names
    }

    static func orphanFileNames(
        for notes: [QuickNote],
        extraAttachments: [QuickNoteAttachment] = []
    ) -> [String] {
        let referencedKeys = Set(
            referencedFileNames(for: notes, extraAttachments: extraAttachments)
                .map(AttachmentStoragePath.comparisonKey)
        )
        return allStoredFileNames().filter { !referencedKeys.contains(AttachmentStoragePath.comparisonKey($0)) }
    }

    static func restore(_ files: [QuickNoteAttachmentBackupFile]) {
        do {
            try restoreOrThrow(files)
        } catch {
            DocumentStorageIssueLogger.record("quick_note_attachment.restore_failed", error: error)
        }
    }

    static func restoreOrThrow(_ files: [QuickNoteAttachmentBackupFile]) throws {
        defer { files.forEach { StorageThumbnailCache.invalidate(resourceURL: fileURL(for: $0.fileName)) } }
        try fileFamily.restoreOrThrow(files.map { ($0.fileName, $0.data) })
    }

    private static func draftReferencedFileNames() -> Set<String> {
        let raw = UserPreferencesStore.shared.string(
            UserPreferenceKeys.quickNoteDraftAttachments,
            default: "",
            trimWhitespace: false
        )
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else {
            return []
        }
        let attachments: [QuickNoteAttachment]
        do {
            attachments = try JSONDecoder().decode([QuickNoteAttachment].self, from: data)
        } catch {
            DocumentStorageIssueLogger.record("quick_note_attachment.draft_decode_failed", error: error)
            // Keep all possible draft files until the index can be recovered.
            return Set(allStoredFileNames())
        }
        var names = Set(attachments.map(\.fileName))
        for attachment in attachments where attachment.attachmentKind == .video {
            names.insert(videoThumbnailFileName(for: attachment.fileName))
        }
        return names
    }

    static func ensureDirectoryExists() throws {
        try fileFamily.ensureDirectoryExists()
    }

    static func clearAttachmentsDirectory() {
        StorageThumbnailCache.invalidate(directoryURL: attachmentDir)
        defer { StorageThumbnailCache.invalidate(directoryURL: attachmentDir) }
        do {
            _ = try FileOps.removeIfExists(
                at: attachmentDir,
                context: .init(
                    event: "quick_note_attachment.directory_clear",
                    category: .fileStorage,
                    source: "QuickNoteAttachmentStorage.clearAttachmentsDirectory"
                )
            )
        } catch {
            DocumentStorageIssueLogger.record("quick_note_attachment.directory_cleanup_failed", fileName: attachmentDir.lastPathComponent, error: error)
        }
    }
}

private extension UIImage {
    func resizedForQuickNote(longEdge: CGFloat) -> UIImage {
        let maxSide = max(size.width, size.height)
        guard maxSide * scale > longEdge, maxSide > 0 else { return self }
        let ratio = longEdge / maxSide
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
