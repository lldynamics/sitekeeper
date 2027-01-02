import Foundation

struct CloudBackupFile: Identifiable, Equatable {
    let id: String
    let fileURL: URL
    let fileName: String
    let byteSize: Int
    let modifiedAt: Date
    var uploadState: CloudBackupUploadState = .pending
    var scope: CloudBackupScope?
    var isPlaceholder: Bool = false
    var uploadWasInferred = false
    var isFromCurrentDevice = false

    // Listing a placeholder as an uploaded item must never authorize retention
    // or advance the automatic backup schedule without both upload flags.
    var hasConfirmedUpload: Bool { uploadState == .uploaded && !uploadWasInferred }

    var uploadStatusMessage: String {
        if uploadState == .uploaded, uploadWasInferred {
            return AppLocalization.string("cloud.upload.unverified")
        }
        return uploadState.statusMessage
    }

    var formattedSize: String {
        if isPlaceholder {
            return AppLocalization.string("云端未下载")
        }
        return QuickNoteAttachmentStorage.formattedFileSize(byteSize)
    }

    var formattedModifiedAt: String {
        Formatters.dateTime.string(from: modifiedAt)
    }
}

enum CloudBackupError: LocalizedError {
    case iCloudUnavailable
    case identityUnavailable
    case cloudFileNotDownloaded
    case backupNotFound
    case invalidBackupFile

    var errorDescription: String? {
        switch self {
        case .iCloudUnavailable:
            return AppLocalization.string("未能访问 iCloud。请确认已登录 Apple ID，并在系统设置中允许本 App 使用 iCloud。")
        case .identityUnavailable:
            return AppLocalization.string("暂时无法确认本机备份身份。请解锁设备后重试，已有备份仍可恢复。")
        case .cloudFileNotDownloaded:
            return AppLocalization.string("云端备份仍在从 iCloud 下载，请稍后再试。")
        case .backupNotFound:
            return AppLocalization.string("未找到可恢复的 iCloud 备份。")
        case .invalidBackupFile:
            return AppLocalization.string("iCloud 备份文件无效。")
        }
    }
}

enum CloudBackupService {
    static let containerIdentifier = "iCloud.com.chengjinfang.sitekeeper"
    private static let backupsDirectoryName = "Backups"
    private static let backupFilePrefix = "sitekeeper-cloud-backup"
    private static let backupFileExtension = "zip"
    static let digestFileExtension = "sha256"
    static let maximumDigestBytes = 256

    static func recordIssue(
        _ event: String, fileURL: URL? = nil, details: [String: String] = [:], error: Error? = nil
    ) {
        var payload = details
        if let fileURL { payload["file"] = fileURL.lastPathComponent }
        StorageIssueLog.recordEvent(event, category: .cloudBackup, details: payload, error: error)
    }

