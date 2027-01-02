import CryptoKit
import Darwin
import Foundation

extension DataStore {
    func loadAsync() {
        initialLoadTask?.cancel()
        cancelScheduledSave()
        persistTask?.cancel()
        setLoadState(.loading)
        let persistenceActor = self.persistenceActor
        initialLoadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await persistenceActor.loadSnapshot()
                guard !Task.isCancelled else { return }
                if let snapshot { applyLoadedSnapshot(snapshot) }
                persistenceEpoch &+= 1
                setLoadState(.ready)
                lastPersistedMutationRevision = mutationRevision
                persistenceErrorMessage = nil
                initialLoadTask = nil
                scheduleWidgetDataPublish(delay: .milliseconds(250))
                flushDeferredSaveIfNeededAfterInitialLoad()
                scheduleDataHealthScan(reason: .startup, delay: .milliseconds(150))
            } catch {
                guard !Task.isCancelled else { return }
                setLoadState(.failed)
                initialLoadTask = nil
                needsSaveAfterInitialLoad = false
                cancelScheduledSave()
                if let recoveryError = error as? BackupArchiveRestoreJournal.RecoveryPendingError {
                    persistenceErrorMessage = recoveryError.localizedDescription
                } else if let decodeError = error as? DataStorePersistenceActor.LoadDecodeError {
                    preserveUnreadableData(decodeError.rawData, underlyingError: decodeError.underlyingError)
                } else {
                    persistenceErrorMessage = String(
                        format: AppLocalization.string("读取本地数据失败，已暂停保存，原文件未改动：%@。请重试读取或从备份恢复。"),
                        storeURL.path + " · " + error.localizedDescription
                    )
                }
            }
        }
    }

    func preserveUnreadableData(
        _ data: Data,
        underlyingError: (any Error)? = nil,
        writeBackup: ((Data, URL) throws -> Void)? = nil
    ) {
        let directory = storeURL.deletingLastPathComponent()
        let backupName = "sitekeeper_corrupt_\(UUID().uuidString).json"
        let backupURL = directory.appendingPathComponent(backupName)
        if let underlyingError {
            var details = ["file": storeURL.lastPathComponent]
            if let identifierError = underlyingError as? BackupSnapshotIdentifierError {
                details["collection"] = identifierError.collection
            }
            Self.recordIssue("datastore.load_decode_failed", details: details, error: underlyingError)
        }
        let reasonSuffix = (underlyingError as? BackupSnapshotIdentifierError)?.errorDescription.map { " " + $0 } ?? ""
        if writeBackup == nil, let existingURL = existingCorruptBackupURL(matching: data, in: directory) {
            persistenceErrorMessage = String(
                format: AppLocalization.string("本地数据解析失败，已暂停保存并保留异常文件：%@。请重试读取或从备份恢复。"),
                existingURL.path
            ) + reasonSuffix
            return
        }
        do {
            if let writeBackup {
                try writeBackup(data, backupURL)
                BackupArchiveSecurity.applyDataProtection(to: backupURL)
            } else {
                try BackupArchiveSecurity.writeProtectedAtomically(data, to: backupURL)
            }
            persistenceErrorMessage = String(
                format: AppLocalization.string("本地数据解析失败，已暂停保存并保留异常文件：%@。请重试读取或从备份恢复。"),
                backupURL.path
            ) + reasonSuffix
        } catch {
            Self.recordIssue("datastore.corrupt_backup_write_failed", details: ["file": backupName], error: error)
            persistenceErrorMessage = String(
                format: AppLocalization.string("本地数据解析失败，异常副本未能写入，已暂停保存，原文件未改动：%@。请从备份恢复。"),
                storeURL.path + " · " + error.localizedDescription
            ) + reasonSuffix
        }
    }

    private func existingCorruptBackupURL(matching data: Data, in directory: URL) -> URL? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return nil }
        for url in urls where url.lastPathComponent.hasPrefix("sitekeeper_corrupt_") {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size != data.count {
                continue
            }
            if (try? Data(contentsOf: url, options: [.mappedIfSafe])) == data {
                return url
            }
        }
        return nil
    }

    func awaitInitialLoad() async {
        await initialLoadTask?.value
    }

    /// Called only after the user has confirmed the exact copy shown in the preview.
    func restorePreviousVersion(_ offer: StorePreviousVersion.Offer) async throws {
        guard loadState == .failed, !isApplyingBackup else { throw StorePreviousVersion.Failure.changed }
        try requireNoBackupExport()
        isApplyingBackup = true
        defer { isApplyingBackup = false }
        await cancelAndDrainInFlightPersistence()
        guard loadState == .failed else { throw StorePreviousVersion.Failure.changed }
        try await persistenceActor.restorePreviousVersion(offer)
        // Run normal startup reconciliation, including the separate date-provenance audit.
        loadAsync()
        await awaitInitialLoad()
    }

    func flushDeferredSaveIfNeededAfterInitialLoad() {
        guard loadState == .ready, needsSaveAfterInitialLoad else { return }
        needsSaveAfterInitialLoad = false
        save(includePhotoFiles: false)
    }
}

