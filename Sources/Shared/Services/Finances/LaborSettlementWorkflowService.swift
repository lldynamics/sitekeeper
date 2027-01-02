import Foundation

struct LaborSettlementFinancePlan: Sendable {
    let projectID: UUID
    let records: [LaborRecord]
    let grossTotal: MoneyValue
    let deductionTotal: MoneyValue
    let netPayable: Decimal
    let invalidRecordCount: Int
    let alreadyLinkedCount: Int

    var netPayableMoney: MoneyValue {
        MoneyValue(invalidRecordCount == 0 ? netPayable : .nan)
    }

    var isOverDeducted: Bool {
        !netPayable.isNaN && netPayable < .zero
    }

    var canSettle: Bool {
        !records.isEmpty
            && !records.contains(where: \.isSettled)
            && invalidRecordCount == 0
            && alreadyLinkedCount == 0
            && grossTotal.isValid
            && deductionTotal.isValid
            && !netPayable.isNaN
    }

    var canPostFinanceRecord: Bool {
        canSettle && netPayable > .zero
    }

    var suggestedCounterparty: String {
        let teams = Set(records.map { $0.teamName.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        return teams.count == 1 ? teams.first ?? "" : ""
    }
}

enum LaborSettlementWorkflowService {
    static func lineGross(_ record: LaborRecord) -> MoneyValue {
        // An absent legacy worker count means one person. A missing rate or duration never means zero.
        guard record.workloadUnit != .legacyUnspecified, record.unitRate.isValid, record.hours.isValid,
              record.workers.isValid || record.workers.isEmpty,
              !record.workers.isNegative, !record.hours.isNegative, !record.unitRate.isNegative else {
            return MoneyValue(.nan)
        }
        return record.totalWorkload * record.unitRate
    }

    static func lineDeduction(_ record: LaborRecord) -> MoneyValue {
        record.advanceDeduction.isEmpty ? .zero : record.advanceDeduction
    }

    /// Returns signed net payable (`gross - deduction`), or `nil` if any input is unresolved/invalid.
    static func lineNetDecimal(_ record: LaborRecord) -> Decimal? {
        let gross = lineGross(record)
        let deduction = lineDeduction(record)
        guard gross.isValid, !gross.isNegative,
              deduction.isValid, !deduction.isNegative,
              let g = gross.optionalDecimal,
              let d = deduction.optionalDecimal else {
            return nil
        }
        let diff = DecimalMath.subtract(g, d)
        return diff.isNaN ? nil : diff
    }

    static func buildPlan(
        projectID: UUID,
        selectedIDs: Set<UUID>,
        allRecords: [LaborRecord],
        existingFinancialRecordIDs: Set<UUID>
    ) -> LaborSettlementFinancePlan {
        let matched = allRecords.filter { selectedIDs.contains($0.id) && $0.projectId == projectID }
        var gross = MoneyValue.zero
        var deduction = MoneyValue.zero
        var net = Decimal.zero
        var invalidCount = 0
        var alreadyLinked = 0

        for record in matched {
            if let linkedID = record.linkedFinancialRecordID, existingFinancialRecordIDs.contains(linkedID) {
                alreadyLinked += 1
            }
            guard let lineNet = lineNetDecimal(record) else {
                invalidCount += 1
                continue
            }
            gross += lineGross(record)
            deduction += lineDeduction(record)
            net = DecimalMath.add(net, lineNet)
        }
        return LaborSettlementFinancePlan(
            projectID: projectID,
            records: matched,
            grossTotal: invalidCount == 0 ? gross : MoneyValue(.nan),
            deductionTotal: invalidCount == 0 ? deduction : MoneyValue(.nan),
            netPayable: net,
            invalidRecordCount: invalidCount,
            alreadyLinkedCount: alreadyLinked
        )
    }

    @MainActor
    static func settleAndRecordExpense(
        plan: LaborSettlementFinancePlan,
        counterparty: String,
        date: BusinessDateValue,
        note: String,
        createFinancialExpense: Bool,
        store: DataStore,
        persist: (@MainActor () async throws -> Void)? = nil
    ) async throws -> ProjectFinancialRecord? {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        guard store.savingPaymentProjects.insert(plan.projectID).inserted else {
            throw BusinessWorkflowError.operationInProgress
        }
        defer { store.savingPaymentProjects.remove(plan.projectID) }
        let livePlan = try validatedLivePlan(plan, createFinancialExpense: createFinancialExpense, store: store)
        let targetIDs = Set(livePlan.records.map(\.id))
        var createdExpense: ProjectFinancialRecord?
        if createFinancialExpense {
            let expense = ProjectFinancialRecord(
                projectId: plan.projectID,
                date: date,
                direction: .expense,
                category: .labor,
                amount: livePlan.netPayableMoney,
                counterparty: counterparty.trimmingCharacters(in: .whitespacesAndNewlines),
                status: .active,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                origin: BusinessRecordOrigin(laborRecordIDs: livePlan.records.map(\.id))
            )
            store.appendProjectFinancialRecord(expense)
            createdExpense = expense
        }

        let updatedLabor = store.laborRecords.map { record -> LaborRecord in
            guard targetIDs.contains(record.id) else { return record }
            var copy = record
            copy.isSettled = true
            if let createdExpense { copy.linkedFinancialRecordID = createdExpense.id }
            return copy
        }
        store.replaceLaborRecords(updatedLabor)

        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
            return createdExpense
        } catch {
            rollback(plan: livePlan, expense: createdExpense, store: store)
            throw error
        }
    }

    @MainActor
    private static func rollback(plan: LaborSettlementFinancePlan, expense: ProjectFinancialRecord?, store: DataStore) {
        if let expense, let current = store.projectFinancialRecords.first(where: { $0.id == expense.id }),
           BusinessDraftStore.fingerprint(current) != BusinessDraftStore.fingerprint(expense) {
            // A later edit owns the expense and its links.
            return
        }
        let originals = Dictionary(uniqueKeysWithValues: plan.records.map { ($0.id, $0) })
        store.replaceLaborRecords(store.laborRecords.map { current in
            guard let original = originals[current.id], current.projectId == plan.projectID,
                  current.isSettled, current.linkedFinancialRecordID == (expense?.id ?? original.linkedFinancialRecordID) else {
                return current
            }
            var restored = current
            restored.isSettled = original.isSettled
            restored.linkedFinancialRecordID = original.linkedFinancialRecordID
            return restored
        })
        if let expense { store.rollbackLinkedFinancialRecord(id: expense.id) }
    }

    @MainActor
    private static func validatedLivePlan(
        _ plan: LaborSettlementFinancePlan,
        createFinancialExpense: Bool,
        store: DataStore
    ) throws -> LaborSettlementFinancePlan {
        guard store.projects.contains(where: { $0.id == plan.projectID }) else {
            throw BusinessWorkflowError.missingSource
        }
        let targetIDs = Set(plan.records.map(\.id))
        guard !targetIDs.isEmpty, targetIDs.count == plan.records.count else { throw BusinessWorkflowError.invalidInput }
        let targets = store.laborRecords.filter { targetIDs.contains($0.id) }
        let expected = Dictionary(uniqueKeysWithValues: plan.records.map { ($0.id, $0) })
        guard targets.count == expected.count, Set(targets.map(\.id)) == targetIDs,
              targets.allSatisfy({ record in
                  guard !record.isSettled, let previous = expected[record.id] else { return false }
                  return record.matchesSettlementSnapshot(previous)
              }) else { throw BusinessWorkflowError.staleSource }
        let existingFinancialIDs = Set(store.projectFinancialRecords.map(\.id))
        let livePlan = buildPlan(
            projectID: plan.projectID,
            selectedIDs: targetIDs,
            allRecords: targets,
            existingFinancialRecordIDs: existingFinancialIDs
        )
        guard livePlan.records.count == targetIDs.count, livePlan.grossTotal == plan.grossTotal,
              livePlan.deductionTotal == plan.deductionTotal, livePlan.netPayable == plan.netPayable else {
            throw BusinessWorkflowError.staleSource
        }
        guard livePlan.canSettle, !createFinancialExpense || livePlan.canPostFinanceRecord else {
            throw BusinessWorkflowError.invalidInput
        }
        return livePlan
    }
}

extension LaborRecord {
    func matchesSettlementSnapshot(_ previous: LaborRecord) -> Bool {
        id == previous.id && projectId == previous.projectId && date == previous.date &&
            workers == previous.workers && hours == previous.hours && workloadUnit == previous.workloadUnit &&
            unitRate == previous.unitRate && advanceDeduction == previous.advanceDeduction &&
            workType == previous.workType && teamName == previous.teamName &&
            isSettled == previous.isSettled && note == previous.note &&
            linkedFinancialRecordID == previous.linkedFinancialRecordID
    }
}
