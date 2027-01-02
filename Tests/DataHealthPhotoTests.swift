import Testing
import Foundation
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DataHealthPhotoTests {
    @Test func repairingMissingSuccessorIsIdempotentAndPreservesVoidedDocuments() {
        var document = ProjectDocument(projectId: UUID(), title: "Fixture", fileName: "old.pdf")
        let successor = UUID()
        document.replacedByDocumentId = successor
        document.versionState = .superseded
        document.repairMissingSuccessor(validDocumentIDs: [successor])
        #expect(document.versionState == .superseded && document.replacedByDocumentId == successor)
        for _ in 0..<2 {
            document.repairMissingSuccessor(validDocumentIDs: [])
            #expect(document.versionState == .current && document.replacedByDocumentId == nil)
        }
        document.versionState = .voided
        document.replacedByDocumentId = successor
        document.repairMissingSuccessor(validDocumentIDs: [])
        #expect(document.versionState == .voided && document.replacedByDocumentId == nil)
    }

    @Test func missingDrawingIsCountedAndCanBeRestoredWithoutRemovingTheRecord() {
        let project = Project(name: "Example", location: "")
        let drawing = ProjectDrawing(projectId: project.id, name: "Plan", fileName: "plan.dxf", fileType: "dxf")
        var input = DataHealthScanInput()
        input.projects = [project]
        input.projectDrawings = [drawing]
        var storage = DataHealthScanStorage()
        storage.drawingExists = { _ in false }
        let missing = DataHealthScanner.scan(input: input, reason: .manual, includeSupplementalMetrics: false, storage: storage)
        #expect(missing.fileSnapshot.missingDrawingFileNames == ["plan.dxf"])
        #expect(missing.missingDrawingFiles == 1)
        #expect(missing.storageIssueEntries.isEmpty)
        storage.drawingExists = { _ in true }
        let restored = DataHealthScanner.scan(input: input, reason: .manual, includeSupplementalMetrics: false, storage: storage)
        #expect(restored.missingDrawingFiles == 0)
        #expect(missing.totalIssues == restored.totalIssues + 1)
    }

    // 待办整改照片缺失检测
    @Test func missingRectificationPhotosAreDetected() throws {
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: true)

        let pid = UUID()
        let project = Project(id: pid, name: "test project", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        store.appendProject(project)

        // 创建一个有待办但没有实际照片文件的待办
        var todo = SiteTodo(title: "整改检查", priority: .high, issueType: .safety, projectId: pid)
        todo.rectificationBeforePhotoFileName = "nonexistent_before.jpg"
        todo.rectificationAfterPhotoFileName = "nonexistent_after.jpg"
        store.appendSiteTodo(todo)

        // 验证缺失检测逻辑
        let logPhotoNames = store.dailyLogs.flatMap(\.allPhotoFileNames)
        let todoPhotoNames = store.siteTodos.flatMap { [$0.rectificationBeforePhotoFileName, $0.rectificationAfterPhotoFileName] }.compactMap { $0 }
        let allNames = logPhotoNames + todoPhotoNames

        let missing = allNames.filter { !PhotoStorage.exists(fileName: $0) }
        #expect(missing.contains("nonexistent_before.jpg"))
        #expect(missing.contains("nonexistent_after.jpg"))
    }

    // 修复后照片引用被清空
    @Test func repairClearsMissingRectificationPhotoReferences() throws {
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: true)

        let pid = UUID()
        let project = Project(id: pid, name: "repair test", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        store.appendProject(project)

        var todo = SiteTodo(title: "安全整改", priority: .high, issueType: .safety, projectId: pid)
        todo.rectificationBeforePhotoFileName = "ghost_photo.jpg"
        store.appendSiteTodo(todo)

        // 模拟修复：清除缺失的照片引用
        var repairedTodos = store.siteTodos
        for index in repairedTodos.indices {
            if let fileName = repairedTodos[index].rectificationBeforePhotoFileName,
               !PhotoStorage.exists(fileName: fileName) {
                repairedTodos[index].rectificationBeforePhotoFileName = nil
            }
            if let fileName = repairedTodos[index].rectificationAfterPhotoFileName,
               !PhotoStorage.exists(fileName: fileName) {
                repairedTodos[index].rectificationAfterPhotoFileName = nil
            }
        }
        store.replaceSiteTodos(repairedTodos)

        #expect(store.siteTodos[0].rectificationBeforePhotoFileName == nil)
    }

    // 日志 + 待办照片统一收集
    @Test func combinedPhotoNamesIncludesRectificationPhotos() throws {
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: true)

        let pid = UUID()
        let project = Project(id: pid, name: "combined test", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        store.appendProject(project)

        var todo = SiteTodo(title: "整改项", priority: .medium, issueType: .quality, projectId: pid)
        todo.rectificationBeforePhotoFileName = "rect_before_combined.jpg"
        store.appendSiteTodo(todo)

        let logPhotos = store.dailyLogs.flatMap(\.allPhotoFileNames)
        let todoPhotos = store.siteTodos.compactMap(\.rectificationBeforePhotoFileName) + store.siteTodos.compactMap(\.rectificationAfterPhotoFileName)
        let combined = Set(logPhotos + todoPhotos)

        #expect(combined.contains("rect_before_combined.jpg"))
        #expect(!combined.contains("rect_after_combined.jpg")) // 没有设置 after
    }

    @Test func scannerSummarizesTriggeredHealthIssues() {
        let input = scanInputWithBrokenReferences()
        var storage = DataHealthScanStorage()
        storage.photoExists = { _ in false }
        storage.projectDocumentExists = { _ in false }
        storage.quickNoteAttachmentExists = { _ in true }
        storage.orphanPhotoFileNames = { _, _, _ in ["orphan-photo.jpg"] }
        storage.orphanDrawingFileNames = { _ in [] }
        storage.orphanProjectDocumentFileNames = { _ in [] }
        storage.orphanQuickNoteAttachmentFileNames = { _, _ in [] }

        let summary = DataHealthScanner.scan(
            input: input,
            reason: .dataChanged,
            scannedAt: Date(timeIntervalSince1970: 1_800_000_000),
            storage: storage
        )

        #expect(summary.reason == .dataChanged)
        #expect(summary.missingPhotoFiles == 2)
        #expect(summary.missingDocumentFiles == 1)
        #expect(summary.orphanPhotoFiles == 1)
        #expect(summary.orphanAttachmentMappings == 1)
        #expect(summary.orphanWarehouseAttachmentMappings == 1)
        #expect(summary.danglingDocumentLinks == 1)
        #expect(summary.invalidProjectRefs == 4)
        #expect(summary.storageIssues == 1)
        #expect(summary.totalIssues == 12)
        #expect(summary.hasIssues)
    }

    private func scanInputWithBrokenReferences() -> DataHealthScanInput {
        let validProjectId = UUID()
        let invalidProjectId = UUID()
        let missingDocumentId = UUID()
        let missingFinancialRecordId = UUID()
        let document = ProjectDocument(
            projectId: validProjectId,
            title: "Receipt",
            fileName: "missing-receipt.pdf",
            linkedFinancialRecordId: missingFinancialRecordId
        )
        let financialRecord = ProjectFinancialRecord(
            projectId: validProjectId,
            linkedDocumentIds: [missingDocumentId]
        )
        let log = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-21"),
            weather: "",
            content: "",
            workers: NumericInputSupport.quantity(""),
            photoFileName: "missing-log.jpg",
            projectId: invalidProjectId
        )
        let todo = SiteTodo(
            title: "Fix",
            rectificationBeforePhotoFileName: "missing-before.jpg",
            projectId: invalidProjectId
        )
        let material = MaterialItem(
            name: "Cement",
            quantity: NumericInputSupport.quantity("1"),
            unit: "bag",
            projectId: invalidProjectId
        )
        let warehouseMovement = ProjectWarehouseMovement(
            projectId: invalidProjectId,
            linkedDocumentIds: [missingDocumentId]
        )
        return DataHealthScanInput(
            projects: [Project(id: validProjectId, name: "Project", location: "")],
            dailyLogs: [log],
            siteTodos: [todo],
            projectDocuments: [document],
            projectFinancialRecords: [financialRecord],
            projectWarehouseMovements: [warehouseMovement],
            materialItems: [material],
            storageIssues: ["photo.save_failed"]
        )
    }

    @Test func scannerHandlesDuplicateDocumentAndFinancialIDsWithoutCrashing() {
        let projectId = UUID()
        let sharedDocId = UUID()
        let sharedFinanceId = UUID()
        let doc1 = ProjectDocument(id: sharedDocId, projectId: projectId, title: "Doc 1", fileName: "a.pdf", linkedFinancialRecordId: sharedFinanceId)
        let doc2 = ProjectDocument(id: sharedDocId, projectId: projectId, title: "Doc 2", fileName: "b.pdf", linkedFinancialRecordId: sharedFinanceId)
        let fin1 = ProjectFinancialRecord(id: sharedFinanceId, projectId: projectId, linkedDocumentIds: [sharedDocId])
        let fin2 = ProjectFinancialRecord(id: sharedFinanceId, projectId: projectId, linkedDocumentIds: [sharedDocId])
        let input = DataHealthScanInput(
            projects: [Project(id: projectId, name: "Project", location: "")],
            projectDocuments: [doc1, doc2],
            projectFinancialRecords: [fin1, fin2]
        )
        var storage = DataHealthScanStorage()
        storage.projectDocumentExists = { _ in true }
        storage.orphanPhotoFileNames = { _, _, _ in [] }
        storage.orphanDrawingFileNames = { _ in [] }
        storage.orphanProjectDocumentFileNames = { _ in [] }
        storage.orphanQuickNoteAttachmentFileNames = { _, _ in [] }

        let summary = DataHealthScanner.scan(
            input: input,
            reason: .dataChanged,
            includeSupplementalMetrics: false,
            storage: storage
        )
        #expect(summary.orphanAttachmentMappings == 0)
        #expect(summary.danglingDocumentLinks == 0)
    }
}