    static func containerRootURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)
    }

    static func makeBackupFileName(date: Date = Date(), scope: CloudBackupScope? = nil,
                                   origin: UUID? = nil, counts: [Int] = []) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let metadata = origin.map { id in
            "-" + ([id.uuidString.replacingOccurrences(of: "-", with: "")] + counts.map(String.init)).joined(separator: "_")
        } ?? ""
        let scopeComponent = scope.map { "-\($0.rawValue)\(metadata)" } ?? ""
        return "\(backupFilePrefix)-\(formatter.string(from: date))\(scopeComponent)-\(UUID().uuidString).\(backupFileExtension)"
    }

    /// Scope is also recorded in the ZIP manifest. Reading the generated name
    /// lets other devices list and retain cloud placeholders without downloading them.
    static func scope(forBackupFileName name: String) -> CloudBackupScope? {
        guard let resolvedName = resolvedBackupItemName(forEntryName: name) else { return nil }
        let prefix = backupFilePrefix + "-"
        let suffix = "." + backupFileExtension
        guard resolvedName.hasPrefix(prefix), resolvedName.lowercased().hasSuffix(suffix) else { return nil }
        let stem = resolvedName.dropFirst(prefix.count).dropLast(suffix.count)
        let uuidLength = 36
        guard UUID(uuidString: String(stem.suffix(uuidLength))) != nil,
              stem.dropLast(uuidLength).last == "-" else { return nil }
        let components = stem.dropLast(uuidLength + 1).split(separator: "-", omittingEmptySubsequences: false)
        guard (3...4).contains(components.count), components[0].count == 8, components[1].count == 6,
              components[0].allSatisfy(\.isNumber), components[1].allSatisfy(\.isNumber) else { return nil }
        return CloudBackupScope(rawValue: String(components[2]))
    }

    static func originMetadata(_ name: String) -> [String] {
        guard scope(forBackupFileName: name) != nil, let resolved = resolvedBackupItemName(forEntryName: name) else { return [] }
        let token = resolved.dropLast(41).split(separator: "-").last ?? ""
        let fields = token.split(separator: "_").map(String.init)
        guard let id = fields.first, id.count == 32, id.allSatisfy(\.isHexDigit) else { return [] }
        return fields
    }

    static func matchesOrigin(_ name: String, origin: UUID?) -> Bool {
        guard let origin else { return false }
        let key = origin.uuidString.replacingOccurrences(of: "-", with: "")
        return originMetadata(name).first == key
    }

    static func localBackups(_ files: [CloudBackupFile], origin: UUID) -> [CloudBackupFile] {
        files.filter { matchesOrigin($0.fileName, origin: origin) }
    }

    // SwiftUI uses the identity resolved during the background listing.
    static func localBackups(_ files: [CloudBackupFile]) -> [CloudBackupFile] {
        files.filter(\.isFromCurrentDevice)
    }

    static func resolvedBackupItemName(forEntryName entryName: String) -> String? {
        let icloudSuffix = ".icloud"
        if entryName.hasPrefix("."), entryName.count > icloudSuffix.count + 1,
           entryName.lowercased().hasSuffix(icloudSuffix) {
            let restored = String(entryName.dropFirst().dropLast(icloudSuffix.count))
            return restored.isEmpty ? nil : restored
        }
        return entryName.hasPrefix(".") ? nil : entryName
    }

    static func listBackups(in directoryOverride: URL? = nil) throws -> [CloudBackupFile] {
        try listBackups(in: directoryOverride, origin: directoryOverride == nil ? CloudBackupDeviceIdentity.existing() : nil)
    }

    private static func listBackups(in directoryOverride: URL?, origin: UUID?) throws -> [CloudBackupFile] {
        let directory = try directoryOverride ?? backupsDirectoryURL(createIfNeeded: true)
        return try coordinatedRead(at: directory) { coordinatedDirectory in
            let keys: [URLResourceKey] = [
                .contentModificationDateKey, .fileSizeKey, .isRegularFileKey,
                .ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey
            ]
            let urls = try FileManager.default.contentsOfDirectory(at: coordinatedDirectory, includingPropertiesForKeys: keys, options: [])
            var entries: [String: (entryURL: URL, isPlaceholder: Bool)] = [:]
            for entryURL in urls {
                let entryName = entryURL.lastPathComponent
                guard let logicalName = resolvedBackupItemName(forEntryName: entryName),
                      (logicalName as NSString).pathExtension.lowercased() == backupFileExtension else { continue }
                let isPlaceholder = entryName != logicalName
                if let existing = entries[logicalName], !existing.isPlaceholder, isPlaceholder { continue }
                entries[logicalName] = (entryURL, isPlaceholder)
            }
            return entries.compactMap { logicalName, entry in
                cloudBackupFile(
                    logicalURL: coordinatedDirectory.appendingPathComponent(logicalName),
                    entryURL: entry.entryURL,
                    isPlaceholder: entry.isPlaceholder,
                    origin: origin
                )
            }
            .sorted { $0.modifiedAt == $1.modifiedAt ? $0.fileName > $1.fileName : $0.modifiedAt > $1.modifiedAt }
        }
    }
}

extension CloudBackupService {
    static func saveArchiveToCloud(
        archiveFileURL: URL,
        counts: [Int] = [],
        automaticRequest: CloudAutoBackupRequest? = nil,
        origin: UUID? = CloudBackupDeviceIdentity.loadOrCreate(),
        directory: () throws -> URL = { try backupsDirectoryURL(createIfNeeded: true) }
    ) throws -> CloudBackupFile {
        guard let origin else { throw CloudBackupError.identityUnavailable }
        let manifest: BackupArchiveManifest
        let digest: String
        do {
            manifest = try BackupArchiveService.validateArchive(at: archiveFileURL)
            digest = try BackupArchiveSecurity.sha256Hex(of: archiveFileURL)
        } catch {
            recordIssue("cloud_backup.source_validation_failed", fileURL: archiveFileURL, error: error)
            throw CloudBackupError.invalidBackupFile
        }
        try automaticRequest?.checkCurrent()
        let targetURL = try directory().appendingPathComponent(makeBackupFileName(scope: manifest.scope, origin: origin, counts: counts))
        return try publishArchive(archiveFileURL, digest: digest, to: targetURL, origin: origin, automaticRequest: automaticRequest)
    }

