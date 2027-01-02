import SwiftUI

struct LaborSettlementFinanceSheet: View {
    let initialProjectID: UUID?
    let onCompleted: (String) -> Void

    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedProjectID: UUID?
    @State private var selectedRecordIDs = Set<UUID>()
    @State private var createFinancialExpense = true
    @State private var paymentDate = Date()
    @State private var manualCounterparty: String?
    @State private var note = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(initialProjectID: UUID?, onCompleted: @escaping (String) -> Void) {
        self.initialProjectID = initialProjectID
        self.onCompleted = onCompleted
        _selectedProjectID = State(initialValue: initialProjectID)
    }

    private var existingFinancialIDs: Set<UUID> {
        Set(store.projectFinancialRecords.map(\.id))
    }

    private var candidateRecords: [LaborRecord] {
        guard let projectID = selectedProjectID else { return [] }
        return store.laborRecords.filter { record in
            record.projectId == projectID && !record.isSettled
        }
    }

    private var plan: LaborSettlementFinancePlan? {
        guard let projectID = selectedProjectID else { return nil }
        return LaborSettlementWorkflowService.buildPlan(
            projectID: projectID,
            selectedIDs: selectedRecordIDs,
            allRecords: store.laborRecords,
            existingFinancialRecordIDs: existingFinancialIDs
        )
    }

    private var canSubmit: Bool {
        guard let plan, plan.canSettle, plan.records.count == selectedRecordIDs.count,
              store.canEditBusinessData, !isSaving else { return false }
        return !createFinancialExpense || plan.canPostFinanceRecord
    }

