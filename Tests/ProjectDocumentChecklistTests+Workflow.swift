import Foundation
import Testing
import ContactsUI
import UIKit
@testable import sitekeeper

extension ProjectDocumentChecklistTests {
    @Test func acceptanceArchiveProtectsLinkedDocumentsAndSupportsExplicitDeleteUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        var project = Project(name: "Shared", location: "")
        let document = ProjectDocument(projectId: project.id, title: "Archive", fileName: "evidence.pdf")
        project.acceptanceRecords = [ProjectAcceptanceRecord(title: "Inspection", archivedDocumentID: document.id)]
        store.appendProject(project)
        store.appendProjectDocument(document)
        let movement = ProjectWarehouseMovement(projectId: project.id, movementType: .inbound,
                                                materialName: "Pipe", quantity: 1, linkedDocumentIds: [document.id])
        store.replaceProjectWarehouseMovements([movement])
        _ = ProjectWarehouseDeletionActions.execute(ids: [movement.id], deleteAttachments: true, store: store)
        #expect(store.projectDocuments.first?.id == document.id)
        var bill = ProjectFinancialRecord(projectId: project.id, amount: 10)
        bill.linkedDocumentIds = [document.id]
        store.appendProjectFinancialRecord(bill)
        _ = ProjectDetailFinanceDocumentActions.executeFinancialRecordDeletion(
            ids: [bill.id], deleteLinkedDocuments: true, store: store, documentCleanupMode: .deferred
        )
        #expect(store.projectDocuments.first?.id == document.id)
        #expect(store.projects.first?.acceptanceRecords.first?.archivedDocumentID == document.id)
        let undo = ProjectDeletionUndoSnapshot(store)
        _ = ProjectDetailFinanceDocumentActions.executeDocumentDeletion(
            ids: [document.id], store: store, documentCleanupMode: .deferred
        )
        #expect(store.projects.first?.acceptanceRecords.first?.archivedDocumentID == nil)
        undo.restore(in: store, deletedDocuments: [document.id], deletedRecords: [])
        #expect(store.projects.first?.acceptanceRecords.first?.archivedDocumentID == document.id)
    }

    @Test func drawingProtectsWarehouseDocumentAndFinancialDraftExpiresOnlyAtCommit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Shared", location: "")
        store.appendProject(project)
        let document = ProjectDocument(projectId: project.id, title: "Evidence", fileName: "evidence.pdf")
        store.appendProjectDocument(document)
        var drawing = ProjectDrawing(projectId: project.id, name: "Plan", fileName: "plan.pdf", fileType: "pdf")
        drawing.linkedDocumentIDs = [document.id]
        store.appendProjectDrawing(drawing)
        let movement = ProjectWarehouseMovement(projectId: project.id, movementType: .inbound,
                                                materialName: "Pipe", quantity: 1, linkedDocumentIds: [document.id])
        store.replaceProjectWarehouseMovements([movement])
        _ = ProjectWarehouseDeletionActions.execute(ids: [movement.id], deleteAttachments: true, store: store)
        #expect(store.projectDocuments.first?.id == document.id)
        let bill = ProjectFinancialRecord(projectId: project.id, amount: 10)
        store.appendProjectFinancialRecord(bill)
        let drafts = BusinessDraftStore.scoped(to: store.storeURL)
        let key = BusinessDraftStore.Key.financeEdit(bill.id)
        try drafts.save("keep", key: key)
        let undo = ProjectDeletionUndoSnapshot(store)
        _ = ProjectDetailFinanceDocumentActions.executeFinancialRecordDeletion(
            ids: [bill.id], deleteLinkedDocuments: false, store: store, documentCleanupMode: .deferred
        )
        undo.restore(in: store, deletedDocuments: [], deletedRecords: [bill.id])
        #expect(try drafts.load(String.self, key: key) == "keep")
        _ = ProjectDetailFinanceDocumentActions.executeFinancialRecordDeletion(
            ids: [bill.id], deleteLinkedDocuments: false, store: store, documentCleanupMode: .immediate
        )
        #expect(try drafts.load(String.self, key: key) == nil)
    }

    @Test func storedDueDateIsEditableWithoutEnablingReminder() {
        let bill = ProjectFinancialRecord(projectId: UUID(), amount: 25,
                                           dueDate: .init(legacyText: "2026-01-01"), reminderStatus: .none)
        let editor = ProjectFinancialRecordEditSheet(
            record: bill, linkedDocuments: [], linkedAttachmentCount: 0,
            onSave: { _ in }, onDelete: { _ in }, onScan: { _ in }, onManageAttachments: { _ in }
        )
        #expect(editor.hasDueDate)
        #expect(editor.dueDate == bill.dueDate)
        #expect(editor.reminderStatus == .none)
        #expect(bill.isUnsettledFinancial && !bill.hasDueReminder)
    }

    @Test func contactsKeepConflictingNotesAndOnlyCountSurvivingProjects() {
        let live = UUID(), missing = UUID()
        let first = ProjectContact(projectId: live, relatedProjectIds: [missing], name: "A", note: "first")
        let second = ProjectContact(projectId: live, name: "B", note: "second")
        let contacts = [first, second]
        #expect(ProjectContactDatabaseView.mergedNotes(contacts, primary: second) == "second\nfirst")
        #expect(ProjectContactDatabaseView.contactReceivable(contacts, totals: [live: 25], existing: [live]) == 25)
        #expect(!ProjectContactDatabaseView.contactReceivable(contacts, totals: [:], existing: [live]).isValid)
    }
}

