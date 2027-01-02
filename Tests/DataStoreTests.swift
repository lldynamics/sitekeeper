import Testing
import Foundation
import SwiftUI
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DataStoreTests {

    let testStore: DataStore
    let storageDirectory: URL

    init() async {
        TransferLimitPolicy.setRuntimeProfileOverride(.development)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DataStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.storageDirectory = directory
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        self.testStore = store
    }

    @Test func mergedContactSumsEachProjectOnceAndPreservesUnknownAmounts() {
        let a = UUID()
        let b = UUID()
        let merged = ProjectContact(projectId: a, relatedProjectIds: [b], name: "王", phone: "130")
        let second = ProjectContact(projectId: b, name: "王", phone: "130")
        let totals: [UUID: MoneyValue] = [a: 900, b: 2000]
        #expect(ProjectContactDatabaseView.contactReceivable([merged], totals: totals) == 2900)
        #expect(ProjectContactDatabaseView.contactReceivable([merged, second], totals: totals) == 2900)
        #expect(!ProjectContactDatabaseView.contactReceivable([merged], totals: [a: 900, b: .empty]).isValid)
    }

    @Test func undoRestoresOnlyRemovedDrawingLinks() throws {
        let project = Project(name: "工地", location: "")
        let log = DailyLog(date: .now(), weather: "", content: "记录", workers: 2, projectId: project.id)
        let todo = SiteTodo(title: "现场", projectId: project.id)
        var drawing = ProjectDrawing(projectId: project.id, name: "图纸", fileName: "undo.pdf", fileType: "pdf")
        drawing.linkedLogIDs = [log.id]
        drawing.linkedTodoIDs = [todo.id]
        testStore.replaceProjects([project])
        testStore.replaceDailyLogs([log])
        testStore.replaceSiteTodos([todo])
        testStore.replaceProjectDrawings([drawing])
        let logs = testStore.removeDailyLogs(ids: [log.id])
        let todos = testStore.removeSiteTodos(ids: [todo.id])
        let other = SiteTodo(title: "新增", projectId: project.id)
        testStore.replaceSiteTodos([other])
        var edited = try #require(testStore.projectDrawings.first)
        #expect(edited.linkedLogIDs.isEmpty && edited.linkedTodoIDs.isEmpty)
        edited.linkedTodoIDs = [other.id]
        testStore.replaceProjectDrawings([edited])
        testStore.restoreDailyLogs(from: logs)
        testStore.restoreSiteTodos(from: todos)
        #expect(testStore.projectDrawings.first?.linkedLogIDs == [log.id])
        #expect(testStore.projectDrawings.first?.linkedTodoIDs == [other.id, todo.id])
    }

    @Test func deleteProjectRemovesProjectAndAllRelatedData() async throws {
        testStore.importSampleData(replacingExisting: true)
        let project = try #require(testStore.projects.first)
        let pid = project.id

        try await testStore.deleteProject(pid)

        #expect(!testStore.projects.contains { $0.id == pid })
        #expect(!testStore.materialItems.contains { $0.projectId == pid })
        #expect(!testStore.quoteItems.contains { $0.projectId == pid })
        #expect(!testStore.laborRecords.contains { $0.projectId == pid })
        #expect(!testStore.dailyLogs.contains { $0.projectId == pid })
        #expect(!testStore.progressTasks.contains { $0.projectId == pid })
        #expect(!testStore.siteTodos.contains { $0.projectId == pid })
        #expect(!testStore.projectDrawings.contains { $0.projectId == pid })
        #expect(!testStore.projectContacts.contains { $0.projectId == pid })
        #expect(!testStore.projectFinancialRecords.contains { $0.projectId == pid })
        #expect(!testStore.projectDocuments.contains { $0.projectId == pid })
        #expect(!testStore.quickNotes.contains { $0.projectId == pid })
        #expect(!testStore.projectWarehouseMovements.contains { $0.projectId == pid })
    }

    @Test func deleteProjectDoesNotAffectOtherProjects() async throws {
        testStore.importSampleData(replacingExisting: true)
        try #require(testStore.projects.count >= 2)
        let firstPid = testStore.projects[0].id
        let secondPid = testStore.projects[1].id
        let otherMaterialCount = testStore.materialItems.filter { $0.projectId == secondPid }.count

        try await testStore.deleteProject(firstPid)

        #expect(testStore.projects.contains { $0.id == secondPid })
        #expect(testStore.materialItems.filter { $0.projectId == secondPid }.count == otherMaterialCount)
    }

    @Test func deleteProjectRemovesOnlyMaterialSheetDraftsUnderProject() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let first = Project(name: "A", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let second = Project(name: "B", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        testStore.replaceProjects([first, second])
        testStore.replaceMaterialSheetDrafts([
            MaterialSheetDraft(title: "A 草稿", projectId: first.id),
            MaterialSheetDraft(title: "B 草稿", projectId: second.id),
            MaterialSheetDraft(title: "无归属草稿", projectId: nil)
        ])

        try await testStore.deleteProject(first.id)

        #expect(!testStore.materialSheetDrafts.contains { $0.projectId == first.id })
        #expect(testStore.materialSheetDrafts.contains { $0.projectId == second.id })
        #expect(testStore.materialSheetDrafts.contains { $0.projectId == nil })
    }

    @Test func deleteProjectPrunesSharedContactLinksForOtherProjects() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)

        let projectA = Project(name: "A", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let projectB = Project(name: "B", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let projectC = Project(name: "C", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        testStore.replaceProjects([projectA, projectB, projectC])

        let sharedContact = ProjectContact(
            projectId: projectB.id,
            relatedProjectIds: [projectA.id, projectC.id],
            name: "共享联系人"
        )
        let promoted = ProjectContact(
            projectId: projectA.id,
            relatedProjectIds: [projectB.id, projectC.id],
            name: "共享主联系人"
        )
        let deletedPrimaryContact = ProjectContact(projectId: projectA.id, name: "被删主联系人")
        testStore.replaceProjectContacts([sharedContact, deletedPrimaryContact, promoted])

        try await testStore.deleteProject(projectA.id)

        let remainingShared = try #require(testStore.projectContacts.first { $0.id == sharedContact.id })
        #expect(remainingShared.projectId == projectB.id)
        #expect(!remainingShared.relatedProjectIds.contains(projectA.id))
        #expect(remainingShared.relatedProjectIds.contains(projectC.id))
        #expect(!testStore.projectContacts.contains { $0.id == deletedPrimaryContact.id })
        let retained = try #require(testStore.projectContacts.first { $0.id == promoted.id })
        #expect(retained.projectId == projectB.id)
        #expect(retained.relatedProjectIds == [projectC.id])
    }
}

// MARK: - Project removal and undo

extension DataStoreTests {
    @Test func removeProjectCascadeDefersStoredFileDeletionUntilCommit() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let project = Project(name: "文件项目", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let photoFile = try PhotoStorage.saveOrThrow(original: TestFixtures.makeJPEGData(), fileName: "project-delete-photo-\(UUID()).jpg")
        let todoPhotoFile = try PhotoStorage.saveOrThrow(original: TestFixtures.makeJPEGData(), fileName: "project-delete-todo-\(UUID()).jpg")
        let documentFile = try ProjectDocumentStorage.savePDFOrThrow(data: Data([0x01, 0x02]), projectId: project.id)
        let drawing = try DrawingStorage.saveImportedDataOrThrow(
            data: Data([0x03, 0x04]),
            sourceFileName: "project-delete-drawing.pdf",
            projectId: project.id
        )
        let attachmentFile = try QuickNoteAttachmentStorage.saveDataOrThrow(
            Data([0x05, 0x06]),
            fileName: "project-delete-attachment-\(UUID().uuidString).bin"
        )
        defer {
            PhotoStorage.delete(fileNames: [photoFile, todoPhotoFile])
            ProjectDocumentStorage.delete(fileName: documentFile)
            DrawingStorage.delete(fileName: drawing.fileName)
            QuickNoteAttachmentStorage.delete(fileName: attachmentFile)
        }

        seedRecordsWithStoredFiles(
            project: project, photoFile: photoFile, todoPhotoFile: todoPhotoFile,
            documentFile: documentFile, drawing: drawing, attachmentFile: attachmentFile
        )

        let drafts = BusinessDraftStore.scoped(to: testStore.storeURL)
        let key = BusinessDraftStore.Key.daily(projectID: project.id)
        try drafts.save("keep until commit", key: key)
        try await testStore.flushSaveOrThrow()
        let deletion = testStore.removeProjectCascade(project.id)
        #expect(drafts.hasDraft(key))
        #expect(!testStore.projects.contains { $0.id == project.id })
        #expect(PhotoStorage.exists(fileName: photoFile))
        #expect(PhotoStorage.exists(fileName: todoPhotoFile))
        #expect(ProjectDocumentStorage.exists(fileName: documentFile))
        #expect(DrawingStorage.exists(fileName: drawing.fileName))
        #expect(QuickNoteAttachmentStorage.exists(fileName: attachmentFile))
        #expect(deletion.files.totalFileCount == 5)

        // Simulate leaving the list immediately, before the autosave delay.
        try await testStore.commitProjectDeletion(deletion)
        let persisted = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: testStore.storeURL))
        #expect(persisted.projects.isEmpty && persisted.dailyLogs.isEmpty)
        #expect(!drafts.hasDraft(key))
        #expect(!PhotoStorage.exists(fileName: photoFile))
        #expect(!PhotoStorage.exists(fileName: todoPhotoFile))
        #expect(!ProjectDocumentStorage.exists(fileName: documentFile))
        #expect(!DrawingStorage.exists(fileName: drawing.fileName))
        #expect(!QuickNoteAttachmentStorage.exists(fileName: attachmentFile))
    }

    private func seedRecordsWithStoredFiles(
        project: Project, photoFile: String, todoPhotoFile: String,
        documentFile: String, drawing: ProjectDrawing, attachmentFile: String
    ) {
        testStore.replaceProjects([project])
        testStore.replaceDailyLogs([
            DailyLog(
                date: BusinessDateValue(legacyText: "2026-05-16"),
                weather: "晴",
                content: "日志",
                workers: NumericInputSupport.quantity("2"),
                photos: [LogPhoto(fileName: photoFile)],
                projectId: project.id
            )
        ])
        testStore.replaceSiteTodos([
            SiteTodo(title: "整改", rectificationBeforePhotoFileName: todoPhotoFile, projectId: project.id)
        ])
        testStore.replaceProjectDrawings([drawing])
        testStore.replaceProjectDocuments([
            ProjectDocument(projectId: project.id, title: "票据", fileName: documentFile)
        ])
        testStore.replaceQuickNotes([
            QuickNote(
                title: "随手记",
                projectId: project.id,
                attachments: [QuickNoteAttachment(kind: .file, fileName: attachmentFile)]
            )
        ])
    }

    @Test func removeProjectCascadeCanRestoreDeletedProjectDataAndContactLinks() throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let projectA = Project(name: "A", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let projectB = Project(name: "B", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        let (material, quote, labor, log, progress) = workRecordsForCascadeRestore(project: projectA)
        let todo = SiteTodo(title: "待办", projectId: projectA.id)
        let drawing = ProjectDrawing(projectId: projectA.id, name: "图纸", fileName: "restore-drawing.pdf", fileType: "pdf")
        let financial = ProjectFinancialRecord(projectId: projectA.id, amount: NumericInputSupport.money("100"))
        let document = ProjectDocument(projectId: projectA.id, title: "资料", fileName: "restore-doc.pdf")
        let note = QuickNote(title: "随手记", projectId: projectA.id)
        let movement = ProjectWarehouseMovement(projectId: projectA.id, materialName: "水泥", unit: "袋", quantity: NumericInputSupport.quantity("1"))
        let draft = MaterialSheetDraft(title: "材料单", projectId: projectA.id)
        let sharedContact = ProjectContact(projectId: projectB.id, relatedProjectIds: [projectA.id], name: "共享联系人")
        let deletedPrimaryContact = ProjectContact(projectId: projectA.id, name: "项目联系人")
        testStore.replaceProjects([projectA, projectB])
        testStore.replaceMaterialItems([material])
        testStore.replaceQuoteItems([quote])
        testStore.replaceLaborRecords([labor])
        testStore.replaceDailyLogs([log])
        testStore.replaceProgressTasks([progress])
        testStore.replaceSiteTodos([todo])
        testStore.replaceProjectDrawings([drawing])
        testStore.replaceProjectFinancialRecords([financial])
        testStore.replaceProjectDocuments([document])
        testStore.replaceQuickNotes([note])
        testStore.replaceProjectWarehouseMovements([movement])
        testStore.replaceMaterialSheetDrafts([draft])
        testStore.replaceProjectContacts([sharedContact, deletedPrimaryContact])

        let deletion = testStore.removeProjectCascade(projectA.id)
        let prunedSharedContact = try #require(testStore.projectContacts.first { $0.id == sharedContact.id })
        #expect(!testStore.projects.contains { $0.id == projectA.id })
        #expect(!testStore.projectContacts.contains { $0.id == deletedPrimaryContact.id })
        #expect(!prunedSharedContact.relatedProjectIds.contains(projectA.id))

        testStore.restoreProjectCascade(deletion)

        #expect(testStore.projects.contains { $0.id == projectA.id })
        #expect(testStore.materialItems.contains { $0.id == material.id })
        #expect(testStore.quoteItems.contains { $0.id == quote.id })
        #expect(testStore.laborRecords.contains { $0.id == labor.id })
        #expect(testStore.dailyLogs.contains { $0.id == log.id })
        #expect(testStore.progressTasks.contains { $0.id == progress.id })
        #expect(testStore.siteTodos.contains { $0.id == todo.id })
        #expect(testStore.projectDrawings.contains { $0.id == drawing.id })
        #expect(testStore.projectFinancialRecords.contains { $0.id == financial.id })
        #expect(testStore.projectDocuments.contains { $0.id == document.id })
        #expect(testStore.quickNotes.contains { $0.id == note.id })
        #expect(testStore.projectWarehouseMovements.contains { $0.id == movement.id })
        #expect(testStore.materialSheetDrafts.contains { $0.id == draft.id })
        #expect(testStore.projectContacts.contains { $0.id == deletedPrimaryContact.id })
        let restoredSharedContact = try #require(testStore.projectContacts.first { $0.id == sharedContact.id })
        #expect(restoredSharedContact.relatedProjectIds.contains(projectA.id))
    }

    private func workRecordsForCascadeRestore(
        project: Project
    ) -> (MaterialItem, QuoteItem, LaborRecord, DailyLog, ProgressTask) {
        let material = MaterialItem(name: "水泥", quantity: NumericInputSupport.quantity("1"), unit: "袋", projectId: project.id)
        let quote = QuoteItem(
            name: "报价",
            unitPrice: NumericInputSupport.money("10"),
            quantity: NumericInputSupport.quantity("1"),
            unit: "项",
            notes: "",
            taxRate: NumericInputSupport.quantity("0"),
            discountRate: NumericInputSupport.quantity("0"),
            projectId: project.id
        )
        let labor = LaborRecord(date: BusinessDateValue(legacyText: "2026-05-16"), workers: NumericInputSupport.quantity("2"), hours: NumericInputSupport.quantity("1"), note: "", projectId: project.id)
        let log = DailyLog(date: BusinessDateValue(legacyText: "2026-05-16"), weather: "晴", content: "日志", workers: NumericInputSupport.quantity("2"), projectId: project.id)
        let progress = ProgressTask(
            projectId: project.id,
            title: "进度",
            startDate: BusinessDateValue(legacyText: "2026-05-16"),
            dueDate: BusinessDateValue(legacyText: "2026-05-20"),
            completion: 0.3,
            note: ""
        )
        return (material, quote, labor, log, progress)
    }
}

extension DataStoreTests {
    private func persistAndCheckDeletedProjects() async throws {
        try await testStore.flushSaveOrThrow()
        let removed = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: testStore.storeURL))
        #expect(removed.projects.isEmpty && removed.projectContacts.isEmpty)
    }

    @Test(arguments: [true, false])
    func consecutiveProjectDeletionsSerializeAcrossListClosures(failFirst: Bool) async throws {
        let a = Project(name: "A", location: "")
        let b = Project(name: "B", location: "")
        let contact = ProjectContact(projectId: a.id, relatedProjectIds: [b.id], name: "共同联系人")
        testStore.replaceProjects([a, b])
        testStore.replaceProjectContacts([contact])
        try await testStore.flushSaveOrThrow()
        var notice: OperationToastNotice?
        let binding = Binding(get: { notice }, set: { notice = $0 })
        let first = ProjectDeletionRequest.enqueue(store: testStore, projectID: a.id, notice: binding)
        for _ in 0..<100 where notice == nil { await Task.yield() }
        let staleUndo = try #require(notice?.action)
        #expect(testStore.projectContacts.first?.projectId == b.id)
        let manager = FileManager.default
        let original = storageDirectory.appendingPathComponent("original.json")
        if failFirst {
            try manager.moveItem(at: testStore.storeURL, to: original)
            try manager.createDirectory(at: testStore.storeURL, withIntermediateDirectories: false)
        }
        let second = ProjectDeletionRequest.enqueue(store: testStore, projectID: b.id, notice: binding)
        #expect(testStore.projects.map(\.id) == [b.id])
        first.flushPendingCommit()
        first.flushPendingCommit()
        staleUndo()
        #expect(await first.completion?.value == !failFirst)
        if failFirst {
            second.flushPendingCommit()
            second.flushPendingCommit()
            #expect(await second.completion?.value == false)
            #expect(testStore.projects.map(\.id) == [a.id, b.id])
            #expect(testStore.projectContacts.first?.projectId == a.id)
            #expect(testStore.projectContacts.first?.relatedProjectIds == [b.id])
            try manager.removeItem(at: testStore.storeURL)
            try manager.moveItem(at: original, to: testStore.storeURL)
        } else {
            for _ in 0..<100 where notice?.action == nil { await Task.yield() }
            #expect(testStore.projects.isEmpty)
            #expect(testStore.projectContacts.isEmpty)
            try await persistAndCheckDeletedProjects()
            let undoSecond = try #require(notice?.action)
            undoSecond()
            #expect(notice?.message == AppLocalization.string("正在保存…"))
            #expect(await second.completion?.value == true)
            #expect(notice?.message == AppLocalization.string("已撤销删除"))
            #expect(testStore.projects.map(\.id) == [b.id])
            #expect(testStore.projectContacts.first?.projectId == b.id)
        }
        let snapshot = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: testStore.storeURL))
        #expect(snapshot.projects.map(\.id) == (failFirst ? [a.id, b.id] : [b.id]))
        #expect(snapshot.projectContacts.map(\.id) == [contact.id])
        #expect(snapshot.projectContacts.first?.projectId == (failFirst ? a.id : b.id))
    }
}
