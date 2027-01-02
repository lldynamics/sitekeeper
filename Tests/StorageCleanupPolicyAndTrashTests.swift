import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct StorageCleanupPolicyAndTrashTests {
    @Test func legacyTrimmedQuarantineNameRestoresTheOriginalLeaf() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("quarantine-legacy-name-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent(" 旧附件.pdf ")
        let bytes = Data("legacy original".utf8)
        try bytes.write(to: source)
        let quarantine = root.appendingPathComponent("quarantine")
        try FileQuarantineStore.withRootURLForTesting(quarantine) {
            #expect(try FileQuarantineStore.quarantine(fileAt: source, category: .quickNoteAttachment))
            let entry = try #require(FileQuarantineStore.loadEntries().first)
            let oldPath = quarantine.appendingPathComponent(entry.quarantinedRelativePath)
            let legacyRelativePath = "quick-note-attachment/\(UUID().uuidString)-旧附件.pdf"
            try FileManager.default.moveItem(at: oldPath, to: quarantine.appendingPathComponent(legacyRelativePath))
            let legacy = FileQuarantineEntry(id: entry.id, category: entry.category, originalPath: source.path,
                originalFileName: "旧附件.pdf", quarantinedRelativePath: legacyRelativePath,
                createdAt: entry.createdAt, expiresAt: entry.expiresAt)
            let manifest: [String: Any] = ["schemaVersion": 1,
                "entries": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy))]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: quarantine.appendingPathComponent("manifest.json"))
            try FileQuarantineStore.restore(legacy)
            #expect(try Data(contentsOf: source) == bytes)
            #expect(FileQuarantineStore.loadEntries().isEmpty)
        }
    }

    @Test func legacyQuarantineOutsideFamilyCannotRestoreDeleteOrExpireAndRemainsRecoverable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("quarantine-legacy-\(UUID().uuidString)")
        let external = FileManager.default.temporaryDirectory.appendingPathComponent("quarantine-external-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: external) }
        let name = "attachment.bin"
        let source = root.appendingPathComponent(name)
        let outside = external.appendingPathComponent(name)
        let bytes = Data("recovery bytes".utf8)
        let outsideBytes = Data("outside bytes".utf8)
        try bytes.write(to: source)
        try outsideBytes.write(to: outside)
        let quarantine = root.appendingPathComponent("quarantine")
        try FileQuarantineStore.withRootURLForTesting(quarantine) {
            #expect(try FileQuarantineStore.quarantine(fileAt: source, category: .quickNoteAttachment))
            let entry = try #require(FileQuarantineStore.loadEntries().first)
            let malformed = FileQuarantineEntry(id: entry.id, category: entry.category,
                originalPath: outside.path, originalFileName: name, quarantinedRelativePath: entry.quarantinedRelativePath,
                createdAt: entry.createdAt, expiresAt: Date(timeIntervalSince1970: 0))
            let manifest: [String: Any] = ["schemaVersion": 1,
                "entries": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(malformed))]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: quarantine.appendingPathComponent("manifest.json"))
            #expect(throws: FileStorageError.self) { try FileQuarantineStore.restore(malformed) }
            #expect(throws: FileStorageError.self) { try FileQuarantineStore.permanentlyDelete(malformed) }
            #expect(FileQuarantineStore.purgeExpiredEntries() == 0)
            #expect(FileQuarantineStore.loadEntries().map(\.id) == [entry.id])
            #expect(try Data(contentsOf: outside) == outsideBytes)
            #expect(try Data(contentsOf: quarantine.appendingPathComponent(entry.quarantinedRelativePath)) == bytes)
            // A known, valid original path still allows recovery after correcting the manifest.
            try FileQuarantineStore.restore(entry)
            #expect(try Data(contentsOf: source) == bytes)
        }
    }

    @Test func legacyUnsafeCleanupPlanFailsBeforeMovingAnyFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "a-safe-cleanup-\(UUID().uuidString).bin"
        let bytes = Data("preserve local original".utf8)
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(bytes, fileName: name)
        let original = QuickNoteAttachmentStorage.fileURL(for: name)
        defer { try? FileManager.default.removeItem(at: original) }
        StorageCleanupTrashStore.withRootURLForTesting(root) {
            #expect(throws: FileStorageError.self) {
                try StorageCleanupTrashStore.quarantine(
                    plan: .init(quickNoteAttachmentFileNames: [name, "z/../../outside.bin"]),
                    snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(), summary: "unsafe legacy", retentionDays: 7
                )
            }
            #expect(QuickNoteAttachmentStorage.data(for: name) == bytes)
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
    }

    @Test func malformedRecoveryNamesPreserveAllTrashedBytesAndAllowValidRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-recovery-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["a-recover-\(UUID().uuidString).bin", "b-recover-\(UUID().uuidString).bin"]
        for name in names { _ = try QuickNoteAttachmentStorage.saveDataOrThrow(Data(name.utf8), fileName: name) }
        let originals = names.map { QuickNoteAttachmentStorage.fileURL(for: $0) }
        defer { for url in originals { try? FileManager.default.removeItem(at: url) } }
        try StorageCleanupTrashStore.withRootURLForTesting(root) {
            let batch = try StorageCleanupTrashStore.quarantine(
                plan: .init(quickNoteAttachmentFileNames: Set(names)),
                snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(), summary: "recover", retentionDays: 7
            )
            for corruptOriginal in [true, false] {
                var files = batch.files
                let last = try #require(files.last)
                files[files.count - 1] = StorageCleanupTrashFile(
                    id: last.id, kind: last.kind,
                    originalFileName: corruptOriginal ? "../outside.bin" : last.originalFileName,
                    trashedFileName: corruptOriginal ? last.trashedFileName : "../../outside.bin"
                )
                let malformed = StorageCleanupTrashBatch(id: batch.id, summary: batch.summary, createdAt: batch.createdAt,
                    expiresAt: batch.expiresAt, snapshot: batch.snapshot, files: files)
                #expect(throws: (any Error).self) { try StorageCleanupTrashStore.restore(malformed) }
                #expect(originals.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
                #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
                for file in batch.files {
                    let trashed = try #require(StorageCleanupTrashStore.trashURL(batchID: batch.id, kind: file.kind, trashedFileName: file.trashedFileName))
                    #expect(try Data(contentsOf: trashed) == Data(file.originalFileName.utf8))
                }
            }
            try StorageCleanupTrashStore.restore(batch)
            for name in names { #expect(QuickNoteAttachmentStorage.data(for: name) == Data(name.utf8)) }
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func cleanupRecoveryRefusesExistingSymlinkOrDirectoryAndRetainsRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-recovery-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "recover-link-\(UUID().uuidString).bin"
        let bytes = Data("trash copy".utf8)
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(bytes, fileName: name)
        let original = QuickNoteAttachmentStorage.fileURL(for: name)
        defer { try? FileManager.default.removeItem(at: original) }
        let outside = root.appendingPathComponent("outside.bin")
        let outsideBytes = Data("outside protected".utf8)
        try outsideBytes.write(to: outside)
        try StorageCleanupTrashStore.withRootURLForTesting(root.appendingPathComponent("trash")) {
            let batch = try StorageCleanupTrashStore.quarantine(plan: .init(quickNoteAttachmentFileNames: [name]),
                snapshot: StorageCleanupTrashTestSupport.emptyUndoSnapshot(), summary: "link", retentionDays: 7)
            try FileManager.default.createSymbolicLink(at: original, withDestinationURL: outside)
            #expect(throws: FileStorageError.self) { try StorageCleanupTrashStore.restore(batch) }
            #expect(try Data(contentsOf: outside) == outsideBytes)
            try FileManager.default.removeItem(at: original)
            try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
            #expect(throws: FileStorageError.self) { try StorageCleanupTrashStore.restore(batch) }
            #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
            try FileManager.default.removeItem(at: original)
            try StorageCleanupTrashStore.restore(batch)
            #expect(QuickNoteAttachmentStorage.data(for: name) == bytes)
        }
    }

    @Test func quarantineEntryFromRotatedAppContainerUUIDRestoresAndRejectsWrongFamily() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quarantine-rotated-uuid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "rotated-\(UUID().uuidString).bin"
        let bytes = Data("survives app update".utf8)
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(bytes, fileName: name)
        let currentURL = try QuickNoteAttachmentStorage.validatedFileURL(for: name)
        defer { try? FileManager.default.removeItem(at: currentURL) }
        let familyFolder = currentURL.deletingLastPathComponent().lastPathComponent
        let quarantine = root.appendingPathComponent("quarantine")
        try FileQuarantineStore.withRootURLForTesting(quarantine) {
            #expect(try FileQuarantineStore.quarantine(fileAt: currentURL, category: .quickNoteAttachment))
            let entry = try #require(FileQuarantineStore.loadEntries().first)
            let oldContainerUUID = UUID().uuidString
            let wrongFamily = FileQuarantineEntry(
                id: entry.id,
                category: .quickNoteAttachment,
                originalPath: "/private/var/mobile/Containers/Data/Application/\(oldContainerUUID)/Documents/BusinessDrafts/\(name)",
                originalFileName: name,
                quarantinedRelativePath: entry.quarantinedRelativePath,
                createdAt: entry.createdAt,
                expiresAt: entry.expiresAt
            )
            #expect(throws: FileStorageError.self) { try FileQuarantineStore.restore(wrongFamily) }
            #expect(throws: FileStorageError.self) { try FileQuarantineStore.permanentlyDelete(wrongFamily) }

            let rotatedValid = FileQuarantineEntry(
                id: entry.id,
                category: .quickNoteAttachment,
                originalPath: "/private/var/mobile/Containers/Data/Application/\(oldContainerUUID)/Documents/\(familyFolder)/\(name)",
                originalFileName: name,
                quarantinedRelativePath: entry.quarantinedRelativePath,
                createdAt: entry.createdAt,
                expiresAt: entry.expiresAt
            )
            try FileQuarantineStore.restore(rotatedValid)
            #expect(QuickNoteAttachmentStorage.data(for: name) == bytes)
        }
    }

    @Test func trashRetentionNormalizesToNearestAllowedOption() {
        #expect(StorageCleanupTrashRetentionOption.normalizedDays(-2) == 3)
        #expect(StorageCleanupTrashRetentionOption.normalizedDays(4) == 3)
        #expect(StorageCleanupTrashRetentionOption.normalizedDays(6) == 7)
        #expect(StorageCleanupTrashRetentionOption.normalizedDays(13) == 14)
        #expect(StorageCleanupTrashRetentionOption.normalizedDays(29) == 30)
        #expect(StorageCleanupTrashRetentionOption.defaultDays == 7)
    }

    @Test func largeFileThresholdNormalizesAndFiltersLargeFileItems() {
        #expect(StorageCleanupLargeFileThresholdOption.normalizedMegabytes(1) == 5)
        #expect(StorageCleanupLargeFileThresholdOption.normalizedMegabytes(18) == 20)
        #expect(StorageCleanupLargeFileThresholdOption.normalizedMegabytes(47) == 50)
        #expect(StorageCleanupLargeFileThresholdOption.normalizedMegabytes(90) == 100)
        #expect(StorageCleanupLargeFileThresholdOption.bytes(for: 18) == 20 * 1024 * 1024)
        #expect(StorageCleanupLargeFileRuleSuggestion.photo.bytes == 5 * 1024 * 1024)
        #expect(StorageCleanupLargeFileRuleSuggestion.ticket.bytes == 20 * 1024 * 1024)
        #expect(StorageCleanupLargeFileRuleSuggestion.video.bytes == 50 * 1024 * 1024)

        let storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StorageCleanupPolicyTests-\(UUID().uuidString)", isDirectory: true)
        let store = DataStore(storageDirectory: storageDirectory)
        store.clearAllBusinessData(deleteStoredFiles: false)
        defer { try? FileManager.default.removeItem(at: storageDirectory) }

        let belowThreshold = StorageLargeFileItem(
            id: "below",
            category: .photo,
            title: "below.bin",
            detail: "fixture",
            bytes: 19 * 1024 * 1024
        )
        let atThreshold = StorageLargeFileItem(
            id: "at",
            category: .ticket,
            title: "at.bin",
            detail: "fixture",
            bytes: 20 * 1024 * 1024
        )
        let aboveThreshold = StorageLargeFileItem(
            id: "above",
            category: .video,
            title: "above.bin",
            detail: "fixture",
            bytes: 21 * 1024 * 1024
        )

        let items = StorageCleanupScanner.buildLargeFileItems(
            store: store.makeSnapshot(includePhotoFiles: false),
            largeFileThresholdBytes: StorageCleanupLargeFileThresholdOption.bytes(for: 18),
            historyBytes: 0,
            photoEntries: [belowThreshold],
            videoEntries: [aboveThreshold],
            drawingEntries: [],
            ticketEntries: [atThreshold],
            backupEntries: []
        )

        #expect(items.map(\.id) == ["above", "at"])
    }
}

