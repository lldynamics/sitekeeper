import Foundation

struct MaterialReceiptRequest {
    var id = UUID()
    var materialID: UUID
    var expectedMaterial: Data?
    var quantity: QuantityValue
    var unitPrice: MoneyValue
    var date: BusinessDateValue
    var handler: String
    var note: String
}

struct MaterialWarehouseProgress {
    let planned: QuantityValue
    let received: QuantityValue
    let remaining: QuantityValue
    let stock: QuantityValue
    let reviewReason: MaterialWarehouseReviewReason?
}

enum MaterialWarehouseReviewReason: Equatable {
    case quantityUnknown
    case receiptUnits
    case missingReceipts
    case statusConflict
    case receivedExceedsPlan

    var displayName: String {
        switch self {
        case .quantityUnknown: AppLocalization.string("material_follow_up_review_quantity")
        case .receiptUnits: AppLocalization.string("material_follow_up_review_units")
        case .missingReceipts: AppLocalization.string("material_follow_up_review_missing_receipts")
        case .statusConflict: AppLocalization.string("material_follow_up_review_status")
        case .receivedExceedsPlan: AppLocalization.string("material_follow_up_review_excess")
        }
    }
}

enum MaterialWarehouseWorkflow {
    static func progress(material: MaterialItem, movements: [ProjectWarehouseMovement]) -> MaterialWarehouseProgress {
        let linked = movements.filter { $0.projectId == material.projectId && $0.origin?.materialItemID == material.id && $0.movementType == .inbound }
        let unit = material.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let compatibleUnits = !unit.isEmpty && linked.allSatisfy {
            $0.unit.trimmingCharacters(in: .whitespacesAndNewlines) == unit
        }
        let validReceipts = linked.allSatisfy { $0.quantity.isValid && !$0.quantity.isNegative }
        let pendingStatus = material.purchaseStatus == .notPurchased || material.purchaseStatus == .purchased
        let missingReceipts = !pendingStatus && linked.isEmpty
        // A manual status cannot establish a historical receipt quantity.
        let received: QuantityValue = compatibleUnits && validReceipts && !missingReceipts
            ? linked.reduce(.zero) { $0 + $1.quantity } : .empty
        let remaining: QuantityValue
        let reviewReason: MaterialWarehouseReviewReason?
        if !compatibleUnits {
            remaining = .empty
            reviewReason = .receiptUnits
        } else if !material.quantity.isValid || material.quantity.isNegative || !validReceipts {
            remaining = .empty
            reviewReason = .quantityUnknown
        } else if missingReceipts {
            remaining = .empty
            reviewReason = .missingReceipts
        } else if received.isValid, let difference = (material.quantity - received).optionalDecimal {
            if difference < .zero {
                remaining = .empty
                reviewReason = .receivedExceedsPlan
            } else {
                remaining = QuantityValue(difference)
                let statusConflicts = (!pendingStatus && difference > .zero)
                    || (material.purchaseStatus == .notPurchased && received.isPositive)
                reviewReason = statusConflicts ? .statusConflict : nil
            }
        } else {
            remaining = .empty
            reviewReason = .quantityUnknown
        }
        let key = MaterialIdentity.key(name: material.name, specification: material.specification, unit: material.unit)
        let stockMovements = movements.filter {
            $0.projectId == material.projectId && MaterialIdentity.key(name: $0.materialName, specification: $0.specification, unit: $0.unit) == key
        }
        let stock: QuantityValue = !unit.isEmpty && stockMovements.allSatisfy({ $0.quantity.isValid && !$0.quantity.isNegative })
            ? stockMovements.reduce(.zero) { total, movement in
            movement.movementType == .inbound ? total + movement.quantity : total - movement.quantity
        } : .empty
        return MaterialWarehouseProgress(planned: material.quantity, received: received, remaining: remaining, stock: stock,
                                         reviewReason: reviewReason)
    }

