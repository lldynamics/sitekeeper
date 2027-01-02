import Testing
import Foundation
import UIKit
@testable import sitekeeper

extension DataStoreTests {
    @Test func deletingAndRestoringLinksPreservesUnrelatedDocumentAndDrawingEdits() throws {
        let project = Project(name: "Sample", location: "")
        testStore.appendProject(project)
        let method = ConstructionMethod(title: "Method")
        testStore.upsertConstructionMethod(method)
        var document = ProjectDocument(projectId: project.id, title: "Doc", fileName: "doc.pdf",
                                       linkedConstructionMethodIDs: [method.id])
        testStore.appendProjectDocument(document)
        let removed = testStore.removeConstructionMethods(ids: [method.id])
        document = try #require(testStore.projectDocuments.first)
        #expect(document.linkedConstructionMethodIDs.isEmpty)
        document.title = "Edited"
        testStore.replaceProjectDocuments([document])
        testStore.restoreConstructionMethods(from: removed)
        #expect(testStore.projectDocuments.first?.linkedConstructionMethodIDs == [method.id])
        #expect(testStore.projectDocuments.first?.title == "Edited")

        let todo = SiteTodo(title: "Issue", projectId: project.id)
        testStore.appendSiteTodo(todo)
        let pin = PDFBlueprintIssuePin(pageIndex: 0, point: .init(x: 0.3, y: 0.4), todoID: todo.id)
        var drawing = ProjectDrawing(projectId: project.id, name: "Test", fileName: "drawing.pdf", fileType: "pdf")
        drawing.pdfWorkspace = PDFBlueprintWorkspace(issuePins: [pin])
        testStore.appendProjectDrawing(drawing)
        let deletion = testStore.removeSiteTodos(ids: [todo.id])
        #expect(testStore.projectDrawings.first?.pdfWorkspace?.issuePins.isEmpty == true)
        testStore.restoreSiteTodos(from: deletion)
        #expect(testStore.projectDrawings.first?.pdfWorkspace?.issuePins == [pin])
    }

    @Test func financialUndoReattachesLaborAndDocumentsWithoutReplacingConcurrentChanges() throws {
        let project = Project(name: "Sample", location: "")
        testStore.appendProject(project)
        let expense = ProjectFinancialRecord(projectId: project.id, amount: 100)
        testStore.appendProjectFinancialRecord(expense)
        testStore.appendProjectDocument(ProjectDocument(projectId: project.id, title: "Test", fileName: "labor.pdf",
                                                        linkedFinancialRecordId: expense.id))
        testStore.appendLaborRecord(LaborRecord(date: .today(), workers: 1, hours: 1, note: "",
                                                projectId: project.id, linkedFinancialRecordID: expense.id))
        let deletion = testStore.removeProjectFinancialRecords(ids: [expense.id])
        #expect(testStore.projectDocuments.first?.linkedFinancialRecordId == nil)
        #expect(testStore.laborRecords.first?.linkedFinancialRecordID == nil)
        var current = try #require(testStore.laborRecords.first)
        current.note = "Edited"
        testStore.updateLaborRecord(current)
        testStore.restoreProjectFinancialRecords(from: deletion)
        #expect(testStore.projectDocuments.first?.linkedFinancialRecordId == expense.id)
        #expect(testStore.laborRecords.first?.linkedFinancialRecordID == expense.id)
        #expect(testStore.laborRecords.first?.note == "Edited")
        let snapshot = ProjectDeletionUndoSnapshot(testStore)
        testStore.removeProjectFinancialRecords(ids: [expense.id])
        snapshot.restore(in: testStore, deletedDocuments: [], deletedRecords: [expense.id])
        #expect(testStore.laborRecords.first?.linkedFinancialRecordID == expense.id)
    }

    // MARK: - Initial state

    @Test func emptyStoreHasNoBusinessData() {
        #expect(!testStore.hasAnyBusinessData)
    }

    @Test func emptyStoreProjectsEmpty() {
        #expect(testStore.projects.isEmpty)
    }

    // MARK: - Seed data

    @Test func importSampleDataPopulatesProjects() {
        testStore.importSampleData(replacingExisting: false)
        #expect(!testStore.projects.isEmpty)
        #expect(testStore.projects.count >= 5)
    }

    @Test func importSampleDataPopulatesMaterials() {
        testStore.importSampleData(replacingExisting: false)
        #expect(!testStore.materialItems.isEmpty)
    }

    @Test func importSampleDataReplacingClearsFirst() {
        testStore.importSampleData(replacingExisting: false)
        testStore.importSampleData(replacingExisting: true)
        #expect(testStore.projects.count >= 5)
    }

    @Test func importSampleDataSetsHistory() {
        testStore.importSampleData(replacingExisting: false)
        #expect(!testStore.historyRecords.isEmpty)
    }

