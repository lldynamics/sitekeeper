import CryptoKit
import Foundation

actor DataStorePersistenceActor {
    private let storeURL: URL
    private var previousVersion: StorePreviousVersion
    private var lastPersistedDigest: (sha256: SHA256.Digest, byteCount: Int)?
    private var lastPersistedSequence: (epoch: UInt64, revision: UInt64)?
    private var sectionEncoder = SnapshotSectionEncoder()
    /// Reuse a successful schema check only while the same file identity remains.
    private var storeMayHoldSchema2: Bool?
    private var schemaCheckedFileIdentity: FileIdentity?
    private let writeMigrationBackup: @Sendable (Data, URL) throws -> Void
    private let writeDateProvenance: @Sendable (Data, URL) throws -> Void
    private let now: @Sendable () -> Date
    /// Entries the audit file should hold. `auditFileIsCurrent` is false until they are written.
    private var auditEntries: [DateProvenanceAuditFile.Entry] = []
    private var auditFileIsCurrent = false
    private var auditCheckedFileIdentity: FileIdentity?
    private var auditPreservationFailed = false

    struct LoadDecodeError: Error {
        let rawData: Data
        let underlyingError: any Error
    }

    init(
        storeURL: URL,
        writeMigrationBackup: @escaping @Sendable (Data, URL) throws -> Void = {
            try BackupArchiveSecurity.writeProtectedAtomically($0, to: $1)
        },
        writeDateProvenance: @escaping @Sendable (Data, URL) throws -> Void = {
            try BackupArchiveSecurity.writeProtectedAtomically($0, to: $1)
        },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.storeURL = storeURL
        previousVersion = StorePreviousVersion(storeURL: storeURL)
        self.writeMigrationBackup = writeMigrationBackup
        self.writeDateProvenance = writeDateProvenance
        self.now = now
    }

    private var auditURL: URL { DateProvenanceAuditFile.fileURL(forStore: storeURL) }

    func loadSnapshot() throws -> BackupSnapshot? {
        // A retry may encounter a replaced, missing, or unreadable file.
        // Only a successful load can establish a valid no-op cache.
        lastPersistedDigest = nil
        previousVersion = StorePreviousVersion(storeURL: storeURL)
        lastPersistedSequence = nil
        sectionEncoder = SnapshotSectionEncoder()
        storeMayHoldSchema2 = nil
        schemaCheckedFileIdentity = nil
        auditCheckedFileIdentity = nil
        // Read first so a restore after a failed load still merges with the existing audit.
        let fileEntries = loadAuditEntries()
        auditEntries = fileEntries
        auditFileIsCurrent = true
        try BackupArchiveRestoreJournal.attachmentRecovery.recoverAtStartup()
        try BackupArchiveRestoreJournal.recoverPending(storeURL: storeURL)
        PhotoStorage.recoverPendingTransactions(in: storeURL.deletingLastPathComponent())
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            storeMayHoldSchema2 = false
            try previousVersion.checkMissingStore()
            return nil
        }

        let data = try Data(contentsOf: storeURL, options: [.mappedIfSafe])
        var snapshot: BackupSnapshot
        do {
            snapshot = try JSONDecoder().decode(BackupSnapshot.self, from: data)
        } catch {
            previousVersion.noteDecodeFailure(data)
            throw LoadDecodeError(rawData: data, underlyingError: error)
        }
        #if os(iOS)
        StorageCleanupTrashStore.recoverPendingCleanup(for: snapshot, storeURL: storeURL)
        #endif
        lastPersistedDigest = (SHA256.hash(data: data), data.count)
        previousVersion.observeSource(digest: lastPersistedDigest?.sha256)
        // Loading never writes. The next save stores the reconciled audit and drops the
        // copy that older v3 stores embedded in sitekeeper.json.
        if !fileEntries.isEmpty || !snapshot.legacyDateProvenance.isEmpty {
            auditEntries = DateProvenanceAuditFile.reconciled(
                file: fileEntries,
                inline: snapshot.legacyDateProvenance,
                liveRecordIDs: snapshot.liveRecordIDs,
                now: now()
            )
        }
        auditFileIsCurrent = auditEntries == fileEntries
        snapshot.legacyDateProvenance = auditEntries.map(\.provenance)
        return snapshot
    }

    @discardableResult
    func persist(
        snapshot: BackupSnapshot,
        versions: [String: UInt64]? = nil,
        edits: [String: SnapshotSectionEncoder.Edit] = [:],
        preservingExistingFile: Bool = false,
        previousPolicy: StorePreviousVersion.Policy = .rotate,
        epoch: UInt64 = 0,
        revision: UInt64? = nil
    ) throws -> Bool {
        try Task.checkCancellation()
        if let revision, isStaleSequence(epoch: epoch, revision: revision) {
            return false
        }
        var storeSnapshot = snapshot
        // If provenance changes, commit a self-contained snapshot first. A failed store
        // write must never advance the audit. A failed audit leaves the inline copy intact.
        let provenance = snapshot.legacyDateProvenance
        let auditMatches = auditFileIsCurrent && auditEntries.map(\.provenance) == provenance &&
            (try? FileIdentity(url: auditURL)) == auditCheckedFileIdentity
        var policy = preservingExistingFile ? StorePreviousVersion.Policy.discard : previousPolicy
        var committedInline: Bool?
        if !auditMatches && !provenance.isEmpty {
            let durable = try BackupArchiveRestoreJournal.encodeMetadata(snapshot)
            let written = try persistPreparedBackup(data: durable, preservingExistingFile: preservingExistingFile,
                                                   previousPolicy: policy,
                                                   epoch: revision == nil ? nil : epoch, revision: revision)
            policy = .retain
            guard persistAuditIfNeeded(provenance) else { return written }
            committedInline = written
        }
        storeSnapshot.legacyDateProvenance = []
        do {
            var nextEncoder = versions == nil ? SnapshotSectionEncoder() : sectionEncoder
            let data: Data
            if let versions {
                data = try nextEncoder.encode(storeSnapshot, versions: versions, edits: edits)
            } else {
                data = try BackupArchiveRestoreJournal.encodeMetadata(storeSnapshot)
            }
            let didWrite = try persistPreparedBackup(
                data: data,
                preservingExistingFile: preservingExistingFile && committedInline == nil,
                previousPolicy: policy,
                epoch: revision == nil ? nil : epoch,
                revision: revision
            )
            if provenance.isEmpty { persistAuditIfNeeded(provenance) }
            sectionEncoder = nextEncoder
            return didWrite
        } catch {
            // The inline write already committed this revision. Only defer compaction
            // when those exact bytes still exist, even if cancellation arrived meanwhile.
            guard let committedInline, matchesCommittedStore() else { throw error }
            StorageIssueLog.recordEvent("datastore.compaction_deferred", category: .dataStore, error: error)
            return committedInline
        }
    }

    /// A restore adds `dateProvenance` to the audit instead of replacing it: until the restore
    /// finalizes, a rollback on the next launch can still need the previous entries. Entries
    /// for records that stay absent age out; the next ordinary save writes the live list and
    /// moves any copy embedded in the prepared bytes out of the store.
    @discardableResult
    func persistPreparedBackup(
        data: Data,
        preservingExistingFile: Bool = false,
        previousPolicy: StorePreviousVersion.Policy = .discard,
        dateProvenance: [LegacyDateProvenance]? = nil,
        respectRestoreReserve: Bool = false,
        epoch: UInt64? = nil,
        revision: UInt64? = nil
    ) throws -> Bool {
        try Task.checkCancellation()
        if let epoch, let revision, isStaleSequence(epoch: epoch, revision: revision) {
            return false
        }
        // Prepared restore bytes have no relation to previous live-store generations.
        sectionEncoder = SnapshotSectionEncoder()
        func updateAudit() {
            guard let dateProvenance else { return }
            var seen = Set(auditEntries.map(\.provenance))
            persistAuditIfNeeded(auditEntries.map(\.provenance) + dateProvenance.filter { seen.insert($0).inserted },
                                 respectRestoreReserve: respectRestoreReserve)
        }
        let incomingDigest = SHA256.hash(data: data)
        if !preservingExistingFile,
           let lastPersistedDigest,
           lastPersistedDigest.byteCount == data.count,
           lastPersistedDigest.sha256 == incomingDigest,
           FileManager.default.fileExists(atPath: storeURL.path) {
            // Cached equality alone cannot prove the target still contains these bytes.
            let currentData = try Data(contentsOf: storeURL, options: [.mappedIfSafe])
            if currentData.count == data.count, SHA256.hash(data: currentData) == incomingDigest {
                if previousPolicy == .discard { try previousVersion.discard() }
                if let epoch, let revision {
                    lastPersistedSequence = (epoch, revision)
                }
                updateAudit()
                return false
            }
        }
        if preservingExistingFile, FileManager.default.fileExists(atPath: storeURL.path) {
            try preserveBeforeRecovery(respectRestoreReserve: respectRestoreReserve)
        }
        try preserveSchema2StoreIfNeeded(respectRestoreReserve: respectRestoreReserve)
        if respectRestoreReserve {
            try FileOps.requireImportSpace(for: data.count, in: storeURL.deletingLastPathComponent())
        }
        try previousVersion.writePrimary(data, policy: previousPolicy)
        lastPersistedDigest = (incomingDigest, data.count)
        previousVersion.observeSource(digest: incomingDigest)
        if let epoch, let revision {
            lastPersistedSequence = (epoch, revision)
        }
        storeMayHoldSchema2 = false
        schemaCheckedFileIdentity = try? FileIdentity(url: storeURL)
        updateAudit()
        return true
    }
}

