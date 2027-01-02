import Foundation
import UIKit

enum ProjectProfitabilityRisk: String, Equatable, Sendable {
    case overBudget
    case lowMargin
    case lowCollection
    case healthy
    case needsReview

    var displayName: String {
        switch self {
        case .overBudget: AppLocalization.string("profit_risk_over_budget")
        case .lowMargin: AppLocalization.string("profit_risk_low_margin")
        case .lowCollection: AppLocalization.string("profit_risk_low_collection")
        case .healthy: AppLocalization.string("profit_risk_healthy")
        case .needsReview: AppLocalization.string("cost_basis_unknown")
        }
    }
}

enum ProjectProfitabilityFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case active
    case completed
    case atRisk

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: AppLocalization.string("全部")
        case .active: AppLocalization.string("profit_filter_active")
        case .completed: AppLocalization.string("profit_filter_completed")
        case .atRisk: AppLocalization.string("profit_filter_at_risk")
        }
    }
}

enum ProjectProfitabilitySort: String, CaseIterable, Identifiable, Sendable {
    case profitDesc
    case marginAsc
    case contractDesc
    case receivableDesc

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .profitDesc: AppLocalization.string("profit_sort_profit_desc")
        case .marginAsc: AppLocalization.string("profit_sort_margin_asc")
        case .contractDesc: AppLocalization.string("profit_sort_contract_desc")
        case .receivableDesc: AppLocalization.string("profit_sort_receivable_desc")
        }
    }
}

struct ProjectProfitabilityRow: Identifiable, Sendable {
    let id: UUID
    let project: Project
    let contractAmount: Decimal?
    let collectedAmount: Decimal?
    let receivableAmount: Decimal?
    let materialCost: Decimal?
    let laborCost: Decimal?
    let formalExpense: Decimal?
    let referenceCost: Decimal?
    let grossProfit: Decimal?
    let netCashflow: Decimal?
    let collectionRate: Double?
    let profitMargin: Double?
    let risk: ProjectProfitabilityRisk
}

struct ProjectProfitabilitySummary: Sendable {
    let rows: [ProjectProfitabilityRow]
    let totalContract: Decimal?
    let totalCollected: Decimal?
    let totalReceivable: Decimal?
    let totalMaterialCost: Decimal?
    let totalLaborCost: Decimal?
    let totalFormalExpense: Decimal?
    let totalReferenceCost: Decimal?
    let totalGrossProfit: Decimal?
    let totalNetCashflow: Decimal?
    let atRiskCount: Int

    var overallCollectionRate: Double? {
        guard let totalContract, totalContract > .zero, let totalCollected else { return nil }
        return NSDecimalNumber(decimal: totalCollected).doubleValue / NSDecimalNumber(decimal: totalContract).doubleValue
    }

    var overallProfitMargin: Double? {
        guard let totalContract, totalContract > .zero, let totalGrossProfit else { return nil }
        return NSDecimalNumber(decimal: totalGrossProfit).doubleValue / NSDecimalNumber(decimal: totalContract).doubleValue
    }
}

enum ProjectProfitabilityAnalytics {
    static func build(
        projects: [Project],
        materials: [MaterialItem],
        laborRecords: [LaborRecord],
        financialRecords: [ProjectFinancialRecord],
        filter: ProjectProfitabilityFilter = .all,
        sort: ProjectProfitabilitySort = .profitDesc
    ) -> ProjectProfitabilitySummary {
        let materialsByProject = Dictionary(grouping: materials, by: \.projectId)
        let laborByProject = Dictionary(grouping: laborRecords, by: \.projectId)
        let financeByProject = Dictionary(grouping: financialRecords, by: { $0.projectId })

        let allRows: [ProjectProfitabilityRow] = projects.map { project in
            computeRow(
                project: project,
                materials: materialsByProject[project.id] ?? [],
                labor: laborByProject[project.id] ?? [],
                financial: financeByProject[project.id] ?? []
            )
        }
        let filtered = allRows.filter { row in
            switch filter {
            case .all: return true
            case .active: return row.project.status.isActiveOrPaused
            case .completed: return row.project.status == .completed
            case .atRisk: return row.risk != .healthy
            }
        }
        let sorted = sortRows(filtered, by: sort)

        func total(_ key: KeyPath<ProjectProfitabilityRow, Decimal?>) -> Decimal? {
            var sum = Decimal.zero
            for row in sorted {
                guard let value = row[keyPath: key] else { return nil }
                sum = DecimalMath.add(sum, value)
                guard !sum.isNaN else { return nil }
            }
            return sum
        }
        return ProjectProfitabilitySummary(
            rows: sorted, totalContract: total(\.contractAmount), totalCollected: total(\.collectedAmount),
            totalReceivable: total(\.receivableAmount), totalMaterialCost: total(\.materialCost),
            totalLaborCost: total(\.laborCost), totalFormalExpense: total(\.formalExpense),
            totalReferenceCost: total(\.referenceCost), totalGrossProfit: total(\.grossProfit),
            totalNetCashflow: total(\.netCashflow), atRiskCount: sorted.filter { $0.risk != .healthy }.count
        )
    }

