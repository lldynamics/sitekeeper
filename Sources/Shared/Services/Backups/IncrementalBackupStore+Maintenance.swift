import CryptoKit
import Foundation

struct IncrementalLocalStoreSummary: Equatable, Sendable {
    let snapshotCount: Int
    let byteSize: Int64
    fileprivate let inventory: [String]

    var isEmpty: Bool { inventory.isEmpty }
    static let empty = Self(snapshotCount: 0, byteSize: 0, inventory: [])
}

extension IncrementalBackupStore {
    private static func selectedManifest(
        id: UUID, in directory: URL, matching selection: IncrementalSnapshotManifest?
    ) throws -> IncrementalSnapshotManifest {
        guard let manifest = try listSnapshots(in: directory).first(where: { $0.snapshotID == id }) else {
            throw IncrementalBackupError.snapshotNotFound
        }
        // A peer can replace the selected snapshot while we wait for iCloud.
        if let selection {
            guard selection.id == id, selection.metadataSHA256 == manifest.metadataSHA256,
                  selection.attachments == manifest.attachments, selection.missingFiles == manifest.missingFiles else {
                throw IncrementalBackupError.snapshotNotFound
            }
        }
        return manifest
    }

    /// Reconstructs a verified standard v3 `.zip` backup archive from an incremental snapshot so
    /// existing `BackupImportCoordinator` and `BackupArchiveService` restore flows execute unchanged.
    static func materializeFullArchive(
        snapshotID: UUID,
        in storeDirectory: URL,
        temporaryFilePrefix: String = "incremental-restore",
        selection: IncrementalSnapshotManifest? = nil
    ) throws -> URL {
        transaction.lock()
        defer { transaction.unlock() }
        let manifest = try selectedManifest(id: snapshotID, in: storeDirectory, matching: selection)
        let blobsRoot = storeDirectory.appendingPathComponent(blobsDirectoryName, isDirectory: true)
        let original = try withVerifiedBlobURL(digest: manifest.metadataSHA256, blobsRoot: blobsRoot) { try readMetadata(manifest, at: $0) }
        var decodedSnapshot = try BackupArchiveService.decodeJSONSnapshot(from: original)
        try validateNames(in: manifest, snapshot: decodedSnapshot)
        let names = BackupArchiveService.portableAttachmentNames(in: decodedSnapshot)
        if !names.isEmpty { decodedSnapshot.mapArchiveFileNames(names) }
        // The decoder migrates v2 in memory. The original blob can only accompany
        // the regenerated manifest if both still describe the same schema.
        let originalVersion = try JSONDecoder().decode(BackupSchemaHeader.self, from: original).schemaVersion
        let metadataData = names.isEmpty && originalVersion == decodedSnapshot.schemaVersion
            ? original : try BackupArchiveService.encodeMetadata(decodedSnapshot)
        let archiveManifestData = try BackupArchiveService.encodeManifest(
            from: decodedSnapshot,
            cloudBackupScope: manifest.missingFiles.isEmpty ? nil : .partial
        )

        let archiveURL = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: temporaryFilePrefix)
        var writerFinished = false
        var zip = try StreamingZipArchiveWriter(fileURL: archiveURL, limits: .backup)
        BackupArchiveSecurity.applyDataProtection(to: archiveURL)
        defer {
            if !writerFinished {
                try? zip.close()
                _ = try? FileOps.removeIfExists(
                    at: archiveURL,
                    strategy: .permanent,
                    context: .init(event: "incremental_backup.temp_cleanup", category: .zipArchive, source: "IncrementalBackupStore")
                )
            }
        }
        try zip.addFile(path: BackupArchiveService.manifestPath, data: archiveManifestData)
        try zip.addFile(path: BackupArchiveService.metadataPath, data: metadataData)

