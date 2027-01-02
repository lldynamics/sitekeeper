import Foundation

enum QuickEntryKind: String, Codable, CaseIterable {
    case material, quote, labor
}

struct QuickLaborLine: Identifiable, Codable, Equatable {
    var id = UUID()
    var workType = ""
    var workers = ""
    var duration = ""
    var unitRate = ""
    var pendingUnitRates: [String: String]?
    var note = ""

    mutating func switchRate(from previous: LaborWorkloadUnit, to new: LaborWorkloadUnit, saved: String?) {
        if pendingUnitRates == nil { pendingUnitRates = [:] }
        pendingUnitRates?[previous.rawValue] = unitRate
        unitRate = pendingUnitRates?[new.rawValue] ?? saved ?? ""
    }

    var hasContent: Bool {
        [workType, workers, duration, unitRate, note].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var isValid: Bool {
        InputValidator.validate(workers, kind: .quantity, requirement: .requiredNonNegative).isValid &&
        InputValidator.validate(duration, kind: .days, requirement: .requiredNonNegative).isValid &&
        InputValidator.validate(unitRate, kind: .laborRate, requirement: .optionalNonNegative).isValid
    }
}

/// Keep raw text and stable record IDs even when a write is interrupted.
struct QuickEntryDraft: Codable, Equatable {
    let kind: QuickEntryKind
    let projectID: UUID
    var id = UUID()
    var name = "" {
        didSet { materialIdentityChanged(from: oldValue, to: name) }
    }
    var quantity = ""
    var unit = "" {
        didSet { materialIdentityChanged(from: oldValue, to: unit, changedUnit: true) }
    }
    var unitPrice = ""
    var specification = "" {
        didSet { materialIdentityChanged(from: oldValue, to: specification) }
    }
    var brand = ""
    var supplier = ""
    var materialDefaults: MaterialDefaults?
    var purchaseStatus = MaterialPurchaseStatus.notPurchased
    var arrivalDate = BusinessDateValue.empty
    var versionName = "V1"
    var quoteStatus = QuoteStatus.draft
    var confirmedDate = BusinessDateValue.empty
    var contractAmount = ""
    var team = ""
    var settled = false
    var date = BusinessDateValue.today()
    var workloadUnit = LaborWorkloadUnit.workday
    var lines = [QuickLaborLine()]

    var key: BusinessDraftStore.Key { .quick(kind, projectID: projectID) }
    var filledLines: [QuickLaborLine] { lines.filter(\.hasContent) }

    // Optional for older drafts. Keep the original values so a later edit can
    // distinguish a library default from a supplier or brand entered by hand.
    struct MaterialDefaults: Codable, Equatable {
        let unitPrice: String
        let brand: String
        let supplier: String
    }

    mutating func selectMaterialPrice(_ entry: MaterialPriceEntry) {
        guard kind == .material else { return }
        name = entry.name
        specification = entry.specification
        unit = entry.unit
        unitPrice = entry.referencePrice.wireText
        brand = entry.brand
        supplier = entry.supplier
        materialDefaults = MaterialDefaults(unitPrice: unitPrice, brand: brand, supplier: supplier)
    }

    mutating func selectCatalogMaterial(_ item: MaterialSheetSuggestion) {
        guard kind == .material else { return }
        let current = MaterialIdentity.key(name: name, specification: specification, unit: unit)
        let next = MaterialIdentity.key(name: item.name, specification: item.specification, unit: item.unit)
        if current != next, !MaterialIdentity.normalizedComponent(unit).isEmpty {
            // A replacement catalog row has no vendor or price, even in a legacy draft.
            unitPrice = ""
            brand = ""
            supplier = ""
            materialDefaults = nil
        }
        name = item.name
        specification = item.specification
        unit = item.unit
    }

    private mutating func materialIdentityChanged(from previous: String, to current: String, changedUnit: Bool = false) {
        guard kind == .material else { return }
        let old = MaterialIdentity.normalizedComponent(previous)
        guard old != MaterialIdentity.normalizedComponent(current) else { return }
        // A price is per unit, including a manually adjusted price.
        if changedUnit && !old.isEmpty { unitPrice = "" }
        guard let defaults = materialDefaults else { return }
        if unitPrice == defaults.unitPrice { unitPrice = "" }
        if brand == defaults.brand { brand = "" }
        if supplier == defaults.supplier { supplier = "" }
        materialDefaults = nil
    }

