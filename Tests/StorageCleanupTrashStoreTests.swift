import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct StorageCleanupTrashStoreTests {
    @Test func storageCleanupTrashRestoresFiles() throws {
        let quickNoteFile = "storage-cleanup-restore-\(UUID().uuidString).bin"
        let drawingFile = "storage-cleanup-restore-\(UUID().uuidString).pdf"
        let quickNoteData = Data([0x10, 0x11, 0x12])
        let drawingData = Data([0x20, 0x21, 0x22])
        var batch: StorageCleanupTrashBatch?

        defer {
            if let batch {
                try? StorageCleanupTrashStore.permanentlyDelete(batch)
            }
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: quickNoteFile))
            StorageCleanupTrashTestSupport.removeFileIfExists(DrawingStorage.fileURL(for: drawingFile))
        }

        try StorageCleanupTrashTestSupport.write(quickNoteData, to: QuickNoteAttachmentStorage.fileURL(for: quickNoteFile))
        try StorageCleanupTrashTestSupport.write(drawingData, to: DrawingStorage.fileURL(for: drawingFile))

        batch = try StorageCleanupTrashStore.quarantine(
            plan: DeferredProjectFileCleanupPlan(
                quickNoteAttachmentFileNames: [quickNoteFile],
                drawingFileNames: [drawingFile]
            ),
            snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
            summary: "restore lifecycle",
            retentionDays: 3
        )

        let capturedBatch = try #require(batch)
        #expect(capturedBatch.fileCount == 2)
        #expect(capturedBatch.expiresAt > capturedBatch.createdAt)
        #expect(!QuickNoteAttachmentStorage.exists(fileName: quickNoteFile))
        #expect(!DrawingStorage.exists(fileName: drawingFile))
        #expect(StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })

        try StorageCleanupTrashStore.restore(capturedBatch)

        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == quickNoteData)
        #expect(DrawingStorage.data(for: drawingFile) == drawingData)
        #expect(!StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })
        batch = nil
    }

    @Test func storageCleanupTrashPermanentlyDeletesFiles() throws {
        let fileName = "storage-cleanup-delete-\(UUID().uuidString).bin"
        let fileData = Data([0x30, 0x31, 0x32])
        var batch: StorageCleanupTrashBatch?

        defer {
            if let batch {
                try? StorageCleanupTrashStore.permanentlyDelete(batch)
            }
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        try StorageCleanupTrashTestSupport.write(fileData, to: QuickNoteAttachmentStorage.fileURL(for: fileName))
        batch = try StorageCleanupTrashStore.quarantine(
            plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
            snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
            summary: "delete lifecycle",
            retentionDays: 3
        )

        let capturedBatch = try #require(batch)
        #expect(capturedBatch.fileCount == 1)
        #expect(!QuickNoteAttachmentStorage.exists(fileName: fileName))
        #expect(StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })

        try StorageCleanupTrashStore.permanentlyDelete(capturedBatch)

        #expect(!QuickNoteAttachmentStorage.exists(fileName: fileName))
        #expect(!StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })
        batch = nil
    }

    @Test func storageCleanupTrashEmptyPlanDoesNotCreateBatch() throws {
        let restoreManifest = try StorageCleanupTrashTestSupport.preserveManifest()
        defer { restoreManifest() }

        let beforeIDs = Set(StorageCleanupTrashStore.loadBatches().map(\.id))

        do {
            _ = try StorageCleanupTrashStore.quarantine(
                plan: DeferredProjectFileCleanupPlan(),
                snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
                summary: "empty cleanup",
                retentionDays: 3
            )
            Issue.record("预期空清理计划不会写入回收站批次")
        } catch let error as StorageCleanupTrashError {
            guard case .noFilesToTrash = error else {
                Issue.record("收到意外 StorageCleanupTrashError：\(error.localizedDescription)")
                return
            }
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }

        let afterIDs = Set(StorageCleanupTrashStore.loadBatches().map(\.id))
        #expect(afterIDs == beforeIDs)
    }
}