        let rawBytes = try writeAttachments(manifest.attachments, names: names, blobsRoot: blobsRoot, into: &zip)
        let readme = BackupArchiveService.makeReadme(
            includedFileCount: manifest.attachments.count,
            missingFiles: manifest.missingFiles,
            metadataBytes: metadataData.count,
            rawFilesBytes: rawBytes
        )
        try zip.addFile(path: BackupArchiveService.readmePath, data: Data(readme.utf8))
        let finishedURL = try zip.finish()
        BackupArchiveSecurity.applyDataProtection(to: finishedURL)
        writerFinished = true
        return finishedURL
    }

    private static func writeAttachments(
        _ attachments: [IncrementalBlobReference],
        names: [String: String],
        blobsRoot: URL,
        into zip: inout StreamingZipArchiveWriter
    ) throws -> Int {
        var rawBytes = 0
        for ref in attachments {
            try Task.checkCancellation()
            let leaf = names[AttachmentStoragePath.comparisonKey(ref.fileName)] ?? ref.fileName
            try withVerifiedBlobURL(digest: ref.sha256, blobsRoot: blobsRoot) { blobURL in
                try zip.addFile(path: ref.family.archivePrefix + leaf, sourceFileURL: blobURL)
            }
            rawBytes += Int(min(ref.byteSize, Int64(Int.max)))
        }
        return rawBytes
    }
}

extension IncrementalBackupStore {
    static func pruneSnapshots(in storeDirectory: URL, keepMostRecent: Int) throws -> IncrementalPruneReport {
        transaction.lock()
        defer { transaction.unlock() }
        let retained = max(keepMostRecent, 1)
        let snapshotsRoot = storeDirectory.appendingPathComponent(snapshotsDirectoryName, isDirectory: true)
        let blobsRoot = storeDirectory.appendingPathComponent(blobsDirectoryName, isDirectory: true)
        let listing = try snapshotList(in: storeDirectory)
        // An offline peer can hold references we cannot enumerate, even after iCloud
        // reports all visible files current. Never garbage-collect a shared cloud pool.
        guard !listing.incomplete, !FileManager.default.isUbiquitousItem(at: storeDirectory) else {
            throw IncrementalBackupError.incompleteInventory
        }
        let all = listing.snapshots
        guard let complete = all.first(where: { $0.missingFiles.isEmpty }) else {
            throw IncrementalBackupError.incompleteInventory
        }
        var toKeep = Array(all.prefix(retained))
        if !toKeep.contains(where: { $0.snapshotID == complete.snapshotID }) { toKeep.append(complete) }
        let keepIDs = Set(toKeep.map(\.snapshotID))
        let toRemoveIDs = Set(all.map(\.snapshotID)).subtracting(keepIDs)
        let pool = try blobInventory(at: blobsRoot)
        try validateReferences(all, blobsRoot: blobsRoot, files: pool)
        for ref in complete.attachments { _ = try verifiedBlobURL(digest: ref.sha256, blobsRoot: blobsRoot) }
        try Task.checkCancellation()
        let removedSnapshots = try removeManifests(toRemoveIDs, in: snapshotsRoot)
        var liveDigests = Set<String>()
        for manifest in toKeep {
            liveDigests.insert(manifest.metadataSHA256)
            for ref in manifest.attachments { liveDigests.insert(ref.sha256) }
        }
        return try sweep(pool, liveDigests: liveDigests, removedSnapshots: removedSnapshots)
    }

    private static func removeManifests(_ toRemoveIDs: Set<UUID>, in snapshotsRoot: URL) throws -> Int {
        var removedSnapshots = 0
        if !toRemoveIDs.isEmpty {
            let files = try FileManager.default.contentsOfDirectory(at: snapshotsRoot, includingPropertiesForKeys: nil)
            let suffixes = Set(toRemoveIDs.map { "-\($0.uuidString).json" })
            let suffixLength = suffixes.first?.count ?? 0
            let matches = files.filter { suffixes.contains(String($0.lastPathComponent.suffix(suffixLength))) }
            guard matches.count == toRemoveIDs.count else { throw IncrementalBackupError.changedStore }
            for file in matches {
                _ = try FileOps.removeIfExists(
                    at: file, strategy: .permanent,
                    context: .init(event: "incremental_backup.prune_snapshot", category: .cloudBackup, source: "IncrementalBackupStore")
                )
                removedSnapshots += 1
            }
        }

        return removedSnapshots
    }