/// The previous local database is a protected JSON file, not an attachment backup.
/// Its digest travels on the same inode so a crash cannot pair two generations.
struct StorePreviousVersion {
    enum Policy { case rotate, discard, retain }
    enum Failure: LocalizedError, Equatable {
        case changed, unavailable

        var errorDescription: String? {
            switch self {
            case .changed: AppLocalization.string("storage.previous.changed")
            case .unavailable: AppLocalization.string("storage.previous.unavailable")
            }
        }
    }

    struct Offer: Equatable, Sendable {
        fileprivate let originalDigest: Data?
        fileprivate let copyDigest: Data
        let savedAt: Date
        let projectCount: Int
    }

    private enum LoadFailure {
        case missing, corrupt(Data)
    }

    private let storeURL: URL
    private var copyURL: URL { storeURL.appendingPathExtension("prev") }
    private var stagedURL: URL { copyURL.appendingPathExtension("pending") }
    private static let digestKey = "com.chengjinfang.sitekeeper.previous.sha256"
    private var failedLoad: LoadFailure?
    private var source: (stamp: Stamp, digest: Data)?

    init(storeURL: URL) {
        self.storeURL = storeURL
    }

    /// Include nanosecond change time so overwriting bytes and restoring the mtime
    /// does not replace a good copy. The digest itself is checked again at recovery.
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: time_t
        let nanos: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
        }
    }

    mutating func observeSource(digest: SHA256.Digest?) {
        failedLoad = nil
        source = nil
        if let digest, let stamp = Stamp(storeURL) { source = (stamp, Data(digest)) }
    }

    mutating func checkMissingStore() throws {
        // A crash between hiding a previous generation and committing its replacement
        // can leave only the staging file. Its library is unknown, so stop all writes
        // without exposing it as a recovery offer or treating this as first launch.
        if FileManager.default.fileExists(atPath: stagedURL.path) { throw Failure.unavailable }
        guard FileManager.default.fileExists(atPath: copyURL.path) else { return }
        failedLoad = .missing
        throw CocoaError(.fileReadNoSuchFile)
    }

    mutating func noteDecodeFailure(_ data: Data) {
        if let header = try? JSONDecoder().decode(BackupSchemaHeader.self, from: data),
           !BackupSnapshot.supportedSchemaVersions.contains(header.schemaVersion) { return }
        failedLoad = .corrupt(Data(SHA256.hash(data: data)))
    }

    func discard() throws {
        try removeOwnedFile(stagedURL)
        try removeOwnedFile(copyURL)
    }

    private func removeOwnedFile(_ url: URL) throws {
        try AttachmentStoragePath.validateFile(url)
        try FileOps.removeIfExists(at: url, context: .init(
            event: "datastore.previous.cleanup", category: .dataStore, source: "StorePreviousVersion"
        ))
    }

    func writePrimary(_ data: Data, policy: Policy) throws {
        if policy == .retain {
            try BackupArchiveSecurity.writeProtectedAtomically(data, to: storeURL)
            return
        }
        // A database replacement must never leave an unrelated old generation
        // available for recovery. Make it unavailable while committing, and put
        // it back if the primary write failed. Ordinary saves stage a fresh copy.
        let staged = policy == .discard ? try setAside() : stagePrevious()
        var committed = false
        defer {
            if staged {
                switch (policy, committed) {
                case (.rotate, true), (.discard, false):
                    if rename(stagedURL.path, copyURL.path) != 0 {
                        StorageIssueLog.recordEvent("datastore.previous.rename_failed", category: .dataStore)
                    }
                default:
                    try? removeOwnedFile(stagedURL)
                }
            } else if policy == .discard, committed {
                // A pre-existing, ambiguous pending copy survives a failed replacement.
                try? removeOwnedFile(stagedURL)
            }
        }
        try BackupArchiveSecurity.writeProtectedAtomically(data, to: storeURL)
        committed = true
    }

    private func setAside() throws -> Bool {
        try AttachmentStoragePath.validateFile(copyURL)
        guard FileManager.default.fileExists(atPath: copyURL.path) else { return false }
        try removeOwnedFile(stagedURL)
        try FileManager.default.moveItem(at: copyURL, to: stagedURL)
        return true
    }

    private func stagePrevious() -> Bool {
        guard let source, Stamp(storeURL) == source.stamp else { return false }
        do {
            try AttachmentStoragePath.validateFile(copyURL)
            try removeOwnedFile(stagedURL)
            try stageCopy(source.digest, size: Int(clamping: source.stamp.size))
            guard Stamp(storeURL) == source.stamp else { throw Failure.changed }
            return true
        } catch {
            // An auxiliary copy must never prevent the live database from being saved.
            try? removeOwnedFile(stagedURL)
            StorageIssueLog.recordEvent("datastore.previous.rotation_failed", category: .dataStore, error: error)
            return false
        }
    }

    private func stageCopy(_ digest: Data, size: Int) throws {
        // APFS copy-on-write avoids reading and re-encoding the old database on every edit.
        if clonefile(storeURL.path, stagedURL.path, UInt32(CLONE_NOFOLLOW)) != 0 {
            guard errno == ENOTSUP else { throw FileStorageError.copyFailed(storeURL.lastPathComponent) }
            try FileOps.requireImportSpace(for: size, in: storeURL.deletingLastPathComponent())
            try FileManager.default.copyItem(at: storeURL, to: stagedURL)
        }
        try AttachmentStoragePath.validateFile(stagedURL)
        guard BackupArchiveSecurity.applyDataProtection(to: stagedURL) else { throw Failure.unavailable }
        let result = digest.withUnsafeBytes { bytes in
            setxattr(stagedURL.path, Self.digestKey, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        guard result == 0 else { throw Failure.unavailable }
        let handle = try FileHandle(forWritingTo: stagedURL)
        defer { try? handle.close() }
        try handle.synchronize()
    }
}

extension StorePreviousVersion {
    func candidate() throws -> (offer: Offer, data: Data)? {
        guard let failedLoad, FileManager.default.fileExists(atPath: copyURL.path) else { return nil }
        try Task.checkCancellation()
        try AttachmentStoragePath.validateFile(copyURL)
        var digest = Data(count: SHA256.Digest.byteCount)
        let length = digest.withUnsafeMutableBytes { bytes in
            getxattr(copyURL.path, Self.digestKey, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        guard length == digest.count else { throw Failure.unavailable }
        let data = try Data(contentsOf: copyURL)
        guard Data(SHA256.hash(data: data)) == digest,
              let snapshot = try? JSONDecoder().decode(BackupSnapshot.self, from: data) else { throw Failure.unavailable }
        try verifyAttachments(snapshot)
        let original = try checkedOriginal(failedLoad)
        let timestamp = try copyURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard let date = Formatters.parseDateOrDateTime(snapshot.backupCreatedAt) ?? timestamp else { throw Failure.unavailable }
        let offer = Offer(originalDigest: original, copyDigest: digest, savedAt: date, projectCount: snapshot.projects.count)
        return (offer, data)
    }

    private func checkedOriginal(_ failure: LoadFailure) throws -> Data? {
        try AttachmentStoragePath.validateFile(storeURL)
        switch failure {
        case .missing:
            guard !FileManager.default.fileExists(atPath: storeURL.path) else { throw Failure.changed }
            return nil
        case .corrupt(let expected):
            guard try Data(SHA256.hash(data: Data(contentsOf: storeURL, options: .mappedIfSafe))) == expected else {
                throw Failure.changed
            }
            return expected
        }
    }

    private func verifyAttachments(_ snapshot: BackupSnapshot) throws {
        try snapshot.validateAttachmentReferences()
        func requireFiles(_ names: Set<String>, resolve: (String) throws -> URL) throws {
            for name in names where !name.isEmpty {
                try Task.checkCancellation()
                let values = try? resolve(name).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true, (values?.fileSize ?? 0) > 0 else { throw Failure.unavailable }
            }
        }
        try requireFiles(BackupImportCoordinator.photoFileNames(in: snapshot), resolve: PhotoStorage.validatedFileURL(for:))
        try requireFiles(Set(snapshot.projectDrawings.map(\.fileName)), resolve: DrawingStorage.validatedFileURL(for:))
        try requireFiles(Set(snapshot.projectDocuments.map(\.fileName)), resolve: ProjectDocumentStorage.validatedFileURL(for:))
        try requireFiles(BackupImportCoordinator.quickNoteAttachmentFileNames(in: snapshot),
                         resolve: QuickNoteAttachmentStorage.validatedFileURL(for:))
    }
}
