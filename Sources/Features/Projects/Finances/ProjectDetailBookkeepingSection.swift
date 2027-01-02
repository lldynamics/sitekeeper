import SwiftUI

struct ProjectBookkeepingView: View {
    @Environment(DataStore.self) private var store
    let projectID: UUID
    let records: [ProjectFinancialRecord]
    let supplierProfiles: [SupplierProfile]
    let projectContacts: [ProjectContact]
    let projects: [Project]
    let allProjectDocuments: [ProjectDocument]
    let projectCustomerName: String
    let linkedDocuments: (ProjectFinancialRecord) -> [ProjectDocument]
    let onEdit: (ProjectFinancialRecord) -> Void
    let onDelete: (Set<UUID>) -> Void
    let onAddRecord: () -> Void
    let quickFilter: ProjectFinanceJumpFilter
    let onResetQuickFilter: () -> Void

    @State private var directionFilter: BookDirectionFilter = .all
    @State private var ledgerPageIndex = 0
    @State private var unsettledPageIndex = 0
    @State private var counterpartyPageIndex = 0
    @State private var categoryFilter: BookCategoryFilter = .all
    @State private var attachmentFilter: BookAttachmentFilter = .all
    @State private var outstandingFilter: BookOutstandingFilter = .all
    @State private var useDateRange = false
    @State private var startDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var endDate = Date()

