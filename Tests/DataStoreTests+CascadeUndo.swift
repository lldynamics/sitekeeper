import Testing
import Foundation
import SwiftUI
@testable import sitekeeper

extension DataStoreTests {
    @Test func detailSnapshotReusesUnchangedVersionsAndRefreshesOnLedgerMutation() {
        let project = Project(name: "A", location: "")
        testStore.replaceProjects([project])
        let cache = ProjectDetailSnapshotCache()
        func value() -> ProjectDetailSnapshot {
            cache.value(project: project, projectStore: testStore.projectStore, financeStore: testStore.financeStore, originals: nil)
        }
        let first = value()
        #expect(value() === first)
        #expect(first.projectBookExpense == 0)
        testStore.appendProjectFinancialRecord(ProjectFinancialRecord(projectId: project.id, amount: 50))
        let next = value()
        #expect(next !== first)
        #expect(next.projectBookExpense == 50)
        #expect(first.projectBookExpense == 0)
    }

    @Test func acceptancePhotosAndPromotedContactsSurviveCascadeUndo() throws {
        var project = Project(name: "A", location: "")
        var other = Project(name: "B", location: "")
        project.acceptanceRecords = [ProjectAcceptanceRecord(title: "A", photoFileNames: ["unique.jpg", "Shared.jpg"])]
        other.acceptanceRecords = [ProjectAcceptanceRecord(title: "B", photoFileNames: ["shared.jpg"])]
        let shared = ProjectContact(projectId: project.id, relatedProjectIds: [other.id], name: "Original")
        let removedLater = ProjectContact(projectId: project.id, relatedProjectIds: [other.id], name: "Later")
        testStore.replaceProjects([project, other])
        testStore.replaceProjectContacts([shared, removedLater])
        let deletion = testStore.removeProjectCascade(project.id)
        #expect(deletion.files.totalFileCount == 1)
        #expect(deletion.deletedRecordCount == 1)
        var retained = try #require(testStore.projectContacts.first { $0.id == shared.id })
        #expect(retained.projectId == other.id && retained.relatedProjectIds.isEmpty)
        retained.name = "Edited"
        testStore.replaceProjectContacts([retained])
        testStore.restoreProjectCascade(deletion)
        #expect(testStore.projectContacts.count == 1)
        #expect(testStore.projectContacts.first?.projectId == project.id)
        #expect(testStore.projectContacts.first?.relatedProjectIds == [other.id])
        #expect(testStore.projectContacts.first?.name == "Edited")
        #expect(testStore.projects.first?.acceptanceRecords == project.acceptanceRecords)
    }

    @Test func projectCascadeUndoPreservesLaterChangesAcrossEveryRecordCategory() throws {
        var projectA = Project(name: "待撤销删除的 A", location: "")
        var projectB = Project(name: "保留的 B", location: "")
        let projectC = Project(name: "删除后新增的 C", location: "")
        // A 待恢复；B 的第一条编辑、第二条删除；C 随后新增。
        var fixture = ProjectCascadeUndoFixture(projectIDs: [projectA.id, projectB.id, projectB.id, projectC.id])
        testStore.replaceProjects([projectA, projectB])
        fixture.seedRecords(in: testStore)
        let deletion = testStore.removeProjectCascade(projectA.id)

        projectB.status = .archived
        testStore.replaceProjects([projectB, projectC])
        fixture.applyLaterChanges(to: testStore)
        testStore.restoreProjectCascade(deletion)
        try Self.expectSameRecords(testStore.projects, expected: [projectA, projectB, projectC])
        try fixture.expectRestoredRecords(in: testStore)

        // 同 ID 记录再次编辑后，重复恢复不能覆盖新值或增加副本。
        projectA.name = "恢复后修改的 A"
        #expect(testStore.updateProject(projectA))
        fixture.materials[0].quantity = NumericInputSupport.quantity("12")
        #expect(testStore.updateMaterialItem(fixture.materials[0]))
        testStore.restoreProjectCascade(deletion)
        try Self.expectSameRecords(testStore.projects, expected: [projectA, projectB, projectC])
        try fixture.expectRestoredRecords(in: testStore)
    }