    @Test func importSampleDataRestoresExpandedFixtureCoverage() throws {
        #expect(testStore.importSampleData(replacingExisting: true))
        #expect(testStore.projects.count >= 5)
        #expect(testStore.materialItems.count >= 10)
        #expect(testStore.quoteItems.count >= 8)
        #expect(testStore.projectDrawings.count >= 3)
        #expect(testStore.projectDocuments.count >= 5)
        #expect(testStore.projectContacts.count >= 8)
        #expect(testStore.projectFinancialRecords.count >= 8)
        #expect(testStore.projectWarehouseMovements.count >= 8)
        #expect(testStore.materialSheetDrafts.count >= 4)
        #expect(testStore.quickNotes.contains { !$0.attachments.isEmpty })
        #expect(testStore.dailyLogs.contains { !$0.allPhotoFileNames.isEmpty })

        let drawing = try #require(testStore.projectDrawings.first)
        let document = try #require(testStore.projectDocuments.first)
        let note = try #require(testStore.quickNotes.first { !$0.attachments.isEmpty })
        let attachment = try #require(note.attachments.first)
        let photoName = try #require(testStore.dailyLogs.first(where: { !$0.allPhotoFileNames.isEmpty })?.allPhotoFileNames.first)

        #expect(DrawingStorage.exists(fileName: drawing.fileName))
        #expect(ProjectDocumentStorage.exists(fileName: document.fileName))
        #expect(QuickNoteAttachmentStorage.exists(fileName: attachment.fileName))
        #expect(PhotoStorage.exists(fileName: photoName))
        let photoData = try #require(PhotoStorage.data(for: photoName))
        #expect(UIImage(data: photoData) != nil)
    }

    @Test func calculationHistoryRemovalReturnsRestorableResult() {
        let first = HistoryRecord(tool: "墙面", input: "A", result: "1", date: BusinessDateValue(legacyText: "2026-05-16 10:00"))
        let second = HistoryRecord(tool: "照明", input: "B", result: "2", date: BusinessDateValue(legacyText: "2026-05-16 10:01"))
        testStore.replaceHistoryRecords([first, second])

        let deletion = testStore.removeCalculationHistory(ids: Set([first.id]))

        #expect(deletion.deletedCount == 1)
        #expect(testStore.historyRecords.map(\.id) == [second.id])
        #expect(deletion.restoredItems(current: testStore.historyRecords, id: \.id).map(\.id) == [first.id, second.id])
    }

    @Test func calculationHistoryClearReturnsRestorableResult() {
        let first = HistoryRecord(tool: "墙面", input: "A", result: "1", date: BusinessDateValue(legacyText: "2026-05-16 10:00"))
        let second = HistoryRecord(tool: "照明", input: "B", result: "2", date: BusinessDateValue(legacyText: "2026-05-16 10:01"))
        testStore.replaceHistoryRecords([first, second])

        let deletion = testStore.clearCalculationHistory()

        #expect(deletion.deletedCount == 2)
        #expect(testStore.historyRecords.isEmpty)
        #expect(deletion.restoredItems(current: testStore.historyRecords, id: \.id).map(\.id) == [first.id, second.id])
    }

    @Test func hasAnyBusinessDataAfterImport() {
        testStore.importSampleData(replacingExisting: false)
        #expect(testStore.hasAnyBusinessData)
    }

    // MARK: - Snapshot roundtrip

    @Test func makeSnapshotPreservesData() {
        testStore.importSampleData(replacingExisting: false)
        let snapshot = testStore.makeSnapshot(includePhotoFiles: false)
        #expect(snapshot.projects.count == testStore.projects.count)
        #expect(snapshot.materialItems.count == testStore.materialItems.count)
        #expect(snapshot.quoteItems.count == testStore.quoteItems.count)
    }

    // MARK: - Clear

    @Test func clearAllBusinessDataEmptiesStore() {
        testStore.importSampleData(replacingExisting: false)
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        #expect(!testStore.hasAnyBusinessData)
        #expect(testStore.projects.isEmpty)
    }

    // MARK: - MaterialPriceEntries

    @Test func materialPriceEntriesAfterImport() throws {
        let sample = try #require(testStore.loadSampleFixtureSnapshot())
        #expect(testStore.importSampleData(replacingExisting: false))
        #expect(!testStore.materialPriceEntries.isEmpty)
        #expect(Set(testStore.materialPriceEntries.map(\.id)) == Set(sample.materialPriceEntries.map(\.id)))
        #expect(Set(testStore.materialPriceEntries.map(\.name)) == Set(sample.materialPriceEntries.map(\.name)))
    }

    // MARK: - supplierProfiles

    @Test func supplierProfilesAfterImport() {
        testStore.importSampleData(replacingExisting: false)
        #expect(!testStore.supplierProfiles.isEmpty)
    }

    // MARK: - templates

    @Test func templatesAfterImport() {
        testStore.importSampleData(replacingExisting: false)
        #expect(!testStore.templates.isEmpty)
        #expect(testStore.templates.contains { $0.category == .dailyLog })
    }

    // MARK: - deleteProject full cascade
}