extension StorageCleanupPolicyAndTrashTests {
    @Test func sharedAcceptancePhotoMustMatchBeforeRestoringEitherLink() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let names = [UUID().uuidString + ".jpg", UUID().uuidString + ".jpg"]
        let urls = names.map { PhotoStorage.fileURL(for: $0) }
        defer {
            store.cancelScheduledSave()
            for url in urls { StorageCleanupTrashTestSupport.removeFileIfExists(url) }
            StorageCleanupTrashTestSupport.removeFileIfExists(root)
        }
        for url in urls { try StorageCleanupTrashTestSupport.write(Data([1]), to: url) }
        var first = Project(name: "A", location: "")
        var second = Project(name: "B", location: "")
        first.acceptanceRecords = [ProjectAcceptanceRecord(title: "A", photoFileNames: names)]
        second.acceptanceRecords = [ProjectAcceptanceRecord(title: "B", photoFileNames: [names[1]])]
        store.replaceProjects([first, second])
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(root.appendingPathComponent("trash")) {
            let batch = try await StorageCleanupExecutionService.cleanupProjectFiles(store: store, projectId: first.id,
                category: .photos, retentionDays: 7, summary: "A", videoFileExtensions: [], drawingSourceFileExtensions: [])
            let persisted = try #require(StorageCleanupTrashStore.loadBatches().first)
            #expect(persisted.files.map(\.originalFileName) == [names[0]])
            try FileManager.default.removeItem(at: urls[1])
            for replacement in [nil, Data([2])] as [Data?] {
                try replacement?.write(to: urls[1])
                await #expect(throws: StorageCleanupTrashError.self) { try await StorageCleanupExecutionService.restoreCleanupTrash(persisted, store: store) }
                #expect(store.projects[0].acceptanceRecords[0].photoFileNames.isEmpty)
                #expect(!FileManager.default.fileExists(atPath: urls[0].path))
                #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
            }
            try Data([1]).write(to: urls[1])
            try await StorageCleanupExecutionService.restoreCleanupTrash(persisted, store: store)
            #expect(store.projects[0].acceptanceRecords[0].photoFileNames == names)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func unappliedCleanupReturnsMovedFilesButRetainsRecoveryOnConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = UUID().uuidString + ".jpg"
        let original = PhotoStorage.fileURL(for: name)
        defer {
            StorageCleanupTrashTestSupport.removeFileIfExists(original)
            StorageCleanupTrashTestSupport.removeFileIfExists(root)
        }
        let bytes = Data([8, 1, 2])
        let replacement = Data([4, 5, 6])
        try StorageCleanupTrashTestSupport.write(bytes, to: original)
        try StorageCleanupTrashStore.withRootURLForTesting(root) {
            let source = StorageCleanupTrashTestSupport.emptyUndoSnapshot()
            let batch = try StorageCleanupTrashStore.quarantine(
                plan: .init(photoFileNames: [name]), snapshot: source.scopedForRestoration(after: source),
                summary: "interrupted", retentionDays: 7
            )
            try replacement.write(to: original)
            StorageCleanupTrashStore.rollbackUnappliedCleanup(batch)
            #expect(try Data(contentsOf: original) == replacement)
            #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
            StorageCleanupTrashTestSupport.removeFileIfExists(original)
            StorageCleanupTrashStore.rollbackUnappliedCleanup(batch)
            #expect(try Data(contentsOf: original) == bytes)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func acceptanceCleanupDeltaMergesPhotosAndOnlyRestoresAvailableDocumentLinks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            try? FileManager.default.removeItem(at: root)
        }
        var project = Project(name: "Inspection", location: "")
        var other = Project(name: "Other", location: "")
        let ticket = ProjectDocument(projectId: project.id, title: "Invoice", category: .invoice, fileName: "a.pdf")
        let later = ProjectDocument(projectId: project.id, title: "New archive", fileName: "b.pdf")
        let record = ProjectAcceptanceRecord(title: "First", photoFileNames: ["one.jpg", "shared.jpg"], archivedDocumentID: ticket.id)
        project.acceptanceRecords = [record, ProjectAcceptanceRecord(title: "Second", archivedDocumentID: ticket.id),
            ProjectAcceptanceRecord(title: "Removed later", photoFileNames: ["shared.jpg"])]
        other.acceptanceRecords = [ProjectAcceptanceRecord(title: "Other", photoFileNames: ["SHARED.jpg"])]
        store.replaceProjects([project, other])
        store.replaceProjectDocuments([ticket])
        let preview = StorageCleanupScanner.photoCleanupPreview(store: store, projectId: project.id)
        #expect(preview.sampleFileNames == ["one.jpg"])
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        let photos = store.clearProjectPhotoReferences(projectId: project.id)
        #expect(photos.photoFileNames == ["one.jpg"])
        store.clearProjectTicketDocumentReferences(projectId: project.id)
        #expect(store.projects[0].acceptanceRecords.allSatisfy { $0.photoFileNames.isEmpty && $0.archivedDocumentID == nil })
        let scoped = try before.scopedForRestoration(after: store)
        let decoded = try JSONDecoder().decode(StorageCleanupUndoSnapshot.self, from: JSONEncoder().encode(scoped))
        var edited = store.projects
        edited[0].acceptanceRecords.removeLast()
        edited[0].acceptanceRecords[0].title = "Later edit"
        edited[0].acceptanceRecords[0].photoFileNames = ["other.jpg", "ONE.JPG"]
        edited[0].acceptanceRecords[1].archivedDocumentID = later.id
        store.replaceProjects(edited)
        store.replaceProjectDocuments([later])
        try decoded.restore(into: store)
        let restored = store.projects[0].acceptanceRecords
        #expect(restored.count == 2)
        #expect(restored[0].title == "Later edit")
        #expect(restored[0].photoFileNames == ["other.jpg", "ONE.JPG", "shared.jpg"])
        #expect(restored[0].archivedDocumentID == ticket.id)
        #expect(restored[1].archivedDocumentID == later.id)
        #expect(store.projects[1].acceptanceRecords == other.acceptanceRecords)
    }

