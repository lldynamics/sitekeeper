import Foundation
import PDFKit
import Testing
@testable import sitekeeper

extension Batch3CapabilitiesTests {
    private func incrementalFixture(_ names: [String]) -> BackupSnapshot {
        let project = Project(name: "增量恢复测试", location: "杭州")
        return BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [project], dailyLogs: [], historyRecords: [],
            projectDrawings: names.map { ProjectDrawing(projectId: project.id, name: $0, fileName: $0, fileType: "pdf") },
            templates: []
        )
    }

    @Test func incrementalBackupRejectsMissingAndProtectsCompleteHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-missing-\(UUID().uuidString)")
        let directory = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("drawing.pdf")
        try Data("original".utf8).write(to: original)
        var snapshot = incrementalFixture(["drawing.pdf"])
        let first = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, _ in original }
        let before = try IncrementalBackupStore.storeSummary(in: directory)
        #expect(before.snapshotCount == 1)
        #expect(before.byteSize > 0)
        try FileManager.default.removeItem(at: original)
        for day in 1...12 {
            snapshot.backupCreatedAt = "2045-05-\(day) 08:00:00Z"
            let outcome = IncrementalAutoBackupScheduler.executeIfDue(
                snapshot: snapshot, storeDirectory: directory, lastRunAt: nil, intervalHours: 24, keepMostRecent: 1,
                attachmentResolver: { _, _ in original }
            )
            #expect(outcome == .failed(IncrementalBackupError.missingOriginals(1).localizedDescription))
        }
        #expect(try IncrementalBackupStore.storeSummary(in: directory) == before)
        let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: first.manifest.snapshotID, in: directory)
        defer { try? FileManager.default.removeItem(at: zip) }
        #expect(try BackupArchiveService.decodeBackup(from: zip).drawingFiles.first?.data == Data("original".utf8))
    }

    @Test func incrementalBackupPruningRequiresReadableCompleteInventory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sk-prune-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try IncrementalBackupStore.createSnapshot(from: incrementalFixture([]), in: directory)
        let second = try IncrementalBackupStore.createSnapshot(from: incrementalFixture([]), in: directory)
        let manifest = try Data(contentsOf: first.manifestURL)
        try Data("invalid".utf8).write(to: first.manifestURL)
        #expect(try IncrementalBackupStore.snapshotList(in: directory).incomplete)
        #expect(throws: IncrementalBackupError.incompleteInventory) {
            try IncrementalBackupStore.pruneSnapshots(in: directory, keepMostRecent: 1)
        }
        try manifest.write(to: first.manifestURL)
        let stub = first.manifestURL.deletingLastPathComponent().appendingPathComponent(".pending.json.icloud")
        try Data().write(to: stub)
        #expect(throws: IncrementalBackupError.incompleteInventory) {
            try IncrementalBackupStore.pruneSnapshots(in: directory, keepMostRecent: 1)
        }
        for id in [first.manifest.snapshotID, second.manifest.snapshotID] {
            let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: id, in: directory)
            defer { try? FileManager.default.removeItem(at: zip) }
            _ = try BackupArchiveService.validateArchive(at: zip)
        }
    }

    @Test func incrementalBackupPortableNamesAndChangedBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-portable-\(UUID().uuidString)")
        let directory = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["plan:12.pdf", "plan_12.pdf"]
        for name in names { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        let plan = root.appendingPathComponent(names[0])
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: plan.path)
        var snapshot = incrementalFixture(names)
        snapshot.hiddenPresetKeys = ["乙", "甲"]
        func run() -> IncrementalAutoBackupOutcome {
            IncrementalAutoBackupScheduler.executeIfDue(
                snapshot: snapshot, storeDirectory: directory, lastRunAt: nil, intervalHours: 24,
                attachmentResolver: { _, name in root.appendingPathComponent(name) }
            )
        }
        guard case .created = run() else { Issue.record("Expected initial snapshot")
        return }
        snapshot.backupCreatedAt = "2045-05-30 07:00:00Z"
        snapshot.hiddenPresetKeys = ["甲", "乙"]
        #expect(run() == .skippedUnchanged)
        let changed = Data("plan:13.pdf".utf8)
        let file = try FileHandle(forWritingTo: plan)
        try file.write(contentsOf: changed)
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: plan.path)
        guard case .created = run() else { Issue.record("Expected same-length attachment change")
        return }
        let history = try IncrementalBackupStore.listSnapshots(in: directory)
        #expect(history.count == 2)
        let latest = try #require(history.first)
        let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: latest.id, in: directory)
        defer { try? FileManager.default.removeItem(at: zip) }
        let decoded = try BackupArchiveService.decodeBackup(from: zip)
        let leaves = decoded.projectDrawings.map(\.fileName)
        #expect(Set(leaves).count == 2)
        #expect(!leaves.contains { $0.contains(":") })
        #expect(Set(leaves) == Set(decoded.drawingFiles.map(\.fileName)))
        #expect(decoded.drawingFiles.first { $0.fileName == leaves.first }?.data == changed)
    }

    @Test func backupHistorySeparatesRecentExportsFromCompleteCopies() {
        let history = BackupZIPHistory(exportedAt: 200, verifiedAt: 90, uploadedAt: 150, completeUploadAt: 110)
        #expect(history.latest == BackupZIPHistory.Entry(timestamp: 200, location: .files))
        #expect(history.complete == BackupZIPHistory.Entry(timestamp: 110, location: .iCloud))
        let cloudPartial = BackupZIPHistory(exportedAt: 0, verifiedAt: 50, uploadedAt: 150, completeUploadAt: 0)
        #expect(cloudPartial.latest == BackupZIPHistory.Entry(timestamp: 150, location: .iCloud))
        #expect(cloudPartial.complete == BackupZIPHistory.Entry(timestamp: 50, location: .files))
        let noComplete = BackupZIPHistory(exportedAt: 0, verifiedAt: 0, uploadedAt: 150, completeUploadAt: 0)
        #expect(noComplete.complete == nil)
        #expect(BackupZIPHistory(exportedAt: 0, verifiedAt: 0, uploadedAt: 0, completeUploadAt: 0).latest == nil)
    }

    @Test func incrementalClearRequiresMatchingPreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-clear-\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent("IncrementalBackups", isDirectory: true)
        let first = try IncrementalBackupStore.createSnapshot(from: incrementalFixture([]), in: directory)
        defer { try? FileManager.default.removeItem(at: root) }
        let exported = root.appendingPathComponent("external.zip")
        let sentinel = Data("separate export".utf8)
        try sentinel.write(to: exported)
        let preview = try IncrementalBackupStore.storeSummary(in: directory)
        let second = try IncrementalBackupStore.createSnapshot(from: incrementalFixture([]), in: directory)
        #expect(throws: IncrementalBackupError.changedStore) {
            try IncrementalBackupStore.clearLocalStore(at: directory, expected: preview)
        }
        let remaining = try IncrementalBackupStore.listSnapshots(in: directory)
        #expect(Set(remaining.map(\.id)) == Set([first.manifest.id, second.manifest.id]))
        let updated = try IncrementalBackupStore.storeSummary(in: directory)
        #expect(throws: IncrementalBackupError.storeUnavailable) {
            try IncrementalBackupStore.clearLocalStore(at: root, expected: updated)
        }
        try IncrementalBackupStore.clearLocalStore(at: directory, expected: updated)
        #expect(try IncrementalBackupStore.storeSummary(in: directory).isEmpty)
        #expect(try Data(contentsOf: exported) == sentinel)
    }

    @Test @MainActor func backupTemporaryCleanupSurvivesCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-temp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let copied = root.appendingPathComponent("backup-import-\(UUID().uuidString).zip")
        let retained = root.appendingPathComponent("retain.zip")
        try Data("copy".utf8).write(to: copied)
        try Data("retained".utf8).write(to: retained)
        let cleanup = BackupTemporaryFileCleanup.schedule(copied)
        cleanup.cancel()
        await cleanup.value
        #expect(!FileManager.default.fileExists(atPath: copied.path))
        #expect(try Data(contentsOf: retained) == Data("retained".utf8))
    }

    @Test func incrementalBackupManifestFileNameUsesUTC() throws {
        let timestamp = try #require(ISO8601DateFormatter().date(from: "2045-05-30T07:08:09Z"))
        let snapshotID = UUID()
        let manifest = IncrementalSnapshotManifest(
            formatVersion: IncrementalSnapshotManifest.currentFormatVersion,
            snapshotID: snapshotID,
            createdAt: timestamp,
            baseSnapshotID: nil,
            backupSchemaVersion: BackupSnapshot.currentSchemaVersion,
            metadataSHA256: String(repeating: "a", count: 64),
            metadataByteSize: 128,
            projectCount: 1,
            recordCount: 0,
            attachments: [],
            missingFiles: []
        )
        #expect(IncrementalBackupStore.manifestFileName(for: manifest) == "snapshot-20450530-070809-\(snapshotID.uuidString).json")
    }

    @Test func incrementalBackupCoordinatedReadHealsCorruptBlobAndDetectsPlaceholderStub() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-coord-\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let original = root.appendingPathComponent("plan.pdf")
        let payload = Data("valid-drawing-bytes".utf8)
        try payload.write(to: original)
        let snapshot = incrementalFixture(["plan.pdf"])
        let first = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, _ in original }
        let digest = try #require(first.manifest.attachments.first?.sha256)
        let blobsRoot = directory.appendingPathComponent(IncrementalBackupStore.blobsDirectoryName, isDirectory: true)
        let blobURL = IncrementalBackupStore.blobURL(for: digest, blobsRoot: blobsRoot)

        let readBytes = try IncrementalBackupStore.withVerifiedBlobURL(digest: digest, blobsRoot: blobsRoot) { try Data(contentsOf: $0) }
        #expect(readBytes == payload)

        // Corrupt the stored blob with same byte count -> verify detection and self-healing on next snapshot.
        try Data("XXXXX-drawing-bytes".utf8).write(to: blobURL)
        #expect(throws: IncrementalBackupError.corruptedBlob(digest)) {
            _ = try IncrementalBackupStore.verifiedBlobURL(digest: digest, blobsRoot: blobsRoot)
        }
        let healed = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, _ in original }
        #expect(healed.delta.writtenBlobCount == 1)
        #expect(healed.delta.reusedBlobCount == 0)
        #expect(try Data(contentsOf: blobURL) == payload)

        // Replace local blob with a .icloud placeholder stub -> must fail as not downloaded and not reuse non-ubiquitous stub.
        try FileManager.default.removeItem(at: blobURL)
        let stubURL = CloudBackupService.placeholderURL(for: blobURL)
        try Data().write(to: stubURL)
        #expect(!IncrementalBackupStore.isUploadedUbiquitousPlaceholder(for: blobURL))
        #expect(throws: CloudBackupError.cloudFileNotDownloaded) {
            _ = try IncrementalBackupStore.withVerifiedBlobURL(digest: digest, blobsRoot: blobsRoot) { $0 }
        }
    }
}