    @MainActor
    static func receive(_ request: MaterialReceiptRequest, store: any BusinessWorkflowStore, persist: (() async throws -> Void)? = nil) async throws -> ProjectWarehouseMovement {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        guard let source = store.materialItems.first(where: { $0.id == request.materialID }),
              let projectID = source.projectId, store.projects.contains(where: { $0.id == projectID }) else { throw BusinessWorkflowError.missingSource }
        guard BusinessDraftStore.fingerprint(source) == request.expectedMaterial else { throw BusinessWorkflowError.staleSource }
        guard request.quantity.isPositive, request.date.calendarDay() != nil,
              request.unitPrice.isEmpty || (request.unitPrice.isValid && !request.unitPrice.isNegative),
              !store.projectWarehouseMovements.contains(where: { $0.id == request.id }) else { throw BusinessWorkflowError.invalidInput }
        let movement = ProjectWarehouseMovement(id: request.id, projectId: projectID, date: request.date, movementType: .inbound,
            materialName: source.name, specification: source.specification, unit: source.unit, quantity: request.quantity,
            counterparty: source.supplier, handler: request.handler, note: request.note,
            origin: BusinessRecordOrigin(materialItemID: source.id, warehouseMovementID: nil, unitPrice: request.unitPrice.isEmpty ? nil : request.unitPrice))
        store.insertProjectWarehouseMovementAtTop(movement)
        // Planned quantity remains a plan; stock is always derived from actual movements.
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
            return movement
        } catch {
            if let current = store.projectWarehouseMovements.first(where: { $0.id == movement.id }),
               BusinessDraftStore.fingerprint(current) == BusinessDraftStore.fingerprint(movement) {
                store.rollbackLinkedWarehouseMovement(id: movement.id)
            }
            throw error
        }
    }

    @MainActor
    static func ledgerDraft(movementID: UUID, expected: Data?, unitPrice: MoneyValue, store: any BusinessWorkflowStore,
                            persist: (() async throws -> Void)? = nil) async throws -> ProjectFinancialRecord {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        if let existing = store.projectFinancialRecords.first(where: { $0.origin?.warehouseMovementID == movementID }) { return existing }
        guard let movement = store.projectWarehouseMovements.first(where: { $0.id == movementID }),
              movement.movementType == .inbound,
              store.projects.contains(where: { $0.id == movement.projectId }) else { throw BusinessWorkflowError.missingSource }
        guard BusinessDraftStore.fingerprint(movement) == expected else { throw BusinessWorkflowError.staleSource }
        guard movement.linkedDocumentIds.allSatisfy({ id in
            store.projectDocuments.contains { $0.id == id && $0.projectId == movement.projectId }
        }) else { throw BusinessWorkflowError.missingSource }
        guard let quantity = movement.quantity.optionalDecimal, quantity > .zero,
              let price = unitPrice.optionalDecimal, price > .zero, NumericInputSupport.roundedCurrency(price) == price,
              let product = RepositoryMaterialArithmetic.product(quantity, price) else { throw BusinessWorkflowError.invalidInput }
        let amount = NumericInputSupport.roundedCurrency(product)
        guard amount > .zero else { throw BusinessWorkflowError.invalidInput }
        // Stable identity makes delete/regenerate/undo safe: one origin cannot create duplicate ledger rows.
        guard !store.projectFinancialRecords.contains(where: { $0.id == movementID }) else { throw BusinessWorkflowError.duplicateSource }
        let record = ProjectFinancialRecord(id: movementID, projectId: movement.projectId, date: movement.date, direction: .expense,
            category: .material, amount: MoneyValue(amount), counterparty: movement.counterparty,
            linkedDocumentIds: movement.linkedDocumentIds, status: .draft, note: movement.note,
            origin: BusinessRecordOrigin(materialItemID: movement.origin?.materialItemID, warehouseMovementID: movementID, unitPrice: unitPrice))
        store.appendProjectFinancialRecord(record)
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
            return record
        } catch {
            if let current = store.projectFinancialRecords.first(where: { $0.id == record.id }), BusinessDraftStore.fingerprint(current) == BusinessDraftStore.fingerprint(record) {
                store.rollbackLinkedFinancialRecord(id: record.id)
            }
            throw error
        }
    }
}