// MARK: - Failure recovery
extension StorageCleanupTrashStoreTests {
    @Test func storageCleanupTrashQuarantineRollsBackWhenManifestCannotBeRead() throws {
        let restoreManifest = try StorageCleanupTrashTestSupport.preserveManifest()
        let fileName = "storage-cleanup-manifest-fail-\(UUID().uuidString).bin"
        let fileData = Data([0x61, 0x62, 0x63])
        defer {
            restoreManifest()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        let manifestURL = try StorageCleanupTrashTestSupport.manifestURL()
        try FileManager.default.createDirectory(
            at: manifestURL,
            withIntermediateDirectories: true
        )
        try StorageCleanupTrashTestSupport.write(fileData, to: QuickNoteAttachmentStorage.fileURL(for: fileName))

        do {
            _ = try StorageCleanupTrashStore.quarantine(
                plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
                snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
                summary: "manifest write failure",
                retentionDays: 3
            )
            Issue.record("预期清理回收站 manifest 写入失败")
        } catch let error as StorageCleanupTrashError {
            guard case .manifestReadFailed = error else {
                Issue.record("收到意外 StorageCleanupTrashError：\(error.localizedDescription)")
                return
            }
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }

        #expect(QuickNoteAttachmentStorage.data(for: fileName) == fileData)
    }

    @Test func storageCleanupTrashRollbackFailurePreservesDiscoverableRecoveryBatch() throws {
        let fileName = "storage-cleanup-rollback-fail-\(UUID().uuidString).bin"
        let fileData = Data([0x64, 0x65, 0x66])
        let customRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("storage-cleanup-rollback-root-\(UUID().uuidString)", isDirectory: true)
        defer {
            StorageCleanupTrashTestSupport.removeFileIfExists(customRoot)
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        try StorageCleanupTrashTestSupport.write(fileData, to: QuickNoteAttachmentStorage.fileURL(for: fileName))
        try StorageCleanupTrashStore.withRootURLForTesting(customRoot) {
            try FileManager.default.createDirectory(at: customRoot, withIntermediateDirectories: true)
            let manifestURL = customRoot.appendingPathComponent("manifest.json")
            try FileManager.default.createDirectory(at: manifestURL, withIntermediateDirectories: true)

            do {
                try StorageCleanupTrashStore.withRollbackRestoreFailuresForTesting(fileNames: [fileName]) {
                    _ = try StorageCleanupTrashStore.quarantine(
                        plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
                        snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
                        summary: "rollback restore failure",
                        retentionDays: 3
                    )
                }
                Issue.record("预期 manifest 写入和回滚恢复都失败")
            } catch let error as StorageCleanupTrashError {
                guard case .manifestReadFailed = error else {
                    Issue.record("收到意外 StorageCleanupTrashError：\(error.localizedDescription)")
                    return
                }
            }

            #expect(!QuickNoteAttachmentStorage.exists(fileName: fileName))
            let recoveryBatch = try #require(StorageCleanupTrashStore.loadBatches().first)
            #expect(recoveryBatch.summary == "rollback restore failure")
            #expect(recoveryBatch.files.map(\.originalFileName) == [fileName])
            let recoveryFile = try #require(recoveryBatch.files.first)
            let trashedURL = customRoot
                .appendingPathComponent(recoveryBatch.id.uuidString, isDirectory: true)
                .appendingPathComponent(recoveryFile.kind.rawValue, isDirectory: true)
                .appendingPathComponent(recoveryFile.trashedFileName)
            #expect(try Data(contentsOf: trashedURL) == fileData)

            try FileManager.default.removeItem(at: manifestURL)
            try StorageCleanupTrashStore.restore(recoveryBatch)
            #expect(QuickNoteAttachmentStorage.data(for: fileName) == fileData)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func storageCleanupTrashRestoreTargetConflictKeepsExistingFileAndClearsBatch() throws {
        let restoreManifest = try StorageCleanupTrashTestSupport.preserveManifest()
        let fileName = "storage-cleanup-restore-conflict-\(UUID().uuidString).bin"
        let trashedData = Data([0x71, 0x72, 0x73])
        let existingData = Data([0x81, 0x82, 0x83])
        var batch: StorageCleanupTrashBatch?
        defer {
            if let batch {
                try? StorageCleanupTrashStore.permanentlyDelete(batch)
            }
            restoreManifest()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        try StorageCleanupTrashTestSupport.write(trashedData, to: QuickNoteAttachmentStorage.fileURL(for: fileName))
        batch = try StorageCleanupTrashStore.quarantine(
            plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
            snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
            summary: "restore conflict",
            retentionDays: 3
        )
        let capturedBatch = try #require(batch)
        try StorageCleanupTrashTestSupport.write(existingData, to: QuickNoteAttachmentStorage.fileURL(for: fileName))

        try StorageCleanupTrashStore.restore(capturedBatch)

        #expect(QuickNoteAttachmentStorage.data(for: fileName) == existingData)
        #expect(!StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })
        batch = nil
    }

    @Test func storageCleanupTrashPermanentDeleteFailureKeepsBatchVisible() throws {
        let restoreManifest = try StorageCleanupTrashTestSupport.preserveManifest()
        let fileName = "storage-cleanup-delete-fail-\(UUID().uuidString).bin"
        var batch: StorageCleanupTrashBatch?
        defer {
            try? StorageCleanupTrashTestSupport.setRootPermissions(0o755)
            if let batch {
                try? StorageCleanupTrashStore.permanentlyDelete(batch)
            }
            restoreManifest()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        try StorageCleanupTrashTestSupport.write(Data([0x91, 0x92, 0x93]), to: QuickNoteAttachmentStorage.fileURL(for: fileName))
        batch = try StorageCleanupTrashStore.quarantine(
            plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
            snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
            summary: "permanent delete failure",
            retentionDays: 3
        )
        let capturedBatch = try #require(batch)

        try StorageCleanupTrashTestSupport.setRootPermissions(0o555)
        do {
            try StorageCleanupTrashStore.permanentlyDelete(capturedBatch)
            Issue.record("预期清理回收站永久删除失败")
        } catch let error as StorageCleanupTrashError {
            guard case .permanentDeleteFailed = error else {
                Issue.record("收到意外 StorageCleanupTrashError：\(error.localizedDescription)")
                return
            }
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }

        #expect(StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })
    }

    @Test func storageCleanupTrashExpiredPurgeKeepsBatchWhenDeleteFails() throws {
        let restoreManifest = try StorageCleanupTrashTestSupport.preserveManifest()
        let fileName = "storage-cleanup-expired-purge-\(UUID().uuidString).bin"
        var batch: StorageCleanupTrashBatch?
        defer {
            try? StorageCleanupTrashTestSupport.setRootPermissions(0o755)
            if let batch {
                try? StorageCleanupTrashStore.permanentlyDelete(batch)
            }
            restoreManifest()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: fileName))
        }

        try StorageCleanupTrashTestSupport.write(Data([0xA1, 0xA2, 0xA3]), to: QuickNoteAttachmentStorage.fileURL(for: fileName))
        batch = try StorageCleanupTrashStore.quarantine(
            plan: DeferredProjectFileCleanupPlan(quickNoteAttachmentFileNames: [fileName]),
            snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
            summary: "expired purge manifest failure",
            retentionDays: 3
        )
        let capturedBatch = try #require(batch)
        let expiredBatch = StorageCleanupTrashBatch(
            id: capturedBatch.id,
            summary: capturedBatch.summary,
            createdAt: capturedBatch.createdAt,
            expiresAt: Date(timeIntervalSinceNow: -60),
            snapshot: capturedBatch.snapshot,
            files: capturedBatch.files
        )
        try StorageCleanupTrashTestSupport.writeManifest([expiredBatch])

        try StorageCleanupTrashTestSupport.setRootPermissions(0o555)
        let purgedCount = StorageCleanupTrashStore.purgeExpiredBatches(now: Date())

        #expect(purgedCount == 0)
        #expect(StorageCleanupTrashStore.loadBatches().contains { $0.id == capturedBatch.id })
    }
}

@MainActor
extension StorageCleanupTrashStoreTests {
    @Test func corruptManifestRejectsAllMutationsAndRetainsRecoverableBatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("trash-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let firstName = "trash-existing-\(UUID().uuidString).bin"
        let nextName = "trash-next-\(UUID().uuidString).bin"
        let originalData = Data([11, 12])
        try StorageCleanupTrashTestSupport.write(originalData, to: QuickNoteAttachmentStorage.fileURL(for: firstName))
        try StorageCleanupTrashTestSupport.write(Data([13]), to: QuickNoteAttachmentStorage.fileURL(for: nextName))
        defer {
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: firstName))
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: nextName))
        }
        try StorageCleanupTrashStore.withRootURLForTesting(root) {
            let batch = try StorageCleanupTrashStore.quarantine(
                plan: .init(quickNoteAttachmentFileNames: [firstName]), snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
                summary: "existing", retentionDays: 7
            )
            let manifest = try StorageCleanupTrashStore.manifestURLForTesting()
            let validManifest = try Data(contentsOf: manifest)
            let corrupt = Data("invalid manifest".utf8)
            try corrupt.write(to: manifest, options: .atomic)
            #expect(throws: StorageCleanupTrashError.self) {
                try StorageCleanupTrashStore.quarantine(
                    plan: .init(quickNoteAttachmentFileNames: [nextName]), snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(),
                    summary: "next", retentionDays: 7
                )
            }
            #expect(QuickNoteAttachmentStorage.data(for: nextName) == Data([13]))
            #expect(throws: StorageCleanupTrashError.self) { try StorageCleanupTrashStore.restore(batch) }
            #expect(throws: StorageCleanupTrashError.self) { try StorageCleanupTrashStore.permanentlyDelete(batch) }
            #expect(StorageCleanupTrashStore.purgeExpiredBatches(now: .distantFuture) == 0)
            #expect(try Data(contentsOf: manifest) == corrupt)
            // Per-batch recovery metadata keeps the original batch discoverable.
            #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
            #expect(!QuickNoteAttachmentStorage.exists(fileName: firstName))
            try validManifest.write(to: manifest, options: .atomic)
            try StorageCleanupTrashStore.restore(batch)
            #expect(QuickNoteAttachmentStorage.data(for: firstName) == originalData)
        }
    }
}

