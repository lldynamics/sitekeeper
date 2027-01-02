import Foundation
import Testing
@testable import sitekeeper

@Suite(.serialized, SharedSandbox())
struct BackupCapacityContractTests {
    @Test func tenThousandMaterialsRoundTrip() throws {
        let project = Project(name: "工程", location: "")
        let materials = (0..<10_000).map { MaterialItem(name: "材料 \($0)", quantity: 2, unit: "m", unitPrice: 10, projectId: project.id) }
        let snapshot = BackupSnapshot(materialItems: materials, quoteItems: [], laborRecords: [], projects: [project],
                                      dailyLogs: [], historyRecords: [], templates: [])
        let data = try BackupArchiveService.encodeMetadata(snapshot)
        let restored = try BackupArchiveService.decodeJSONSnapshot(from: data)
        #expect(restored.materialItems.map(\.id) == materials.map(\.id))
    }

    @Test func backupBudgetAcceptsMultipleLegalAttachmentsPastOldTotalLimit() throws {
        let limits = BackupArchiveLimits.backup
        var total: UInt64 = 0
        let oldLimit = UInt64(TransferLimitPolicy.limits(for: .production).maxImportBytes)
        try limits.validate(path: "files/a.bin", size: oldLimit, entryCount: 1, total: &total)
        try limits.validate(path: "files/b.bin", size: oldLimit, entryCount: 2, total: &total)
        #expect(total > oldLimit)
        #expect(limits.maximumTotalBytes > limits.maximumEntryBytes)
    }

