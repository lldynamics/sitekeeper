import Foundation

struct ProjectDocumentBackupFile: Identifiable, Codable, Sendable {
    var id: String { fileName }
    var fileName: String
    var data: Data
}

enum ProjectDocumentStorage {
    private static let fileFamily = DocumentStorageFileFamily(
        directoryName: "ProjectDocuments",
        eventPrefix: "project_document"
    )

    static func savePDFOrThrow(data: Data, projectId: UUID) throws -> String {
        return try saveDataOrThrow(data: data, projectId: projectId, fileExtension: "pdf")
    }

    static func saveDataOrThrow(data: Data, projectId: UUID, fileExtension ext: String) throws -> String {
        let normalizedExt = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fileName = "\(projectId.uuidString)-\(UUID().uuidString).\(normalizedExt.isEmpty ? "dat" : normalizedExt)"
        try fileFamily.writeDataOrThrow(data, fileName: fileName)
        return fileName
    }

    static func saveImportedFileOrThrow(from sourceURL: URL, projectId: UUID, fileExtension ext: String) throws -> String {
        try saveImportedFileOrThrow(from: sourceURL, projectId: projectId, fileExtension: ext,
                                    maximumBytes: TransferLimitPolicy.maxImportBytes).name
    }

    static func saveImportedFileOrThrow(
        from sourceURL: URL, projectId: UUID, fileExtension ext: String, maximumBytes: Int
    ) throws -> (name: String, bytes: Int) {
        let normalizedExt = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fileName = "\(projectId.uuidString)-\(UUID().uuidString).\(normalizedExt.isEmpty ? "dat" : normalizedExt)"
        let bytes = try fileFamily.copyFileOrThrow(from: sourceURL, fileName: fileName, maximumBytes: maximumBytes)
        return (fileName, bytes)
    }

    static func validatedFileURL(for fileName: String) throws -> URL {
        try fileFamily.validatedFileURL(for: fileName)
    }

    static func fileURL(for fileName: String) -> URL {
        fileFamily.fileURL(for: fileName)
    }

    static func data(for fileName: String) -> Data? {
        fileFamily.data(for: fileName, failureEvent: "project_document.read_failed")
    }

    static func dataAsync(for fileName: String) async -> Data? {
        await fileFamily.dataAsync(for: fileName, failureEvent: "project_document.read_failed")
    }

    static func delete(fileName: String) {
        do {
            try deleteOrThrow(fileName: fileName)
        } catch {
            DocumentStorageIssueLogger.record("project_document.delete_failed", fileName: fileName, error: error)
        }
    }

    static func delete(fileNames: [String]) {
        fileFamily.deleteBatch(
            fileNames: fileNames,
            quarantineCategory: .projectDocument,
            failureEvent: "project_document.delete_failed"
        )
    }

    static func deletePermanently(fileNames: [String]) {
        for fileName in fileNames {
            do {
                try fileFamily.deletePermanentlyOrThrow(
                    fileName: fileName,
                    event: "project_document.permanent_delete",
                    source: "ProjectDocumentStorage.deletePermanently"
                )
            } catch {
                DocumentStorageIssueLogger.record("project_document.permanent_delete_failed", fileName: fileName, error: error)
            }
        }
    }

    static func deleteOrThrow(fileName: String) throws {
        try fileFamily.deleteOrThrow(
            fileName: fileName,
            quarantineCategory: .projectDocument,
            event: "project_document.delete",
            source: "ProjectDocumentStorage.deleteOrThrow"
        )
    }

    static func exists(fileName: String) -> Bool {
        fileFamily.exists(fileName: fileName)
    }

    static func fileSize(for fileName: String) -> Int {
        fileFamily.fileSize(for: fileName, failureEvent: "project_document.file_size_failed")
    }

    static func backupFiles(for documents: [ProjectDocument]) -> [ProjectDocumentBackupFile] {
        var seen = Set<String>()
        return documents.compactMap { document in
            guard !seen.contains(document.fileName), let data = data(for: document.fileName) else { return nil }
            seen.insert(document.fileName)
            return ProjectDocumentBackupFile(fileName: document.fileName, data: data)
        }
    }

    static func allStoredFileNames() -> [String] {
        fileFamily.allStoredFileNames(failureEvent: "project_document.directory_list_failed")
    }

    static func referencedFileNames(for documents: [ProjectDocument]) -> Set<String> {
        Set(documents.map(\.fileName))
    }

    static func orphanFileNames(for documents: [ProjectDocument]) -> [String] {
        let referencedKeys = Set(
            referencedFileNames(for: documents).map(AttachmentStoragePath.comparisonKey)
        )
        return allStoredFileNames().filter { !referencedKeys.contains(AttachmentStoragePath.comparisonKey($0)) }
    }

    static func restore(_ files: [ProjectDocumentBackupFile]) {
        do {
            try restoreOrThrow(files)
        } catch {
            DocumentStorageIssueLogger.record("project_document.restore_failed", error: error)
        }
    }

    static func restoreOrThrow(_ files: [ProjectDocumentBackupFile]) throws {
        try fileFamily.restoreOrThrow(files.map { ($0.fileName, $0.data) })
    }
}
