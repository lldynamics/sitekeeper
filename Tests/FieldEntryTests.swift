import Foundation
import Testing
import UIKit
import SwiftUI
import PDFKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct FieldEntryTests {
    private enum Failure: Error { case injected }

    private func storage() async throws -> (BusinessDraftStore, DataStore, Project) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("entry-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let project = Project(name: "合成工程", location: "", status: .active)
        try store.createProject(project)
        return (BusinessDraftStore(root: directory), store, project)
    }

    @Test func currentProjectRequiresUnambiguousActiveSelection() {
        let a = Project(name: "A", location: "", status: .active)
        let b = Project(name: "B", location: "", status: .paused)
        let c = Project(name: "C", location: "", status: .archived)
        let all = [a, b, c]
        #expect(EntryProjectContext.resolve(all, selected: b.id.uuidString)?.id == b.id)
        #expect(EntryProjectContext.resolve(all, selected: c.id.uuidString) == nil)
        #expect(EntryProjectContext.resolve(all, selected: "invalid") == nil)
        #expect(EntryProjectContext.resolve([b, c], selected: "")?.id == b.id)
        #expect(EntryProjectContext.resolve(all, selected: b.id.uuidString, explicit: a.id)?.id == a.id)
        #expect(EntryProjectContext.resolve(all, selected: b.id.uuidString, explicit: UUID()) == nil)
    }

    @Test func attendanceScopeAndFractionalDays() throws {
        let project = UUID(), other = UUID()
        let day = AttendanceDay(team: "甲", date: Date(), filter: project, rate: "280")
        #expect(day.newRecord(duration: "0", price: "", projectID: project) == nil)
        #expect(day.newRecord(duration: "1", price: "-1", projectID: project) == nil)
        #expect(day.newRecord(duration: "1", price: "10", projectID: other) == nil)
        for quantity in ["0.5", "1", "1.5", "0.75"] {
            var record = try #require(day.newRecord(duration: quantity, price: "280", projectID: project))
            #expect(day.matches(record))
            #expect(record.workloadUnit == .workday)
            #expect(record.hours == NumericInputSupport.quantity(quantity))
            #expect(AttendanceDay.displayWorkload(record.totalWorkload.calculationValue) == quantity)
            record.workloadUnit = .hour
            #expect(day.matches(record))
            record.projectId = other
            #expect(!day.matches(record))
            record.projectId = project
            record.date = .day(CalendarDay(date: day.date.addingTimeInterval(172_800)))
            #expect(!day.matches(record))
        }
    }

    @Test func quickRowsSurviveFailedSaveAndDoNotCrossProjectsOrUnits() async throws {
        let (drafts, store, project) = try await storage()
        defer { try? drafts.removeAll() }
        var draft = QuickEntryDraft(kind: .labor, projectID: project.id)
        #expect(!draft.isValid)
        draft.lines = [
            QuickLaborLine(workType: "电工", workers: "2", duration: "0.5", unitRate: "360"),
            QuickLaborLine(workType: "木工", workers: "1", duration: "", unitRate: "240")
        ]
        #expect(!draft.isValid)
        draft.lines[1].duration = "1.5"
        #expect(draft.isValid)
        try drafts.save(draft, key: draft.key)
        #expect(try drafts.load(QuickEntryDraft.self, key: .quick(.labor, projectID: UUID())) == nil)
        #expect(try drafts.load(QuickEntryDraft.self, key: .quick(.material, projectID: project.id)) == nil)
        do {
            try await draft.commit(to: store, drafts: drafts) { throw Failure.injected }
            Issue.record("Injected failure was ignored")
        } catch Failure.injected {}
        #expect(store.laborRecords.isEmpty)
        #expect(try drafts.load(QuickEntryDraft.self, key: draft.key) == draft)
        try await draft.commit(to: store, drafts: drafts)
        #expect(store.laborRecords.map(\.id) == draft.lines.map(\.id))
        #expect(store.laborRecords.allSatisfy { $0.workloadUnit == .workday && $0.projectId == project.id })
        #expect(ReportBuilder.laborLineTotal(store.laborRecords[0]) == NumericInputSupport.money("360"))
        #expect(try drafts.load(QuickEntryDraft.self, key: draft.key) == nil)
        await #expect(throws: (any Error).self) { try await draft.commit(to: store, drafts: drafts) }
        let suite = "test-rates-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        let daily = LaborRateMemory(projectID: project.id, unit: .workday, preferences: preferences)
        let hourly = LaborRateMemory(projectID: project.id, unit: .hour, preferences: preferences)
        daily.save(workType: "电工", rate: "360")
        #expect(hourly.rate(for: "电工") == nil)
        hourly.save(workType: "电工", rate: "45")
        #expect(daily.rate(for: "电工") == "360")
        #expect(hourly.rate(for: "电工") == "45")
        daily.save(workType: "木工", rate: "410")
        #expect(daily.updatedRate("360", from: "电工", to: "木") == "")
        #expect(daily.updatedRate("", from: "木", to: "木工") == "410")
        #expect(daily.updatedRate("360", from: "电工", to: "木工") == "410")
        #expect(daily.updatedRate("380", from: "电工", to: "木工") == "380")
    }

    @Test func itemsValidateRequiredFieldsAndUseIndependentDrafts() async throws {
        let (drafts, store, project) = try await storage()
        defer { try? drafts.removeAll() }
        for kind in [QuickEntryKind.material, .quote] {
            var draft = QuickEntryDraft(kind: kind, projectID: project.id)
            draft.name = "电线"
            draft.quantity = "12"
            #expect(!draft.isValid)
            draft.unit = "m"
            #expect(draft.isValid == (kind == .material))
            draft.unitPrice = "-1"
            #expect(!draft.isValid)
            draft.unitPrice = "3.2"
            try drafts.save(draft, key: draft.key)
            try await draft.commit(to: store, drafts: drafts)
            #expect(draft.hasSavedRecords(in: store))
        }
        #expect(store.materialItems.count == 1)
        #expect(store.quoteItems.count == 1)
    }

    @Test func scannedPDFAndImportedImageAttachOnceWithRollbackAndEdit() async throws {
        let (drafts, store, project) = try await storage()
        defer {
            DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(store.projectDocuments.map(\.fileName))
            try? drafts.removeAll()
        }
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 240, height: 320)).pdfData { context in
            for page in 1...2 {
                context.beginPage()
                ("Receipt \(page)" as NSString).draw(at: CGPoint(x: 12, y: 12), withAttributes: nil)
            }
        }
        let key = BusinessDraftStore.Key.finance(projectID: project.id)
        let record = ProjectFinancialRecord(projectId: project.id, direction: .expense, category: .material,
                                            amount: NumericInputSupport.money("120"))
        let receipt = try await drafts.stageReceipt(.scan(pdf), key: key)
        #expect(receipt.archive && receipt.pageCount == 2 && receipt.bytes == pdf.count)
        try drafts.save(receipt, key: key)
        let url = try drafts.receiptURL(receipt, key: key)
        do {
            _ = try await drafts.commitWithReceipt(record, original: receipt, in: store) { throw Failure.injected }
            Issue.record("Expected failed flush")
        } catch Failure.injected {}
        #expect(store.projectDocuments.isEmpty && store.projectFinancialRecords.isEmpty)
        #expect(try Data(contentsOf: url) == pdf)
        #expect(try drafts.load(DraftReceipt.self, key: key) == receipt)
        let saved = try await drafts.commitWithReceipt(record, original: receipt, in: store)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let document = try #require(store.projectDocuments.first)
        #expect(saved.linkedDocumentIds == [document.id])
        #expect(document.linkedFinancialRecordId == saved.id && document.projectId == project.id)
        #expect(document.pageCount == 2 && ProjectDocumentStorage.data(for: document.fileName) == pdf)
        #expect(ProjectFinancialMetrics.missingReceiptRecords([record], documents: []).count == 1)
        #expect(ProjectFinancialMetrics.missingReceiptRecords([saved], documents: [document]).isEmpty)
        await #expect(throws: (any Error).self) { _ = try await drafts.commitWithReceipt(record, original: receipt, in: store) }
        try await verifyImportedReceiptEdit(drafts: drafts, store: store, saved: saved, document: document)
    }

    private func verifyImportedReceiptEdit(drafts: BusinessDraftStore, store: DataStore, saved: ProjectFinancialRecord, document: ProjectDocument) async throws {
        let editKey = BusinessDraftStore.Key.financeEdit(saved.id)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).pngData { _ in }
        let input = drafts.root.appendingPathComponent("synthetic.png")
        try image.write(to: input)
        let imported = try await drafts.stageReceipt(.file(input), key: editKey)
        try Data().write(to: input)
        #expect(imported.pageCount == 1)
        let base = try #require(BusinessDraftStore.fingerprint(saved))
        var edited = saved
        edited.note = "已核对"
        await #expect(throws: (any Error).self) {
            _ = try await drafts.commitWithReceipt(edited, original: imported, editingBase: Data(), in: store)
        }
        #expect(store.projectDocuments.count == 1)
        let final = try await drafts.commitWithReceipt(edited, original: imported, editingBase: base, in: store)
        #expect(final.linkedDocumentIds == [document.id, imported.id])
        let imageFile = try #require(store.projectDocuments.first { $0.id == imported.id })
        #expect(ProjectDocumentStorage.data(for: imageFile.fileName) == image)
        let restarted = DataStore(storageDirectory: drafts.root)
        await restarted.awaitInitialLoad()
        #expect(restarted.projectFinancialRecords.first?.linkedDocumentIds == final.linkedDocumentIds)
        #expect(restarted.projectDocuments.count == 2)
    }

    @Test func badReceiptCannotReplaceDraftAndOptOutClearsUnarchivedOriginal() async throws {
        let (drafts, store, project) = try await storage()
        defer { try? drafts.removeAll() }
        let key = BusinessDraftStore.Key.finance(projectID: project.id)
        await #expect(throws: (any Error).self) { _ = try await drafts.stageReceipt(.scan(Data([0, 1])), key: key) }
        let input = drafts.root.appendingPathComponent("zero.png")
        let data = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).pngData { _ in }
        try data.write(to: input)
        var staged = try await drafts.stageReceipt(.file(input), key: key)
        staged.archive = false
        let url = try drafts.receiptURL(staged, key: key)
        let record = ProjectFinancialRecord(projectId: project.id, amount: NumericInputSupport.money("12"))
        try drafts.save(staged, key: key)
        try await drafts.commitNewFinancialRecord(record, in: store)
        #expect(store.projectDocuments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