extension Batch3CapabilitiesTests {
    @Test func incrementalLegacyMetadataExportsWithMatchingCurrentManifest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sk-v2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var legacy = incrementalFixture([])
        legacy.schemaVersion = 2
        let saved = try IncrementalBackupStore.createSnapshot(from: legacy, in: directory)
        #expect(saved.manifest.backupSchemaVersion == 2)
        let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: saved.manifest.snapshotID, in: directory)
        defer { try? FileManager.default.removeItem(at: zip) }
        let preview = try BackupArchiveService.previewBackup(from: zip)
        #expect(preview.manifest.schemaVersion == BackupSnapshot.currentSchemaVersion)
        #expect(preview.snapshot.projects.map(\.id) == legacy.projects.map(\.id))
        #expect(preview.allowsReplacement)
    }

    @Test func pruningReclaimsOnlyKnownInterruptedBlobWritesAfterValidation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sk-reap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = incrementalFixture([])
        _ = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory)
        let saved = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory)
        let digest = saved.manifest.metadataSHA256
        let blob = IncrementalBackupStore.blobURL(for: digest, blobsRoot: directory.appendingPathComponent("blobs"))
        let temporary = blob.deletingLastPathComponent().appendingPathComponent(".\(digest)-\(UUID().uuidString).tmp")
        let unrelated = blob.deletingLastPathComponent().appendingPathComponent(".\(digest)-unknown.tmp")
        try Data([1, 2, 3]).write(to: temporary)
        try Data().write(to: unrelated)
        #expect(throws: IncrementalBackupError.incompleteInventory) {
            try IncrementalBackupStore.pruneSnapshots(in: directory, keepMostRecent: 1)
        }
        #expect(FileManager.default.fileExists(atPath: temporary.path))
        try FileManager.default.removeItem(at: unrelated)
        let result = try IncrementalBackupStore.pruneSnapshots(in: directory, keepMostRecent: 1)
        #expect(result.removedSnapshots == 1)
        #expect(result.reclaimedBlobs == 1)
        #expect(result.reclaimedBytes == 3)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        #expect(FileManager.default.fileExists(atPath: blob.path))
        let latest = try #require(IncrementalBackupStore.listSnapshots(in: directory).first)
        let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: latest.snapshotID, in: directory)
        defer { try? FileManager.default.removeItem(at: zip) }
        _ = try BackupArchiveService.validateArchive(at: zip)
    }
}