extension StorageCleanupTrashStoreTests {
    @Test func interruptedRestoreRetainsCopyUntilOriginalIsSafe() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = UUID().uuidString + ".pdf"
        let original = DrawingStorage.fileURL(for: name)
        let data = Data("restore".utf8)
        defer {
            StorageCleanupTrashTestSupport.removeFileIfExists(original)
            try? FileManager.default.removeItem(at: root)
        }
        try StorageCleanupTrashTestSupport.write(data, to: original)
        try StorageCleanupTrashStore.withRootURLForTesting(root) {
            let plan = DeferredProjectFileCleanupPlan(drawingFileNames: [name])
            let source = try #require(StorageCleanupTrashStore.trashSources(for: plan).first)
            let planned = try StorageCleanupTrashStore.plannedFile(source)
            let file = try #require(planned)
            let batch = StorageCleanupTrashBatch(id: UUID(), summary: "interrupted", createdAt: Date(),
                expiresAt: Date(), snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(), files: [file], interrupted: true)
            let directory = try #require(StorageCleanupTrashStore.rootURL).appendingPathComponent(batch.id.uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try StorageCleanupTrashStore.writeRecoveryBatch(batch)
            try StorageCleanupTrashStore.moveToTrash(file, batchID: batch.id)
            let prepared = try StorageCleanupTrashStore.prepareRestore(batch)
            #expect(StorageCleanupTrashStore.hasActiveRestore)
            StorageCleanupTrashStore.purgeAll()
            #expect(StorageCleanupTrashStore.loadBatches().first?.id == batch.id)
            #expect(throws: StorageCleanupTrashError.self) { _ = try StorageCleanupTrashStore.prepareRestore(batch) }
            #expect(throws: StorageCleanupTrashError.self) { try StorageCleanupTrashStore.permanentlyDelete(batch) }
            try Data("different".utf8).write(to: original)
            #expect(throws: StorageCleanupTrashError.self) { try StorageCleanupTrashStore.finishRestore(prepared) }
            #expect(StorageCleanupTrashStore.loadBatches().first?.interrupted == true)
            try FileManager.default.removeItem(at: original)
            let retry = try StorageCleanupTrashStore.prepareRestore(batch)
            try StorageCleanupTrashStore.finishRestore(retry)
            #expect(try Data(contentsOf: original) == data)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func interruptedMoveBeforeManifestSurvivesExpiryAndRestoresBothFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let names = [UUID().uuidString + ".pdf", UUID().uuidString + ".pdf"]
        let data = Data("staged".utf8)
        defer {
            for name in names { StorageCleanupTrashTestSupport.removeFileIfExists(DrawingStorage.fileURL(for: name)) }
            try? FileManager.default.removeItem(at: root)
        }
        for name in names { try StorageCleanupTrashTestSupport.write(data, to: DrawingStorage.fileURL(for: name)) }
        try StorageCleanupTrashStore.withRootURLForTesting(root) {
            let plan = DeferredProjectFileCleanupPlan(drawingFileNames: Set(names))
            let files = try StorageCleanupTrashStore.trashSources(for: plan).compactMap { try StorageCleanupTrashStore.plannedFile($0) }
            let id = UUID()
            let batch = StorageCleanupTrashBatch(id: id, summary: "interrupted", createdAt: Date(),
                expiresAt: Date(), snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(), files: files, interrupted: true)
            let directory = try #require(StorageCleanupTrashStore.rootURL).appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try StorageCleanupTrashStore.writeRecoveryBatch(batch)
            try StorageCleanupTrashStore.moveToTrash(try #require(files.first), batchID: id)
            #expect(StorageCleanupTrashStore.purgeExpiredBatches(now: .distantFuture) == 0)
            let pending = try #require(StorageCleanupTrashStore.loadBatches().first { $0.id == id })
            #expect(throws: StorageCleanupTrashError.self) {
                try StorageCleanupExecutionService.permanentlyDeleteCleanupTrash(pending)
            }
            var stale = pending
            stale.interrupted = nil
            #expect(throws: StorageCleanupTrashError.self) { try StorageCleanupTrashStore.permanentlyDelete(stale) }
            #expect(StorageCleanupTrashStore.loadBatches().first?.interrupted == true)
            try StorageCleanupTrashStore.restore(pending)
            for name in names { #expect(DrawingStorage.data(for: name) == data) }
        }
    }
}

extension StorageCleanupTrashStoreTests {
    @Test func quarantineLeafBoundsUTF8AndClearOnlyTargetsOwnedCopies() throws {
        let limit = String(repeating: "测", count: 72) + "ab"
        let long = limit + "c"
        #expect(FileQuarantineStore.quarantineLeaf(limit).utf8.count == 255)
        #expect(UUID(uuidString: FileQuarantineStore.quarantineLeaf(long)) != nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let damaged = root.appendingPathComponent("sitekeeper_corrupt_\(UUID().uuidString).json")
        let unrelated = root.appendingPathComponent("sitekeeper_corrupt_other.json")
        try Data("a".utf8).write(to: damaged)
        try Data("b".utf8).write(to: unrelated)
        try DataStoreDeferredFileCleanup.removePrivateCopies(in: root)
        #expect(!FileManager.default.fileExists(atPath: damaged.path))
        #expect(try Data(contentsOf: unrelated) == Data("b".utf8))
    }
}