extension DataHealthPhotoTests {
    @Test func scannerChecksAcceptancePhotosAndArchivesInTheirOwnProject() {
        let other = Project(name: "Other", location: "")
        let foreign = ProjectDocument(projectId: other.id, title: "Foreign", fileName: "foreign.pdf")
        var project = Project(name: "Acceptance", location: "")
        let local = ProjectDocument(projectId: project.id, title: "Local", fileName: "local.pdf")
        project.acceptanceRecords = [
            ProjectAcceptanceRecord(title: "Missing", photoFileNames: ["missing.jpg", "shared.jpg"], archivedDocumentID: UUID()),
            ProjectAcceptanceRecord(title: "Foreign", photoFileNames: ["only.jpg"], archivedDocumentID: foreign.id),
            ProjectAcceptanceRecord(title: "Valid", archivedDocumentID: local.id)
        ]
        let todo = SiteTodo(title: "Shared", rectificationBeforePhotoFileName: "shared.jpg", projectId: project.id)
        let input = DataHealthScanInput(projects: [project, other], siteTodos: [todo], projectDocuments: [local, foreign])
        var storage = DataHealthScanStorage()
        storage.photoExists = { $0 != "missing.jpg" }
        storage.photoFileSize = { $0 == "missing.jpg" ? 0 : 42 }
        storage.projectDocumentExists = { _ in true }
        storage.orphanPhotoFileNames = { logs, todos, projects in
            let references = PhotoStorage.referencedFileNames(logs: logs, todos: todos, projects: projects)
            return ["ONLY.JPG", "shared.jpg", "free.jpg"].excludingFileAliases(in: references)
        }
        storage.cloudBackupBytes = { 0 }
        let summary = DataHealthScanner.scan(input: input, reason: .manual, storage: storage)
        #expect(summary.fileSnapshot.missingPhotoFileNames == ["missing.jpg"])
        #expect(summary.fileSnapshot.orphanPhotoFileNames == ["free.jpg"])
        #expect(summary.storageUsage?.photoStorageBytes == 84)
        #expect(summary.invalidProjectRefs == 2)
    }