    @Test func projectCascadeUndoRestoresOnlyRemovedContactLinksAndKeepsContactEdits() throws {
        let projectA = Project(name: "A", location: "")
        let projectB = Project(name: "B", location: "")
        let projectC = Project(name: "C", location: "")
        let projectD = Project(name: "D", location: "")
        let shared = ProjectContact(
            projectId: projectB.id,
            relatedProjectIds: [projectA.id, projectC.id],
            name: "共享联系人",
            phone: "13000000000"
        )
        let subsequentlyDeleted = ProjectContact(projectId: projectB.id, relatedProjectIds: [projectA.id], name: "随后删除")
        let primary = ProjectContact(projectId: projectA.id, name: "A 主联系人")
        testStore.replaceProjects([projectA, projectB, projectC, projectD])
        testStore.replaceProjectContacts([shared, subsequentlyDeleted, primary])

        let deletion = testStore.removeProjectCascade(projectA.id)
        var editedShared = try #require(testStore.projectContacts.first { $0.id == shared.id })
        #expect(editedShared.relatedProjectIds == [projectC.id])
        editedShared.phone = "13900000000"
        editedShared.name = "更新后的共享联系人"
        editedShared.relatedProjectIds = [projectD.id]
        let added = ProjectContact(projectId: projectB.id, relatedProjectIds: [projectD.id], name: "新增联系人")
        testStore.replaceProjectContacts([editedShared, added])

        testStore.restoreProjectCascade(deletion)
        testStore.restoreProjectCascade(deletion)

        editedShared.relatedProjectIds.append(projectA.id)
        try Self.expectSameRecords(testStore.projectContacts, expected: [editedShared, added, primary])
        let restoredShared = try #require(testStore.projectContacts.first { $0.id == shared.id })
        #expect(restoredShared.relatedProjectIds.filter { $0 == projectA.id }.count == 1)
        #expect(!restoredShared.isLinked(to: projectC.id))
        #expect(!testStore.projectContacts.contains { $0.id == subsequentlyDeleted.id })
    }