    @Test func budgetRejectsEntryCountTotalOverflowAndLargeMetadata() throws {
        let limits = BackupArchiveLimits.backup
        var total: UInt64 = 0
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try limits.validate(path: "files/a", size: limits.maximumEntryBytes + 1, entryCount: 1, total: &total)
        }
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try limits.validate(path: "files/a", size: 0, entryCount: limits.maximumEntryCount + 1, total: &total)
        }
        total = limits.maximumTotalBytes
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try limits.validate(path: "files/a", size: 1, entryCount: 1, total: &total)
        }
        total = UInt64.max
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try limits.validate(path: "files/a", size: 1, entryCount: 1, total: &total)
        }
        total = 0
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try limits.validate(path: BackupArchiveService.metadataPath, size: limits.maximumMetadataBytes + 1, entryCount: 1, total: &total)
        }
    }

    @Test func writerAndScannerShareExactByteAndCountBoundaries() throws {
        let url = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "capacity-contract")
        defer { try? FileManager.default.removeItem(at: url) }
        let limits = BackupArchiveLimits(maximumEntryBytes: 8, maximumTotalBytes: 12, maximumEntryCount: 2)
        var writer = try StreamingZipArchiveWriter(fileURL: url, limits: limits)
        try writer.addFile(path: "a", data: Data(repeating: 1, count: 8))
        try writer.addFile(path: "b", data: Data(repeating: 2, count: 4))
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try writer.addFile(path: "c", data: Data())
        }
        _ = try writer.finish()
        var paths: [String] = []
        try SimpleZipArchiveReader.scan(fileURL: url, limits: limits, verifyAllEntries: true) { entry, _, _ in
            paths.append(entry.path)
        }
        #expect(paths == ["a", "b"])
        let smaller = BackupArchiveLimits(maximumEntryBytes: 8, maximumTotalBytes: 11, maximumEntryCount: 2)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url, limits: smaller) { _, _, _ in }
        }
    }

    @Test func backupWriterRejectsOversizedSparseSourceBeforeCopying() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("oversized-source-\(UUID().uuidString)")
        let url = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "capacity-oversized")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: url)
        }
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: BackupArchiveLimits.backup.maximumEntryBytes + 1)
        try handle.close()
        var writer = try StreamingZipArchiveWriter(fileURL: url, limits: .backup)
        defer { try? writer.close() }
        let before = try Data(contentsOf: url)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try writer.addFile(path: "files/large.bin", sourceFileURL: source)
        }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func importCopyPublishesOnlyFilesWithinTheByteBudget() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("ordinary.txt")
        let destination = directory.appendingPathComponent("copy.txt")
        let payload = Data("ordinary file".utf8)
        try payload.write(to: source)
        #expect(throws: CocoaError.self) {
            try FileOps.copyImportedFile(from: source, to: destination, maximumBytes: payload.count - 1)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["ordinary.txt"])
        let count = try FileOps.copyImportedFile(from: source, to: destination, maximumBytes: payload.count)
        #expect(count == payload.count)
        #expect(try Data(contentsOf: destination) == payload)
    }

    @Test func metadataStructureBudgetCountsMembersOutsideStrings() throws {
        let sample = Data(#"{"note":"[1,2]","records":[{},{}]}"#.utf8)
        try BackupArchiveService.validateMetadataBudget(sample, maximumSyntaxUnits: 8, maximumDepth: 3)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try BackupArchiveService.validateMetadataBudget(sample, maximumSyntaxUnits: 7)
        }
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try BackupArchiveService.validateMetadataBudget(sample, maximumDepth: 2)
        }
    }

    @Test func materialSheetPhotoBudgetIncludesEveryDraft() {
        let bytes = Data(repeating: 0, count: MaterialSheetPhotoBudget.maximumPhotoBytes)
        let row = MaterialSheetDraftItem(name: "Sample material", attachmentData: bytes)
        let first = MaterialSheetDraft(items: Array(repeating: row, count: 16))
        #expect(MaterialSheetPhotoBudget.permits([first]))
        #expect(!MaterialSheetPhotoBudget.permits([first, MaterialSheetDraft(items: [row])]))
    }

    @Test func materialSheetEditCountsArchivedPhotosAndReplacesOneRow() throws {
        let photo = Data(repeating: 1, count: MaterialSheetPhotoBudget.maximumPhotoBytes)
        let rows = (0..<15).map { MaterialSheetDraftItem(name: "Old \($0)", attachmentData: photo) }
        let archived = MaterialSheetDraft(isArchived: true, items: rows)
        let active = MaterialSheetDraft(items: [MaterialSheetDraftItem(name: "Current", attachmentData: photo)])
        let drafts = [archived, active]
        var items = MaterialSheetLogicHelpers.draftEditorState(draft: active, projects: []).sheetItems
        items[0].attachmentData = Data(repeating: 2, count: photo.count)
        let replacement = try #require(MaterialSheetLogicHelpers.persistingDrafts(
            selectedDraftID: active.id, drafts: drafts, sheetItems: items, exportProjectName: "",
            exportPreparer: "", exportDate: "2027-01-01", now: .now()
        ))
        #expect(MaterialSheetPhotoBudget.permitsEdit(replacement, replacing: drafts))
        var extra = replacement
        extra[1].items.append(MaterialSheetDraftItem(name: "Extra", attachmentData: Data([1])))
        #expect(!MaterialSheetPhotoBudget.permitsEdit(extra, replacing: drafts))
        extra[1].items[0].attachmentData = Data(photo.dropLast())
        #expect(MaterialSheetPhotoBudget.permitsEdit(extra, replacing: drafts))
    }

    @Test func legacyMaterialPhotosAllowOnlyNonGrowingEdits() {
        let photo = Data(repeating: 3, count: MaterialSheetPhotoBudget.maximumPhotoBytes + 2)
        let rows = (0..<17).map { MaterialSheetDraftItem(name: "Legacy \($0)", attachmentData: photo) }
        let previous = [MaterialSheetDraft(items: rows)]
        #expect(!MaterialSheetPhotoBudget.permits(previous))
        #expect(MaterialSheetPhotoBudget.permitsLegacyRestore(previous, limit: photo.count * rows.count))
        #expect(!MaterialSheetPhotoBudget.permitsLegacyRestore(previous, limit: photo.count * rows.count - 1))

        var changed = previous
        changed[0].items[0].name = "Renamed"
        #expect(MaterialSheetPhotoBudget.permitsEdit(changed, replacing: previous))
        changed[0].items[0].attachmentData = Data(photo.dropLast())
        #expect(MaterialSheetPhotoBudget.permitsEdit(changed, replacing: previous))
        changed[0].items[0].attachmentData = nil
        #expect(MaterialSheetPhotoBudget.permitsEdit(changed, replacing: previous))
        #expect(!MaterialSheetPhotoBudget.permitsEdit(previous, replacing: changed))
        changed[0].items[0] = MaterialSheetDraftItem(name: "Copy", attachmentData: photo)
        #expect(!MaterialSheetPhotoBudget.permitsEdit(changed, replacing: previous))
        changed[0].items[0] = rows[0]
        changed[0].items.append(MaterialSheetDraftItem(name: "Extra", attachmentData: Data([1])))
        #expect(!MaterialSheetPhotoBudget.permitsEdit(changed, replacing: previous))
    }

    @Test func materialPhotoArchiveCanBeReopenedAndReduced() throws {
        let photo = Data(repeating: 5, count: MaterialSheetPhotoBudget.maximumPhotoBytes + 1)
        let archived = MaterialSheetDraft(isArchived: true, items: [
            MaterialSheetDraftItem(name: "Legacy", attachmentData: photo, attachmentFileName: "old.jpg")
        ])
        let drafts = [MaterialSheetDraft(isArchived: true), archived, MaterialSheetDraft()]
        #expect(MaterialSheetLogicHelpers.archivedPhotoDrafts(in: drafts).map(\.id) == [archived.id])
        #expect(MaterialSheetLogicHelpers.persistingDrafts(
            selectedDraftID: archived.id, drafts: drafts, sheetItems: [], exportProjectName: "",
            exportPreparer: "", exportDate: "", now: .now()
        ) == nil)
        let reopened = try #require(MaterialSheetLogicHelpers.restoringArchivedDraft(
            id: archived.id, drafts: drafts, now: .now()
        ))
        #expect(reopened.map(\.isArchived) == [true, false, false])
        #expect(reopened[1].items.first?.attachmentData == photo)
        #expect(reopened[1].items.first?.attachmentFileName == "old.jpg")
        #expect(MaterialSheetPhotoBudget.permitsEdit(reopened, replacing: drafts))
        #expect(MaterialSheetLogicHelpers.archivedPhotoDrafts(in: reopened).isEmpty)
        var reduced = reopened
        reduced[1].items[0].attachmentData = nil
        reduced[1].items[0].attachmentFileName = nil
        #expect(MaterialSheetPhotoBudget.permitsEdit(reduced, replacing: reopened))
        #expect(!MaterialSheetPhotoBudget.permitsEdit(reopened, replacing: reduced))
    }

    @MainActor
    @Test func materialDraftWritesRejectGrowthWithoutPublishing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let photo = Data(repeating: 6, count: MaterialSheetPhotoBudget.maximumPhotoBytes + 1)
        let legacy = MaterialSheetDraft(isArchived: true, items: [
            MaterialSheetDraftItem(name: "Legacy", attachmentData: photo)
        ])
        #expect(!store.insertMaterialSheetDraftAtTop(legacy))
        #expect(store.materialSheetDrafts.isEmpty)
        store.replaceMaterialSheetDrafts([legacy])
        let active = MaterialSheetDraft()
        #expect(store.insertMaterialSheetDraftAtTop(active))
        let revision = store.mutationRevision
        var changed = store.materialSheetDrafts
        changed[0].items.append(MaterialSheetDraftItem(name: "Too large", attachmentData: photo))
        #expect(!store.applyMaterialSheetEdit(changed))
        #expect(store.mutationRevision == revision)
        #expect(store.materialSheetDrafts.first?.items.isEmpty == true)
        try await store.flushSaveOrThrow()
        let reloaded = DataStore(storageDirectory: directory)
        await reloaded.awaitInitialLoad()
        #expect(reloaded.materialSheetDrafts.map(\.id) == [active.id, legacy.id])
        #expect(reloaded.materialSheetDrafts.last?.items.first?.attachmentData == photo)
    }

    @Test func productionStreamingRestoreSupportsArchiveLargerThan500MiB() throws {
        guard BackupImportExportTestSupport.shouldRunLargeBackupStressTests else { return }
        try BackupImportExportTestSupport.assertEmbeddedRestoreRoundtrip(
            targetSize: 512 * 1024 * 1024,
            filePrefix: "backup-over-500MiB"
        )
    }
}