    private static func publishArchive(
        _ archiveFileURL: URL, digest: String, to targetURL: URL, origin: UUID, automaticRequest: CloudAutoBackupRequest?
    ) throws -> CloudBackupFile {
        let digestURL = integritySidecarURL(for: targetURL)
        return try coordinatedWritePair(
            firstURL: targetURL, firstOptions: .forReplacing, secondURL: digestURL, secondOptions: .forReplacing
        ) { coordinatedTargetURL, coordinatedDigestURL in
            let manager = FileManager.default
            let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                          appropriateFor: coordinatedTargetURL, create: true)
            defer { try? manager.removeItem(at: staging) }
            let staged = staging.appendingPathComponent("backup.zip")
            try manager.copyItem(at: archiveFileURL, to: staged)
            _ = BackupArchiveSecurity.applyDataProtection(to: staged)
            guard !manager.fileExists(atPath: coordinatedDigestURL.path) else { throw CloudBackupError.invalidBackupFile }
            // Directory discovery, coordination and copying can all outlive a
            // settings change. The replacement directory is still local here.
            try Task.checkCancellation()
            try automaticRequest?.checkBeforeCommit()
            try manager.moveItem(at: staged, to: coordinatedTargetURL)
            do {
                guard try BackupArchiveSecurity.sha256Hex(of: coordinatedTargetURL) == digest else {
                    throw BackupArchiveSecurityError.digestMismatch
                }
                try BackupArchiveSecurity.writeProtectedAtomically(
                    Data("\(digest)\n".utf8),
                    to: coordinatedDigestURL
                )
                BackupArchiveSecurity.applyDataProtection(to: coordinatedTargetURL)
            } catch {
                try? FileManager.default.removeItem(at: coordinatedTargetURL)
                try? FileManager.default.removeItem(at: coordinatedDigestURL)
                recordIssue("cloud_backup.upload_validation_failed", fileURL: coordinatedTargetURL, error: error)
                throw CloudBackupError.invalidBackupFile
            }
            guard let file = cloudBackupFile(
                logicalURL: coordinatedTargetURL, entryURL: coordinatedTargetURL, isPlaceholder: false, origin: origin
            ) else {
                throw CloudBackupError.invalidBackupFile
            }
            return file
        }
    }

    static func copyBackupToTemporaryFile(
        _ file: CloudBackupFile, maximumSourceBytes: Int = BackupArchiveLimits.maximumSourceBytes,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> URL {
        let budget = min(maximumSourceBytes, try FileOps.availableImportBytes(in: temporaryDirectory))
        guard file.byteSize <= budget else {
            throw SimpleZipArchiveReader.ZipReadError.limitExceeded(file.fileURL.lastPathComponent)
        }
        try ensureBackupAndSidecarReady(for: file.fileURL)
        let targetURL = temporaryDirectory
            .appendingPathComponent("icloud-backup-import-\(UUID().uuidString).zip")
        var handedOff = false
        defer { if !handedOff { try? FileManager.default.removeItem(at: targetURL) } }
        // Coordinate the directory to observe archive and optional legacy sidecar together.
        let expectedDigest: String? = try coordinatedRead(at: file.fileURL.deletingLastPathComponent()) { directory in
            let source = directory.appendingPathComponent(file.fileURL.lastPathComponent)
            guard FileManager.default.fileExists(atPath: source.path) else { throw CloudBackupError.backupNotFound }
            try FileOps.copyImportedFile(from: source, to: targetURL, maximumBytes: budget)
            try checkCancellation()
            let sidecar = integritySidecarURL(for: source)
            guard FileManager.default.fileExists(atPath: sidecar.path)
                    || FileManager.default.fileExists(atPath: placeholderURL(for: sidecar).path) else { return nil }
            do {
                return try readIntegrityDigest(at: sidecar, logicalSidecarURL: integritySidecarURL(for: file.fileURL))
            } catch let error as CloudBackupError {
                throw error
            } catch {
                recordIssue("cloud_backup.restore_validation_failed", fileURL: file.fileURL, error: error)
                throw CloudBackupError.invalidBackupFile
            }
        }
        do {
            guard expectedDigest != nil || file.scope == nil else { throw CloudBackupError.invalidBackupFile }
            try BackupArchiveSecurity.validateRemoteCopy(at: targetURL, expectedSHA256: expectedDigest)
            BackupArchiveSecurity.applyDataProtection(to: targetURL)
            try checkCancellation()
            handedOff = true
            return targetURL
        } catch let error as CloudBackupError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            try Task.checkCancellation()
            recordIssue("cloud_backup.restore_validation_failed", fileURL: file.fileURL, error: error)
            throw CloudBackupError.invalidBackupFile
        }
    }

    private static func backupsDirectoryURL(createIfNeeded: Bool) throws -> URL {
        guard let root = containerRootURL() else { throw CloudBackupError.iCloudUnavailable }
        let directory = root.appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(backupsDirectoryName, isDirectory: true)
        if createIfNeeded {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    /// Refresh completion first; a local copy alone is not proof of cloud availability.
    static func refreshUploadStatusAndPrune(
        keepMostRecent retainedCount: Int, origin: UUID? = CloudBackupDeviceIdentity.loadOrCreate()
    ) throws -> [CloudBackupFile] {
        return try refreshUploadStatusAndPrune(
            keepMostRecent: retainedCount, origin: origin, preferences: .shared,
            list: { try listBackups(in: nil, origin: origin) }, prune: removeBackupPair
        )
    }

    static func refreshUploadStatusAndPrune(
        keepMostRecent retainedCount: Int,
        origin: UUID?,
        preferences: UserPreferencesStore,
        list: () throws -> [CloudBackupFile],
        prune: (CloudBackupFile) throws -> Void
    ) throws -> [CloudBackupFile] {
        let all = try list()
        guard let origin else { return all }
        let backups = localBackups(all, origin: origin)
        if let complete = CloudBackupRetentionPolicy.latestConfirmedDate(backups.filter { $0.scope == .complete }) {
            preferences.setUnixDate(complete, for: UserPreferenceKeys.cloudCompleteBackupAt)
        } else {
            preferences.removeObject(for: UserPreferenceKeys.cloudCompleteBackupAt)
        }
        if let confirmed = CloudBackupRetentionPolicy.latestConfirmedDate(backups) {
            preferences.setUnixDate(confirmed, for: UserPreferenceKeys.cloudBackupLastSuccessAt)
        } else {
            preferences.removeObject(for: UserPreferenceKeys.cloudBackupLastSuccessAt)
        }
        refreshPendingStatus(backups, origin: origin, preferences: preferences)
        let removable = CloudBackupRetentionPolicy.removableBackups(backups, keeping: retainedCount)
        for file in removable {
            do {
                try prune(file)
            } catch {
                recordIssue(
                    "cloud_backup.retention_prune_failed",
                    fileURL: file.fileURL,
                    details: ["retentionCount": String(retainedCount)],
                    error: error
                )
            }
        }
        return removable.isEmpty ? all : try list()
    }

    // A migration may bring an old pending name along with UserDefaults. Keep it
    // intact and ignore it only when the filename proves it belongs to another origin.
    static func pendingFileNameForSchedule(origin: UUID, preferences: UserPreferencesStore) -> String {
        let name = preferences.string(UserPreferenceKeys.cloudBackupPendingFileName)
        guard let owner = originMetadata(name).first else { return name }
        return owner.uppercased() == origin.uuidString.replacingOccurrences(of: "-", with: "") ? name : ""
    }

    private static func refreshPendingStatus(_ backups: [CloudBackupFile], origin: UUID, preferences: UserPreferencesStore) {
        let pendingName = pendingFileNameForSchedule(origin: origin, preferences: preferences)
        guard !pendingName.isEmpty else { return }
        if let reason = CloudBackupRetentionPolicy.automaticBackupBlockReason(in: backups, pendingFileName: pendingName) {
            preferences.set(reason, for: UserPreferenceKeys.cloudBackupAutoLastStatus)
            return
        }
        preferences.set("", for: UserPreferenceKeys.cloudBackupPendingFileName)
        preferences.set(CloudBackupUploadState.uploaded.statusMessage, for: UserPreferenceKeys.cloudBackupAutoLastStatus)
    }

    private static func removeBackupPair(_ file: CloudBackupFile) throws {
        try coordinatedWritePair(
            firstURL: file.fileURL,
            firstOptions: .forDeleting,
            secondURL: integritySidecarURL(for: file.fileURL),
            secondOptions: .forDeleting
        ) { coordinatedArchiveURL, coordinatedSidecarURL in
            guard pairStillUploaded(archiveURL: coordinatedArchiveURL, sidecarURL: coordinatedSidecarURL) else { return }
            try removeCloudItemAndPlaceholder(at: coordinatedArchiveURL, event: "cloud_backup.retention_prune")
            try removeCloudItemAndPlaceholder(at: coordinatedSidecarURL, event: "cloud_backup.retention_prune_digest")
        }
    }
}