    private static func expectSameRecords<Item: Identifiable & Encodable>(
        _ actual: [Item],
        expected: [Item]
    ) throws where Item.ID == UUID {
        #expect(actual.count == expected.count)
        #expect(Set(actual.map(\.id)) == Set(expected.map(\.id)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for expectedRecord in expected {
            let actualRecord = try #require(actual.first { $0.id == expectedRecord.id })
            let actualData = try encoder.encode(actualRecord)
            let expectedData = try encoder.encode(expectedRecord)
            #expect(actualData == expectedData)
        }
    }

    @MainActor
    private struct ProjectCascadeUndoFixture {
        var materials: [MaterialItem]
        var quotes: [QuoteItem]
        var labor: [LaborRecord]
        var logs: [DailyLog]
        var historyRecords: [HistoryRecord]
        var progress: [ProgressTask]
        var todos: [SiteTodo]
        var drawings: [ProjectDrawing]
        var financial: [ProjectFinancialRecord]
        var documents: [ProjectDocument]
        var notes: [QuickNote]
        var movements: [ProjectWarehouseMovement]
        var drafts: [MaterialSheetDraft]

        init(projectIDs: [UUID]) {
            materials = projectIDs.map { MaterialItem(name: "水泥", quantity: NumericInputSupport.quantity("1"), unit: "袋", projectId: $0) }
            quotes = projectIDs.map {
                QuoteItem(name: "报价", unitPrice: NumericInputSupport.money("10"), quantity: NumericInputSupport.quantity("1"), unit: "项", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("0"), projectId: $0)
            }
            labor = projectIDs.map { LaborRecord(date: BusinessDateValue(legacyText: "2026-10-13"), workers: NumericInputSupport.quantity("2"), hours: NumericInputSupport.quantity("1"), note: "", projectId: $0) }
            logs = projectIDs.map { DailyLog(date: BusinessDateValue(legacyText: "2026-10-13"), weather: "晴", content: "日志", workers: NumericInputSupport.quantity("2"), projectId: $0) }
            historyRecords = projectIDs.map {
                HistoryRecord(tool: "线径", input: "10A", result: "2.5mm²", date: BusinessDateValue(legacyText: "2026-10-13"), projectId: $0)
            }
            progress = projectIDs.map {
                ProgressTask(projectId: $0, title: "进度", startDate: BusinessDateValue(legacyText: "2026-10-13"), dueDate: BusinessDateValue(legacyText: "2026-10-20"), completion: 0.3, note: "")
            }
            todos = projectIDs.map { SiteTodo(title: "待办", projectId: $0) }
            drawings = projectIDs.map { ProjectDrawing(projectId: $0, name: "图纸", fileName: "undo-\(UUID().uuidString).pdf", fileType: "pdf") }
            financial = projectIDs.map { ProjectFinancialRecord(projectId: $0, amount: NumericInputSupport.money("100")) }
            documents = projectIDs.map { ProjectDocument(projectId: $0, title: "资料", fileName: "undo-\(UUID().uuidString).pdf") }
            notes = projectIDs.map { QuickNote(title: "随手记", projectId: $0) }
            movements = projectIDs.map { ProjectWarehouseMovement(projectId: $0, materialName: "水泥", unit: "袋", quantity: NumericInputSupport.quantity("1")) }
            drafts = projectIDs.map { MaterialSheetDraft(title: "材料单", projectId: $0) }
        }

        func seedRecords(in store: DataStore) {
            store.replaceMaterialItems(Array(materials.prefix(3)))
            store.replaceQuoteItems(Array(quotes.prefix(3)))
            store.replaceLaborRecords(Array(labor.prefix(3)))
            store.replaceDailyLogs(Array(logs.prefix(3)))
            store.replaceHistoryRecords(Array(historyRecords.prefix(3)))
            store.replaceProgressTasks(Array(progress.prefix(3)))
            store.replaceSiteTodos(Array(todos.prefix(3)))
            store.replaceProjectDrawings(Array(drawings.prefix(3)))
            store.replaceProjectFinancialRecords(Array(financial.prefix(3)))
            store.replaceProjectDocuments(Array(documents.prefix(3)))
            store.replaceQuickNotes(Array(notes.prefix(3)))
            store.replaceProjectWarehouseMovements(Array(movements.prefix(3)))
            store.replaceMaterialSheetDrafts(Array(drafts.prefix(3)))
        }

        mutating func applyLaterChanges(to store: DataStore) {
            materials[1].quantity = NumericInputSupport.quantity("9")
            quotes[1].unitPrice = NumericInputSupport.money("99")
            labor[1].unitRate = NumericInputSupport.money("350")
            logs[1].content = "更新施工日志"
            historyRecords[1].result = "4mm²"
            progress[1].completion = 0.8
            todos[1].isDone = true
            drawings[1].name = "修订图纸"
            financial[1].amount = NumericInputSupport.money("999")
            documents[1].title = "修订资料"
            notes[1].content = "新增现场情况"
            movements[1].quantity = NumericInputSupport.quantity("9")
            drafts[1].title = "修订材料单"
            store.replaceMaterialItems([materials[1], materials[3]])
            store.replaceQuoteItems([quotes[1], quotes[3]])
            store.replaceLaborRecords([labor[1], labor[3]])
            store.replaceDailyLogs([logs[1], logs[3]])
            store.replaceHistoryRecords([historyRecords[1], historyRecords[3]])
            store.replaceProgressTasks([progress[1], progress[3]])
            store.replaceSiteTodos([todos[1], todos[3]])
            store.replaceProjectDrawings([drawings[1], drawings[3]])
            store.replaceProjectFinancialRecords([financial[1], financial[3]])
            store.replaceProjectDocuments([documents[1], documents[3]])
            store.replaceQuickNotes([notes[1], notes[3]])
            store.replaceProjectWarehouseMovements([movements[1], movements[3]])
            store.replaceMaterialSheetDrafts([drafts[1], drafts[3]])
        }

        func expectRestoredRecords(in store: DataStore) throws {
            try DataStoreTests.expectSameRecords(store.materialItems, expected: [materials[0], materials[1], materials[3]])
            try DataStoreTests.expectSameRecords(store.quoteItems, expected: [quotes[0], quotes[1], quotes[3]])
            try DataStoreTests.expectSameRecords(store.laborRecords, expected: [labor[0], labor[1], labor[3]])
            try DataStoreTests.expectSameRecords(store.dailyLogs, expected: [logs[0], logs[1], logs[3]])
            try DataStoreTests.expectSameRecords(store.historyRecords, expected: [historyRecords[0], historyRecords[1], historyRecords[3]])
            try DataStoreTests.expectSameRecords(store.progressTasks, expected: [progress[0], progress[1], progress[3]])
            try DataStoreTests.expectSameRecords(store.siteTodos, expected: [todos[0], todos[1], todos[3]])
            try DataStoreTests.expectSameRecords(store.projectDrawings, expected: [drawings[0], drawings[1], drawings[3]])
            try DataStoreTests.expectSameRecords(store.projectFinancialRecords, expected: [financial[0], financial[1], financial[3]])
            try DataStoreTests.expectSameRecords(store.projectDocuments, expected: [documents[0], documents[1], documents[3]])
            try DataStoreTests.expectSameRecords(store.quickNotes, expected: [notes[0], notes[1], notes[3]])
            try DataStoreTests.expectSameRecords(store.projectWarehouseMovements, expected: [movements[0], movements[1], movements[3]])
            try DataStoreTests.expectSameRecords(store.materialSheetDrafts, expected: [drafts[0], drafts[1], drafts[3]])
        }
    }

    @Test func restoreProjectCascadePreservesHistoryOrderWithoutTruncatingTail() {
        let projectA = Project(name: "Project A", location: "")
        let projectB = Project(name: "Project B", location: "")
        testStore.replaceProjects([projectA, projectB])

        let frontA = HistoryRecord(tool: "压降", input: "A1", result: "1V", date: BusinessDateValue(legacyText: "2026-10-13"), projectId: projectA.id)
        let keptB = HistoryRecord(tool: "线径", input: "B1", result: "4mm²", date: BusinessDateValue(legacyText: "2026-10-14"), projectId: projectB.id)
        let tailA = HistoryRecord(tool: "桥架", input: "A2", result: "20%", date: BusinessDateValue(legacyText: "2026-10-15"), projectId: projectA.id)
        testStore.replaceHistoryRecords([frontA, keptB, tailA])

        let deletion = testStore.removeProjectCascade(projectA.id)
        let addedAfterDelete = HistoryRecord(tool: "照明", input: "C1", result: "100W", date: BusinessDateValue(legacyText: "2026-10-16"), projectId: projectB.id)
        testStore.replaceHistoryRecords([addedAfterDelete] + testStore.historyRecords)

        testStore.replaceProjects([projectB])
        testStore.restoreProjectCascade(deletion)

        let ids = testStore.historyRecords.map(\.id)
        #expect(ids.contains(frontA.id))
        #expect(ids.contains(keptB.id))
        #expect(ids.contains(tailA.id))
        #expect(ids.contains(addedAfterDelete.id))
        #expect(ids.firstIndex(of: frontA.id)! < ids.firstIndex(of: keptB.id)!)
        #expect(ids.firstIndex(of: keptB.id)! < ids.firstIndex(of: tailA.id)!)
    }
}

