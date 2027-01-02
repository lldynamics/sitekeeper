import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DrawingIssueSaveTests {
    @Test func failedWriteRollsBackIssueAndLinkThenRetryPersistsBoth() async throws {
        enum Failure: Error { case injected }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Issue save", location: "")
        store.appendProject(project)
        let drawing = ProjectDrawing(projectId: project.id, name: "Drawing", fileName: "drawing.pdf", fileType: "pdf")
        store.appendProjectDrawing(drawing)
        try await store.flushSaveOrThrow()
        let todo = SiteTodo(title: "Inspection", drawingIssueLayerOrPage: "Page 2", projectId: project.id)
        do {
            try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store, persist: {
                var concurrent = try #require(store.projectDrawings.first)
                concurrent.note = "Later"
                store.updateProjectDrawing(concurrent)
                store.appendSiteTodo(SiteTodo(title: "Unrelated change"))
                throw Failure.injected
            })
            Issue.record("Expected injected persistence failure")
        } catch Failure.injected {}
        #expect(!store.siteTodos.contains { $0.id == todo.id })
        #expect(store.siteTodos.contains { $0.title == "Unrelated change" })
        #expect(store.projectDrawings.first?.linkedTodoIDs.isEmpty == true)
        #expect(store.projectDrawings.first?.issueStatus == DrawingIssueStatus.none)
        #expect(store.projectDrawings.first?.issueNote == "")
        #expect(store.projectDrawings.first?.note == "Later")
        try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store)
        let reopened = DataStore(storageDirectory: root)
        await reopened.awaitInitialLoad()
        #expect(reopened.siteTodos.filter { $0.id == todo.id }.count == 1)
        #expect(reopened.projectDrawings.first?.linkedTodoIDs == [todo.id])
        #expect(reopened.projectDrawings.first?.note == "Later")
        #expect(reopened.siteTodos.first { $0.id == todo.id }?.drawingIssueLayerOrPage == "Page 2")
        await #expect(throws: DataStore.PersistenceBlockedError.self) {
            try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store)
        }
        #expect(store.siteTodos.filter { $0.id == todo.id }.count == 1)
    }

    @Test func deletedDrawingCannotReceiveAnOrphanIssue() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Deleted drawing", location: "Test")
        store.appendProject(project)
        let drawing = ProjectDrawing(projectId: project.id, name: "Deleted", fileName: "gone.pdf", fileType: "pdf")
        let todo = SiteTodo(title: "Issue", projectId: project.id)
        await #expect(throws: DataStore.PersistenceBlockedError.self) {
            try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store)
        }
        #expect(store.siteTodos.isEmpty)
    }
}

