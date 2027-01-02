import Foundation
import os
import Testing
@testable import sitekeeper

@Suite(SharedSandbox())
struct IncrementalDownloadRecoveryTests {
    private struct Fixture: Sendable {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString)")
        let manifest: IncrementalSnapshotManifest
        let blobs: Set<URL>
        let data = ["plan.pdf": Data("plan".utf8), "copy.pdf": Data("plan".utf8), "notes.pdf": Data("notes".utf8)]

        init() throws {
            let project = Project(name: "异机增量恢复", location: "杭州")
            let folder = directory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, bytes) in data { try bytes.write(to: folder.appendingPathComponent(name)) }
            let snapshot = BackupSnapshot(
                materialItems: [], quoteItems: [], laborRecords: [], projects: [project], dailyLogs: [], historyRecords: [],
                projectDrawings: data.keys.sorted().map { ProjectDrawing(projectId: project.id, name: $0, fileName: $0, fileType: "pdf") },
                templates: []
            )
            let saved = try IncrementalBackupStore.createSnapshot(from: snapshot, in: folder) { _, file in
                folder.appendingPathComponent(file)
            }
            manifest = saved.manifest
            let root = folder.appendingPathComponent(IncrementalBackupStore.blobsDirectoryName, isDirectory: true)
            blobs = Set(([manifest.metadataSHA256] + manifest.attachments.map(\.sha256)).map {
                IncrementalBackupStore.blobURL(for: $0, blobsRoot: root)
            })
            for url in blobs {
                try FileManager.default.moveItem(at: url, to: CloudBackupService.placeholderURL(for: url))
            }
        }

        func cleanup() { try? FileManager.default.removeItem(at: directory) }

        func prepare(_ download: IncrementalSnapshotDownload) async throws -> URL {
            try await IncrementalBackupStore.prepareArchive(for: manifest, in: directory, cloudDownload: download)
        }
    }

    @Test func queuesAllUniqueBlobsBeforeWaitingAndVerifiesRoundTrip() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let requests = OSAllocatedUnfairLock(initialState: [URL]())
        let progress = OSAllocatedUnfairLock(initialState: [Int]())
        let download = IncrementalSnapshotDownload(timeout: .seconds(3), pollInterval: .milliseconds(1)) { url in
            let count = requests.withLock { state in
                state.append(url)
                return state.count
            }
            // No file becomes available until the metadata and BOTH distinct attachments are requested.
            if count == 3 {
                for file in fixture.blobs {
                    try FileManager.default.moveItem(at: CloudBackupService.placeholderURL(for: file), to: file)
                }
            }
        }
        let zip = try await IncrementalBackupStore.prepareArchive(
            for: fixture.manifest, in: fixture.directory, cloudDownload: download
        ) { ready, total in
            #expect(total == 3)
            progress.withLock { $0.append(ready) }
        }
        defer { try? FileManager.default.removeItem(at: zip) }
        let urls = requests.withLock { $0 }
        #expect(urls.count == 3)
        #expect(Set(urls) == fixture.blobs)
        let updates = progress.withLock { $0 }
        #expect(updates == [0, 3])
        let restored = try BackupArchiveService.decodeBackup(from: zip)
        #expect(restored.drawingFiles.count == 3)
        for file in restored.drawingFiles { #expect(file.data == fixture.data[file.fileName]) }
    }

    @Test func timeoutRequestsAllFilesWithoutStartingArchive() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let requests = OSAllocatedUnfairLock(initialState: [URL]())
        let download = IncrementalSnapshotDownload(timeout: .zero) { url in requests.withLock { $0.append(url) } }
        await #expect(throws: CloudBackupError.cloudFileNotDownloaded) {
            try await fixture.prepare(download)
        }
        let urls = requests.withLock { $0 }
        #expect(urls.count == 3)
        #expect(Set(urls) == fixture.blobs)
    }

    @Test func failedStartRetriesOnlyPendingBlobAndStillRejectsCorruption() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let digest = try #require(fixture.manifest.attachments.first?.sha256)
        let attempts = OSAllocatedUnfairLock(initialState: [String: Int]())
        let download = IncrementalSnapshotDownload(timeout: .seconds(3), pollInterval: .milliseconds(1)) { url in
            let name = url.lastPathComponent
            let count = attempts.withLock { state in
                state[name, default: 0] += 1
                return state[name]
            }
            if name == digest && count == 1 { throw CloudBackupError.iCloudUnavailable }
            try FileManager.default.moveItem(at: CloudBackupService.placeholderURL(for: url), to: url)
            if name == digest { try Data("damaged".utf8).write(to: url) }
        }
        await #expect(throws: IncrementalBackupError.corruptedBlob(digest)) {
            try await fixture.prepare(download)
        }
        let counts = attempts.withLock { $0 }
        #expect(counts[digest] == 2)
        #expect(counts.values.reduce(0, +) == 4)
    }

    @Test func cancellationWhileWaitingLeavesStoreAvailable() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let (stream, signal) = AsyncStream<Void>.makeStream()
        let download = IncrementalSnapshotDownload(timeout: .seconds(5)) { _ in signal.yield(()) }
        let task = Task {
            defer { signal.finish() }
            return try await fixture.prepare(download)
        }
        defer { task.cancel() }
        for await _ in stream { break }
        let snapshots = try await SerialFileIO.incremental.run { try IncrementalBackupStore.listSnapshots(in: fixture.directory) }
        #expect(snapshots.map(\.id) == [fixture.manifest.id])
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
