import Charts
import SwiftUI
import UniformTypeIdentifiers

struct ProjectProfitabilityDashboardView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var filter: ProjectProfitabilityFilter = .all
    @State private var sort: ProjectProfitabilitySort = .profitDesc
    @State private var exportPayload: ExportPayload?
    @State private var showExporter = false
    @State private var exportTask: Task<Void, Never>?
    @State private var notice: OperationToastNotice?

    private struct ChartBarPoint: Identifiable {
        let id: String
        let projectName: String
        let series: String
        let amount: Double
    }

    private struct CostSlice: Identifiable {
        let id: String
        let category: String
        let amount: Double
    }

    private func makeSummary() -> ProjectProfitabilitySummary {
        ProjectProfitabilityAnalytics.build(
            projects: store.projects,
            materials: store.materialItems,
            laborRecords: store.laborRecords,
            financialRecords: store.projectFinancialRecords,
            filter: filter,
            sort: sort
        )
    }

    private func comparisonPoints(_ summary: ProjectProfitabilitySummary) -> [ChartBarPoint] {
        let labels = [AppLocalization.string("合同金额"), AppLocalization.string("已收款"), AppLocalization.string("profit_col_ref_cost")]
        return summary.rows.prefix(6).enumerated().flatMap { index, row -> [ChartBarPoint] in
            let name = "\(index + 1) · " + String(row.project.name.prefix(8))
            let amounts = [row.contractAmount, row.collectedAmount, row.referenceCost]
            return zip(labels, amounts).compactMap { label, amount in
                guard let amount else { return nil }
                return ChartBarPoint(id: "\(row.id)-\(label)", projectName: name, series: label,
                                     amount: NSDecimalNumber(decimal: amount).doubleValue)
            }
        }
    }

    private func costSlices(_ summary: ProjectProfitabilitySummary) -> [CostSlice] {
        guard let material = summary.totalMaterialCost, let labor = summary.totalLaborCost else { return [] }
        let items = [
            (AppLocalization.string("profit_col_material_cost"), material),
            (AppLocalization.string("profit_col_labor_cost"), labor)
        ]
        return items.compactMap { title, value in
            let d = NSDecimalNumber(decimal: value).doubleValue
            return d > 0 ? CostSlice(id: title, category: title, amount: d) : nil
        }
    }

    @ViewBuilder
    private func financialSections(_ summary: ProjectProfitabilitySummary) -> some View {
        if AppPrivacyMask.isEnabledForDisplay {
            Label(AppLocalization.string("隐藏经营金额"), systemImage: "eye.slash")
            Section(AppLocalization.string("profit_project_list_section")) {
                ForEach(summary.rows) { row in
                    NavigationLink(row.project.name) {
                        ProjectDetailView(projectId: row.project.id, initialMode: .finance)
                    }
                }
            }
        } else {
            let points = comparisonPoints(summary)
            let costs = costSlices(summary)
            kpiSection(summary)
            if !points.isEmpty { comparisonChartSection(points, totalProjectCount: summary.rows.count) }
            if !costs.isEmpty { costBreakdownSection(costs) }
            projectRowsSection(summary)
        }
    }

    var body: some View {
        let summary = makeSummary()
        return List {
            filterSection
            if summary.rows.isEmpty {
                ContentUnavailableView(
                    AppLocalization.string("profit_empty_title"),
                    systemImage: "chart.bar.xaxis",
                    description: Text(AppLocalization.string("profit_empty_desc"))
                )
            } else {
                financialSections(summary)
            }
        }
        .navigationTitle(AppLocalization.string("profit_dashboard_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        export(summary, asSpreadsheet: true)
                    } label: {
                        Label(AppLocalization.string("profit_export_xlsx"), systemImage: "tablecells")
                    }
                    Button {
                        export(summary, asSpreadsheet: false)
                    } label: {
                        Label(AppLocalization.string("profit_export_pdf"), systemImage: "doc.richtext")
                    }
                } label: {
                    if exportTask != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.up").visibleIconStyle()
                    }
                }
                .buttonStyle(.appIcon())
                .disabled(summary.rows.isEmpty || exportTask != nil)
                .accessibilityLabel(AppLocalization.string("profit_export_menu"))
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: ExportDocument(data: exportPayload?.data ?? Data()),
            contentType: exportPayload?.contentType ?? .pdf,
            defaultFilename: exportPayload?.defaultFilename ?? AppLocalization.string("profit_export_pdf_filename")
        ) { result in
            let outcome = ExportCompletionHandler.evaluate(result, source: "ProjectProfitabilityDashboardView")
            notice = ExportCompletionHandler.notice(for: outcome) { showExporter = true }
        }
        .operationToast(notice: $notice)
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
        }
    }

    private var filterSection: some View {
        Section {
            FilterChipBar(
                options: ProjectProfitabilityFilter.allCases,
                selection: $filter,
                title: { $0.displayName }
            )
            Picker(AppLocalization.string("profit_sort_label"), selection: $sort) {
                ForEach(ProjectProfitabilitySort.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
        }
    }

    private func kpiSection(_ summary: ProjectProfitabilitySummary) -> some View {
        let columns = Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
        return Section(AppLocalization.string("profit_kpi_section")) {
            LazyVGrid(columns: columns, spacing: 10) {
                kpiCard(
                    title: AppLocalization.string("合同金额"),
                    value: displayMoney(summary.totalContract),
                    subtitle: "\(summary.rows.count) \(AppLocalization.string("项目"))",
                    tint: .appPrimaryAction
                )
                kpiCard(
                    title: AppLocalization.string("已收款"),
                    value: displayMoney(summary.totalCollected),
                    subtitle: summary.overallCollectionRate.map { String(format: "%.0f%%", $0 * 100) } ?? "--",
                    tint: .appSuccess
                )
                kpiCard(
                    title: AppLocalization.string("profit_col_ref_cost"),
                    value: displayMoney(summary.totalReferenceCost),
                    subtitle: String(format: AppLocalization.string("profit_risk_count_fmt"), Int64(summary.atRiskCount)),
                    tint: .appWarning
                )
                kpiCard(
                    title: AppLocalization.string("profit_col_gross_profit"),
                    value: displayMoney(summary.totalGrossProfit),
                    subtitle: summary.overallProfitMargin.map { String(format: "%.1f%%", $0 * 100) } ?? "--",
                    tint: profitColor(summary.totalGrossProfit)
                )
            }
            .padding(.vertical, 4)
            LabeledContent(AppLocalization.string("cost_basis_expense")) { Text(displayMoney(summary.totalFormalExpense)).monospacedDigit() }
            LabeledContent(AppLocalization.string("已结流水净额")) { Text(displayMoney(summary.totalNetCashflow)).monospacedDigit() }
            Text(AppLocalization.string("cost_basis_explanation")).font(.footnote).foregroundStyle(.secondary)
            Text(AppLocalization.string("已结流水净额只统计正式账目中未标记为未结清的收入与支出，不含手填收款和估算成本。"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func comparisonChartSection(_ comparisonPoints: [ChartBarPoint], totalProjectCount: Int) -> some View {
        let seriesLabel = AppLocalization.string("profit_chart_series_label")
        return Section(AppLocalization.string("profit_chart_comparison_title")) {
            Chart(comparisonPoints) { point in
                BarMark(
                    x: .value(AppLocalization.string("项目"), point.projectName),
                    y: .value(AppLocalization.string("金额"), point.amount)
                )
                .foregroundStyle(by: .value(seriesLabel, point.series))
                .position(by: .value(seriesLabel, point.series))
            }
            .chartForegroundStyleScale([
                AppLocalization.string("合同金额"): Color.appPrimaryAction,
                AppLocalization.string("已收款"): Color.appSuccess,
                AppLocalization.string("profit_col_ref_cost"): Color.appWarning
            ])
            .frame(height: 210)
            .padding(.vertical, 6)
            if totalProjectCount > 6 {
                Text(String(format: AppLocalization.string("profit_chart_top_n_caption"), Int64(6), Int64(totalProjectCount)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func costBreakdownSection(_ costSlices: [CostSlice]) -> some View {
        Section(AppLocalization.string("profit_chart_cost_breakdown_title")) {
            Chart(costSlices) { slice in
                BarMark(
                    x: .value(AppLocalization.string("金额"), slice.amount),
                    y: .value(AppLocalization.string("分类"), slice.category)
                )
                .foregroundStyle(by: .value(AppLocalization.string("分类"), slice.category))
                .annotation(position: .trailing) {
                    Text(AppPrivacyMask.displayMoney(ReportBuilder.money(MoneyValue(Decimal(slice.amount)))))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .chartLegend(.hidden)
            .frame(height: CGFloat(max(costSlices.count, 1) * 44 + 16))
            .padding(.vertical, 4)
        }
    }

    private func projectRowsSection(_ summary: ProjectProfitabilitySummary) -> some View {
        Section(AppLocalization.string("profit_project_list_section")) {
            ForEach(summary.rows) { row in
                NavigationLink {
                    ProjectDetailView(projectId: row.project.id, initialMode: .finance)
                } label: {
                    profitRowView(row)
                }
            }
        }
    }
}

private extension ProjectProfitabilityDashboardView {
    func profitRowView(_ row: ProjectProfitabilityRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.project.name).font(.body.weight(.semibold))
                Spacer()
                Text(row.risk.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(riskColor(row.risk))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(riskColor(row.risk).opacity(0.14)))
            }
            HStack {
                Text("\(AppLocalization.string("合同金额")) \(displayMoney(row.contractAmount))")
                Spacer()
                Text("\(AppLocalization.string("profit_col_ref_cost")) \(displayMoney(row.referenceCost))")
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            HStack {
                Text("\(AppLocalization.string("profit_col_gross_profit")) \(displayMoney(row.grossProfit))")
                    .foregroundStyle(profitColor(row.grossProfit))
                Spacer()
                if let margin = row.profitMargin {
                    Text(String(format: "%.1f%%", margin * 100))
                        .foregroundStyle(riskColor(row.risk))
                }
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()

            LabeledContent(AppLocalization.string("已结流水净额")) {
                Text(displayMoney(row.netCashflow)).monospacedDigit()
            }
            .font(.caption)
            if let rate = row.collectionRate {
                collectionProgressBar(rate)
            }
        }
        .padding(.vertical, 4)
    }

    func collectionProgressBar(_ rate: Double) -> some View {
        let clamped = min(max(rate, 0), 1)
        let tint: Color = clamped >= 0.8 ? .appSuccess : .appPrimaryAction
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(AppLocalization.string("profit.collectionProgress"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.0f%%", clamped * 100))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            SwiftUI.ProgressView(value: clamped)
                .tint(tint)
        }
    }

    func kpiCard(title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.bold)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75)
            Text(subtitle).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.appMutedSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.appEngineeringStroke.opacity(0.6), lineWidth: 1))
    }

    func profitColor(_ amount: Decimal?) -> Color {
        guard let amount else { return .appWarning }
        return amount < 0 ? .appRisk : .appSuccess
    }

    func displayMoney(_ amount: Decimal?) -> String {
        guard let amount else { return AppLocalization.string("cost_basis_unknown") }
        let sign = amount < .zero ? "-" : ""
        let absVal = amount < .zero ? -amount : amount
        return AppPrivacyMask.displayMoney("\(sign)\(ReportBuilder.money(MoneyValue(absVal)))")
    }

    func riskColor(_ risk: ProjectProfitabilityRisk) -> Color {
        switch risk {
        case .overBudget: .appRisk
        case .lowMargin: .appWarning
        case .lowCollection, .needsReview: .appWarning
        case .healthy: .appSuccess
        }
    }

    func export(_ summary: ProjectProfitabilitySummary, asSpreadsheet: Bool) {
        guard exportTask == nil else { return }
        exportTask = Task { @MainActor in
            defer { if !Task.isCancelled { exportTask = nil } }
            do {
                let data = try await FileIOTaskRunner.run {
                    if asSpreadsheet { return try ProjectProfitabilityAnalytics.makeXLSXOrThrow(summary: summary) }
                    return ProjectProfitabilityAnalytics.makePDF(summary: summary)
                }
                try Task.checkCancellation()
                guard !data.isEmpty else {
                    notice = .info(AppLocalization.string("导出文件为空或写入不完整，请重试。"))
                    return
                }
                exportPayload = ExportPayload(
                    data: data, contentType: asSpreadsheet ? ExportFormat.xlsxContentType : .pdf,
                    defaultFilename: asSpreadsheet ? AppLocalization.string("profit_export_xlsx_filename")
                        : AppLocalization.string("profit_export_pdf_filename")
                )
                showExporter = true
            } catch {
                if !Task.isCancelled { notice = .info(error.localizedDescription) }
            }
        }
    }
}
