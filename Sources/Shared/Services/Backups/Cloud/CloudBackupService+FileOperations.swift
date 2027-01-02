import Foundation
import Security

/// UserDefaults can follow a backup to another device. Never claim an old origin
/// on upgrade. An unreadable Keychain item is not permission to mint a replacement.
enum CloudBackupDeviceIdentity {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.chengjinfang.sitekeeper.backup",
            kSecAttrAccount as String: "zip-origin-v1",
            // Omit kSecAttrSynchronizable for device-only Keychain items.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }

    private static func read() -> (OSStatus, Data?) {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        return (status, result as? Data)
    }

    static func existing() -> UUID? {
        decode(read())
    }

    static func loadOrCreate() -> UUID? {
        resolve(read: read) { data in
            var item = query
            item[kSecValueData as String] = data
            return SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func resolve(read: () -> (OSStatus, Data?), insert: (Data) -> OSStatus) -> UUID? {
        let result = read()
        guard result.0 == errSecItemNotFound else { return decode(result) }
        let fresh = UUID()
        switch insert(Data(fresh.uuidString.utf8)) {
        case errSecSuccess: return fresh
        // A concurrent first backup won. Use its persisted ID, never our losing candidate.
        case errSecDuplicateItem: return decode(read())
        default: return nil
        }
    }

    private static func decode(_ result: (OSStatus, Data?)) -> UUID? {
        guard result.0 == errSecSuccess, let data = result.1,
              let value = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: value)
    }
}

extension CloudBackupService {
    static func removeCloudItemAndPlaceholder(at url: URL, event: String) throws {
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

    static func coordinatedRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var bodyResult: Result<T, any Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            bodyResult = Result { try body(coordinatedURL) }
        }
        if let bodyResult { return try bodyResult.get() }
        throw coordinatorError ?? CloudBackupError.iCloudUnavailable
    }

    static func coordinatedWritePair<T>(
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

    static func cloudBackupFile(logicalURL: URL, entryURL: URL, isPlaceholder: Bool, origin: UUID?) -> CloudBackupFile? {
        let values: URLResourceValues
        do {
            values = try entryURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
        } catch {
            recordIssue("cloud_backup.metadata_read_failed", fileURL: entryURL, error: error)
            return nil
        }
        guard values.isRegularFile != false else { return nil }
        let logicalName = logicalURL.lastPathComponent
        let archive = uploadObservation(for: entryURL, isPlaceholder: isPlaceholder)
        let digest = resolveUploadObservation(forLogicalURL: integritySidecarURL(for: logicalURL))
        return CloudBackupFile(
            id: logicalName,
            fileURL: logicalURL,
            fileName: logicalName,
            byteSize: isPlaceholder ? 0 : (values.fileSize ?? QuickNoteAttachmentStorage.fileSize(at: entryURL)),
            modifiedAt: values.contentModificationDate ?? Date.distantPast,
            uploadState: .evaluate(archive: archive, digest: digest),
            scope: scope(forBackupFileName: logicalName),
            isPlaceholder: isPlaceholder,
            uploadWasInferred: archive.inferredFromPlaceholder || digest.inferredFromPlaceholder,
            isFromCurrentDevice: matchesOrigin(logicalName, origin: origin)
        )
    }

    static func pairStillUploaded(archiveURL: URL, sidecarURL: URL) -> Bool {
        let archive = resolveUploadObservation(forLogicalURL: archiveURL)
        let digest = resolveUploadObservation(forLogicalURL: sidecarURL)
        return !archive.inferredFromPlaceholder && !digest.inferredFromPlaceholder &&
            CloudBackupUploadState.evaluate(archive: archive, digest: digest) == .uploaded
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
                errorMessage: values.ubiquitousItemUploadingError?.localizedDescription,
                inferredFromPlaceholder: isPlaceholder && values.ubiquitousItemIsUploaded == nil
            )
        } catch {
            // Missing status/sidecar is unconfirmed, never an uploaded backup.
            return CloudBackupUploadObservation(isUploaded: nil)
        }
    }

    static func integritySidecarURL(for archiveURL: URL) -> URL {
        archiveURL.appendingPathExtension(digestFileExtension)
    }

    static func placeholderURL(for logicalURL: URL) -> URL {
        logicalURL.deletingLastPathComponent()
            .appendingPathComponent(".\(logicalURL.lastPathComponent).icloud")
    }

    static func readIntegrityDigest(at coordinatedSidecarURL: URL, logicalSidecarURL: URL) throws -> String? {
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

    static func ensureBackupAndSidecarReady(for archiveURL: URL) throws {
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