    private static func computeRow(
        project: Project,
        materials: [MaterialItem],
        labor: [LaborRecord],
        financial: [ProjectFinancialRecord]
    ) -> ProjectProfitabilityRow {
        let contract = project.contractAmount.optionalDecimal
        let paid = ProjectFinancialMetrics.paidAmount(project: project, records: financial)
        let collected = paid.optionalDecimal
        let receivable = ProjectFinancialMetrics.unpaidAmount(contractAmount: project.contractAmount, paidAmount: paid)
        let costs = ProjectCostBasisMetrics.summary(project: project, materials: materials, labor: labor, records: financial)
        let referenceCost = costs.material.amount.flatMap { material in
            costs.labor.amount.flatMap { (material + $0).optionalDecimal }
        }
        let grossProfit = costs.estimatedProfit(contract: project.contractAmount)?.optionalDecimal
        let netCashflow = settledBalance(financial)
        func ratio(_ amount: Decimal?) -> Double? {
            guard let amount, let contract, contract > .zero else { return nil }
            return NSDecimalNumber(decimal: amount).doubleValue / NSDecimalNumber(decimal: contract).doubleValue
        }
        let collectionRate = ratio(collected)
        let profitMargin = ratio(grossProfit)
        let risk: ProjectProfitabilityRisk
        if let contract, let referenceCost, let profitMargin, let collectionRate,
           costs.formalExpense != nil, netCashflow != nil {
            risk = classifyRisk(project: project, contract: contract, referenceCost: referenceCost,
                                profitMargin: profitMargin, collectionRate: collectionRate)
        } else {
            risk = .needsReview
        }
        return ProjectProfitabilityRow(
            id: project.id, project: project, contractAmount: contract, collectedAmount: collected,
            receivableAmount: receivable.optionalDecimal, materialCost: costs.material.amount?.optionalDecimal,
            laborCost: costs.labor.amount?.optionalDecimal, formalExpense: costs.formalExpense?.optionalDecimal,
            referenceCost: referenceCost, grossProfit: grossProfit, netCashflow: netCashflow,
            collectionRate: collectionRate, profitMargin: profitMargin, risk: risk
        )
    }

    /// Only booked, settled flows count. Manual project totals and cost estimates have no payment evidence.
    private static func settledBalance(_ records: [ProjectFinancialRecord]) -> Decimal? {
        var balance = MoneyValue.zero
        for record in records where record.countsInBusinessMetrics && !record.isUnsettledFinancial {
            guard record.amount.isValid, !record.amount.isNegative else { return nil }
            balance = record.isIncomeDirection ? balance + record.amount : balance - record.amount
            guard balance.isValid else { return nil }
        }
        return balance.optionalDecimal
    }

    private static func classifyRisk(
        project: Project,
        contract: Decimal,
        referenceCost: Decimal,
        profitMargin: Double,
        collectionRate: Double
    ) -> ProjectProfitabilityRisk {
        if contract > .zero && referenceCost > contract {
            return .overBudget
        }
        if profitMargin < 0.10 {
            return .lowMargin
        }
        if project.status.isActiveOrPaused,
           contract > .zero,
           collectionRate < 0.40,
           referenceCost > contract / 2 {
            return .lowCollection
        }
        return .healthy
    }