    var body: some View {
        NavigationStack {
            Form {
                projectPickerSection
                recordsSelectionSection
                if let plan, !plan.records.isEmpty {
                    settlementSummarySection(plan)
                    financePostingSection(plan)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Color.appRisk)
                    }
                }
            }
            .disabled(isSaving)
            .navigationTitle(AppLocalization.string("labor.settleFinance.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("labor.settleFinance.confirm")) {
                        Task { await submit() }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("labor.settleFinance.confirm")
                }
            }
            .onAppear {
                if selectedProjectID == nil {
                    selectedProjectID = store.currentEntryProjectID ?? store.projects.first?.id
                }
                selectAllEligible()
            }
            .onChange(of: selectedProjectID) { _, _ in
                selectAllEligible()
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var projectPickerSection: some View {
        Section(AppLocalization.string("范围")) {
            Picker(AppLocalization.string("项目"), selection: $selectedProjectID) {
                Text(AppLocalization.string("选择项目")).tag(nil as UUID?)
                ForEach(store.projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
        }
    }

    private var recordsSelectionSection: some View {
        Section {
            if selectedProjectID == nil {
                Text(AppLocalization.string("labor.settleFinance.pickProjectHint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if candidateRecords.isEmpty {
                Text(AppLocalization.string("labor.settleFinance.emptyCandidates"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Button(AppLocalization.string("labor.settleFinance.selectAll")) {
                        selectAllEligible()
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button(AppLocalization.string("labor.settleFinance.clearAll")) {
                        selectedRecordIDs.removeAll()
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                ForEach(candidateRecords) { record in
                    candidateRow(record)
                }
            }
        } header: {
            Text(AppLocalization.string("labor.settleFinance.recordsSection"))
        }
    }

    private func candidateRow(_ record: LaborRecord) -> some View {
        let isSelected = selectedRecordIDs.contains(record.id)
        let isLinked = record.linkedFinancialRecordID.map(existingFinancialIDs.contains) == true
        let gross = LaborSettlementWorkflowService.lineGross(record)
        let deduction = LaborSettlementWorkflowService.lineDeduction(record)
        let net = ReportBuilder.laborNetPayable(record)
        let label = [record.teamName, record.workType, record.date.storageText]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return Button {
            if isSelected {
                selectedRecordIDs.remove(record.id)
            } else {
                selectedRecordIDs.insert(record.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.appPrimaryAction : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.isEmpty ? record.date.storageText : label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text("\(AppLocalization.string("合计")) \(LaborSettlementScope.displayMoney(gross))")
                        if deduction.isPositive {
                            Text("\(AppLocalization.string("labor.advance.short")) -\(LaborSettlementScope.displayMoney(deduction))")
                                .foregroundStyle(Color.appWarning)
                        }
                        if isLinked {
                            Text(AppLocalization.string("labor.settleFinance.alreadyLinkedBadge"))
                                .foregroundStyle(Color.appRisk)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Text(LaborSettlementScope.displayMoney(net))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.appFinance)
            }
        }
        .buttonStyle(.plain)
    }

    private func settlementSummarySection(_ plan: LaborSettlementFinancePlan) -> some View {
        Section(AppLocalization.string("labor.settleFinance.summarySection")) {
            LabeledContent(AppLocalization.string("记录数"), value: "\(plan.records.count)")
                .monospacedDigit()
            LabeledContent(AppLocalization.string("合计人工费"), value: LaborSettlementScope.displayMoney(plan.grossTotal))
                .monospacedDigit()
            if plan.deductionTotal.isPositive || !plan.deductionTotal.isValid {
                LabeledContent(AppLocalization.string("labor.advance.column"), value: LaborSettlementScope.displayMoney(plan.deductionTotal))
                    .monospacedDigit()
            }
            LabeledContent(AppLocalization.string("labor.netPayable.column"), value: LaborSettlementScope.displayMoney(plan.netPayableMoney))
                .fontWeight(.semibold)
                .monospacedDigit()

            if plan.invalidRecordCount > 0 {
                Text(String(format: AppLocalization.string("labor.settleFinance.invalidCountWarning"), Int64(plan.invalidRecordCount)))
                    .font(.footnote)
                    .foregroundStyle(Color.appRisk)
            }
            if plan.alreadyLinkedCount > 0 {
                Text(String(format: AppLocalization.string("labor.settleFinance.alreadyLinkedWarning"), Int64(plan.alreadyLinkedCount)))
                    .font(.footnote)
                    .foregroundStyle(Color.appRisk)
            }
            if plan.isOverDeducted {
                Text(AppLocalization.string("labor.settleFinance.overDeductedWarning"))
                    .font(.footnote)
                    .foregroundStyle(Color.appRisk)
            }
        }
    }

    private func financePostingSection(_ plan: LaborSettlementFinancePlan) -> some View {
        Section {
            Toggle(AppLocalization.string("labor.settleFinance.createExpenseToggle"), isOn: $createFinancialExpense)
                .accessibilityIdentifier("labor.settleFinance.createExpenseToggle")
            if createFinancialExpense {
                DatePicker(AppLocalization.string("日期"), selection: $paymentDate, displayedComponents: .date)
                TextField(AppLocalization.string("labor.settleFinance.counterpartyPlaceholder"), text: Binding(
                    get: { manualCounterparty ?? plan.suggestedCounterparty },
                    set: { manualCounterparty = $0 }
                ))
                TextField(AppLocalization.string("备注"), text: $note, axis: .vertical).lineLimit(2...4)
            }
        } footer: {
            Text(AppLocalization.string("labor.settleFinance.footer"))
        }
    }
}

private extension LaborSettlementFinanceSheet {
    private func selectAllEligible() {
        let linked = existingFinancialIDs
        selectedRecordIDs = Set(candidateRecords.filter { record in
            let isLinked = record.linkedFinancialRecordID.map(linked.contains) == true
            return !isLinked && LaborSettlementWorkflowService.lineNetDecimal(record) != nil
        }.map(\.id))
    }

    private func submit() async {
        guard canSubmit, let plan else { return }
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            let created = try await store.settleLaborRecordsWithFinance(
                plan: plan,
                counterparty: manualCounterparty ?? plan.suggestedCounterparty,
                date: .day(CalendarDay(date: paymentDate)),
                note: note.isEmpty
                    ? String(format: AppLocalization.string("labor.settleFinance.defaultNoteFmt"), Int64(plan.records.count))
                    : note,
                createFinancialExpense: createFinancialExpense
            )
            let msg = created != nil
                ? AppLocalization.string("labor.settleFinance.successWithFinance")
                : AppLocalization.string("labor.settleFinance.successOnlySettled")
            onCompleted(msg)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
