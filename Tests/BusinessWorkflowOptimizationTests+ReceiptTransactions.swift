import Foundation
import Testing
@testable import sitekeeper

extension BusinessWorkflowOptimizationTests {
    @MainActor func temporaryStore() async throws -> DataStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("linked-workflows-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        return store
    }

    @MainActor @Test func receiptDraftLedgerIsIdempotentAndKeepsPlanAndProvenanceAcrossRestart() async throws {
        let store = try await temporaryStore()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: store.storeURL.deletingLastPathComponent()) }
        let project = Project(name: "A", location: "")
        store.appendProject(project)
        let material = MaterialItem(name: "Cable", quantity: 10, unit: "m", unitPrice: NumericInputSupport.money("1.25"), supplier: "Supplier", projectId: project.id)
        store.appendMaterialItem(material)
        let request = MaterialReceiptRequest(materialID: material.id, expectedMaterial: BusinessDraftStore.fingerprint(material), quantity: 4,
            unitPrice: NumericInputSupport.money("1.25"), date: .today(), handler: "Worker", note: "Delivery")
        let movement = try await MaterialWarehouseWorkflow.receive(request, store: store)
        await #expect(throws: (any Error).self) { _ = try await MaterialWarehouseWorkflow.receive(request, store: store) }
        let progress = MaterialWarehouseWorkflow.progress(material: material, movements: store.projectWarehouseMovements)
        #expect(progress.received == 4 && progress.remaining == 6 && progress.stock == 4)
        #expect(store.materialItems.first?.quantity == 10)
        let draft = try await MaterialWarehouseWorkflow.ledgerDraft(movementID: movement.id, expected: BusinessDraftStore.fingerprint(movement), unitPrice: NumericInputSupport.money("1.25"), store: store)
        let repeated = try await MaterialWarehouseWorkflow.ledgerDraft(movementID: movement.id, expected: nil, unitPrice: 99, store: store)
        #expect(draft.id == repeated.id)
        #expect(draft.amount == 5 && draft.status == .draft)
        #expect(draft.origin?.materialItemID == material.id && draft.origin?.warehouseMovementID == movement.id)
        #expect(ProjectFinancialMetrics.businessRecords(store.projectFinancialRecords).isEmpty)
        let restarted = DataStore(storageDirectory: store.storeURL.deletingLastPathComponent())
        await restarted.awaitInitialLoad()
        #expect(restarted.projectFinancialRecords.count == 1)
        #expect(restarted.projectFinancialRecords.first?.origin == draft.origin)
        #expect(restarted.projectWarehouseMovements.first?.origin == movement.origin)
        restarted.cancelScheduledSave()
    }

    @MainActor @Test func staleAndFailedReceiptsCannotOverwriteSourceOrOtherMovements() async throws {
        let store = try await temporaryStore()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: store.storeURL.deletingLastPathComponent()) }
        let project = Project(name: "A", location: "")
        store.appendProject(project)
        var material = MaterialItem(name: "Cable", quantity: 10, unit: "m", projectId: project.id)
        store.appendMaterialItem(material)
        var request = MaterialReceiptRequest(materialID: material.id, expectedMaterial: nil, quantity: 4, unitPrice: .empty, date: .today(), handler: "", note: "")
        await #expect(throws: (any Error).self) { _ = try await MaterialWarehouseWorkflow.receive(request, store: store) }
        request.expectedMaterial = BusinessDraftStore.fingerprint(material)
        let other = ProjectWarehouseMovement(projectId: project.id, materialName: "Other", quantity: 3)
        do {
            _ = try await MaterialWarehouseWorkflow.receive(request, store: store, persist: {
                store.insertProjectWarehouseMovementAtTop(other)
                material.quantity = 20
                store.updateMaterialItem(material)
                throw Failure.injected
            })
            Issue.record("Expected failure")
        } catch Failure.injected {}
        #expect(store.projectWarehouseMovements.map(\.id) == [other.id])
        #expect(store.materialItems.first?.quantity == 20)
        await #expect(throws: (any Error).self) { _ = try await MaterialWarehouseWorkflow.receive(request, store: store) }
    }

    @MainActor @Test func invalidPriceAndFailedLedgerSaveLeaveNoPhantomCash() async throws {
        let store = try await temporaryStore()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: store.storeURL.deletingLastPathComponent()) }
        let project = Project(name: "A", location: "")
        store.appendProject(project)
        let movement = ProjectWarehouseMovement(projectId: project.id, materialName: "Cable", quantity: NumericInputSupport.quantity("0.1"))
        store.appendProjectWarehouseMovement(movement)
        await #expect(throws: (any Error).self) { _ = try await MaterialWarehouseWorkflow.ledgerDraft(movementID: movement.id, expected: BusinessDraftStore.fingerprint(movement), unitPrice: 0, store: store) }
        do {
            _ = try await MaterialWarehouseWorkflow.ledgerDraft(movementID: movement.id, expected: BusinessDraftStore.fingerprint(movement), unitPrice: 2, store: store, persist: { throw Failure.injected })
            Issue.record("Expected failure")
        } catch Failure.injected {}
        #expect(store.projectFinancialRecords.isEmpty)
        let draft = try await MaterialWarehouseWorkflow.ledgerDraft(movementID: movement.id, expected: BusinessDraftStore.fingerprint(movement), unitPrice: NumericInputSupport.money("0.2"), store: store)
        #expect(draft.amount == NumericInputSupport.money("0.02"))
    }
}
