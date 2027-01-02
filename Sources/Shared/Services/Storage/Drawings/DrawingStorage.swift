import Foundation
import UniformTypeIdentifiers

struct DrawingBackupFile: Identifiable, Codable, Sendable {
    var id: String { fileName }
    var fileName: String
    var data: Data
}

enum DrawingStorage {
    private static let fileFamily = DocumentStorageFileFamily(
        directoryName: "Drawings",
        eventPrefix: "drawing"
    )

    static func saveImportedFileOrThrow(from sourceURL: URL, projectId: UUID) throws -> ProjectDrawing {
        try saveImportedFileOrThrow(from: sourceURL, projectId: projectId,
                                    maximumBytes: TransferLimitPolicy.maxImportBytes).drawing
    }

    static func saveImportedFileOrThrow(
        from sourceURL: URL, projectId: UUID, maximumBytes: Int
    ) throws -> (drawing: ProjectDrawing, bytes: Int) {
        let hasAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        guard let ext = drawingFileExtension(for: sourceURL) else {
            let rawType = sourceURL.pathExtension.lowercased()
            throw FileStorageError.unsupportedFileType(rawType.isEmpty ? AppLocalization.string("未知类型") : rawType)
        }
        guard ProjectDrawing.allowedFileExtensions.contains(ext) else {
            throw FileStorageError.unsupportedFileType(ext)
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = baseName.isEmpty ? "图纸" : baseName
        let storedFileName = "\(UUID().uuidString).\(ext)"
        let targetURL = try validatedFileURL(for: storedFileName)
        try ensureDirectoryExists()

        let bytes = try FileOps.copyImportedFile(from: sourceURL, to: targetURL, maximumBytes: maximumBytes)
        let drawing = makeDrawing(projectId: projectId, displayName: displayName, storedFileName: storedFileName, fileType: ext)
        return (drawing, bytes)
    }

    static func saveImportedDataOrThrow(data: Data, sourceFileName: String, projectId: UUID) throws -> ProjectDrawing {
        try saveImportedDrawing(sourceFileName: sourceFileName, projectId: projectId) {
            try data.write(to: $0, options: .atomic)
        }
    }

    static func saveImportedDrawing(
        sourceFileName: String, projectId: UUID, writeFile: (URL) throws -> Void
    ) throws -> ProjectDrawing {
        let ext = (sourceFileName as NSString).pathExtension.lowercased()
        guard ProjectDrawing.allowedFileExtensions.contains(ext) else {
            throw FileStorageError.unsupportedFileType(ext.isEmpty ? AppLocalization.string("未知类型") : ext)
        }
        let rawBaseName = ((sourceFileName as NSString).lastPathComponent as NSString).deletingPathExtension
        let displayName = rawBaseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "图纸"
            : rawBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedFileName = "\(UUID().uuidString).\(ext)"
        let targetURL = try validatedFileURL(for: storedFileName)
        try ensureDirectoryExists()
        do {
            try writeFile(targetURL)
            _ = BackupArchiveSecurity.applyDataProtection(to: targetURL)
        } catch {
            throw FileStorageError.writeFailed(sourceFileName)
        }
        return makeDrawing(
            projectId: projectId,
            displayName: displayName,
            storedFileName: storedFileName,
            fileType: ext
        )
    }

    private static func drawingFileExtension(for sourceURL: URL) -> String? {
        let ext = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ProjectDrawing.allowedFileExtensions.contains(ext) {
            return ext
        }

        if let contentType = contentTypeFromResourceValues(for: sourceURL) {
            if contentType.conforms(to: .pdf) {
                return "pdf"
            }
            if let preferred = contentType.preferredFilenameExtension?.lowercased(),
               ProjectDrawing.allowedFileExtensions.contains(preferred) {
                return preferred
            }
        }

        // 某些文件提供器会返回无后缀 URL，fallback 到文件名推断。
        let lowerName = sourceURL.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".dwg") { return "dwg" }
        if lowerName.hasSuffix(".dxf") { return "dxf" }
        if lowerName.hasSuffix(".pdf") { return "pdf" }
        return nil
    }