    private static func sweep(_ pool: [URL], liveDigests: Set<String>, removedSnapshots: Int) throws -> IncrementalPruneReport {
        var reclaimedBlobs = 0
        var reclaimedBytes: Int64 = 0
        for blob in pool where !liveDigests.contains(blob.lastPathComponent) {
            let size = Int64(try blob.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            _ = try FileOps.removeIfExists(
                at: blob, strategy: .permanent,
                context: .init(event: "incremental_backup.gc_blob", category: .cloudBackup, source: "IncrementalBackupStore")
            )
            reclaimedBlobs += 1
            reclaimedBytes += size
        }
        return IncrementalPruneReport(
            removedSnapshots: removedSnapshots, reclaimedBlobs: reclaimedBlobs, reclaimedBytes: reclaimedBytes
        )
    }

    private static func blobInventory(at root: URL) throws -> [URL] {
        try AttachmentStoragePath.validateDirectory(root)
        var result: [URL] = []
        for prefix in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            try AttachmentStoragePath.validateDirectory(prefix)
            for url in try FileManager.default.contentsOfDirectory(at: prefix, includingPropertiesForKeys: nil) {
                let name = url.lastPathComponent
                let digest = interruptedWriteDigest(name) ?? name
                guard isDigest(digest), prefix.lastPathComponent == String(digest.prefix(2)) else {
                    throw IncrementalBackupError.incompleteInventory
                }
                try AttachmentStoragePath.validateFile(url)
                result.append(url)
            }
        }
        return result
    }

    // Only local pruning calls this while holding the same lock as the writer.
    // Keep the actual temporary name in the inventory so the normal sweep can
    // reclaim it only after all live manifests and their blobs have validated.
    private static func interruptedWriteDigest(_ name: String) -> String? {
        guard name.first == ".", name.hasSuffix(".tmp") else { return nil }
        let parts = name.dropFirst().dropLast(4).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[1])),
              id.uuidString == parts[1] else { return nil }
        return String(parts[0])
    }

    private static func validateReferences(
        _ manifests: [IncrementalSnapshotManifest], blobsRoot: URL, files: [URL]
    ) throws {
        let present = Set(files.map(\.lastPathComponent))
        for manifest in manifests {
            let metadata = try withVerifiedBlobURL(digest: manifest.metadataSHA256, blobsRoot: blobsRoot) { url in
                try readMetadata(manifest, at: url)
            }
            let snapshot = try BackupArchiveService.decodeJSONSnapshot(from: metadata)
            try validateNames(in: manifest, snapshot: snapshot)
            guard manifest.attachments.allSatisfy({ present.contains($0.sha256) }) else {
                throw IncrementalBackupError.incompleteInventory
            }
        }
    }

    private static func readMetadata(_ manifest: IncrementalSnapshotManifest, at url: URL) throws -> Data {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == manifest.metadataByteSize else {
            throw IncrementalBackupError.incompleteInventory
        }
        return try Data(contentsOf: url)
    }

    private static func validateNames(in manifest: IncrementalSnapshotManifest, snapshot: BackupSnapshot) throws {
        let expected = Set(attachmentSources(from: snapshot).flatMap { family, names in
            deduplicatedNames(names).map { family.archivePrefix + $0 }
        })
        let references = manifest.attachments.map { $0.family.archivePrefix + $0.fileName } + manifest.missingFiles
        guard expected == Set(references), expected.count == references.count else {
            throw IncrementalBackupError.incompleteInventory
        }
    }

    static func localStoreSummary() throws -> IncrementalLocalStoreSummary {
        try storeSummary(in: localStoreURL())
    }

    static func storeSummary(in directory: URL) throws -> IncrementalLocalStoreSummary {
        transaction.lock()
        defer { transaction.unlock() }
        try AttachmentStoragePath.validateDirectory(directory)
        guard FileManager.default.fileExists(atPath: directory.path) else { return .empty }
        var count = 0
        var bytes: Int64 = 0
        var inventory: [String] = []
        func scan(_ root: URL) throws {
            let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            for file in files {
                let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                if values.isDirectory == true {
                    try AttachmentStoragePath.validateDirectory(file)
                    try scan(file)
                } else {
                    try AttachmentStoragePath.validateFile(file)
                    if file.pathExtension == "json" { count += 1 }
                    let size = Int64(values.fileSize ?? 0)
                    bytes += size
                    inventory.append("\(file.path):\(size):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)")
                }
            }
        }
        try scan(directory)
        return IncrementalLocalStoreSummary(snapshotCount: count, byteSize: bytes, inventory: inventory.sorted())
    }

    static func clearLocalStore(expected: IncrementalLocalStoreSummary) throws {
        try clearLocalStore(at: localStoreURL(), expected: expected)
    }

    static func clearLocalStore(at directory: URL, expected: IncrementalLocalStoreSummary) throws {
        transaction.lock()
        defer { transaction.unlock() }
        // Only the app-owned local pool or an isolated pool in a temporary workspace.
        // Never accept the iCloud directory or the caller's parent directory.
        let target = directory.standardizedFileURL.resolvingSymlinksInPath()
        let local = try localStoreURL().standardizedFileURL.resolvingSymlinksInPath()
        let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard target.lastPathComponent == local.lastPathComponent,
              target.path == local.path || target.deletingLastPathComponent().deletingLastPathComponent().path == temporary.path,
              !FileManager.default.isUbiquitousItem(at: directory)
        else { throw IncrementalBackupError.storeUnavailable }
        guard try storeSummary(in: directory) == expected else { throw IncrementalBackupError.changedStore }
        guard !expected.isEmpty else { return }
        _ = try FileOps.removeIfExists(
            at: directory, strategy: .permanent,
            context: .init(event: "incremental_backup.clear_local", category: .fileStorage, source: "IncrementalBackupStore")
        )
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw CocoaError(.fileWriteUnknown) }
    }
}