extension FieldEntryTests {
    @Test func switchingProjectsNeverMovesEvidenceOrOverwritesAnotherDraft() async throws {
        let (drafts, _, project) = try await storage()
        defer { try? drafts.removeAll() }
        let other = UUID()
        let id = UUID()
        let source = UUID()
        var log = DailyLogComposerState(initialProjectId: project.id, initialContent: "A")
        let bytes = Data([0, 1, 2])
        log.photoDrafts = [PhotoDraft(id: id, data: bytes, note: "", tag: .general, sourcePhotoID: source)]
        let key = BusinessDraftStore.Key.daily(projectID: project.id)
        try drafts.savePhoto(bytes, id: id, key: key)
        let recordID = UUID()
        try drafts.save(DailyLogFormDraft(composer: log, recordID: recordID), key: key)
        let blank = try drafts.dailyEntry(projectID: other)
        #expect(!blank.composer.hasDraftContent && blank.composer.projectId == other)
        let copied = try drafts.dailyEntry(projectID: other, copying: log)
        #expect(copied.recordID != recordID && copied.composer.projectId == other)
        #expect(copied.composer.photoDrafts.first?.data == bytes)
        #expect(copied.composer.photoDrafts.first?.sourcePhotoID == nil && copied.composer.appliedSeedSourceIDs.isEmpty)
        let otherKey = BusinessDraftStore.Key.daily(projectID: other)
        var independent = blank.composer
        independent.content = "B"
        try drafts.save(DailyLogFormDraft(composer: independent, recordID: blank.recordID), key: otherKey)
        #expect(throws: (any Error).self) { try drafts.dailyEntry(projectID: other, copying: log) }
        #expect(try drafts.dailyEntry(projectID: other).composer.content == "B")
        #expect(try drafts.dailyEntry(projectID: project.id).composer.photoDrafts.first?.sourcePhotoID == source)

        let todoKey = BusinessDraftStore.Key.todo(projectID: project.id)
        let todo = SiteTodoFormDraft(record: SiteTodo(title: "A", projectId: project.id),
                                     beforePhotoID: id, afterPhotoSourceID: source)
        try drafts.savePhoto(bytes, id: id, key: todoKey)
        try drafts.save(todo, key: todoKey)
        let second = try drafts.todoEntry(projectID: other)
        #expect(!second.hasEntryContent && second.record.projectId == other)
        #expect(second.beforePhotoID == nil && second.afterPhotoSourceID == nil)
        let copiedTodo = try drafts.todoEntry(projectID: other, copying: todo)
        #expect(copiedTodo.record.id != todo.record.id && copiedTodo.beforePhotoID == id)
        #expect(copiedTodo.afterPhotoSourceID == nil)
        try drafts.save(second, key: .todo(projectID: other))
        #expect(throws: (any Error).self) { try drafts.todoEntry(projectID: other, copying: todo) }
        #expect(try drafts.todoEntry(projectID: project.id) == todo)
        #expect(try drafts.photo(id: id, key: todoKey) == bytes)
    }
}