extension DataStorePersistenceActor {
    private func matchesCommittedStore() -> Bool {
        guard let lastPersistedDigest,
              let data = try? Data(contentsOf: storeURL, options: .mappedIfSafe),
              data.count == lastPersistedDigest.byteCount else { return false }
        return SHA256.hash(data: data) == lastPersistedDigest.sha256
    }

    private func preserveBeforeRecovery(respectRestoreReserve: Bool) throws {
        let directory = storeURL.deletingLastPathComponent()
        let preservedURL = directory.appendingPathComponent("sitekeeper_before_recovery_\(UUID().uuidString).json")
        if respectRestoreReserve {
            try FileOps.requireImportSpace(for: FileIdentity(url: storeURL).byteCount, in: directory)
        }
        try FileManager.default.copyItem(at: storeURL, to: preservedURL)
        BackupArchiveSecurity.applyDataProtection(to: preservedURL)
    }

    func previousVersionOffer() throws -> StorePreviousVersion.Offer? {
        try previousVersion.candidate()?.offer
    }

    func restorePreviousVersion(_ offer: StorePreviousVersion.Offer) throws {
        guard let candidate = try previousVersion.candidate(), candidate.offer == offer else {
            throw StorePreviousVersion.Failure.changed
        }
        try persistPreparedBackup(data: candidate.data, preservingExistingFile: true,
                                  previousPolicy: .retain, respectRestoreReserve: true)
    }