    private static func sortRows(_ rows: [ProjectProfitabilityRow], by sort: ProjectProfitabilitySort) -> [ProjectProfitabilityRow] {
        rows.sorted { lhs, rhs in
            func compare<Value: Comparable>(_ left: Value?, _ right: Value?, ascending: Bool = false) -> Bool {
                if left == right { return lhs.project.name < rhs.project.name }
                guard let left, let right else { return left != nil }
                return ascending ? left < right : left > right
            }
            switch sort {
            case .profitDesc: return compare(lhs.grossProfit, rhs.grossProfit)
            case .marginAsc: return compare(lhs.profitMargin, rhs.profitMargin, ascending: true)
            case .contractDesc: return compare(lhs.contractAmount, rhs.contractAmount)
            case .receivableDesc: return compare(lhs.receivableAmount, rhs.receivableAmount)
            }
        }
    }
}

extension ProjectProfitabilityAnalytics {
    static func makeXLSX(summary: ProjectProfitabilitySummary) -> Data {
        do { return try makeXLSXOrThrow(summary: summary) } catch {
            StorageIssueLog.recordEvent("xlsx.write_failed", category: .fileStorage, error: error)
            return Data()
        }
    }

    static func makeXLSXOrThrow(summary: ProjectProfitabilitySummary) throws -> Data {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 24),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("合同金额"), width: 16),
            .init(AppLocalization.string("已收款"), width: 16),
            .init(AppLocalization.string("profit_col_receivable"), width: 16),
            .init(AppLocalization.string("profit_col_material_cost"), width: 16),
            .init(AppLocalization.string("profit_col_labor_cost"), width: 16),
            .init(AppLocalization.string("profit_col_formal_expense"), width: 16),
            .init(AppLocalization.string("profit_col_ref_cost"), width: 16),
            .init(AppLocalization.string("profit_col_gross_profit"), width: 16),
            .init(AppLocalization.string("profit_col_margin_pct"), width: 12),
            .init(AppLocalization.string("profit_col_risk"), width: 18),
            .init(AppLocalization.string("已结流水净额"), width: 20)
        ]
        let review = XLSXCell.text(AppLocalization.string("cost_basis_unknown"))
        func cell(_ value: Decimal?) -> XLSXCell { value.map(XLSXCell.currency) ?? review }
        let rows: [[XLSXCell]] = summary.rows.enumerated().map { idx, row in
            let r = idx + 2
            let margin: XLSXCell = row.profitMargin.map { .number(Decimal(($0 * 1000).rounded()) / 10) } ?? review
            let profit: XLSXCell = row.grossProfit.map { .formula("C\(r)-I\(r)", cached: $0, isCurrency: true) } ?? review
            return [
                .text(row.project.name), .text(row.project.status.displayName),
                cell(row.contractAmount), cell(row.collectedAmount), cell(row.receivableAmount),
                cell(row.materialCost), cell(row.laborCost), cell(row.formalExpense), cell(row.referenceCost),
                profit, margin, .text(row.risk.displayName), cell(row.netCashflow)
            ]
        }
        func sum(_ column: String, _ amount: Decimal?) -> XLSXCell {
            guard let amount else { return review }
            return .formula("SUM(\(column)2:\(column)\(rows.count + 1))", cached: amount, isCurrency: true)
        }
        let summaryRow: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(AppLocalization.string("合计")), .empty,
            sum("C", summary.totalContract), sum("D", summary.totalCollected), sum("E", summary.totalReceivable),
            sum("F", summary.totalMaterialCost), sum("G", summary.totalLaborCost), sum("H", summary.totalFormalExpense),
            sum("I", summary.totalReferenceCost), sum("J", summary.totalGrossProfit),
            .empty, .empty, sum("M", summary.totalNetCashflow)
        ]
        let sheet = XLSXSheet(
            name: AppLocalization.string("profit_dashboard_title"),
            columns: columns,
            rows: rows,
            summaryRow: summaryRow
        )
        return try XLSXWorkbookWriter.write(sheets: [sheet])
    }

    static func makePDF(summary: ProjectProfitabilitySummary, generatedAt: String = Formatters.displayNow()) -> Data {
        let pageBounds = CGRect(x: 0, y: 0, width: 842, height: 595) // Landscape A4
        let margin: CGFloat = 32
        let width = pageBounds.width - margin * 2
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { ctx in
            var y: CGFloat = margin
            func startPage() {
                ctx.beginPage()
                y = drawPDFHeader(summary: summary, generatedAt: generatedAt, margin: margin, width: width)
            }
            startPage()
            let rowAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9.5), .foregroundColor: UIColor.darkText]
            for row in summary.rows {
                if y + 32 > pageBounds.height - margin { startPage() }
                drawPDFRow(row, at: y, margin: margin, width: width, attrs: rowAttrs)
                y += 30
            }
        }
    }

    private static func money(_ amount: Decimal?) -> String {
        amount.map { ReportBuilder.money(MoneyValue($0)) } ?? AppLocalization.string("cost_basis_unknown")
    }

    private static func drawPDFHeader(
        summary: ProjectProfitabilitySummary,
        generatedAt: String,
        margin: CGFloat,
        width: CGFloat
    ) -> CGFloat {
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 16), .foregroundColor: UIColor.black]
        let metaAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray]
        (AppLocalization.string("profit_dashboard_title") as NSString)
            .draw(in: CGRect(x: margin, y: margin, width: width, height: 22), withAttributes: titleAttrs)
        let marginPct = summary.overallProfitMargin.map { String(format: "%.1f%%", $0 * 100) } ?? "--"
        let line = String(
            format: AppLocalization.string("profit_pdf_summary_fmt"),
            money(summary.totalContract), money(summary.totalCollected), money(summary.totalReferenceCost),
            money(summary.totalGrossProfit), marginPct, generatedAt
        )
        (line as NSString).draw(in: CGRect(x: margin, y: margin + 24, width: width, height: 28), withAttributes: metaAttrs)
        let note = AppLocalization.string("cost_basis_explanation")
        (note as NSString).draw(in: CGRect(x: margin, y: margin + 52, width: width, height: 28), withAttributes: metaAttrs)

        let hy = margin + 82
        UIColor(white: 0.94, alpha: 1).setFill()
        UIRectFill(CGRect(x: margin, y: hy, width: width, height: 30))
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 9), .foregroundColor: UIColor.black]
        drawCells([
            AppLocalization.string("项目"), AppLocalization.string("合同金额"), AppLocalization.string("已收款"),
            AppLocalization.string("profit_col_material_cost"), AppLocalization.string("profit_col_labor_cost"),
            AppLocalization.string("profit_col_ref_cost"), AppLocalization.string("profit_col_gross_profit"),
            AppLocalization.string("profit_col_margin_pct"), AppLocalization.string("已结流水净额")
        ], at: hy + 3, margin: margin, height: 26, attrs: attrs)
        return hy + 33
    }

    private static func drawCells(
        _ values: [String], at y: CGFloat, margin: CGFloat, height: CGFloat, attrs: [NSAttributedString.Key: Any]
    ) {
        let widths: [CGFloat] = [128, 88, 82, 82, 82, 82, 82, 62, 90]
        var x = margin + 2
        for (text, width) in zip(values, widths) {
            (text as NSString).draw(in: CGRect(x: x, y: y, width: width - 4, height: height), withAttributes: attrs)
            x += width
        }
    }

    private static func drawPDFRow(
        _ row: ProjectProfitabilityRow,
        at y: CGFloat,
        margin: CGFloat,
        width: CGFloat,
        attrs: [NSAttributedString.Key: Any]
    ) {
        let marginStr = row.profitMargin.map { String(format: "%.1f%%", $0 * 100) } ?? "--"
        drawCells([
            row.project.name, money(row.contractAmount), money(row.collectedAmount),
            money(row.materialCost), money(row.laborCost), money(row.referenceCost),
            money(row.grossProfit), marginStr, money(row.netCashflow)
        ], at: y + 2, margin: margin, height: 26, attrs: attrs)
        UIColor(white: 0.90, alpha: 1).setFill()
        UIRectFill(CGRect(x: margin, y: y + 29, width: width, height: 0.5))
    }
}