extension FieldEntryTests {
    @Test func importedPDFRemainsReadableForRecognitionAfterProviderAndFormClose() async throws {
        let (drafts, store, project) = try await storage()
        defer {
            DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(store.projectDocuments.map(\.fileName))
            try? drafts.removeAll()
        }
        let bytes = recognitionPDF()
        let input = drafts.root.appendingPathComponent("synthetic.PDF")
        try bytes.write(to: input)
        let key = BusinessDraftStore.Key.finance(projectID: project.id)
        let item = try await drafts.stageReceipt(.file(input), key: key)
        try Data().write(to: input)
        let draft = FinancialFormDraft(recordID: UUID(), date: .today(), direction: .expense, category: .material,
                                       amount: "", counterparty: "", invoiceNumber: "", status: .active,
                                       hasDueDate: false, dueDateText: "", reminderStatus: .none,
                                       note: "synthetic", scanAfterSave: false, receipt: item)
        try drafts.save(draft, key: key)
        let reopened = BusinessDraftStore(root: drafts.root)
        let recovered = try #require(try reopened.load(FinancialFormDraft.self, key: key))
        let original = try #require(recovered.receipt)
        #expect(original == item && original.archive && !recovered.scanAfterSave)
        let url = try reopened.receiptURL(original, key: key)
        #expect(try Data(contentsOf: url) == bytes)
        let parsed = try await ReceiptOCRService.recognize(from: url)
        #expect(parsed.amount == "1280.00")
        #expect(parsed.date == "2026-03-15")
        let record = ProjectFinancialRecord(id: recovered.recordID, projectId: project.id, direction: recovered.direction,
                                            category: recovered.category, amount: NumericInputSupport.money(try #require(parsed.amount)))
        try Data().write(to: url)
        await #expect(throws: (any Error).self) {
            _ = try await reopened.commitWithReceipt(record, original: original, in: store)
        }
        #expect(store.projectDocuments.isEmpty && store.projectFinancialRecords.isEmpty && reopened.hasDraft(key))
        var changed = bytes
        changed[changed.count / 2] ^= 1
        try changed.write(to: url)
        await #expect(throws: (any Error).self) {
            _ = try await reopened.commitWithReceipt(record, original: original, in: store)
        }
        #expect(store.projectDocuments.isEmpty && store.projectFinancialRecords.isEmpty && reopened.hasDraft(key))
        try bytes.write(to: url)
        let saved = try await reopened.commitWithReceipt(record, original: original, in: store)
        let document = try #require(store.projectDocuments.first)
        #expect(saved.linkedDocumentIds == [original.id])
        #expect(document.amount == saved.amount && document.linkedFinancialRecordId == recovered.recordID)
        #expect(ProjectDocumentStorage.data(for: document.fileName) == bytes)
        #expect(!reopened.hasDraft(key))
    }

