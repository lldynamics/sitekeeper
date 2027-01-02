import Accessibility
import SwiftUI

struct ProjectBusinessSummary {
    var quoteTotal: MoneyValue
    var contractAmount: MoneyValue
    var paidAmount: MoneyValue
    var receivableAmount: MoneyValue
    /// Kept for older benchmark adapters; completion dates are not payment aging.
    var receivableAgeDays: Int? = nil
    var recentCollection: CollectionSnapshot?
    var materialCost: MoneyValue
    var laborCostAmount: MoneyValue
    var pendingMaterialCount: Int
    var unpricedQuoteCount: Int
    var scope: ProjectBusinessScope? = nil

    var collectedAmountText: String {
        paidAmount.isValid ? ReportBuilder.money(paidAmount) : AppLocalization.string("cost_basis_unknown")
    }

    var estimatedProfit: MoneyValue {
        contractAmount - materialCost - laborCostAmount
    }

    var pendingCount: Int {
        pendingMaterialCount + unpricedQuoteCount
    }

    var unpaidAmount: MoneyValue {
        receivableAmount
    }
}

/// Optional values represent incomplete or ambiguous inputs, never zero.
struct ProjectBusinessScope {
    let contractAmount: MoneyValue?
    let contractUnpaid: MoneyValue?
    let selectedQuoteAmount: MoneyValue?
    let hasQuotes: Bool
    let quoteProjectsNeedingReview: Int
    let materialEstimate: MoneyValue?
    let laborEstimate: MoneyValue?
    let formalExpense: MoneyValue?
    let formalExpenseCount: Int
    let estimatedProfit: MoneyValue?
    let duePlanAmount: MoneyValue?
    let futurePlanAmount: MoneyValue?
    let readyPlanCount: Int
    let plansNeedingReview: Int
    let projectsWithoutPlan: Int
}

struct ProjectBusinessCardsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    @State private var showFullMetrics = false
    let summary: ProjectBusinessSummary
    var onOpenCore: (() -> Void)? = nil
    var onOpenInsight: (() -> Void)? = nil
    var onOpenReceivableAging: (() -> Void)? = nil
    var onOpenRecentCollection: (() -> Void)? = nil
    var onOpenCostAnomaly: (() -> Void)? = nil
    var onOpenProfitRisk: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible(), spacing: AppSpacing.tight)]
                    : [GridItem(.adaptive(minimum: 240), spacing: AppSpacing.tight)],
                spacing: AppSpacing.tight
            ) {
                ProjectBusinessMetricCard(
                    title: AppLocalization.string("project.business.core.title"),
                    systemImage: "chart.bar.xaxis",
                    tint: .appDoc,
                    metrics: coreMetrics,
                    action: onOpenCore
                )

                ProjectBusinessMetricCard(
                    title: AppLocalization.string("project.business.insights.title"),
                    systemImage: "waveform.path.ecg",
                    tint: .appPrimaryAction,
                    metrics: insightMetrics,
                    action: onOpenInsight
                )
            }

            Button {
                showFullMetrics.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showFullMetrics ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                    Text(
                        showFullMetrics
                            ? AppLocalization.string("project.business.collapseMetrics")
                            : String(format: AppLocalization.string("project.business.showAllMetrics"), Int64(7))
                    )
                    .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.appPrimaryAction)
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
                .background(Color.appSubCardBackground, in: RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                        .stroke(Color.appEngineeringStroke, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("dashboard-business-metrics-toggle")

            if privacyMaskAmountsEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                        .font(.caption2)
                    Text(AppLocalization.string("dashboard.privacy.amountsHiddenNote"))
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            } else {
                let bars = overviewChartBars
                if !bars.isEmpty {
                    ProjectBusinessOverviewChart(bars: bars)
                }
            }
        }
    }
}