    @Test func acceptanceOnlyPhotosAreScannedRecoveredAtStartupAndRestoredFromDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let name = UUID().uuidString + ".jpg"
        let original = PhotoStorage.fileURL(for: name)
        defer {
            store.cancelScheduledSave()
            StorageCleanupTrashTestSupport.removeFileIfExists(original)
            try? FileManager.default.removeItem(at: root)
        }
        let bytes = Data([7, 6, 5, 4])
        try StorageCleanupTrashTestSupport.write(bytes, to: original)
        var project = Project(name: "Inspection", location: "")
        project.acceptanceRecords = [ProjectAcceptanceRecord(title: "Final", photoFileNames: [name])]
        store.replaceProjects([project])
        try await store.flushSaveOrThrow()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        let entries = StorageCleanupScanner.scanPhotoEntries(store: snapshot)
        #expect(entries.map(\.bytes) == [bytes.count])
        let metadataBytes = try JSONEncoder().encode(snapshot).count
        #expect(StorageCleanupScanner.estimateBackupBytes(for: snapshot) == metadataBytes + bytes.count)
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(root.appendingPathComponent("trash")) {
            var mutation = ProjectFileCleanupMutation(store: store)
            let before = mutation.snapshot
            let plan = mutation.clearProjectPhotoReferences(projectId: project.id)
            let batch = try StorageCleanupTrashStore.quarantine(plan: .init(plan),
                snapshot: before.scopedForRestoration(after: mutation.snapshot), summary: "pending", retentionDays: 7)
            #expect(!FileManager.default.fileExists(atPath: original.path))
            _ = try await DataStorePersistenceActor(storeURL: store.storeURL).loadSnapshot()
            #expect(try Data(contentsOf: original) == bytes)
            StorageCleanupTrashStore.rollbackUnappliedCleanup(batch)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
            #expect(try Data(contentsOf: original) == bytes)
            _ = try await StorageCleanupExecutionService.cleanupProjectFiles(
                store: store, projectId: project.id, category: .photos, retentionDays: 7, summary: "photos",
                videoFileExtensions: [], drawingSourceFileExtensions: []
            )
            #expect(store.projects.first?.acceptanceRecords.first?.photoFileNames == [])
            let persisted = try #require(StorageCleanupTrashStore.loadBatches().first)
            try await StorageCleanupExecutionService.restoreCleanupTrash(persisted, store: store)
            #expect(store.projects.first?.acceptanceRecords.first?.photoFileNames == [name])
            #expect(try Data(contentsOf: original) == bytes)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }
}