extension ProjectDocumentChecklistTests {
    @Test func formDatesAndContractAmountKeepAbsentAndZeroDistinct() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let old = BusinessDateValue(legacyText: "2025-12-01")
        #expect(ProjectDocumentImportLedgerSettings.formDate(.empty, today: now) == .day(CalendarDay(date: now)))
        #expect(ProjectDocumentImportLedgerSettings.formDate(old, today: now) == old)
        #expect(ProjectChangeOrdersView.referenceAmount(contract: .empty, confirmed: 50).isEmpty)
        #expect(ProjectChangeOrdersView.referenceAmount(contract: 0, confirmed: 50) == 50)
        #expect(ProjectChangeOrdersView.referenceAmount(contract: 100, confirmed: 50) == 150)
    }

    @Test func customRateSurvivesUnitTradeAndProjectRoundTrip() {
        let project = UUID()
        let key = LaborRecordView.rateKey(project: project, trade: "A", unit: .hour)
        let manual = [key: "18.50"]
        #expect(manual[LaborRecordView.rateKey(project: project, trade: "B", unit: .hour)] == nil)
        #expect(manual[LaborRecordView.rateKey(project: UUID(), trade: "A", unit: .hour)] == nil)
        #expect(manual[LaborRecordView.rateKey(project: project, trade: "A", unit: .workday)] == nil)
        #expect(manual[LaborRecordView.rateKey(project: project, trade: " A ", unit: .hour)] == "18.50")
    }
}

extension ProjectDocumentChecklistTests {
    @Test func repeatedChecklistOnlyWritesMissingDocumentsAndKeepsOriginals() throws {
        let project = Project(name: "Synthetic", location: "")
        let methods = [
            ConstructionMethod(title: "A", procedureSteps: ["install"], qualityChecklist: ["verify"]),
            ConstructionMethod(title: "B")
        ]
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var files: [String] = []
        defer { DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(files) }

        func generate(_ existing: [ProjectDocument], methods selection: [ConstructionMethod]) throws -> [ProjectDocument] {
            try ProjectConstructionMethodLoopChecklistBuilder.makeGeneratedDocuments(
                from: selection, stage: .construction, project: project, tradeFilter: "All",
                allTradesToken: "All", existingDocuments: existing, now: now
            ) { data, projectID in
                let name = try ProjectDocumentStorage.saveDataOrThrow(data: data, projectId: projectID, fileExtension: "txt")
                files.append(name)
                return name
            }
        }

        let originals = try generate([], methods: methods)
        try #require(originals.count == 2)
        #expect(originals.map(\.category) == [.constructionRecord, .constructionTechnical])
        #expect(originals.map(\.fileName) == files)
        #expect(originals.allSatisfy { $0.fileType == "txt" && $0.pageCount == 1 && $0.submissionStatus == .pending })
        let bytes = try originals.map { try #require(ProjectDocumentStorage.data(for: $0.fileName)) }
        #expect(String(decoding: bytes[0], as: UTF8.self).contains("[ ] verify"))
        #expect(String(decoding: bytes[1], as: UTF8.self).contains("install"))

        let repeated = try generate(originals, methods: Array(methods.reversed()))
        #expect(repeated.isEmpty)
        #expect(files.count == 2)
        for i in originals.indices {
            let missing = try generate([originals[i]], methods: methods)
            #expect(missing.map(\.category) == [originals[1 - i].category])
        }
        #expect(files.count == 4)
        for i in originals.indices {
            #expect(ProjectDocumentStorage.data(for: originals[i].fileName) == bytes[i])
        }
    }

    @Test func checklistRollbackProtectsReferencedFileEvenWithDifferentCase() throws {
        let project = Project(name: "Synthetic", location: "")
        let content = Data("original".utf8)
        let file = try ProjectDocumentStorage.saveDataOrThrow(data: content, projectId: project.id, fileExtension: "txt")
        defer { DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles([file]) }
        let other = ProjectDocument(projectId: UUID(), title: "Existing", fileName: file.uppercased())
        var calls = 0
        do {
            _ = try ProjectConstructionMethodLoopChecklistBuilder.makeGeneratedDocuments(
                from: [], stage: .construction, project: project, tradeFilter: "All",
                allTradesToken: "All", existingDocuments: [other]
            ) { _, _ in
                calls += 1
                if calls == 2 { throw CancellationError() }
                return file
            }
            Issue.record("Expected cancellation during handover")
        } catch is CancellationError {
            #expect(calls == 2)
        }
        #expect(ProjectDocumentStorage.data(for: file) == content)
    }

    @Test func secondChecklistWriteFailureRollsBackFirstFile() throws {
        let project = Project(name: "Synthetic", location: "")
        var firstFile: String?
        defer { if let firstFile { DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles([firstFile]) } }
        do {
            _ = try ProjectConstructionMethodLoopChecklistBuilder.makeGeneratedDocuments(
                from: [], stage: .construction, project: project, tradeFilter: "All", allTradesToken: "All"
            ) { data, id in
                if firstFile != nil { throw CocoaError(.fileWriteOutOfSpace) }
                let file = try ProjectDocumentStorage.saveDataOrThrow(data: data, projectId: id, fileExtension: "txt")
                firstFile = file
                #expect(ProjectDocumentStorage.exists(fileName: file))
                return file
            }
            Issue.record("Expected second document to fail")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteOutOfSpace)
        }
        let file = try #require(firstFile)
        #expect(!ProjectDocumentStorage.exists(fileName: file))
    }
}