private extension ProjectBusinessCardsView {
    var coreMetrics: [ProjectBusinessCardMetric] {
        var rows: [ProjectBusinessCardMetric] = [
            .init(title: AppLocalization.string("project.business.contract"), value: optionalMoney(summary.scope?.contractAmount)),
            .init(title: AppLocalization.string("project.business.collected"), value: maskedMoney(summary.collectedAmountText), color: .appSuccess),
            .init(title: AppLocalization.string("business_scope_contract_unpaid"), value: optionalMoney(summary.scope?.contractUnpaid), color: summary.unpaidAmount > 0 ? .appPrimaryAction : .secondary),
            .init(title: AppLocalization.string("project.business.estimatedGrossProfit"), value: optionalMoney(summary.scope?.estimatedProfit), color: profitColor(summary))
        ]
        if showFullMetrics {
            rows.append(contentsOf: [
                .init(title: AppLocalization.string("business_scope_selected_quote"), value: selectedQuoteText(summary), color: .appPrimaryAction),
                .init(title: AppLocalization.string("cost_basis_material"), value: optionalMoney(summary.scope?.materialEstimate), color: .appDoc),
                .init(title: AppLocalization.string("cost_basis_labor"), value: optionalMoney(summary.scope?.laborEstimate), color: .appWarning),
                .init(title: AppLocalization.string("cost_basis_expense"), value: expenseText(summary), color: .appFinance),
                .init(title: AppLocalization.string("project.business.pending"), value: "\(summary.pendingCount)", color: summary.pendingCount > 0 ? .appPrimaryAction : .secondary)
            ])
        }
        return rows
    }

    var insightMetrics: [ProjectBusinessCardMetric] {
        var rows: [ProjectBusinessCardMetric] = [
            .init(
                title: AppLocalization.string("business_scope_due_plan"),
                value: planAmountText(summary, isDue: true),
                color: planAmountColor(summary),
                action: onOpenReceivableAging,
                accessibilityIdentifier: "dashboard-business-receivable-aging"
            )
        ]
        if showFullMetrics {
            rows.append(contentsOf: [
                .init(
                    title: AppLocalization.string("business_scope_future_plan"),
                    value: planAmountText(summary, isDue: false),
                    color: planAmountColor(summary),
                    action: onOpenReceivableAging,
                    accessibilityIdentifier: "dashboard-business-receivable-future"
                ),
                .init(
                    title: AppLocalization.string("business_scope_plan_coverage"),
                    value: planCoverageText(summary),
                    color: planAmountColor(summary),
                    action: onOpenReceivableAging,
                    accessibilityIdentifier: "dashboard-business-receivable-review"
                )
            ])
        }
        rows.append(contentsOf: [
            .init(
                title: AppLocalization.string("project.business.recentCollection"),
                value: recentCollectionText(summary),
                color: recentCollectionColor(summary),
                action: onOpenRecentCollection,
                accessibilityIdentifier: "dashboard-business-recent-collection"
            ),
            .init(
                title: AppLocalization.string("project.business.costException"),
                value: costAnomalyText(summary),
                color: costAnomalyColor(summary),
                action: onOpenCostAnomaly,
                accessibilityIdentifier: "dashboard-business-cost-anomaly"
            ),
            .init(
                title: AppLocalization.string("project.business.profitRisk"),
                value: profitRiskText(summary),
                color: profitRiskColor(summary),
                action: onOpenProfitRisk,
                accessibilityIdentifier: "dashboard-business-profit-risk"
            )
        ])
        return rows
    }

    var overviewChartBars: [ProjectBusinessChartBar] {
        var bars: [ProjectBusinessChartBar] = []
        if let contract = summary.scope?.contractAmount, contract.isValid, contract > 0 {
            bars.append(.init(id: "contract", label: AppLocalization.string("project.business.contract"), amount: contract, color: .appPrimaryAction))
        }
        if summary.paidAmount.isValid, summary.paidAmount > 0 {
            bars.append(.init(id: "collected", label: AppLocalization.string("project.business.collected"), amount: summary.paidAmount, color: .appSuccess))
        }
        if let material = summary.scope?.materialEstimate, material.isValid, material > 0 {
            bars.append(.init(id: "material", label: AppLocalization.string("cost_basis_material"), amount: material, color: .appDoc))
        }
        if let labor = summary.scope?.laborEstimate, labor.isValid, labor > 0 {
            bars.append(.init(id: "labor", label: AppLocalization.string("cost_basis_labor"), amount: labor, color: .appWarning))
        }
        if let expense = summary.scope?.formalExpense, expense.isValid, expense > 0 {
            bars.append(.init(id: "expense", label: AppLocalization.string("cost_basis_expense"), amount: expense, color: .appFinance))
        }
        return bars
    }

    private func maskedMoney(_ text: String) -> String {
        AppPrivacyMask.money(text, masked: privacyMaskAmountsEnabled)
    }

    private func optionalMoney(_ amount: MoneyValue?) -> String {
        guard let amount else { return AppLocalization.string("cost_basis_unknown") }
        return maskedMoney(ReportBuilder.money(amount))
    }