extension DataStoreTests {
    @Test func projectDeletionWriteFailureRestoresRowsAndKeepsDraftAndPhoto() async throws {
        let project = Project(name: "A", location: "")
        let photo = try PhotoStorage.saveOrThrow(original: TestFixtures.makeJPEGData(), fileName: "failed-delete-\(UUID()).jpg")
        defer { PhotoStorage.delete(fileNames: [photo]) }
        let drafts = BusinessDraftStore.scoped(to: testStore.storeURL)
        let key = BusinessDraftStore.Key.daily(projectID: project.id)
        try drafts.save("draft text", key: key)
        testStore.replaceProjects([project])
        testStore.replaceSiteTodos([SiteTodo(title: "证据", rectificationBeforePhotoFileName: photo, projectId: project.id)])
        try await testStore.flushSaveOrThrow()
        let original = storageDirectory.appendingPathComponent("original.json")
        let manager = FileManager.default
        try manager.moveItem(at: testStore.storeURL, to: original)
        try manager.createDirectory(at: testStore.storeURL, withIntermediateDirectories: false)
        let deletion = testStore.removeProjectCascade(project.id)
        do {
            try await testStore.commitProjectDeletion(deletion)
            Issue.record("An unwritable store must prevent project cleanup")
        } catch ProjectDeletionError.saveFailed {}
        #expect(testStore.projects.first?.id == project.id)
        #expect(testStore.siteTodos.first?.rectificationBeforePhotoFileName == photo)
        #expect(PhotoStorage.exists(fileName: photo))
        #expect(try drafts.load(String.self, key: key) == "draft text")
        try manager.removeItem(at: testStore.storeURL)
        try manager.moveItem(at: original, to: testStore.storeURL)
        try await testStore.flushSaveOrThrow()
        let reopened = DataStore(storageDirectory: storageDirectory)
        await reopened.awaitInitialLoad()
        #expect(reopened.projects.first?.id == project.id)
        #expect(reopened.siteTodos.first?.rectificationBeforePhotoFileName == photo)
    }