    var body: some View {
        let receiptLinks = ProjectFinancialReceiptLinks(documents: allProjectDocuments)
        let hasLinkedDocument = receiptLinks.containsDocument(for:)
        let matching = filteredRecords(hasLinkedDocument: hasLinkedDocument)
        let unattachedCount = ProjectFinancialMetrics.missingReceiptRecords(records, hasLinkedDocument: hasLinkedDocument).count
        let unsettled = unsettledRecords
        let directory = BookCounterpartyDirectory(records: records, supplierProfiles: supplierProfiles,
            projectContacts: projectContacts.filter { $0.isLinked(to: projectID) }, projectCustomerName: projectCustomerName)
        let counterparties = directory.counterpartySummaries(hasLinkedDocument: hasLinkedDocument)
        let ledgerPage = RecordPage(matching, index: ledgerPageIndex)
        let unsettledPage = RecordPage(unsettled, index: unsettledPageIndex)
        let counterpartyPage = RecordPage(counterparties, index: counterpartyPageIndex)
        let currentProject = projects.first(where: { $0.id == projectID })
        let incomeTotal = totalIncome
        let expenseTotal = totalExpense
        let netTotal: MoneyValue? = {
            guard let incomeTotal, let expenseTotal else { return nil }
            let value = incomeTotal - expenseTotal
            return value.isValid ? value : nil
        }()
        Group {
            if let project = currentProject {
                let explanation = ProjectPaidAmountExplanation(project: project, records: records)
                Section(AppLocalization.string("paid_explanation_title")) {
                    LabeledContent(AppLocalization.string("paid_explanation_current"), value: AppPrivacyMask.displayMoney(explanation.effectivePaidAmount))
                    LabeledContent(AppLocalization.string("paid_explanation_source"), value: explanation.source.displayName)
                    LabeledContent(
                        AppLocalization.string("paid_explanation_manual"),
                        value: explanation.manualPaidAmount.isEmpty
                            ? AppLocalization.string("paid_explanation_manual_empty")
                            : AppPrivacyMask.displayMoney(explanation.manualPaidAmount)
                    )
                    LabeledContent(AppLocalization.string("paid_explanation_recorded"), value: AppPrivacyMask.displayMoney(explanation.recordedCollectionAmount))
                    Text(AppLocalization.string("paid_explanation_rule"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if explanation.requiresReconciliation {
                        Label(AppLocalization.string("paid_explanation_mismatch"), systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if explanation.requiresAmountReview {
                        Label(AppLocalization.string("paid_explanation_invalid"), systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Color.appWarning)
                    }
                }
                .accessibilityIdentifier("project.paid-amount-explanation")

                ProjectCostBasisSection(
                    project: project,
                    summary: ProjectCostBasisMetrics.summary(
                        project: project,
                        materials: store.financeStore.materialItems(for: projectID),
                        labor: store.financeStore.laborRecords(for: projectID),
                        records: records
                    )
                )
            }
            ProjectDetailAnchoredSection(AppLocalization.string("成本汇总"), anchor: .finance) {
                NavigationLink { QuotationView(initialProjectId: projectID) } label: {
                    Label(AppLocalization.string("quote_business_selection_title"), systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("project.business-quote-selection")
                NavigationLink { ProjectPaymentPlanView(projectID: projectID) } label: {
                    Label(AppLocalization.string("分期收付款"), systemImage: "calendar.badge.clock")
                }
                .accessibilityIdentifier("project.payment-plans")
                if let project = currentProject {
                    NavigationLink { ProjectWarehouseView(project: project) } label: {
                        Label(AppLocalization.string("项目仓库"), systemImage: "shippingbox")
                    }
                    .accessibilityIdentifier("project.warehouse")
                }
                Button {
                    onAddRecord()
                } label: {
                    Label(AppLocalization.string("记账"), systemImage: "plus.circle.fill")
                }
                NavigationLink { BatchReceiptOCRQueueView(projectID: projectID) } label: {
                    Label(AppLocalization.string("finance.batchOCR.entryTitle"), systemImage: "doc.viewfinder.fill")
                }
                .accessibilityIdentifier("project.batch-receipt-ocr")
                LabeledContent(AppLocalization.string("正式收入"), value: strictAmountText(incomeTotal))
                LabeledContent(AppLocalization.string("正式支出"), value: strictAmountText(expenseTotal))
                LabeledContent(AppLocalization.string("正式净额"), value: strictAmountText(netTotal))
                LabeledContent(AppLocalization.string("未附票据"), value: String(format: AppLocalization.string("%lld 笔"), Int64(unattachedCount)))
                Text(AppLocalization.string("汇总、往来与缺票统计仅计入正式账目。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section(AppLocalization.string("往来单位")) {
                if counterparties.isEmpty {
                    ProjectInlineEmptyState(AppLocalization.string("还没有往来单位"), systemImage: "person.2")
                } else {
                    ForEach(counterpartyPage.items) { summary in
                        NavigationLink {
                            LiveBookCounterpartyDetail(projectID: projectID, key: summary.id, onEdit: onEdit)
                        } label: {
                            BookCounterpartySummaryRow(summary: summary)
                        }
                        .buttonStyle(.plain)
                    }
                    RecordPageControls(index: counterpartyPage.index, count: counterpartyPage.count, selection: $counterpartyPageIndex)
                }
            }

            Section(String(format: AppLocalization.string("未结清 (%lld)"), Int64(unsettled.count))) {
                if unsettled.isEmpty {
                    ProjectInlineEmptyState(AppLocalization.string("没有未结清记录"), systemImage: "checkmark.seal")
                } else {
                    ForEach(unsettledPage.items) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(Formatters.displayDateText(record.date))
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(record.dueDate)
                                    .font(.caption2)
                                    .foregroundStyle(Color.appWarning)
                            }
                            HStack(spacing: AppSpacing.tight) {
                                Text(directory.counterpartyDisplayName(record.counterparty))
                                Text(record.normalizedDirection.displayName)
                                    .foregroundStyle(record.normalizedDirection == .income ? Color.appSuccess : .appRisk)
                                Text(AppPrivacyMask.displayMoney(record.amount))
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            BookCounterpartyMatchStrip(match: directory.counterpartyMatch(for: record.counterparty))
                        }
                    }
                    RecordPageControls(index: unsettledPage.index, count: unsettledPage.count, selection: $unsettledPageIndex)
                }
            }

            if let quickFilterLabel {
                Section(AppLocalization.string("快速筛选")) {
                    HStack {
                        Text(String(format: AppLocalization.string("当前: %@"), quickFilterLabel))
                        Spacer()
                        Button(AppLocalization.string("清除")) {
                            resetToDefaultFilters()
                            onResetQuickFilter()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }

            if !records.isEmpty {
                Section(AppLocalization.string("筛选")) {
                    Picker(AppLocalization.string("收支"), selection: $directionFilter) {
                        ForEach(BookDirectionFilter.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker(AppLocalization.string("票据类型"), selection: $categoryFilter) {
                        ForEach(BookCategoryFilter.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    Picker(AppLocalization.string("票据附件"), selection: $attachmentFilter) {
                        ForEach(BookAttachmentFilter.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    Picker(AppLocalization.string("状态"), selection: $outstandingFilter) {
                        ForEach(BookOutstandingFilter.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    Toggle(AppLocalization.string("限定日期范围"), isOn: $useDateRange)
                    if useDateRange {
                        DatePicker(AppLocalization.string("开始"), selection: $startDate, displayedComponents: .date)
                        DatePicker(AppLocalization.string("结束"), selection: $endDate, displayedComponents: .date)
                    }
                }
            }

            Section(String(format: AppLocalization.string("流水 (%lld)"), Int64(matching.count))) {
                if matching.isEmpty {
                    ProjectInlineEmptyState(
                        records.isEmpty ? AppLocalization.string("还没有账目") : AppLocalization.string("没有匹配账目"),
                        systemImage: "tray",
                        detail: records.isEmpty ? AppLocalization.string("先记一笔收入或支出。") : AppLocalization.string("调整筛选条件或新增一笔。")
                    )
                } else {
                    ForEach(ledgerPage.items) { record in
                        Button {
                            onEdit(record)
                        } label: {
                            ProjectFinancialLedgerRow(record: record, linkedAttachmentCount: linkedDocuments(record).count)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { ledgerPage.items.indices.contains($0) ? ledgerPage.items[$0].id : nil }
                        onDelete(Set(ids))
                    }
                    RecordPageControls(index: ledgerPage.index, count: ledgerPage.count, selection: $ledgerPageIndex)
                }
            }
        }
        .onAppear {
            applyQuickFilter(quickFilter)
        }
        .onChange(of: quickFilter) { _, newValue in
            applyQuickFilter(newValue)
        }
        .onChange(of: directionFilter) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: categoryFilter) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: attachmentFilter) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: outstandingFilter) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: useDateRange) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: startDate) { _, _ in ledgerPageIndex = 0 }
        .onChange(of: endDate) { _, _ in ledgerPageIndex = 0 }
    }
}

private struct ProjectCostBasisSection: View {
    let project: Project
    let summary: ProjectCostBasisSummary

    var body: some View {
        Section(AppLocalization.string("cost_basis_title")) {
            LabeledContent(AppLocalization.string("cost_basis_material"), value: componentText(summary.material))
            LabeledContent(AppLocalization.string("cost_basis_labor"), value: componentText(summary.labor))
            LabeledContent(AppLocalization.string("cost_basis_expense"), value: expenseText)
            LabeledContent(AppLocalization.string("cost_basis_profit"), value: amountText(summary.estimatedProfit(contract: project.contractAmount)))
            Text(AppLocalization.string("cost_basis_explanation"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if summary.material.amount == nil || summary.labor.amount == nil || summary.formalExpense == nil {
                Label(AppLocalization.string("cost_basis_incomplete"), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.appWarning)
            }
        }
        .accessibilityIdentifier("project.cost-basis")
    }

    private var expenseText: String {
        guard summary.formalExpenseCount > 0 else { return AppLocalization.string("cost_basis_no_expenses") }
        return amountText(summary.formalExpense)
    }

    private func componentText(_ component: ProjectCostComponent) -> String {
        let source: String
        switch component.source {
        case .details: source = AppLocalization.string("cost_basis_source_details")
        case .manual: source = AppLocalization.string("cost_basis_source_manual")
        case .unavailable: source = AppLocalization.string("cost_basis_source_missing")
        }
        return "\(amountText(component.amount)) · \(source)"
    }

    private func amountText(_ amount: MoneyValue?) -> String {
        amount.map { AppPrivacyMask.displayMoney($0) } ?? AppLocalization.string("cost_basis_unknown")
    }
}

private extension ProjectBookkeepingView {
    private func filteredRecords(hasLinkedDocument: (ProjectFinancialRecord) -> Bool) -> [ProjectFinancialRecord] {
        let calendar = Calendar.current
        let dayRange: Range<Date>? = if useDateRange {
            calendar.startOfDay(for: min(startDate, endDate))
                ..< ProjectDayContext(now: max(startDate, endDate), calendar: calendar).nextDayStart
        } else {
            nil
        }
        return records.filter { record in
            if !directionFilter.matches(record) { return false }
            if !categoryFilter.matches(record) { return false }
            if !attachmentFilter.matches(record, hasLinkedDocument: hasLinkedDocument) { return false }
            if !outstandingFilter.matches(record) { return false }
            if let dayRange {
                guard let date = record.date.date(in: calendar.timeZone), dayRange.contains(date) else { return false }
            }
            return true
        }
    }

    private var totalIncome: MoneyValue? {
        strictLedgerTotal(records.filter { $0.isIncomeDirection })
    }

    private var totalExpense: MoneyValue? {
        strictLedgerTotal(records.filter { $0.isExpenseDirection })
    }

    private func strictLedgerTotal(_ candidates: [ProjectFinancialRecord]) -> MoneyValue? {
        var total = MoneyValue.zero
        for record in candidates where record.projectId == projectID && record.countsInBusinessMetrics {
            guard record.amount.isValid, !record.amount.isNegative else { return nil }
            total += record.amount
            guard total.isValid else { return nil }
        }
        return total
    }

    private func strictAmountText(_ value: MoneyValue?) -> String {
        value.map { AppPrivacyMask.displayMoney($0) } ?? AppLocalization.string("cost_basis_unknown")
    }

    private var unsettledRecords: [ProjectFinancialRecord] {
        records
            .filter(\.isUnsettledFinancial)
            .sorted {
                if $0.dueDate != $1.dueDate { return $0.dueDate < $1.dueDate }
                return $0.date > $1.date
            }
    }

    private var quickFilterLabel: String? {
        switch quickFilter {
        case .none:
            return nil
        case .unsettled:
            return AppLocalization.string("应收付")
        case .missingReceipt:
            return AppLocalization.string("缺票")
        }
    }

    private func resetToDefaultFilters() {
        directionFilter = .all
        categoryFilter = .all
        attachmentFilter = .all
        outstandingFilter = .all
        useDateRange = false
    }

    private func applyQuickFilter(_ filter: ProjectFinanceJumpFilter) {
        switch filter {
        case .none:
            return
        case .unsettled:
            directionFilter = .all
            categoryFilter = .all
            attachmentFilter = .all
            outstandingFilter = .activeWithDueDate
            useDateRange = false
        case .missingReceipt:
            directionFilter = .all
            categoryFilter = .all
            attachmentFilter = .unattached
            outstandingFilter = .all
            useDateRange = false
        }
    }
}
