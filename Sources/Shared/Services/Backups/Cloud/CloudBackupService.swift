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
    case cloudFileNotDownloaded
    case backupNotFound
    case invalidBackupFile

    var errorDescription: String? {
        switch self {
        case .iCloudUnavailable:
            return AppLocalization.string("未能访问 iCloud。请确认已登录 Apple ID，并在系统设置中允许本 App 使用 iCloud。")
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
    private static let digestFileExtension = "sha256"
    private static let maximumDigestBytes = 256

    private static func recordIssue(
        _ event: String, fileURL: URL? = nil, details: [String: String] = [:], error: Error? = nil
    ) {
        var payload = details
        if let fileURL { payload["file"] = fileURL.lastPathComponent }
        StorageIssueLog.recordEvent(event, category: .cloudBackup, details: payload, error: error)
    }

    static func containerRootURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)
    }

    static func makeBackupFileName(date: Date = Date(), scope: CloudBackupScope? = nil) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let scopeComponent = scope.map { "-\($0.rawValue)" } ?? ""
        return "\(backupFilePrefix)-\(formatter.string(from: date))\(scopeComponent)-\(UUID().uuidString).\(backupFileExtension)"
    }

    /// Scope is also recorded in the ZIP manifest. Reading the generated name
    /// lets other devices list and retain cloud placeholders without downloading them.
    static func scope(forBackupFileName name: String) -> CloudBackupScope? {
        guard let resolvedName = resolvedBackupItemName(forEntryName: name) else { return nil }
        let prefix = backupFilePrefix + "-"
        let suffix = "." + backupFileExtension
        guard resolvedName.hasPrefix(prefix), resolvedName.hasSuffix(suffix) else { return nil }
        let stem = resolvedName.dropFirst(prefix.count).dropLast(suffix.count)
        let uuidLength = 36
        guard UUID(uuidString: String(stem.suffix(uuidLength))) != nil,
              stem.dropLast(uuidLength).last == "-" else { return nil }
        let components = stem.dropLast(uuidLength + 1).split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 3, components[0].count == 8, components[1].count == 6,
              components[0].allSatisfy(\.isNumber), components[1].allSatisfy(\.isNumber) else { return nil }
        return CloudBackupScope(rawValue: String(components[2]))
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
                    isPlaceholder: entry.isPlaceholder
                )
            }
            .sorted { $0.modifiedAt == $1.modifiedAt ? $0.fileName > $1.fileName : $0.modifiedAt > $1.modifiedAt }
        }
    }

    static func saveArchiveToCloud(archiveFileURL: URL) throws -> CloudBackupFile {
        let manifest: BackupArchiveManifest
        let digest: String
        do {
            manifest = try BackupArchiveService.validateArchive(at: archiveFileURL)
            digest = try BackupArchiveSecurity.sha256Hex(of: archiveFileURL)
        } catch {
            recordIssue("cloud_backup.source_validation_failed", fileURL: archiveFileURL, error: error)
            throw CloudBackupError.invalidBackupFile
        }
        let directory = try backupsDirectoryURL(createIfNeeded: true)
        let targetURL = directory.appendingPathComponent(makeBackupFileName(scope: manifest.scope))
        let digestURL = integritySidecarURL(for: targetURL)
        return try coordinatedWritePair(
            firstURL: targetURL, firstOptions: .forReplacing, secondURL: digestURL, secondOptions: .forReplacing
        ) { coordinatedTargetURL, coordinatedDigestURL in
            try FileOps.replaceByCopyWithRollback(
                from: archiveFileURL, to: coordinatedTargetURL,
                context: .init(event: "cloud_backup.save_archive", category: .cloudBackup, source: "CloudBackupService.saveArchiveToCloud")
            )
            do {
                guard try BackupArchiveSecurity.sha256Hex(of: coordinatedTargetURL) == digest else {
                    throw BackupArchiveSecurityError.digestMismatch
                }
                try Data("\(digest)\n".utf8).write(to: coordinatedDigestURL, options: .atomic)
                BackupArchiveSecurity.applyDataProtection(to: coordinatedTargetURL)
                BackupArchiveSecurity.applyDataProtection(to: coordinatedDigestURL)
            } catch {
                try? FileManager.default.removeItem(at: coordinatedTargetURL)
                try? FileManager.default.removeItem(at: coordinatedDigestURL)
                recordIssue("cloud_backup.upload_validation_failed", fileURL: coordinatedTargetURL, error: error)
                throw CloudBackupError.invalidBackupFile
            }
            guard let file = cloudBackupFile(logicalURL: coordinatedTargetURL, entryURL: coordinatedTargetURL, isPlaceholder: false) else {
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
        try coordinatedRead(at: file.fileURL) { coordinatedSourceURL in
            guard FileManager.default.fileExists(atPath: coordinatedSourceURL.path) else {
                throw CloudBackupError.backupNotFound
            }
            try FileOps.copyImportedFile(from: coordinatedSourceURL, to: targetURL, maximumBytes: budget)
        }
        do {
            try checkCancellation()
            let sidecarURL = integritySidecarURL(for: file.fileURL)
            let expectedDigest: String?
            if FileManager.default.fileExists(atPath: sidecarURL.path)
                || FileManager.default.fileExists(atPath: placeholderURL(for: sidecarURL).path) {
                expectedDigest = try coordinatedRead(at: sidecarURL) { coordinatedSidecarURL in
                    try readIntegrityDigest(at: coordinatedSidecarURL, logicalSidecarURL: sidecarURL)
                }
            } else {
                expectedDigest = nil
            }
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
    static func refreshUploadStatusAndPrune(keepMostRecent retainedCount: Int) throws -> [CloudBackupFile] {
        let backups = try listBackups()
        if let confirmed = CloudBackupRetentionPolicy.latestConfirmedDate(backups),
           confirmed > (CloudBackupSettingsStore.loadLastSuccessDate() ?? .distantPast) {
            CloudBackupSettingsStore.saveLastSuccessDate(confirmed)
        }
        let pendingName = CloudBackupSettingsStore.loadPendingFileName()
        if !pendingName.isEmpty {
            if let matchingPending = backups.first(where: { $0.fileName == pendingName }) {
                if matchingPending.uploadState == .uploaded {
                    CloudBackupSettingsStore.savePendingFileName("")
                    CloudBackupSettingsStore.saveAutoLastStatus(CloudBackupUploadState.uploaded.statusMessage)
                }
            } else {
                // Pending file no longer exists in the cloud folder (pruned/deleted remotely); clear stale block.
                CloudBackupSettingsStore.savePendingFileName("")
            }
        }
        let removable = CloudBackupRetentionPolicy.removableBackups(backups, keeping: retainedCount)
        for file in removable {
            do {
                try coordinatedWritePair(
                    firstURL: file.fileURL,
                    firstOptions: .forDeleting,
                    secondURL: integritySidecarURL(for: file.fileURL),
                    secondOptions: .forDeleting
                ) { coordinatedArchiveURL, coordinatedSidecarURL in
                    try removeCloudItemAndPlaceholder(at: coordinatedArchiveURL, event: "cloud_backup.retention_prune")
                    try removeCloudItemAndPlaceholder(at: coordinatedSidecarURL, event: "cloud_backup.retention_prune_digest")
                }
            } catch {
                recordIssue(
                    "cloud_backup.retention_prune_failed",
                    fileURL: file.fileURL,
                    details: ["retentionCount": String(retainedCount)],
                    error: error
                )
            }
        }
        return removable.isEmpty ? backups : try listBackups()
    }

    private static func removeCloudItemAndPlaceholder(at url: URL, event: String) throws {
        let placeholder = placeholderURL(for: url)
        let hasLogical = FileManager.default.fileExists(atPath: url.path)
        let hasPlaceholder = FileManager.default.fileExists(atPath: placeholder.path)
        guard hasLogical || hasPlaceholder else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            // In local non-iCloud directories only the .icloud stub exists; fallback below cleans it up.
        }
        _ = try FileOps.removeIfExists(
            at: url,
            context: .init(event: event, category: .cloudBackup, source: "CloudBackupService.pruneOldBackups")
        )
        _ = try FileOps.removeIfExists(
            at: placeholder,
            context: .init(event: event, category: .cloudBackup, source: "CloudBackupService.pruneOldBackups")
        )
    }

    private static func coordinatedRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var bodyResult: Result<T, any Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            bodyResult = Result { try body(coordinatedURL) }
        }
        if let bodyResult { return try bodyResult.get() }
        throw coordinatorError ?? CloudBackupError.iCloudUnavailable
    }

    private static func coordinatedWritePair<T>(
        firstURL: URL,
        firstOptions: NSFileCoordinator.WritingOptions,
        secondURL: URL,
        secondOptions: NSFileCoordinator.WritingOptions,
        _ body: (URL, URL) throws -> T
    ) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var bodyResult: Result<T, any Error>?
        coordinator.coordinate(
            writingItemAt: firstURL,
            options: firstOptions,
            writingItemAt: secondURL,
            options: secondOptions,
            error: &coordinatorError
        ) { url1, url2 in
            bodyResult = Result { try body(url1, url2) }
        }
        if let bodyResult { return try bodyResult.get() }
        throw coordinatorError ?? CloudBackupError.iCloudUnavailable
    }

    private static func cloudBackupFile(logicalURL: URL, entryURL: URL, isPlaceholder: Bool) -> CloudBackupFile? {
        let values: URLResourceValues
        do {
            values = try entryURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
        } catch {
            recordIssue("cloud_backup.metadata_read_failed", fileURL: entryURL, error: error)
            return nil
        }
        guard values.isRegularFile != false else { return nil }
        let logicalName = logicalURL.lastPathComponent
        return CloudBackupFile(
            id: logicalName,
            fileURL: logicalURL,
            fileName: logicalName,
            byteSize: isPlaceholder ? 0 : (values.fileSize ?? QuickNoteAttachmentStorage.fileSize(at: entryURL)),
            modifiedAt: values.contentModificationDate ?? Date.distantPast,
            uploadState: uploadState(for: logicalURL, archiveEntryURL: entryURL, archiveIsPlaceholder: isPlaceholder),
            scope: scope(forBackupFileName: logicalName),
            isPlaceholder: isPlaceholder
        )
    }

    private static func uploadState(for archiveURL: URL, archiveEntryURL: URL, archiveIsPlaceholder: Bool) -> CloudBackupUploadState {
        let sidecar = integritySidecarURL(for: archiveURL)
        return .evaluate(
            archive: uploadObservation(for: archiveEntryURL, isPlaceholder: archiveIsPlaceholder),
            digest: resolveUploadObservation(forLogicalURL: sidecar)
        )
    }

    private static func resolveUploadObservation(forLogicalURL url: URL) -> CloudBackupUploadObservation {
        if FileManager.default.fileExists(atPath: url.path) {
            return uploadObservation(for: url, isPlaceholder: false)
        }
        let placeholder = placeholderURL(for: url)
        if FileManager.default.fileExists(atPath: placeholder.path) {
            return uploadObservation(for: placeholder, isPlaceholder: true)
        }
        return CloudBackupUploadObservation(isUploaded: nil)
    }

    private static func uploadObservation(for url: URL, isPlaceholder: Bool) -> CloudBackupUploadObservation {
        do {
            let values = try url.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey])
            return CloudBackupUploadObservation(
                isUploaded: values.ubiquitousItemIsUploaded ?? (isPlaceholder ? true : nil),
                errorMessage: values.ubiquitousItemUploadingError?.localizedDescription
            )
        } catch {
            // Missing status/sidecar is unconfirmed, never an uploaded backup.
            return CloudBackupUploadObservation(isUploaded: nil)
        }
    }

    private static func integritySidecarURL(for archiveURL: URL) -> URL {
        archiveURL.appendingPathExtension(digestFileExtension)
    }

    private static func placeholderURL(for logicalURL: URL) -> URL {
        logicalURL.deletingLastPathComponent()
            .appendingPathComponent(".\(logicalURL.lastPathComponent).icloud")
    }

    private static func readIntegrityDigest(at coordinatedSidecarURL: URL, logicalSidecarURL: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: coordinatedSidecarURL.path) else {
            if FileManager.default.fileExists(atPath: placeholderURL(for: logicalSidecarURL).path) {
                throw CloudBackupError.cloudFileNotDownloaded
            }
            return nil
        }
        let handle = try FileHandle(forReadingFrom: coordinatedSidecarURL)
        defer { try? handle.close() }
        var bytes = Data()
        while bytes.count <= maximumDigestBytes {
            try Task.checkCancellation()
            guard let read = try handle.read(upToCount: maximumDigestBytes + 1 - bytes.count), !read.isEmpty else { break }
            bytes.append(read)
        }
        guard bytes.count <= maximumDigestBytes, let value = String(data: bytes, encoding: .utf8) else {
            throw BackupArchiveSecurityError.invalidDigest
        }
        return try BackupArchiveSecurity.normalizedDigest(value)
    }

    private static func ensureBackupAndSidecarReady(for archiveURL: URL) throws {
        let archiveReady = startDownloadIfNeeded(for: archiveURL)
        let sidecarURL = integritySidecarURL(for: archiveURL)
        let sidecarPlaceholder = placeholderURL(for: sidecarURL)
        let sidecarReady: Bool
        if FileManager.default.fileExists(atPath: sidecarURL.path)
            || FileManager.default.fileExists(atPath: sidecarPlaceholder.path) {
            sidecarReady = startDownloadIfNeeded(for: sidecarURL)
        } else {
            sidecarReady = true
        }
        guard archiveReady && sidecarReady else {
            throw CloudBackupError.cloudFileNotDownloaded
        }
    }

    private static func startDownloadIfNeeded(for url: URL) -> Bool {
        let placeholder = placeholderURL(for: url)
        let hasLocalFile = FileManager.default.fileExists(atPath: url.path)
        let hasPlaceholder = FileManager.default.fileExists(atPath: placeholder.path)
        let statusURL = hasLocalFile ? url : (hasPlaceholder ? placeholder : url)
        let values = try? statusURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        let needsDownload = (!hasLocalFile && hasPlaceholder)
            || (values?.ubiquitousItemDownloadingStatus.map { $0 != .current } ?? false)
        if needsDownload {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
            } catch {
                recordIssue("cloud_backup.download_start_failed", fileURL: url, error: error)
            }
            return false
        }
        return true
    }
}