extension ProjectDocumentChecklistTests {
    @Test func reusedPickersSendEventsOnlyToCurrentRecipient() async {
        var events = [String]()
        let contacts = SystemContactPicker(onSelect: { _ in }, onCancel: { events.append("old") }).makeCoordinator()
        contacts.parent = SystemContactPicker(onSelect: { _ in }, onCancel: { events.append("contact") })
        contacts.contactPickerDidCancel(CNContactPickerViewController())
        for _ in 0..<100 where events.isEmpty { await Task.yield() }
        #expect(events == ["contact"])

        let images = ImagePickerView(sourceType: .photoLibrary) { _ in events.append("old") }.makeCoordinator()
        images.parent = ImagePickerView(sourceType: .photoLibrary) { _ in events.append("image") }
        images.deliver(UIImage(), source: .photoLibrary)
        images.parent = ImagePickerView(sourceType: .camera, onPickedWithTimestamp: { _, _ in
            events.append("timestamp")
        }, onPicked: { _ in events.append("old") })
        images.deliver(UIImage(), source: .camera)
        let scanner = DocumentScannerView(onSave: { _, _ in }, onCancel: { events.append("old") }).makeCoordinator()
        scanner.onCancel = { events.append("scan") }
        scanner.cancel()
        scanner.cancel()
        #expect(events == ["contact", "image", "timestamp", "scan"])
    }

    @Test func recentFilesSearchBeforeLimitAndDocumentFiltersAreReversible() throws {
        let files = (0..<13).map { (index: Int) -> ProjectFileItem in
            let date = Date(timeIntervalSince1970: TimeInterval(index / 2))
            let path = URL(fileURLWithPath: "/tmp/test-\(index).pdf")
            return ProjectFileItem(
                id: String(index), title: index == 0 ? "Old Invoice" : "Invoice", subtitle: "PDF", fileType: "pdf",
                url: path, exists: index != 1, size: 10, category: .documents,
                systemImage: "doc", thumbnailToken: nil, sortDate: date, documentStatus: nil
            )
        }
        let recent = ProjectFileItem.recent(files + [files[12]], health: .all, keyword: "invoice")
        #expect(recent.count == 8)
        #expect(Set(recent.map(\.id)).count == 8)
        #expect(ProjectFileItem.recent(Array(files.reversed()), health: .all, keyword: "invoice").map(\.id) == recent.map(\.id))
        #expect(ProjectFileItem.recent(files, health: .all, keyword: "Old").map(\.id) == ["0"])
        #expect(ProjectFileItem.recent(files, health: .missing, keyword: "Invoice").map(\.id) == ["1"])

        var receipt = ProjectDocument(projectId: UUID(), title: "A", fileName: "a.pdf")
        receipt.category = .invoice
        receipt.amount = 100
        receipt.createdAt = BusinessDateValue(legacyText: "2026-05-17 23:59")
        var linked = ProjectDocument(projectId: receipt.projectId, title: "B", fileName: "b.pdf")
        linked.linkedFinancialRecordId = UUID()
        let documents = [receipt, linked]
        let day = try #require(Formatters.parseDateOrDateTime(receipt.createdAt))
        let selection = ProjectDocumentsView.filtered(
            documents, category: .invoice, relation: .unlinked, dates: (day, day.addingTimeInterval(-86400)),
            minAmount: "100", maxAmount: "100"
        )
        #expect(selection.map(\.id) == [receipt.id])
        let reset = ProjectDocumentsView.filtered(
            documents, category: .all, relation: .all, dates: nil, minAmount: "", maxAmount: ""
        )
        #expect(reset.map(\.id) == documents.map(\.id))
    }
}