    private func isStaleSequence(epoch: UInt64, revision: UInt64) -> Bool {
        guard let last = lastPersistedSequence else { return false }
        return epoch < last.epoch || (epoch == last.epoch && revision < last.revision)
    }

    /// Preserve the exact v2 bytes before the first v3 write. A copy failure blocks saving.
    /// Recheck a replaced or changed file; ordinary autosaves only inspect metadata.
    private func preserveSchema2StoreIfNeeded(respectRestoreReserve: Bool) throws {
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            storeMayHoldSchema2 = false
            schemaCheckedFileIdentity = nil
            return
        }
        let identity = try FileIdentity(url: storeURL)
        if storeMayHoldSchema2 == false, schemaCheckedFileIdentity == identity { return }
        let previous = try Data(contentsOf: storeURL)
        if let header = try? JSONDecoder().decode(BackupSchemaHeader.self, from: previous),
           header.schemaVersion == 2 {
            let preservedURL = storeURL.deletingLastPathComponent()
                .appendingPathComponent("sitekeeper_before_schema3_\(UUID().uuidString).json")
            if respectRestoreReserve {
                try FileOps.requireImportSpace(for: previous.count, in: preservedURL.deletingLastPathComponent())
            }
            try writeMigrationBackup(previous, preservedURL)
            BackupArchiveSecurity.applyDataProtection(to: preservedURL)
        }
        storeMayHoldSchema2 = false
        schemaCheckedFileIdentity = identity
    }

    private struct FileIdentity: Equatable {
        let inode: UInt64
        let bytes: UInt64
        let modifiedAt: Date
        var byteCount: Int { Int(clamping: bytes) }

        init(url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let inode = attributes[.systemFileNumber] as? NSNumber,
                  let bytes = attributes[.size] as? NSNumber,
                  let modifiedAt = attributes[.modificationDate] as? Date else {
                throw FileStorageError.readFailed(url.lastPathComponent)
            }
            self.inode = inode.uint64Value
            self.bytes = bytes.uint64Value
            self.modifiedAt = modifiedAt
        }
    }

    /// An unreadable audit is set aside rather than overwritten; business data never waits on it.
    private func loadAuditEntries() -> [DateProvenanceAuditFile.Entry] {
        auditPreservationFailed = false
        auditCheckedFileIdentity = nil
        guard FileManager.default.fileExists(atPath: auditURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: auditURL)
            let entries = try JSONDecoder().decode(DateProvenanceAuditFile.self, from: data).entries
            auditCheckedFileIdentity = try? FileIdentity(url: auditURL)
            return entries
        } catch {
            let preservedName = "sitekeeper_date_provenance_unreadable_\(UUID().uuidString).json"
            let preservedURL = auditURL.deletingLastPathComponent().appendingPathComponent(preservedName)
            do {
                try FileManager.default.moveItem(at: auditURL, to: preservedURL)
            } catch {
                auditPreservationFailed = true
                StorageIssueLog.recordEvent(
                    "datastore.date_provenance_preserve_failed",
                    category: .dataStore,
                    details: ["file": preservedName],
                    error: error
                )
            }
            StorageIssueLog.recordEvent(
                "datastore.date_provenance_unreadable",
                category: .dataStore,
                details: ["file": preservedName],
                error: error
            )
            return []
        }
    }

    /// Returns true when the audit file holds exactly these entries.
    @discardableResult
    private func persistAuditIfNeeded(_ provenance: [LegacyDateProvenance], respectRestoreReserve: Bool = false) -> Bool {
        // Never overwrite unreadable original bytes if setting them aside failed.
        guard !auditPreservationFailed else { return false }
        var missingSince: [LegacyDateProvenance: Date] = [:]
        for entry in auditEntries {
            if let date = entry.missingSince { missingSince[entry.provenance] = date }
        }
        let entries = provenance.map {
            DateProvenanceAuditFile.Entry(provenance: $0, missingSince: missingSince[$0])
        }
        if auditFileIsCurrent, entries == auditEntries,
           FileManager.default.fileExists(atPath: auditURL.path) {
            if let identity = try? FileIdentity(url: auditURL),
               identity == auditCheckedFileIdentity {
                return true
            }
            // The file can be removed or replaced outside this actor. Only drop the inline
            // copy when the current bytes still decode to exactly the expected audit.
            guard let data = try? Data(contentsOf: auditURL),
                  let current = try? JSONDecoder().decode(DateProvenanceAuditFile.self, from: data),
                  current == DateProvenanceAuditFile(entries: entries) else { return false }
            auditCheckedFileIdentity = try? FileIdentity(url: auditURL)
            return true
        }
        if entries.isEmpty, !FileManager.default.fileExists(atPath: auditURL.path) {
            auditEntries = []
            auditFileIsCurrent = true
            auditCheckedFileIdentity = nil
            return true
        }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(DateProvenanceAuditFile(entries: entries))
            if respectRestoreReserve {
                try FileOps.requireImportSpace(for: data.count, in: auditURL.deletingLastPathComponent())
            }
            try writeDateProvenance(data, auditURL)
            BackupArchiveSecurity.applyDataProtection(to: auditURL)
            auditEntries = entries
            auditFileIsCurrent = true
            auditCheckedFileIdentity = try? FileIdentity(url: auditURL)
            return true
        } catch {
            StorageIssueLog.recordEvent(
                "datastore.date_provenance_write_failed",
                category: .dataStore,
                details: ["entries": "\(entries.count)"],
                error: error
            )
            return false
        }
    }
}
