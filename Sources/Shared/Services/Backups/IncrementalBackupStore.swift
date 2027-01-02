import CryptoKit
import Foundation

/// Content-addressed incremental backup store backed by an immutable SHA-256 blob pool (`blobs/<p2>/<sha256>`)
/// and lightweight JSON manifests (`snapshots/<timestamp>-<uuid>.json`).
/// Materializes standard v3 `.zip` archives on restore so existing audited restore & rollback flows apply unchanged.
enum IncrementalBackupStore {
    // Synchronous I/O entry points run off the main actor. Hold this lock from the first
    // blob write through manifest publication and across every prune, restore or clear.
    static let transaction = NSRecursiveLock()
    static let blobsDirectoryName = "blobs"
    static let snapshotsDirectoryName = "snapshots"

    static func localStoreURL() throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw IncrementalBackupError.storeUnavailable
        }
        return appSupport.appendingPathComponent("IncrementalBackups", isDirectory: true)
    }

    static func localStoreDirectory() throws -> URL {
        let dir = try localStoreURL()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cloudStoreDirectory() throws -> URL {
        guard let root = CloudBackupService.containerRootURL() else {
            throw CloudBackupError.iCloudUnavailable
        }
        let dir = root.appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("IncrementalBackups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func createSnapshot(
        from snapshot: BackupSnapshot,
        in storeDirectory: URL,
        cloudLimitBytes: Int64? = nil,
        attachmentResolver: ((IncrementalBlobFamily, String) -> URL)? = nil
    ) throws -> IncrementalBackupResult {
        guard let result = try writeSnapshot(
            from: snapshot, in: storeDirectory, cloudLimitBytes: cloudLimitBytes, attachmentResolver: attachmentResolver, skipUnchanged: false
        ) else { throw IncrementalBackupError.storeUnavailable }
        return result
    }

    // Keep the actual export time in backup.json, but exclude it from the comparison.
    // Sets encode as unordered arrays, so hash preset keys in a stable order separately.
    private static func contentDigest(_ snapshot: BackupSnapshot) throws -> String {
        var stable = snapshot
        stable.backupCreatedAt = ""
        stable.hiddenPresetKeys = []
        var digest = SHA256()
        digest.update(data: try BackupArchiveService.encodeMetadata(stable))
        digest.update(data: try JSONEncoder().encode(snapshot.hiddenPresetKeys.sorted()))
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func writeSnapshot(
        from snapshot: BackupSnapshot,
        in storeDirectory: URL,
        cloudLimitBytes: Int64? = nil,
        checkWrite: () throws -> Void = {},
        attachmentResolver: ((IncrementalBlobFamily, String) -> URL)?,
        skipUnchanged: Bool
    ) throws -> IncrementalBackupResult? {
        transaction.lock()
        defer { transaction.unlock() }
        try Task.checkCancellation()
        try snapshot.validateRecordIdentifiers()
        try snapshot.validateAttachmentReferences()
        let blobsRoot = storeDirectory.appendingPathComponent(blobsDirectoryName, isDirectory: true)
        let snapshotsRoot = storeDirectory.appendingPathComponent(snapshotsDirectoryName, isDirectory: true)
        try AttachmentStoragePath.validateDirectory(blobsRoot)
        try AttachmentStoragePath.validateDirectory(snapshotsRoot)
        try FileManager.default.createDirectory(at: blobsRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: snapshotsRoot, withIntermediateDirectories: true)

        let list = try snapshotList(in: storeDirectory)
        let capacity = try cloudLimitBytes.map { try IncrementalCloudUsage(list: list, limit: $0) }
        let latest = list.snapshots.first
        let metadataSnapshot = snapshot.withoutEmbeddedFiles()
        let contentSHA256 = try contentDigest(metadataSnapshot)
        let sources = try collectSources(from: snapshot, resolver: attachmentResolver ?? defaultAttachmentURL(family:fileName:))
        let references = sources.map(\.reference)
        if skipUnchanged, let latest, latest.contentSHA256 == contentSHA256, latest.missingFiles.isEmpty,
           latest.attachments == references,
           hasReusableBlob(digest: latest.metadataSHA256, blobsRoot: blobsRoot) {
            // Even a no-op snapshot must verify and repair damaged attachments.
            _ = try storeSources(sources, blobsRoot: blobsRoot, checkWrite: checkWrite)
            return nil
        }
        try Task.checkCancellation()
        let metadataBytes = try BackupArchiveService.encodeMetadata(metadataSnapshot)
        let metadataDigest = sha256Hex(of: metadataBytes)
        let publication = try IncrementalPublication(
            snapshot: snapshot, contentSHA256: contentSHA256, previousID: latest?.snapshotID,
            metadataDigest: metadataDigest, metadataBytes: Int64(metadataBytes.count), references: references
        )
        try capacity?.checkAdding(publication)
        let usage = try storeSources(sources, blobsRoot: blobsRoot, checkWrite: checkWrite)
        try checkWrite()
        let metadataReused = try storeBlobDataIfNeeded(
            metadataBytes, digest: metadataDigest, blobsRoot: blobsRoot, checkWrite: checkWrite
        )
        let delta = IncrementalBackupDelta(
            reusedBlobCount: usage.reusedCount, writtenBlobCount: usage.writtenCount,
            reusedBytes: usage.reusedBytes, writtenBytes: usage.writtenBytes,
            metadataBytes: Int64(metadataBytes.count), metadataReused: metadataReused
        )
        return try publication.publish(in: snapshotsRoot, delta: delta, checkWrite: checkWrite)
    }

    private struct Usage {
        var reusedCount = 0
        var writtenCount = 0
        var reusedBytes: Int64 = 0
        var writtenBytes: Int64 = 0
    }

    private static func storeSources(_ sources: [Source], blobsRoot: URL, checkWrite: () throws -> Void) throws -> Usage {
        var usage = Usage()
        for source in sources {
            try Task.checkCancellation()
            try checkWrite()
            let ref = source.reference
            if try storeBlobFileIfNeeded(from: source.url, digest: ref.sha256, blobsRoot: blobsRoot, checkWrite: checkWrite) {
                usage.reusedCount += 1
                usage.reusedBytes += ref.byteSize
            } else {
                usage.writtenCount += 1
                usage.writtenBytes += ref.byteSize
            }
        }
        try verifySourceVersions(sources)
        return usage
    }

    private struct Source {
        let url: URL
        let reference: IncrementalBlobReference
        let version: IncrementalSourceVersion
    }

    private static func verifySourceVersions(_ sources: [Source]) throws {
        for source in sources {
            try Task.checkCancellation()
            try source.version.verify(at: source.url)
        }
    }

    private static func collectSources(
        from snapshot: BackupSnapshot, resolver: (IncrementalBlobFamily, String) -> URL
    ) throws -> [Source] {
        var result: [Source] = []
        var missing = 0
        var total: UInt64 = 0
        for (family, names) in attachmentSources(from: snapshot) {
            for fileName in deduplicatedNames(names) {
                try Task.checkCancellation()
                var url = resolver(family, fileName)
                url.removeAllCachedResourceValues()
                try AttachmentStoragePath.validateFile(url)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    missing += 1
                    continue
                }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                try BackupArchiveLimits.backup.validate(
                    path: family.archivePrefix + fileName, size: UInt64(size), entryCount: result.count + 4, total: &total
                )
                let source = try IncrementalSourceDigestCache.shared.read(url, expectedSize: Int64(size))
                let ref = IncrementalBlobReference(
                    family: family, fileName: fileName, sha256: source.digest, byteSize: source.version.size
                )
                result.append(Source(url: url, reference: ref, version: source.version))
            }
        }
        guard missing == 0 else { throw IncrementalBackupError.missingOriginals(missing) }
        return result
    }

    static func listSnapshots(in storeDirectory: URL) throws -> [IncrementalSnapshotManifest] {
        try snapshotList(in: storeDirectory).snapshots
    }

    static func snapshotList(in storeDirectory: URL) throws -> IncrementalSnapshotList {
        transaction.lock()
        defer { transaction.unlock() }
        let snapshotsRoot = storeDirectory.appendingPathComponent(snapshotsDirectoryName, isDirectory: true)
        try AttachmentStoragePath.validateDirectory(snapshotsRoot)
        guard FileManager.default.fileExists(atPath: snapshotsRoot.path) else { return IncrementalSnapshotList() }
        let urls = try coordinatedRead(at: snapshotsRoot) { coordinatedRoot in
            try FileManager.default.contentsOfDirectory(
                at: coordinatedRoot,
                includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey]
            )
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result = IncrementalSnapshotList()
        var seen = Set<UUID>()
        for url in urls {
            try Task.checkCancellation()
            if url.pathExtension == "icloud", url.lastPathComponent.hasPrefix(".") {
                result.incomplete = true
                let name = String(url.lastPathComponent.dropFirst().dropLast(".icloud".count))
                if name.hasSuffix(".json") {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: snapshotsRoot.appendingPathComponent(name))
                }
                continue
            }
            guard url.pathExtension == "json",
                  let (manifest, count) = try? readManifest(at: url, decoder: decoder),
                  seen.insert(manifest.snapshotID).inserted else {
                result.incomplete = true
                continue
            }
            result.manifestBytes += count
            result.snapshots.append(manifest)
        }
        result.snapshots.sort { lhs, rhs in
            let left = lhs.createdAtSeconds ?? lhs.createdAt.timeIntervalSince1970
            let right = rhs.createdAtSeconds ?? rhs.createdAt.timeIntervalSince1970
            if left != right { return left > right }
            return lhs.snapshotID.uuidString > rhs.snapshotID.uuidString
        }
        return result
    }

    private static func readManifest(at url: URL, decoder: JSONDecoder) throws -> (IncrementalSnapshotManifest, Int64) {
        try AttachmentStoragePath.validateFile(url)
        try ensureUbiquitousDownloadCurrent(for: url)
        let bytes = try coordinatedRead(at: url) { coordinatedURL in
            try AttachmentStoragePath.validateFile(coordinatedURL)
            let size = try coordinatedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= BackupArchiveLimits.backup.maximumMetadataBytes else {
                throw IncrementalBackupError.incompleteInventory
            }
            return try Data(contentsOf: coordinatedURL)
        }
        try BackupArchiveService.validateMetadataBudget(bytes)
        let manifest = try decoder.decode(IncrementalSnapshotManifest.self, from: bytes)
        guard manifest.formatVersion == IncrementalSnapshotManifest.currentFormatVersion,
              BackupSnapshot.supportedSchemaVersions.contains(manifest.backupSchemaVersion),
              url.lastPathComponent.hasSuffix("-\(manifest.snapshotID.uuidString).json"),
              isDigest(manifest.metadataSHA256), manifest.metadataByteSize > 0,
              manifest.metadataByteSize <= BackupArchiveLimits.backup.maximumMetadataBytes,
              manifest.attachments.count <= BackupArchiveLimits.backup.maximumEntryCount,
              manifest.attachments.allSatisfy({ isDigest($0.sha256) && AttachmentStoragePath.isSafeLeaf($0.fileName)
                  && $0.byteSize >= 0 && $0.byteSize <= BackupArchiveLimits.backup.maximumEntryBytes }) else {
            throw IncrementalBackupError.incompleteInventory
        }
        return (manifest, Int64(bytes.count))
    }

    static func isDigest(_ value: String) -> Bool {
        (try? BackupArchiveSecurity.normalizedDigest(value)) == value
    }
}

