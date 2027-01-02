import Foundation

/// Prepare each distinct blob before opening a ZIP. Only the final, verified read
/// runs inside the store transaction. Waiting for iCloud must not block other work.
struct IncrementalSnapshotDownload: Sendable {
    var timeout: Duration = .seconds(180)
    var pollInterval: Duration = .seconds(1)
    var start: @Sendable (URL) throws -> Void = { try FileManager.default.startDownloadingUbiquitousItem(at: $0) }

    private struct Blob: Sendable {
        let url: URL
        var requested = false
        var failures = 0
    }

    func waitForFiles(
        of snapshot: IncrementalSnapshotManifest, in directory: URL,
        progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws {
        var pending = try await SerialFileIO.incremental.run {
            let root = directory.appendingPathComponent(IncrementalBackupStore.blobsDirectoryName, isDirectory: true)
            var digests = Set([snapshot.metadataSHA256])
            digests.formUnion(snapshot.attachments.lazy.map(\.sha256))
            return try digests.map { digest in
                try Task.checkCancellation()
                guard IncrementalBackupStore.isDigest(digest) else { throw IncrementalBackupError.incompleteInventory }
                return Blob(url: IncrementalBackupStore.blobURL(for: digest, blobsRoot: root))
            }
        }
        let total = pending.count
        let deadline = ContinuousClock.now.advanced(by: timeout)
        await progress(0, total)
        repeat {
            let before = pending.count
            pending = try await SerialFileIO.incremental.run { [pending] in
                try requestPending(pending)
            }
            try Task.checkCancellation()
            if pending.count != before { await progress(total - pending.count, total) }
            guard !pending.isEmpty else { return }
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw CloudBackupError.cloudFileNotDownloaded }
            try await Task.sleep(for: min(pollInterval, remaining))
        } while true
    }

    private func requestPending(_ blobs: [Blob]) throws -> [Blob] {
        var waiting: [Blob] = []
        var failure: Error?
        for var blob in blobs {
            try Task.checkCancellation()
            try AttachmentStoragePath.validateFile(blob.url)
            guard try IncrementalBackupStore.needsUbiquitousDownload(for: blob.url) else {
                if !FileManager.default.fileExists(atPath: blob.url.path) {
                    failure = IncrementalBackupError.missingBlob(blob.url.lastPathComponent)
                }
                continue
            }
            if !blob.requested {
                do {
                    try start(blob.url)
                    blob.requested = true
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    blob.failures += 1
                    if blob.failures >= 3 { failure = error }
                }
            }
            waiting.append(blob)
        }
        if let failure { throw failure }
        return waiting
    }
}

extension IncrementalBackupStore {
    static func prepareArchive(
        for snapshot: IncrementalSnapshotManifest, in directory: URL,
        cloudDownload: IncrementalSnapshotDownload?, temporaryFilePrefix: String = "incremental-restore",
        progress: @MainActor @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> URL {
        try await cloudDownload?.waitForFiles(of: snapshot, in: directory, progress: progress)
        return try await SerialFileIO.incremental.run {
            try materializeFullArchive(
                snapshotID: snapshot.id, in: directory, temporaryFilePrefix: temporaryFilePrefix, selection: snapshot
            )
        }
    }
}
