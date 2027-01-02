import Testing
import Foundation
import UIKit
@testable import sitekeeper

enum BackupImportExportTestSupport {
    static let fixedLegacyBackupZipAttachmentFileName = "legacy-fixture-note.bin"
    static let fixedLegacyBackupZipAttachmentData = Data([0x53, 0x4B, 0x2D, 0x4C, 0x45, 0x47, 0x41, 0x43, 0x59])

    static var shouldRunLargeBackupStressTests: Bool {
        guard let rawValue = ProcessInfo.processInfo.environment["SITEKEEPER_NIGHTLY_BACKUP_STRESS"] else {
            return false
        }
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value == "1" || value == "true" || value == "yes"
    }

    static func writeFixedLegacyBackupZipFixture() throws -> URL {
        guard let data = Data(
            base64Encoded: fixedLegacyBackupZipFixtureBase64,
            options: [.ignoreUnknownCharacters]
        ) else {
            throw BackupArchiveError.invalidBackup
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fixed-legacy-backup-\(UUID().uuidString).zip")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func assertEmbeddedRestoreRoundtrip(
        targetSize: Int,
        filePrefix: String
    ) throws {
        let projectId = UUID()
        let quickNoteFile = try QuickNoteAttachmentStorage.saveDataOrThrow(
            Data([0x5A]),
            fileName: "\(filePrefix)-\(UUID().uuidString).bin"
        )
        let sourceURL = QuickNoteAttachmentStorage.fileURL(for: quickNoteFile)
        let handle = try FileHandle(forWritingTo: sourceURL)
        try handle.truncate(atOffset: UInt64(targetSize))
        try handle.close()

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "大附件流式恢复", location: "现场", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [QuickNote(projectId: projectId, attachments: [QuickNoteAttachment(kind: .file, fileName: quickNoteFile)])],
            templates: []
        )

        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer {
            QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
            try? FileManager.default.removeItem(at: archive.fileURL)
        }

        QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile) == false)

        let restored = try BackupArchiveService.restoreEmbeddedFiles(from: archive.fileURL)
        #expect(restored.quickNoteAttachmentFileCount == 1)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile))
        #expect(QuickNoteAttachmentStorage.fileSize(for: quickNoteFile) == targetSize)
    }

    static func temporaryFiles(withPrefix prefix: String) -> [URL] {
        let root = FileManager.default.temporaryDirectory
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in enumerator where url.lastPathComponent.hasPrefix(prefix) {
            result.append(url)
        }
        return result
    }

    static func temporaryFiles(
        named fileName: String,
        containingPathFragment pathFragment: String
    ) -> [URL] {
        let root = FileManager.default.temporaryDirectory
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in enumerator
        where url.lastPathComponent == fileName && url.path.contains(pathFragment) {
            result.append(url)
        }
        return result
    }

    static func partialRestoreExtractions() -> [URL] {
        guard let files = FileManager.default.enumerator(
            at: FileManager.default.temporaryDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsPackageDescendants]
        ) else { return [] }
        return files.compactMap { $0 as? URL }.filter {
            $0.lastPathComponent.hasPrefix(".zip-extract-") && $0.path.contains("backup-restore-")
        }
    }

    static func fileSize(at url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    static func makeJPEGData() throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let image = renderer.image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            throw FileStorageError.imageEncodingFailed
        }
        return data
    }

    static func metadataDataWithoutSchemaVersion(from snapshot: BackupSnapshot) throws -> Data {
        let encoded = try JSONEncoder().encode(snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "schemaVersion")
        object.removeValue(forKey: "appVersion")
        object.removeValue(forKey: "appBuild")
        object.removeValue(forKey: "backupCreatedAt")
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func metadataDataWithSchemaVersion(_ version: Int, from snapshot: BackupSnapshot) throws -> Data {
        let encoded = try JSONEncoder().encode(snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["schemaVersion"] = version
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func manifestData(schemaVersion: Int = BackupSnapshot.currentSchemaVersion) throws -> Data {
        try JSONEncoder().encode(BackupArchiveManifest(
            schemaVersion: schemaVersion,
            metadataPath: BackupArchiveService.metadataPath
        ))
    }

    static func expectInvalidBackup(_ operation: () throws -> Void) {
        do {
            try operation()
            Issue.record("预期应拒绝 JSON 备份")
        } catch BackupArchiveError.invalidBackup {
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    static func expectMissingManifest(_ operation: () throws -> Void) {
        do {
            try operation()
            Issue.record("预期应拒绝缺少 manifest.json 的备份")
        } catch BackupArchiveError.missingManifest {
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    static func expectDecodingFailure(_ operation: () throws -> Void) {
        do {
            try operation()
            Issue.record("预期应拒绝旧备份数据索引")
        } catch is DecodingError {
        } catch BackupArchiveError.unsupportedSchemaVersion(_) {
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    static var fixedLegacyBackupZipFixtureBase64: String {
        LegacyBackupZipFixtureData.fixedLegacyBackupZipFixtureBase64
    }
}