    @Test func pendingDraftAndLiveAliasesProtectDelayedPhotoDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let drafts = BusinessDraftStore.scoped(to: store.storeURL)
        let id = UUID()
        let key = BusinessDraftStore.Key.todo(projectID: nil)
        let name = id.uuidString.lowercased() + ".jpg"
        try drafts.registerPhotoAttempt(id: id, count: 1, key: key)
        let input = DataHealthScanInput(store: store)
        var storage = DataHealthScanStorage()
        storage.orphanPhotoFileNames = { _, _, _ in [name, "free.jpg"] }
        let summary = DataHealthScanner.scan(input: input, reason: .manual, includeSupplementalMetrics: false, storage: storage)
        #expect(summary.fileSnapshot.orphanPhotoFileNames == ["free.jpg"])
        #expect(store.unreferencedPhotos([name]).isEmpty)
        try drafts.discard(key: key)
        #expect(store.unreferencedPhotos([name]) == [name])
        var todo = SiteTodo(title: "Late reference")
        todo.rectificationAfterPhotoFileName = name.uppercased()
        store.appendSiteTodo(todo)
        #expect(store.unreferencedPhotos([name]).isEmpty)
        let attachment = QuickNoteAttachment(kind: .video, fileName: "Shared.mov")
        let alias = QuickNoteAttachment(kind: .video, fileName: "SHARED.MOV")
        #expect(store.unusedNoteAttachments([attachment], drafts: [alias]).isEmpty)
        store.insertQuickNoteAtTop(QuickNote(attachments: [alias]))
        #expect(store.unusedNoteAttachments([attachment], drafts: []).isEmpty)
    }
}