extension IncrementalBackupStore {
    static func coordinatedRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
        try CloudBackupService.coordinatedRead(at: url, body)
    }

    static func coordinatedWrite<T>(
        at url: URL,
        options: NSFileCoordinator.WritingOptions = .forReplacing,
        _ body: (URL) throws -> T
    ) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var bodyResult: Result<T, any Error>?
        coordinator.coordinate(writingItemAt: url, options: options, error: &coordinatorError) { coordinatedURL in
            bodyResult = Result { try body(coordinatedURL) }
        }
        if let bodyResult { return try bodyResult.get() }
        throw coordinatorError ?? CloudBackupError.iCloudUnavailable
    }

    static func isUploadedUbiquitousPlaceholder(for url: URL) -> Bool {
        let stub = CloudBackupService.placeholderURL(for: url)
        guard FileManager.default.fileExists(atPath: stub.path),
              FileManager.default.isUbiquitousItem(at: stub) else {
            return false
        }
        return (try? stub.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]).ubiquitousItemIsUploaded) == true
    }

    static func hasReusableBlob(digest: String, blobsRoot: URL) -> Bool {
        if (try? verifiedBlobURL(digest: digest, blobsRoot: blobsRoot)) != nil { return true }
        guard isDigest(digest) else { return false }
        return isUploadedUbiquitousPlaceholder(for: blobURL(for: digest, blobsRoot: blobsRoot))
    }

    static func needsUbiquitousDownload(for url: URL) throws -> Bool {
        let stub = CloudBackupService.placeholderURL(for: url)
        if FileManager.default.fileExists(atPath: stub.path) {
            try AttachmentStoragePath.validateFile(stub)
            return true
        }
        var statusURL = url
        statusURL.removeAllCachedResourceValues()
        let status = try? statusURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        return status != nil && status != .current
    }

    static func ensureUbiquitousDownloadCurrent(for url: URL) throws {
        if try needsUbiquitousDownload(for: url) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw CloudBackupError.cloudFileNotDownloaded
        }
    }

    static func moveOrReplaceBlob(from temp: URL, to destination: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
            return
        }
        do {
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
        }
    }
}