    private static func contentTypeFromResourceValues(for sourceURL: URL) -> UTType? {
        do {
            return try sourceURL.resourceValues(forKeys: [.contentTypeKey]).contentType
        } catch {
            DocumentStorageIssueLogger.record("drawing.content_type_read_failed", fileName: sourceURL.lastPathComponent, error: error)
            return nil
        }
    }

    private static func makeDrawing(
        projectId: UUID,
        displayName: String,
        storedFileName: String,
        fileType: String
    ) -> ProjectDrawing {
        ProjectDrawing(
            projectId: projectId,
            name: displayName,
            fileName: storedFileName,
            fileType: fileType,
            fileAvailabilityStatus: .available,
            fileAvailabilityCheckedAt: .now(),
            importedAt: .now()
        )
    }

    static func validatedFileURL(for fileName: String) throws -> URL {
        try fileFamily.validatedFileURL(for: fileName)
    }

    static func fileURL(for fileName: String) -> URL {
        fileFamily.fileURL(for: fileName)
    }

    static func delete(fileName: String) {
        do {
            try deleteOrThrow(fileName: fileName)
        } catch {
            DocumentStorageIssueLogger.record("drawing.delete_failed", fileName: fileName, error: error)
        }
    }

    static func delete(fileNames: [String]) {
        fileFamily.deleteBatch(
            fileNames: fileNames,
            quarantineCategory: .drawing,
            failureEvent: "drawing.delete_failed"
        )
    }

    static func deletePermanently(fileNames: [String]) {
        for fileName in fileNames {
            do {
                try fileFamily.deletePermanentlyOrThrow(
                    fileName: fileName,
                    event: "drawing.permanent_delete",
                    source: "DrawingStorage.deletePermanently"
                )
            } catch {
                DocumentStorageIssueLogger.record("drawing.permanent_delete_failed", fileName: fileName, error: error)
            }
        }
    }

    static func deleteOrThrow(fileName: String) throws {
        try fileFamily.deleteOrThrow(
            fileName: fileName,
            quarantineCategory: .drawing,
            event: "drawing.delete",
            source: "DrawingStorage.deleteOrThrow"
        )
    }

    static func data(for fileName: String) -> Data? {
        fileFamily.data(for: fileName, failureEvent: "drawing.read_failed")
    }

    static func exists(fileName: String) -> Bool {
        fileFamily.exists(fileName: fileName)
    }

    static func fileSize(for fileName: String) -> Int {
        fileFamily.fileSize(for: fileName, failureEvent: "drawing.file_size_failed")
    }

    static func backupFiles(for drawings: [ProjectDrawing]) -> [DrawingBackupFile] {
        var seen = Set<String>()
        var files: [DrawingBackupFile] = []
        for drawing in drawings {
            let fileName = drawing.fileName
            guard !seen.contains(fileName), let data = data(for: fileName) else { continue }
            seen.insert(fileName)
            files.append(DrawingBackupFile(fileName: fileName, data: data))
        }
        return files
    }

    static func allStoredFileNames() -> [String] {
        fileFamily.allStoredFileNames(failureEvent: "drawing.directory_list_failed")
    }

    static func referencedFileNames(for drawings: [ProjectDrawing]) -> Set<String> {
        Set(drawings.map(\.fileName))
    }

    static func orphanFileNames(for drawings: [ProjectDrawing]) -> [String] {
        let referencedKeys = Set(
            referencedFileNames(for: drawings).map(AttachmentStoragePath.comparisonKey)
        )
        return allStoredFileNames().filter { !referencedKeys.contains(AttachmentStoragePath.comparisonKey($0)) }
    }

    static func restore(_ files: [DrawingBackupFile]) {
        do {
            try restoreOrThrow(files)
        } catch {
            DocumentStorageIssueLogger.record("drawing.restore_failed", error: error)
        }
    }

    static func restoreOrThrow(_ files: [DrawingBackupFile]) throws {
        try fileFamily.restoreOrThrow(files.map { ($0.fileName, $0.data) })
    }

    private static func ensureDirectoryExists() throws {
        try fileFamily.ensureDirectoryExists()
    }
}