    private func selectedQuoteText(_ summary: ProjectBusinessSummary) -> String {
        guard let scope = summary.scope else { return AppLocalization.string("cost_basis_unknown") }
        guard scope.hasQuotes else { return AppLocalization.string("business_scope_no_quotes") }
        if scope.quoteProjectsNeedingReview > 0 {
            return String(format: AppLocalization.string("business_scope_projects_review"), Int64(scope.quoteProjectsNeedingReview))
        }
        return optionalMoney(scope.selectedQuoteAmount)
    }

    private func expenseText(_ summary: ProjectBusinessSummary) -> String {
        guard let scope = summary.scope else { return AppLocalization.string("cost_basis_unknown") }
        guard scope.formalExpenseCount > 0 else { return AppLocalization.string("cost_basis_no_expenses") }
        return optionalMoney(scope.formalExpense)
    }

    private func profitColor(_ summary: ProjectBusinessSummary) -> Color {
        guard let profit = summary.scope?.estimatedProfit else { return .appWarning }
        return profit >= 0 ? .appSuccess : .appRisk
    }

    private func planAmountText(_ summary: ProjectBusinessSummary, isDue: Bool) -> String {
        guard let scope = summary.scope else { return AppLocalization.string("cost_basis_unknown") }
        if scope.plansNeedingReview > 0 { return AppLocalization.string("business_scope_plan_review") }
        guard scope.readyPlanCount > 0 else { return AppLocalization.string("business_scope_no_plan") }
        return optionalMoney(isDue ? scope.duePlanAmount : scope.futurePlanAmount)
    }

    private func planCoverageText(_ summary: ProjectBusinessSummary) -> String {
        guard let scope = summary.scope else { return AppLocalization.string("cost_basis_unknown") }
        return String(format: AppLocalization.string("business_scope_plan_coverage_format"),
                      Int64(scope.projectsWithoutPlan), Int64(scope.plansNeedingReview))
    }

    private func planAmountColor(_ summary: ProjectBusinessSummary) -> Color {
        guard let scope = summary.scope else { return .appWarning }
        if scope.plansNeedingReview > 0 || scope.projectsWithoutPlan > 0 { return .appWarning }
        return (scope.duePlanAmount?.isPositive ?? false) ? .appFinance : .secondary
    }

    private func recentCollectionText(_ summary: ProjectBusinessSummary) -> String {
        guard let collection = summary.recentCollection else { return AppLocalization.string("project.business.noRecentCollection") }
        return DashboardSubtitleBuilder.datedAmount(
            collection.date.storageText,
            amount: maskedMoney(ReportBuilder.money(collection.amount)),
            projectName: collection.projectName
        )
    }

    private func recentCollectionColor(_ summary: ProjectBusinessSummary) -> Color {
        summary.recentCollection == nil ? .secondary : .appSuccess
    }

    private func costAnomalyText(_ summary: ProjectBusinessSummary) -> String {
        guard let material = summary.scope?.materialEstimate, let labor = summary.scope?.laborEstimate,
              summary.scope?.contractAmount != nil else { return AppLocalization.string("cost_basis_unknown") }
        let totalCost = material + labor
        guard totalCost.isValid else { return AppLocalization.string("cost_basis_unknown") }
        let pendingCount = summary.pendingCount
        guard summary.contractAmount > 0 else { return AppLocalization.string("project.business.missingContractAmount") }
        guard totalCost > 0 else {
            return pendingCount > 0
                ? String(format: AppLocalization.string("project.business.pendingItems"), Int64(pendingCount))
                : AppLocalization.string("project.business.noCostRecorded")
        }
        let ratio = totalCost / summary.contractAmount
        if ratio > 1 {
            return String(
                format: AppLocalization.string("project.business.overContract"),
                maskedMoney(ReportBuilder.money(totalCost - summary.contractAmount))
            )
        }
        if ratio >= 0.85 {
            return String(format: AppLocalization.string("project.business.costRatio"), percent(ratio))
        }
        if pendingCount > 0 {
            return String(format: AppLocalization.string("project.business.pendingItems"), Int64(pendingCount))
        }
        return String(format: AppLocalization.string("project.business.normalCostRatio"), percent(ratio))
    }

    private func costAnomalyColor(_ summary: ProjectBusinessSummary) -> Color {
        guard let material = summary.scope?.materialEstimate, let labor = summary.scope?.laborEstimate,
              summary.scope?.contractAmount != nil else { return .appWarning }
        let totalCost = material + labor
        guard totalCost.isValid else { return .appWarning }
        guard summary.contractAmount > 0 else { return .appPrimaryAction }
        guard totalCost > 0 else { return summary.pendingCount > 0 ? .appPrimaryAction : .secondary }
        let ratio = totalCost / summary.contractAmount
        if ratio > 1 { return .appRisk }
        if ratio >= 0.85 { return .appPrimaryAction }
        if summary.pendingCount > 0 { return .appPrimaryAction }
        return .appSuccess
    }