extension IncrementalBackupStore {
    static func attachmentSources(from snapshot: BackupSnapshot) -> [(IncrementalBlobFamily, [String])] {
        [
            (.photos, BackupArchiveService.photoFileNames(from: snapshot)),
            (.drawings, snapshot.projectDrawings.map(\.fileName)),
            (.documents, snapshot.projectDocuments.map(\.fileName)),
            (.quickNotes, BackupArchiveService.quickNoteAttachmentNames(from: snapshot))
        ]
    }

    static func defaultAttachmentURL(family: IncrementalBlobFamily, fileName: String) -> URL {
        switch family {
        case .photos: PhotoStorage.fileURL(for: fileName)
        case .drawings: DrawingStorage.fileURL(for: fileName)
        case .documents: ProjectDocumentStorage.fileURL(for: fileName)
        case .quickNotes: QuickNoteAttachmentStorage.fileURL(for: fileName)
        }
    }

    static func deduplicatedNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names where !name.isEmpty {
            let key = AttachmentStoragePath.comparisonKey(name)
            if seen.insert(key).inserted { result.append(name) }
        }
        return result
    }

    static func blobURL(for digest: String, blobsRoot: URL) -> URL {
        let prefix = String(digest.prefix(2))
        return blobsRoot.appendingPathComponent(prefix, isDirectory: true).appendingPathComponent(digest)
    }

    static func storeBlobDataIfNeeded(_ data: Data, digest: String, blobsRoot: URL, checkWrite: () throws -> Void) throws -> Bool {
        let target = blobURL(for: digest, blobsRoot: blobsRoot)
        try AttachmentStoragePath.validateFile(target)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try coordinatedWrite(at: target, options: .forReplacing) { coordinatedTarget in
            try Task.checkCancellation()
            try AttachmentStoragePath.validateFile(coordinatedTarget)
            if FileManager.default.fileExists(atPath: coordinatedTarget.path),
               try BackupArchiveSecurity.sha256Hex(of: coordinatedTarget) == digest { return true }
            if !FileManager.default.fileExists(atPath: coordinatedTarget.path),
               isUploadedUbiquitousPlaceholder(for: coordinatedTarget) { return true }
            try Task.checkCancellation()
            try checkWrite()
            try BackupArchiveSecurity.writeProtectedAtomically(data, to: coordinatedTarget)
            return false
        }
    }

    static func storeBlobFileIfNeeded(
        from sourceURL: URL, digest: String, blobsRoot: URL, checkWrite: () throws -> Void
    ) throws -> Bool {
        let target = blobURL(for: digest, blobsRoot: blobsRoot)
        try AttachmentStoragePath.validateFile(target)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try coordinatedWrite(at: target, options: .forReplacing) { coordinatedTarget in
            try Task.checkCancellation()
            try AttachmentStoragePath.validateFile(coordinatedTarget)
            if FileManager.default.fileExists(atPath: coordinatedTarget.path),
               try BackupArchiveSecurity.sha256Hex(of: coordinatedTarget) == digest { return true }
            if !FileManager.default.fileExists(atPath: coordinatedTarget.path),
               isUploadedUbiquitousPlaceholder(for: coordinatedTarget) { return true }
            let temp = coordinatedTarget.deletingLastPathComponent().appendingPathComponent(".\(digest)-\(UUID().uuidString).tmp")
            defer {
                if FileManager.default.fileExists(atPath: temp.path) {
                    _ = try? FileOps.removeIfExists(
                        at: temp,
                        strategy: .permanent,
                        context: .init(event: "incremental_backup.blob_temp_cleanup", category: .cloudBackup, source: "IncrementalBackupStore")
                    )
                }
            }
            try Task.checkCancellation()
            try checkWrite()
            try FileManager.default.copyItem(at: sourceURL, to: temp)
            guard try BackupArchiveSecurity.sha256Hex(of: temp) == digest else { throw IncrementalBackupError.corruptedBlob(digest) }
            BackupArchiveSecurity.applyDataProtection(to: temp)
            try Task.checkCancellation()
            try checkWrite()
            try moveOrReplaceBlob(from: temp, to: coordinatedTarget)
            return false
        }
    }

    static func withVerifiedBlobURL<T>(digest: String, blobsRoot: URL, _ body: (URL) throws -> T) throws -> T {
        guard isDigest(digest) else { throw IncrementalBackupError.incompleteInventory }
        let url = blobURL(for: digest, blobsRoot: blobsRoot)
        try AttachmentStoragePath.validateFile(url)
        try ensureUbiquitousDownloadCurrent(for: url)
        return try coordinatedRead(at: url) { coordinatedURL in
            try AttachmentStoragePath.validateFile(coordinatedURL)
            guard FileManager.default.fileExists(atPath: coordinatedURL.path) else {
                throw IncrementalBackupError.missingBlob(digest)
            }
            let actual = try BackupArchiveSecurity.sha256Hex(of: coordinatedURL)
            guard actual == digest else {
                throw IncrementalBackupError.corruptedBlob(digest)
            }
            return try body(coordinatedURL)
        }
    }

    static func verifiedBlobURL(digest: String, blobsRoot: URL) throws -> URL {
        try withVerifiedBlobURL(digest: digest, blobsRoot: blobsRoot) { $0 }
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func totalRecordCount(in snapshot: BackupSnapshot) -> Int {
        snapshot.materialItems.count + snapshot.quoteItems.count + snapshot.laborRecords.count
            + snapshot.projectFinancialRecords.count + snapshot.dailyLogs.count + snapshot.historyRecords.count
            + snapshot.progressTasks.count + snapshot.siteTodos.count + snapshot.projectDrawings.count
            + snapshot.projectContacts.count + snapshot.projectDocuments.count + snapshot.quickNotes.count
            + snapshot.projectWarehouseMovements.count
    }

    static func manifestFileName(for manifest: IncrementalSnapshotManifest) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "snapshot-\(formatter.string(from: manifest.createdAt))-\(manifest.snapshotID.uuidString).json"
    }
}