    @Test func projectDeletionRechecksSharedReferencesAndReusedEditorIDsAfterAutosave() async throws {
        let a = Project(name: "A", location: "")
        let b = Project(name: "B", location: "")
        let photo = try PhotoStorage.saveOrThrow(original: TestFixtures.makeJPEGData(), fileName: "late-\(UUID()).jpg")
        let doc = try ProjectDocumentStorage.savePDFOrThrow(data: Data([1, 2]), projectId: a.id)
        let drawing = try DrawingStorage.saveImportedDataOrThrow(data: Data([3, 4]), sourceFileName: "late.pdf", projectId: a.id)
        let note = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([5, 6]), fileName: "late-\(UUID()).bin")
        defer {
            PhotoStorage.delete(fileNames: [photo])
            ProjectDocumentStorage.delete(fileName: doc)
            DrawingStorage.delete(fileName: drawing.fileName)
            QuickNoteAttachmentStorage.delete(fileName: note)
        }
        var todo = SiteTodo(title: "A", rectificationBeforePhotoFileName: photo, projectId: a.id)
        let attachment = QuickNoteAttachment(kind: .file, fileName: note)
        testStore.replaceProjects([a, b])
        testStore.replaceSiteTodos([todo])
        testStore.replaceProjectDocuments([ProjectDocument(projectId: a.id, title: "A", fileName: doc)])
        testStore.replaceProjectDrawings([drawing])
        testStore.replaceQuickNotes([QuickNote(title: "A", projectId: a.id, attachments: [attachment])])
        let deletion = testStore.removeProjectCascade(a.id)
        #expect(deletion.files.totalFileCount == 4)
        try await testStore.flushSaveOrThrow()
        todo.projectId = b.id
        testStore.replaceSiteTodos([todo])
        testStore.replaceProjectDocuments([ProjectDocument(projectId: b.id, title: "B", fileName: doc.uppercased())])
        testStore.replaceProjectDrawings([ProjectDrawing(projectId: b.id, name: "B", fileName: drawing.fileName, fileType: "pdf")])
        testStore.replaceConstructionMethods([ConstructionMethod(title: "B", attachments: [attachment])])
        let drafts = BusinessDraftStore.scoped(to: testStore.storeURL)
        try drafts.save("new editor", key: .todoEdit(todo.id))
        try await testStore.commitProjectDeletion(deletion)
        #expect(PhotoStorage.exists(fileName: photo))
        #expect(ProjectDocumentStorage.exists(fileName: doc))
        #expect(DrawingStorage.exists(fileName: drawing.fileName))
        #expect(QuickNoteAttachmentStorage.exists(fileName: note))
        #expect(try drafts.load(String.self, key: .todoEdit(todo.id)) == "new editor")
    }

    @Test func staleProjectDeletionCannotRemoveDraftAfterUndoOrReload() async throws {
        let project = Project(name: "A", location: "")
        let drafts = BusinessDraftStore.scoped(to: testStore.storeURL)
        let key = BusinessDraftStore.Key.daily(projectID: project.id)
        try drafts.save("keep", key: key)
        testStore.replaceProjects([project])
        let undone = testStore.removeProjectCascade(project.id)
        testStore.restoreProjectCascade(undone)
        await #expect(throws: ProjectDeletionError.outdated) { try await testStore.commitProjectDeletion(undone) }
        let superseded = testStore.removeProjectCascade(project.id)
        try await testStore.flushSaveOrThrow()
        testStore.loadAsync()
        await testStore.awaitInitialLoad()
        await #expect(throws: ProjectDeletionError.outdated) { try await testStore.commitProjectDeletion(superseded) }
        await #expect(throws: ProjectDeletionError.outdated) { try await testStore.undoProjectDeletion(superseded) }
        #expect(testStore.projects.isEmpty)
        #expect(try drafts.load(String.self, key: key) == "keep")
    }
}