    private func profitRiskText(_ summary: ProjectBusinessSummary) -> String {
        guard let profit = summary.scope?.estimatedProfit else { return AppLocalization.string("cost_basis_unknown") }
        guard summary.contractAmount > 0 else { return AppLocalization.string("project.business.missingContractAmount") }
        let margin = profit / summary.contractAmount
        if profit < 0 {
            return String(format: AppLocalization.string("project.business.lossAmount"), maskedMoney(ReportBuilder.money(profit.magnitude)))
        }
        if margin < 0.10 {
            return String(format: AppLocalization.string("project.business.lowMargin"), percent(margin))
        }
        if margin < 0.20 {
            return String(format: AppLocalization.string("project.business.watchMargin"), percent(margin))
        }
        return String(format: AppLocalization.string("project.business.healthyMargin"), percent(margin))
    }

    private func profitRiskColor(_ summary: ProjectBusinessSummary) -> Color {
        guard let profit = summary.scope?.estimatedProfit else { return .appWarning }
        guard summary.contractAmount > 0 else { return .appPrimaryAction }
        let margin = profit / summary.contractAmount
        if profit < 0 { return .appRisk }
        if margin < 0.10 { return .appRisk }
        if margin < 0.20 { return .appPrimaryAction }
        return .appSuccess
    }

    private func percent(_ value: Decimal) -> String {
        value.formatted(.percent.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
    }
}

struct ProjectBusinessChartBar: Identifiable {
    let id: String
    let label: String
    let amount: MoneyValue
    let color: Color

    var chartValue: Double {
        NSDecimalNumber(decimal: amount.calculationValue).doubleValue
    }
}

struct ProjectBusinessChartDescriptor: AXChartDescriptorRepresentable {
    let bars: [ProjectBusinessChartBar]

    var maximum: Double { bars.map(\.chartValue).max() ?? 1 }

    func makeChartDescriptor() -> AXChartDescriptor {
        let amount = AppLocalization.string("project.business.chart.amount")
        let categories = AXCategoricalDataAxisDescriptor(
            title: AppLocalization.string("project.business.chart.category"), categoryOrder: bars.map(\.label)
        )
        let currency = AppCurrency.current
        let values = AXNumericDataAxisDescriptor(title: amount, range: 0...maximum, gridlinePositions: []) {
            currency.formatGrouped(decimal: Decimal($0))
        }
        let points = bars.map { AXDataPoint(x: $0.label, y: $0.chartValue, label: ReportBuilder.money($0.amount)) }
        return AXChartDescriptor(
            title: AppLocalization.string("project.business.chart.title"), xAxis: categories, yAxis: values,
            series: [AXDataSeriesDescriptor(name: amount, isContinuous: false, dataPoints: points)]
        )
    }
}

private struct ProjectBusinessOverviewChart: View {
    let bars: [ProjectBusinessChartBar]

    var body: some View {
        let descriptor = ProjectBusinessChartDescriptor(bars: bars)
        let maximum = descriptor.maximum
        VStack(alignment: .leading, spacing: AppSpacing.normal) {
            Label(AppLocalization.string("project.business.chart.title"), systemImage: "chart.bar.doc.horizontal")
                .font(.caption.weight(.semibold))
                .accessibilityChartDescriptor(descriptor)
            ForEach(bars) { bar in
                let category = Text(bar.label)
                let amount = Text(ReportBuilder.money(bar.amount)).monospacedDigit().fontWeight(.semibold)
                VStack(alignment: .leading, spacing: AppSpacing.compact) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.tight) {
                            category.fixedSize()
                            Spacer(minLength: 0)
                            amount.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: AppSpacing.compact) {
                            category
                            amount
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    ProgressView(value: bar.chartValue, total: maximum)
                        .progressViewStyle(.linear)
                        .tint(bar.color)
                        .accessibilityHidden(true)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("dashboard-business-chart-\(bar.id)")
            }
        }
        .padding(AppSpacing.normal)
        .background(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous).fill(Color.appSubCardBackground))
        .overlay(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous).stroke(Color.appEngineeringStroke, lineWidth: 1))
    }
}
