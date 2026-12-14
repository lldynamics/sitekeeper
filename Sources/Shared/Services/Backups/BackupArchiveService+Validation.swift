import Foundation

extension BackupArchiveService {
    static func decodeJSONSnapshot(from data: Data) throws -> BackupSnapshot {
        try validateMetadataBudget(data)
        let decoder = JSONDecoder()
        decoder.userInfo[.isExternalBackup] = true
        let snapshot = try decoder.decode(BackupSnapshot.self, from: data)
        try snapshot.validateAttachmentReferences()
        return snapshot
    }

    static func decodeManifest(from data: Data) throws -> BackupArchiveManifest {
        try validateMetadataBudget(data, maximumBytes: 1024 * 1024)
        let manifest = try JSONDecoder().decode(BackupArchiveManifest.self, from: data)
        try validateSupportedSchemaVersion(manifest.schemaVersion)
        guard manifest.metadataPath == metadataPath else {
            throw BackupArchiveError.invalidBackup
        }
        return manifest
    }

    /// Charge containers, members and array elements before Foundation builds its parse tree.
    static func validateMetadataBudget(
        _ data: Data, maximumBytes: UInt64 = BackupArchiveLimits.backup.maximumMetadataBytes,
        maximumSyntaxUnits: Int = 200_000, maximumDepth: Int = 48
    ) throws {
        guard UInt64(data.count) <= maximumBytes else { throw metadataBudgetError }
        // The archive contract uses UTF-8. NUL must be escaped; rejecting raw NUL
        // also keeps JSONDecoder's encoding autodetection from bypassing this scan.
        var inString = false
        var escaped = false
        var depth = 0
        var remaining = maximumSyntaxUnits
        for byte in data {
            guard byte != 0 else { throw BackupArchiveError.invalidBackup }
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5c { escaped = true }
                else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7b, 0x5b:
                depth += 1
                remaining -= 1
                guard depth <= maximumDepth else { throw metadataBudgetError }
            case 0x7d, 0x5d:
                depth -= 1
                guard depth >= 0 else { throw BackupArchiveError.invalidBackup }
            case 0x2c, 0x3a: remaining -= 1
            default: break
            }
            guard remaining >= 0 else { throw metadataBudgetError }
        }
        guard !inString, depth == 0 else { throw BackupArchiveError.invalidBackup }
    }

    private static var metadataBudgetError: SimpleZipArchiveReader.ZipReadError {
        .limitExceeded(AppLocalization.string("备份记录过多或结构过于复杂。"))
    }

    static func encodeManifest(from snapshot: BackupSnapshot, cloudBackupScope: CloudBackupScope? = nil) throws -> Data {
        let manifest = BackupArchiveManifest(
            schemaVersion: snapshot.schemaVersion,
            appVersion: snapshot.appVersion,
            appBuild: snapshot.appBuild,
            appName: AppBrand.displayName,
            exportedAt: snapshot.backupCreatedAt,
            metadataPath: metadataPath,
            cloudBackupScope: cloudBackupScope
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(manifest)
        } catch {
            throw BackupArchiveError.encodingFailed
        }
    }

    static func encodeMetadata(_ snapshot: BackupSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(snapshot)
        } catch {
            throw BackupArchiveError.encodingFailed
        }
        try validateMetadataBudget(data)
        return data
    }

    static func leafFileName(for path: String, prefix: String) -> String? {
        guard path.hasPrefix(prefix) else { return nil }
        let fileName = String(path.dropFirst(prefix.count))
        guard AttachmentStoragePath.isSafeLeaf(fileName) else { return nil }
        return fileName
    }
}

extension BackupSnapshot {
    /// Import/export boundary only: local decoding preserves malformed historical metadata for recovery.
    /// Empty references are intentional in metadata-only cloud backups; embedded files cannot be empty.
    func validateAttachmentReferences() throws {
        func validate(_ names: [String], target: (String) throws -> URL, allowsEmpty: Bool = true) throws {
            for name in names {
                if name.isEmpty && allowsEmpty { continue }
                _ = try target(name)
            }
        }

        let photos = dailyLogs.flatMap(\.allPhotoFileNames)
            + siteTodos.compactMap(\.rectificationBeforePhotoFileName)
            + siteTodos.compactMap(\.rectificationAfterPhotoFileName)
        try validate(photos, target: PhotoStorage.validatedFileURL(for:))
        try validate(photos, target: PhotoStorage.validatedThumbnailFileURL(for:))
        try validate(projectDrawings.map(\.fileName), target: DrawingStorage.validatedFileURL(for:))
        try validate(projectDocuments.map(\.fileName), target: ProjectDocumentStorage.validatedFileURL(for:))
        let attachments = quickNotes.flatMap(\.attachments)
            + constructionMethods.flatMap(\.attachments)
            + constructionMethods.flatMap(\.tutorialAttachments)
        try validate(attachments.map(\.fileName), target: QuickNoteAttachmentStorage.validatedFileURL(for:))
        try validate(photoFiles.map(\.fileName), target: PhotoStorage.validatedFileURL(for:), allowsEmpty: false)
        try validate(photoFiles.map(\.fileName), target: PhotoStorage.validatedThumbnailFileURL(for:), allowsEmpty: false)
        try validate(drawingFiles.map(\.fileName), target: DrawingStorage.validatedFileURL(for:), allowsEmpty: false)
        try validate(documentFiles.map(\.fileName), target: ProjectDocumentStorage.validatedFileURL(for:), allowsEmpty: false)
        try validate(quickNoteAttachmentFiles.map(\.fileName), target: QuickNoteAttachmentStorage.validatedFileURL(for:), allowsEmpty: false)
    }
}

private extension BackupArchiveService {
    static func validateSupportedSchemaVersion(_ version: Int) throws {
        guard BackupSnapshot.supportedSchemaVersions.contains(version) else {
            throw BackupArchiveError.unsupportedSchemaVersion(version)
        }
    }
}