    private func recognitionPDF() -> Data {
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 540, height: 300)).pdfData { context in
            context.beginPage()
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.black]
            ("2026-03-15" as NSString).draw(at: CGPoint(x: 52, y: 60), withAttributes: attributes)
            ("价税合计：¥1280.00" as NSString).draw(at: CGPoint(x: 52, y: 140), withAttributes: attributes)
        }
    }
}

extension FieldEntryTests {
    @Test func dashboardCompletionRestoresOneRowAndNeverUndoesNewerWork() async throws {
        let (drafts, store, _) = try await storage()
        defer { try? drafts.removeAll() }
        let cache = DashboardSummaryCache()
        func dashboard() -> DashboardSummaryModel {
            cache.value(revision: DashboardSummaryRevision(projectStore: store.projectStore, financeStore: store.financeStore)) {
                DashboardSummaryInput(projectStore: store.projectStore, financeStore: store.financeStore)
            }
        }
        let todo = SiteTodo(title: "复核灯位", note: "核对图纸")
        store.appendSiteTodo(todo)
        #expect(dashboard().todayTodos.map(\.id) == [todo.id])
        let change = try #require(DashboardTodoChange(todo))
        #expect(change.apply(to: store))
        #expect(dashboard().openTodos.isEmpty)
        try await store.flushSaveOrThrow()
        #expect(change.undo(in: store))
        #expect(dashboard().todayTodos.map(\.id) == [todo.id])
        #expect(!change.undo(in: store))
        try await store.flushSaveOrThrow()
        let reopened = DataStore(storageDirectory: drafts.root)
        await reopened.awaitInitialLoad()
        let restored = try #require(reopened.siteTodos.first)
        #expect(!restored.isDone && restored.completedAt == nil && restored.note == todo.note)
        #expect(reopened.siteTodos.count == 1)

        #expect(change.apply(to: store))
        var newer = change.updated
        newer.note = "已复核另一层"
        #expect(store.updateSiteTodo(newer))
        #expect(!change.undo(in: store))
        #expect(store.siteTodos.first?.note == newer.note)
        #expect(!change.apply(to: store))
        try await store.flushSaveOrThrow()
    }

    @Test func dashboardSubmitsReviewWithoutApprovingIt() async throws {
        let (drafts, store, project) = try await storage()
        defer { try? drafts.removeAll() }
        let todo = SiteTodo(title: "现场整改", review: SiteTodoReview(), projectId: project.id)
        store.appendSiteTodo(todo)
        let submit = try #require(DashboardTodoChange(todo))
        #expect(submit.apply(to: store))
        let pending = try #require(store.siteTodos.first)
        #expect(pending.review?.status == .awaitingReview && !pending.isDone)
        #expect(DashboardTodoChange(pending) == nil)
        #expect(submit.undo(in: store))
        #expect(store.siteTodos.first?.review?.status == .rectifying)
        try await store.flushSaveOrThrow()
    }
}