extension DrawingIssueSaveTests {
    @Test func removingDrawingAndMaterialRepairsCADLinksWithoutReplacingNewChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Links", location: "")
        store.appendProject(project)
        let first = MaterialPriceEntry(name: "Beam", unit: "m")
        let second = MaterialPriceEntry(name: "Pipe", unit: "m")
        store.replaceMaterialPriceEntries([first, second])
        let a = ProjectDrawing(projectId: project.id, name: "A", fileName: "a.dxf", fileType: "dxf")
        var b = ProjectDrawing(projectId: project.id, name: "B", fileName: "b.dxf", fileType: "dxf")
        b.cadWorkspace = CADWorkspace(references: ["a.dxf": a.id], materialLinks: ["x": first.id, "y": first.id])
        store.appendProjectDrawing(a)
        store.appendProjectDrawing(b)
        var todo = SiteTodo(title: "anchor", projectId: project.id)
        todo.cadAnchor = CADAnchor(drawingID: a.id, version: "1", location: "plan", x: 1, y: 1)
        store.appendSiteTodo(todo)
        store.removeProjectDrawings(ids: [a.id])
        #expect(store.siteTodos.first?.cadAnchor == nil)
        #expect(store.projectDrawings.first?.cadWorkspace?.references?.isEmpty == true)
        let deletion = store.removeMaterialPriceEntries(ids: [first.id])
        #expect(store.projectDrawings.first?.cadWorkspace?.materialLinks?.isEmpty == true)
        b = try #require(store.projectDrawings.first)
        b.cadWorkspace?.materialLinks = ["x": second.id]
        store.updateProjectDrawing(b)
        store.restoreMaterialPriceEntries(from: deletion)
        try await store.flushSaveOrThrow()
        let reopened = DataStore(storageDirectory: root)
        await reopened.awaitInitialLoad()
        #expect(reopened.projectDrawings.first?.cadWorkspace?.materialLinks == ["x": second.id, "y": first.id])
        #expect(reopened.siteTodos.first?.cadAnchor == nil)
    }

    @Test func documentUndoMergesOnlyRemovedEdgesAndRejectsOccupiedVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Undo", location: "")
        store.appendProject(project)
        var a = ProjectDocument(projectId: project.id, title: "A", fileName: "a.pdf")
        var b = ProjectDocument(projectId: project.id, title: "B", fileName: "b.pdf")
        var c = ProjectDocument(projectId: project.id, title: "C", fileName: "c.pdf")
        a.replacedByDocumentId = b.id
        a.versionState = .superseded
        b.replacesDocumentId = a.id
        store.appendProjectDocuments([a, b, c])
        c.replacesDocumentId = a.id
        #expect(!ProjectDetailFinanceDocumentActions.saveDocumentEdit(c, store: store))
        let bill = ProjectFinancialRecord(projectId: project.id, amount: 42, linkedDocumentIds: [b.id])
        store.appendProjectFinancialRecord(bill)
        let snapshot = ProjectDeletionUndoSnapshot(store)
        store.removeProjectDocuments(ids: [b.id])
        var current = try #require(store.projectFinancialRecords.first)
        #expect(current.linkedDocumentIds.isEmpty)
        current.note = "later"
        current.linkedDocumentIds = [c.id]
        store.updateProjectFinancialRecord(current)
        let extra = ProjectDocument(projectId: project.id, title: "D", fileName: "d.pdf")
        store.appendProjectDocument(extra)
        snapshot.restore(in: store, deletedDocuments: [b.id], deletedRecords: [])
        #expect(store.projectDocuments.count == 4)
        #expect(store.projectDocuments.first { $0.id == a.id }?.replacedByDocumentId == b.id)
        #expect(store.projectFinancialRecords.first?.note == "later")
        #expect(store.projectFinancialRecords.first?.linkedDocumentIds == [b.id, c.id])
    }

    @Test func shortageRemainsVisibleInLedgerAndDoesNotPoisonMaterialAmount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Stock", location: "")
        store.appendProject(project)
        store.replaceMaterialItems([MaterialItem(name: "Beam", quantity: 1, unit: "m", unitPrice: 50, projectId: project.id)])
        let movement = ProjectWarehouseMovement(projectId: project.id, movementType: .outbound, materialName: "Beam", unit: "m", quantity: 3)
        store.replaceProjectWarehouseMovements([movement])
        store.syncWarehouseToMaterialQuantity()
        try await store.flushSaveOrThrow()
        let reopened = DataStore(storageDirectory: root)
        await reopened.awaitInitialLoad()
        let item = try #require(reopened.materialItems.first)
        #expect(item.quantity.optionalDecimal == .zero)
        #expect((item.quantity * item.unitPrice).optionalDecimal == .zero)
        let lines = WarehouseStockCalculator.stockLines(for: project.id, movements: reopened.projectWarehouseMovements)
        #expect(lines.first?.quantity.optionalDecimal == -3)
    }
}