    var isValid: Bool {
        if kind == .labor {
            let entries = filledLines
            return workloadUnit != .legacyUnspecified && !entries.isEmpty && date.isResolved &&
                Set(entries.map(\.id)).count == entries.count && entries.allSatisfy(\.isValid)
        }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            InputValidator.validate(quantity, kind: .quantity, requirement: .requiredNonNegative).isValid &&
            InputValidator.validate(unitPrice, kind: .amount,
                                    requirement: kind == .quote ? .requiredNonNegative : .optionalNonNegative).isValid &&
            (kind != .quote || InputValidator.validate(contractAmount, kind: .amount, requirement: .optionalNonNegative).isValid)
    }

    @MainActor
    func hasSavedRecords(in store: DataStore) -> Bool {
        switch kind {
        case .material: return store.materialItems.contains { $0.id == id }
        case .quote: return store.quoteItems.contains { $0.id == id }
        case .labor:
            let ids = Set(lines.map(\.id))
            return store.laborRecords.contains { ids.contains($0.id) }
        }
    }

    @MainActor
    func commit(to store: DataStore, drafts: BusinessDraftStore, persist: (() async throws -> Void)? = nil) async throws {
        try store.requireBusinessWritesAllowed()
        guard isValid, store.projects.contains(where: { $0.id == projectID }), !hasSavedRecords(in: store) else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        }
        let trimmed: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rollback: @MainActor () -> Void
        switch kind {
        case .material:
            let item = MaterialItem(id: id, name: trimmed(name), quantity: NumericInputSupport.quantity(quantity),
                                    unit: trimmed(unit), unitPrice: NumericInputSupport.money(unitPrice),
                                    specification: trimmed(specification), brand: trimmed(brand), supplier: trimmed(supplier),
                                    purchaseStatus: purchaseStatus, arrivalDate: arrivalDate, projectId: projectID)
            store.appendMaterialItem(item)
            rollback = {
                if let current = store.materialItems.first(where: { $0.id == item.id }),
                   BusinessDraftStore.fingerprint(current) == BusinessDraftStore.fingerprint(item) {
                    store.removeMaterialItems(ids: [item.id])
                }
            }
        case .quote:
            let item = QuoteItem(id: id, name: trimmed(name), unitPrice: NumericInputSupport.money(unitPrice),
                                 quantity: NumericInputSupport.quantity(quantity), unit: trimmed(unit),
                                 notes: "", taxRate: .zero, discountRate: .zero,
                                 versionName: trimmed(versionName).isEmpty ? "V1" : trimmed(versionName),
                                 status: quoteStatus, customerConfirmedDate: confirmedDate,
                                 contractAmount: NumericInputSupport.money(contractAmount), projectId: projectID)
            store.appendQuoteItem(item)
            rollback = {
                if let current = store.quoteItems.first(where: { $0.id == item.id }),
                   BusinessDraftStore.fingerprint(current) == BusinessDraftStore.fingerprint(item) {
                    store.removeQuoteItems(ids: [item.id])
                }
            }
        case .labor:
            rollback = appendLabor(to: store)
        }
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
        } catch {
            rollback()
            throw error
        }
        try drafts.discard(key: key)
    }

    @MainActor
    private func appendLabor(to store: DataStore) -> @MainActor () -> Void {
        let trimmed: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let records = filledLines.map { line in
            LaborRecord(id: line.id, date: date, workers: NumericInputSupport.quantity(line.workers),
                        hours: NumericInputSupport.quantity(line.duration), workloadUnit: workloadUnit,
                        unitRate: NumericInputSupport.money(line.unitRate), workType: trimmed(line.workType),
                        teamName: trimmed(team), isSettled: settled, note: trimmed(line.note), projectId: projectID)
        }
        store.replaceLaborRecords(store.laborRecords + records)
        return {
            let expected = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
            let matching = store.laborRecords.compactMap { current -> UUID? in
                guard let original = expected[current.id],
                      BusinessDraftStore.fingerprint(current) == BusinessDraftStore.fingerprint(original) else { return nil }
                return current.id
            }
            store.removeLaborRecords(ids: Set(matching))
        }
    }
}