extension DataStoreTests {
    @Test func projectDeletionKeepsPhotoReservedByAnotherDraftAfterUndoWindow() async throws {
        let a = Project(name: "A", location: "")
        let b = Project(name: "B", location: "")
        let attemptID = UUID()
        let photo = try PhotoStorage.saveOrThrow(original: TestFixtures.makeJPEGData(), logId: attemptID)
        defer { PhotoStorage.delete(fileNames: [photo]) }
        testStore.replaceProjects([a, b])
        testStore.replaceSiteTodos([SiteTodo(title: "A", rectificationBeforePhotoFileName: photo, projectId: a.id)])
        let deletion = testStore.removeProjectCascade(a.id)
        try await testStore.flushSaveOrThrow()
        let drafts = BusinessDraftStore.scoped(to: testStore.storeURL)
        try drafts.registerPhotoAttempt(id: attemptID, count: 1, key: .daily(projectID: b.id))
        try await testStore.commitProjectDeletion(deletion)
        #expect(PhotoStorage.exists(fileName: photo))
        #expect(try drafts.pendingPhotoFiles(key: .daily(projectID: b.id)) == [photo])
        #expect(testStore.projects.map(\.id) == [b.id])
    }
}

extension DataStoreTests {
    @Test(arguments: [true, false])
    func failedProjectUndoKeepsRestoredRowsAndRetriesWithoutClaimingSuccess(newerNotice: Bool) async throws {
        let project = Project(name: "undo-\(UUID())", location: "")
        testStore.replaceProjects([project])
        var notice: OperationToastNotice?
        let binding = Binding(get: { notice }, set: { notice = $0 })
        let request = ProjectDeletionRequest.enqueue(store: testStore, projectID: project.id, notice: binding)
        for _ in 0..<100 where notice == nil { await Task.yield() }
        let undo = try #require(notice?.action)
        try await testStore.flushSaveOrThrow()
        let manager = FileManager.default
        let original = storageDirectory.appendingPathComponent("removed.json")
        try manager.moveItem(at: testStore.storeURL, to: original)
        try manager.createDirectory(at: testStore.storeURL, withIntermediateDirectories: false)
        notice = nil
        undo()
        #expect(notice?.message == AppLocalization.string("正在保存…"))
        if newerNotice { notice = .info("other") }
        #expect(await request.completion?.value == false)
        #expect(notice?.message == (newerNotice ? "other" : AppLocalization.string("project.delete.undoSaveFailed")))
        #expect(testStore.projects.map(\.id) == [project.id])
        #expect(testStore.hasUnpersistedMutations && testStore.scheduledSaveTask != nil)
        #expect(OperationAuditLog.entries().first { $0.detail.contains(project.name) }?.outcome == .failed)
        try manager.removeItem(at: testStore.storeURL)
        try manager.moveItem(at: original, to: testStore.storeURL)
        try await testStore.flushSaveOrThrow()
        let saved = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: testStore.storeURL))
        #expect(saved.projects.map(\.id) == [project.id])
    }
}