extension DrawingIssueSaveTests {
    @Test func replacingCADPreservesLinksButRetiresGeometryAndInvalidatesInkArchive() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            for drawing in store.projectDrawings {
                StorageCleanupTrashTestSupport.removeFileIfExists(DrawingStorage.fileURL(for: drawing.fileName))
            }
            try? FileManager.default.removeItem(at: root)
        }
        let project = Project(name: "A", location: "")
        let source = root.appendingPathComponent("floor.dxf")
        try Data("0\nEOF\n".utf8).write(to: source)
        var original = ProjectDrawing(projectId: project.id, name: "floor", fileName: UUID().uuidString + ".dxf",
                                      fileType: "dxf", linkedTodoIDs: [UUID()])
        let mark = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init(.zero)])
        let survey = CADSurvey(title: "A", layout: "Model", mode: "distance", points: [], units: 6, factor: 2,
                               length: 30, area: 0, height: 0, openings: 0, floorHoles: 0, doorWidth: 0, loss: 0, subtract: false)
        original.cadWorkspace = CADWorkspace(markups: [mark], scales: ["Model": 2], records: [survey], fallbackFont: "Arial")
        store.replaceProjects([project])
        store.replaceProjectDrawings([original])
        let result = DrawingImportCoordinator.importDrawings([source], projectId: project.id, strategy: .replaceSameFormat,
                                                             store: store, replacementCleanupSummary: "test")
        #expect(result.replacedCount == 1)
        let live = try #require(store.projectDrawings.first)
        #expect(live.id == original.id && live.linkedTodoIDs == original.linkedTodoIDs)
        let value = try #require(live.cadWorkspace)
        #expect(value.scales?.isEmpty == true && value.records?.isEmpty == true && value.markups?.isEmpty == true)
        #expect(value.reviewMarkups == [mark])
        #expect(value.reviewRecords?.first?.id == survey.id)
        #expect(value.fallbackFont == "Arial")
        let archive = CADInkArchive(drawingID: original.id, version: original.version, items: [])
        #expect(throws: CocoaError.self) {
            try archive.validated(for: live.id, version: live.version, revisionID: value.revisionID, layouts: [])
        }
        let next = try JSONDecoder().decode(CADWorkspace.self, from: JSONEncoder().encode(value.replacingGeometry()))
        #expect(next.reviewMarkups == [mark] && next.reviewRecords?.count == 1)
        #expect(next.revisionID != value.revisionID)
    }

    @Test func sharedCADFileRequiresMatchingDrawingProjectAndURL() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave() }
        let p = Project(name: "A", location: "")
        let q = Project(name: "B", location: "")
        let file = UUID().uuidString + ".dwg"
        let url = DrawingStorage.fileURL(for: file)
        var one = SiteTodo(title: "A", projectId: p.id)
        var two = SiteTodo(title: "B", projectId: q.id)
        one.drawingIssueLocation = "Model (5,7)"
        two.drawingIssueLocation = "Model (4,2)"
        var a = ProjectDrawing(projectId: p.id, name: "A", fileName: file, fileType: "dwg", linkedTodoIDs: [one.id])
        var b = ProjectDrawing(projectId: q.id, name: "B", fileName: file, fileType: "dwg", linkedTodoIDs: [one.id, two.id])
        a.cadWorkspace = CADWorkspace(scales: ["Model": 4])
        b.cadWorkspace = CADWorkspace(scales: ["Model": 8])
        store.replaceProjects([p, q])
        store.replaceProjectDrawings([a, b])
        store.replaceSiteTodos([one, two])
        let identity = CADPreviewIdentity(b)
        let items = ProjectFileCollector.items(for: q.id, category: .drawings, projectStore: store.projectStore)
        #expect(items.first?.drawingIdentity == identity)
        #expect(AppCADProjectContext.drawing(for: url, identity: identity, in: store)?.cadWorkspace?.scales?["Model"] == 8)
        #expect(AppCADProjectContext.issuePins(for: url, identity: identity, in: store).map(\.id) == [two.id])
        #expect(identity.cacheURL(for: url) != CADPreviewIdentity(a).cacheURL(for: url))
        let invalid = CADPreviewIdentity(projectID: p.id, drawingID: b.id)
        #expect(AppCADProjectContext.drawing(for: url, identity: invalid, in: store) == nil)
        #expect(AppCADProjectContext.drawing(for: root.appendingPathComponent(file), identity: identity, in: store) == nil)
        #expect(AppCADProjectContext.issuePins(for: url, identity: nil, in: store).isEmpty)
        store.mutateProjectDrawing(id: b.id) { $0.fileName = UUID().uuidString + ".dwg" }
        #expect(AppCADProjectContext.drawing(for: url, identity: identity, in: store) == nil)
    }
}
