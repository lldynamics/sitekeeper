import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct MaterialArchiveRecoveryTests {
    @Test func lastTextOnlyDraftCanBeReopenedAfterRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let item = MaterialSheetDraftItem(name: "线管", unit: "米", quantity: 12, unitPrice: 3, note: "一层")
        let draft = MaterialSheetDraft(title: "布线", exportProjectName: "示例工程", exportPreparer: "甲", items: [item])
        try #require(store.insertMaterialSheetDraftAtTop(draft))
        let archive = try #require(MaterialSheetLogicHelpers.archiveContext(
            selectedDraftID: draft.id, drafts: store.materialSheetDrafts, now: .now()
        ))
        try #require(store.applyMaterialSheetEdit(archive.updatedDrafts))
        try await store.flushSaveOrThrow()

        let reloaded = DataStore(storageDirectory: directory)
        await reloaded.awaitInitialLoad()
        let drafts = reloaded.materialSheetDrafts
        #expect(MaterialSheetLogicHelpers.activeDrafts(from: drafts).isEmpty)
        let menu = MaterialSheetLogicHelpers.archivedDrafts(in: drafts)
        #expect(menu.map(\.id) == [draft.id])
        let target = try #require(menu.first)
        #expect(MaterialSheetLogicHelpers.archivedDraftTitle(target).contains(draft.title))

        let reopened = try #require(MaterialSheetLogicHelpers.restoringArchivedDraft(
            id: target.id, drafts: drafts, now: .now()
        ))
        try #require(reloaded.applyMaterialSheetEdit(reopened))
        try await reloaded.flushSaveOrThrow()
        let saved = DataStore(storageDirectory: directory)
        await saved.awaitInitialLoad()
        #expect(MaterialSheetLogicHelpers.archivedDrafts(in: saved.materialSheetDrafts).isEmpty)
        let active = MaterialSheetLogicHelpers.activeDrafts(from: saved.materialSheetDrafts)
        #expect(active.map(\.id) == [draft.id])
        let restored = try #require(active.first)
        let editor = MaterialSheetLogicHelpers.draftEditorState(draft: restored, projects: [])
        #expect(editor.sheetItems == [MaterialSheetItem(draftItem: item)])
        #expect(editor.exportProjectName == draft.exportProjectName)
        #expect(editor.exportPreparer == draft.exportPreparer)
    }

    @Test func mixedArchiveRestoresOnlyTheSelectedDraftEvenWithDuplicateTitles() throws {
        let empty = MaterialSheetDraft(title: "备料", isArchived: true)
        let active = MaterialSheetDraft(title: "备料")
        let text = MaterialSheetDraft(title: "备料", isArchived: true, items: [MaterialSheetDraftItem(name: "管")])
        let photo = MaterialSheetDraft(title: "备料", isArchived: true, items: [
            MaterialSheetDraftItem(name: "线", attachmentData: Data([7]), attachmentFileName: "wire.jpg")
        ])
        let drafts = [empty, active, text, photo]
        #expect(MaterialSheetLogicHelpers.archivedDrafts(in: drafts).map(\.id) == [empty.id, text.id, photo.id])
        #expect(MaterialSheetLogicHelpers.archivedPhotoDrafts(in: drafts).map(\.id) == [photo.id])
        let restored = try #require(MaterialSheetLogicHelpers.restoringArchivedDraft(
            id: text.id, drafts: drafts, now: .now()
        ))
        #expect(restored.map(\.isArchived) == [true, false, false, true])
        #expect(restored.last?.items.first?.attachmentData == Data([7]))
        #expect(MaterialSheetLogicHelpers.archivedDrafts(in: restored).map(\.id) == [empty.id, photo.id])
        #expect(MaterialSheetLogicHelpers.restoringArchivedDraft(id: text.id, drafts: restored, now: .now()) == nil)
        let withEmpty = try #require(MaterialSheetLogicHelpers.restoringArchivedDraft(
            id: empty.id, drafts: restored, now: .now()
        ))
        #expect(withEmpty.map(\.isArchived) == [false, false, false, true])
    }
}