extension Batch3CapabilitiesTests {
    @Test func incrementalDigestCacheRevalidatesAfterExpiryOrReplacement() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let cache = IncrementalSourceDigestCache()
        let now = ContinuousClock.now
        try Data("abcd".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let first = try cache.read(url, expectedSize: 4, now: now)
        let repeated = try cache.read(url, expectedSize: 4, now: now)
        #expect(first.digest == repeated.digest)
        #expect(cache.hitCount == (first.version.allowsReuse ? 1 : 0))
        let initialHits = cache.hitCount
        let later = now.advanced(by: .seconds(48 * 3600))
        #expect(try cache.read(url, expectedSize: 4, now: later).digest == first.digest)
        #expect(cache.hitCount == initialHits)

        try Data("wxyz".utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let replacement = try cache.read(url, expectedSize: 4, now: later)
        #expect(replacement.digest != first.digest)
        #expect(try replacement.digest == BackupArchiveSecurity.sha256Hex(of: url))
        #expect(cache.hitCount == initialHits)
        #expect(throws: FileStorageError.readFailed(url.lastPathComponent)) { try first.version.verify(at: url) }
    }

    @Test func incrementalRejectsReplacementAfterCollectingAReusableSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.pdf")
        let second = root.appendingPathComponent("second.pdf")
        try Data("old".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        let snapshot = incrementalFixture([first.lastPathComponent, second.lastPathComponent])
        let saved = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, name in
            root.appendingPathComponent(name)
        }
        #expect(throws: FileStorageError.readFailed(first.lastPathComponent)) {
            _ = try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, name in
                if name == second.lastPathComponent {
                    do {
                        try Data("new".utf8).write(to: first, options: .atomic)
                    } catch {
                        Issue.record("Could not replace source: \(error)")
                    }
                }
                return root.appendingPathComponent(name)
            }
        }
        #expect(try IncrementalBackupStore.listSnapshots(in: directory).map(\.id) == [saved.manifest.id])
    }

    @Test func incrementalWorkerSeesCancellationBeforePublishing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("plan.pdf")
        try Data("plan".utf8).write(to: original)
        let snapshot = incrementalFixture([original.lastPathComponent])
        let started = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let task = Task {
            defer { started.continuation.finish() }
            return try await SerialFileIO.incremental.run {
                try IncrementalBackupStore.createSnapshot(from: snapshot, in: directory) { _, _ in
                    #expect(!Thread.isMainThread)
                    started.continuation.yield(())
                    #expect(gate.wait(timeout: .now() + 5) == .success)
                    return original
                }
            }
        }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            Issue.record("Cancelled snapshot should not be published")
        } catch is CancellationError { }
        let list = try await SerialFileIO.incremental.run { try IncrementalBackupStore.snapshotList(in: directory) }
        #expect(list.snapshots.isEmpty)
        #expect(!list.incomplete)
    }
}
