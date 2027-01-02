import SwiftUI

struct BookCounterpartyDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let summary: BookCounterpartySummary
    let records: [ProjectFinancialRecord]
    let projectsByID: [UUID: String]
    let suppliers: [SupplierProfile]
    let contacts: [ProjectContact]
    let hasLinkedDocument: (ProjectFinancialRecord) -> Bool
    let onEdit: (ProjectFinancialRecord) -> Void
    @State private var showStatementExport = false

    private var unsettledRecords: [ProjectFinancialRecord] {
        records.filter(isUnsettled)
            .sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate {
                    return lhs.dueDate < rhs.dueDate
                }
                return dateSortKey(lhs.date) > dateSortKey(rhs.date)
            }
    }

    private var missingReceiptRecords: [ProjectFinancialRecord] {
        records.filter(isMissingReceipt)
            .sorted { lhs, rhs in
                dateSortKey(lhs.date) > dateSortKey(rhs.date)
            }
    }

    private var receivableAmount: MoneyValue {
        unsettledRecords
            .filter { $0.normalizedDirection == .income }
            .reduce(MoneyValue.zero) { $0 + $1.amount }
    }

    private var payableAmount: MoneyValue {
        unsettledRecords
            .filter { $0.normalizedDirection == .expense }
            .reduce(MoneyValue.zero) { $0 + $1.amount }
    }

    private var missingReceiptCount: Int {
        missingReceiptRecords.count
    }

    private var recentProjectRollups: [BookCounterpartyProjectRollup] {
        let grouped = Dictionary(grouping: ProjectFinancialMetrics.businessRecords(records), by: \.projectId)
        return grouped.map { projectId, rows in
            let latestRecord = rows.max { lhs, rhs in
                dateSortKey(lhs.date) < dateSortKey(rhs.date)
            }
            let unsettled = rows.filter(isUnsettled)
            let receivable = unsettled
                .filter { $0.normalizedDirection == .income }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let payable = unsettled
                .filter { $0.normalizedDirection == .expense }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let missing = rows.filter(isMissingReceipt).count
            return BookCounterpartyProjectRollup(
                projectId: projectId,
                projectName: projectsByID[projectId] ?? AppLocalization.string("未知项目"),
                latestDate: latestRecord?.date ?? .empty,
                receivableAmount: receivable,
                payableAmount: payable,
                unsettledCount: unsettled.count,
                missingReceiptCount: missing
            )
        }
        .sorted { lhs, rhs in
            let lhsDate = dateSortKey(lhs.latestDate)
            let rhsDate = dateSortKey(rhs.latestDate)
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            if lhs.unsettledCount != rhs.unsettledCount {
                return lhs.unsettledCount > rhs.unsettledCount
            }
            return lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
        }
    }

    private var recentRecords: [ProjectFinancialRecord] {
        records.sorted { lhs, rhs in
            let lhsDate = dateSortKey(lhs.date)
            let rhsDate = dateSortKey(rhs.date)
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }

    var body: some View {
        List {
            Section {
                BookCounterpartyHeader(
                    summary: summary, projectCount: recentProjectRollups.count, contactCount: contacts.count,
                    unsettledCount: unsettledRecords.count, missingReceiptCount: missingReceiptRecords.count
                )
            }

            Section(AppLocalization.string("核心指标")) {
                let columns = Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
                LazyVGrid(columns: columns, spacing: AppSpacing.normal) {
                    BookCounterpartyMetricCard(
                        title: AppLocalization.string("应收"),
                        value: AppPrivacyMask.displayMoney(receivableAmount),
                        subtitle: String(format: AppLocalization.string("%lld 笔"), Int64(unsettledRecords.filter(\.isIncomeDirection).count)),
                        tint: .appSuccess
                    )
                    BookCounterpartyMetricCard(
                        title: AppLocalization.string("应付"),
                        value: AppPrivacyMask.displayMoney(payableAmount),
                        subtitle: String(format: AppLocalization.string("%lld 笔"), Int64(unsettledRecords.filter(\.isExpenseDirection).count)),
                        tint: .appRisk
                    )
                    BookCounterpartyMetricCard(
                        title: AppLocalization.string("未结清"),
                        value: String(format: AppLocalization.string("%lld 笔"), Int64(unsettledRecords.count)),
                        subtitle: String(format: AppLocalization.string("合计 %@"), AppPrivacyMask.displayMoney(receivableAmount + payableAmount)),
                        tint: .appWarning
                    )
                    BookCounterpartyMetricCard(
                        title: AppLocalization.string("缺票"),
                        value: String(format: AppLocalization.string("%lld 笔"), Int64(missingReceiptCount)),
                        subtitle: AppLocalization.string("需补票据/资料"),
                        tint: .appFinance
                    )
                }
                LabeledContent(AppLocalization.string("累计收入")) { Text(AppPrivacyMask.displayMoney(summary.incomeAmount)).monospacedDigit() }
                LabeledContent(AppLocalization.string("累计支出")) { Text(AppPrivacyMask.displayMoney(summary.expenseAmount)).monospacedDigit() }
            }

            Section(AppLocalization.string("关联项目")) {
                if recentProjectRollups.isEmpty {
                    Text(AppLocalization.string("暂无项目记录。"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentProjectRollups) { rollup in
                        NavigationLink {
                            ProjectDetailView(projectId: rollup.projectId, initialMode: .finance)
                        } label: {
                            projectRollupRow(rollup)
                        }
                    }
                }
            }

            BookCounterpartyContactsSection(suppliers: suppliers, contacts: contacts)

            Section(AppLocalization.string("未结清账目")) {
                if unsettledRecords.isEmpty {
                    Text(AppLocalization.string("暂无未结清账目。"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(unsettledRecords) { record in
                        Button {
                            onEdit(record)
                        } label: {
                            BookCounterpartyRecordRow(
                                record: record, projectName: projectsByID[record.projectId] ?? AppLocalization.string("未知项目"),
                                showsDueDate: true, isUnsettled: isUnsettled(record), isMissingReceipt: isMissingReceipt(record)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section(AppLocalization.string("缺票记录")) {
                if missingReceiptRecords.isEmpty {
                    Text(AppLocalization.string("暂无缺票记录。"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(missingReceiptRecords) { record in
                        Button {
                            onEdit(record)
                        } label: {
                            BookCounterpartyRecordRow(
                                record: record, projectName: projectsByID[record.projectId] ?? AppLocalization.string("未知项目"),
                                showsDueDate: false, isUnsettled: isUnsettled(record), isMissingReceipt: isMissingReceipt(record)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section(AppLocalization.string("最近流水")) {
                if recentRecords.isEmpty {
                    Text(AppLocalization.string("暂无流水记录。"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentRecords.prefix(12)) { record in
                        Button {
                            onEdit(record)
                        } label: {
                            BookCounterpartyRecordRow(
                                record: record, projectName: projectsByID[record.projectId] ?? AppLocalization.string("未知项目"),
                                showsDueDate: false, isUnsettled: isUnsettled(record), isMissingReceipt: isMissingReceipt(record)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle(summary.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showStatementExport = true
                } label: {
                    Label(AppLocalization.string("counterparty.statement.toolbarAction"), systemImage: "doc.richtext")
                }
                .disabled(ProjectFinancialMetrics.businessRecords(records).isEmpty)
                .accessibilityIdentifier("counterparty.export-statement")
            }
        }
        .sheet(isPresented: $showStatementExport) {
            BookCounterpartyStatementSheet(
                summary: summary,
                records: records,
                projectsByID: projectsByID,
                hasLinkedDocument: hasLinkedDocument
            )
        }
    }

    private func isUnsettled(_ record: ProjectFinancialRecord) -> Bool {
        record.isUnsettledFinancial
    }

    private func isMissingReceipt(_ record: ProjectFinancialRecord) -> Bool {
        ProjectFinancialMetrics.missingReceiptRecords([record], hasLinkedDocument: hasLinkedDocument).isEmpty == false
    }

    private func dateSortKey(_ raw: BusinessDateValue) -> Date {
        Formatters.parseDateOrDateTime(raw) ?? Date.distantPast
    }
}

private extension BookCounterpartyDetailView {
    func projectRollupRow(_ rollup: BookCounterpartyProjectRollup) -> some View {
        let balances = HStack(spacing: AppSpacing.tight) {
            Text(String(format: AppLocalization.string("应收 %@"), AppPrivacyMask.displayMoney(rollup.receivableAmount)))
                .monospacedDigit()
                .foregroundStyle(Color.appSuccess)
            Text(String(format: AppLocalization.string("应付 %@"), AppPrivacyMask.displayMoney(rollup.payableAmount)))
                .monospacedDigit()
                .foregroundStyle(Color.appRisk)
        }
        let alerts = HStack(spacing: 6) {
            if rollup.unsettledCount > 0 {
                Text(String(format: AppLocalization.string("未结清 %lld"), Int64(rollup.unsettledCount)))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.appWarning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.appWarning.opacity(0.12), in: Capsule())
            }
            if rollup.missingReceiptCount > 0 {
                Text(String(format: AppLocalization.string("缺票 %lld"), Int64(rollup.missingReceiptCount)))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.appFinance)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.appFinance.opacity(0.12), in: Capsule())
            }
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(rollup.projectName).font(.callout.weight(.semibold))
                Spacer()
                if !rollup.latestDate.isEmpty {
                    Text(rollup.latestDate).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.tight) {
                    balances
                    if rollup.unsettledCount > 0 || rollup.missingReceiptCount > 0 { alerts }
                }
                VStack(alignment: .leading, spacing: 4) {
                    balances
                    if rollup.unsettledCount > 0 || rollup.missingReceiptCount > 0 { alerts }
                }
            }
            .font(.caption2)
        }
        .padding(.vertical, 2)
    }
}

struct BookCounterpartyProjectRollup: Identifiable {
    let projectId: UUID
    let projectName: String
    let latestDate: BusinessDateValue
    let receivableAmount: MoneyValue
    let payableAmount: MoneyValue
    let unsettledCount: Int
    let missingReceiptCount: Int

    var id: UUID { projectId }
}
