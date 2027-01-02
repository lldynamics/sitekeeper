import Foundation
import UIKit

struct CounterpartyStatementProjectSubtotal: Identifiable, Sendable {
    let id: UUID
    let projectName: String
    let recordCount: Int
    let incomeAmount: MoneyValue
    let expenseAmount: MoneyValue
    let unsettledReceivable: MoneyValue
    let unsettledPayable: MoneyValue
    let missingReceiptCount: Int
}

struct CounterpartyStatementReport: Sendable {
    let counterpartyName: String
    let kindDisplayName: String
    let dateRangeText: String
    let projectScopeLabel: String
    let records: [ProjectFinancialRecord]
    let projectNames: [UUID: String]
    let projectSubtotals: [CounterpartyStatementProjectSubtotal]
    let totalIncome: MoneyValue
    let totalExpense: MoneyValue
    let unsettledReceivable: MoneyValue
    let unsettledPayable: MoneyValue
    let missingReceiptCount: Int

    var netBalanceDecimal: Decimal? {
        guard let inc = totalIncome.optionalDecimal, let exp = totalExpense.optionalDecimal else { return nil }
        let diff = DecimalMath.subtract(inc, exp)
        return diff.isNaN ? nil : diff
    }

    static func build(
        counterpartyName: String,
        kindDisplayName: String,
        records: [ProjectFinancialRecord],
        projectsByID: [UUID: String],
        projectFilterID: UUID?,
        startDay: CalendarDay?,
        endDay: CalendarDay?,
        hasLinkedDocument: (ProjectFinancialRecord) -> Bool
    ) -> CounterpartyStatementReport {
        // A project ledger supplies only its own records and has no project picker.
        // Resolve its scope before the date filter can narrow a multi-project ledger.
        let businessRecords = ProjectFinancialMetrics.businessRecords(records)
        let projectIDs = Set(businessRecords.lazy.map(\.projectId))
        let scopeID = projectFilterID ?? (projectIDs.count == 1 ? projectIDs.first : nil)
        let active = businessRecords.filter { record in
            if let scopeID, record.projectId != scopeID { return false }
            if let startDay, let endDay {
                guard let day = record.date.calendarDay() else { return false }
                return day >= startDay && day <= endDay
            }
            return true
        }
        .sorted { lhs, rhs in
            let ld = Formatters.parseDateOrDateTime(lhs.date) ?? .distantPast
            let rd = Formatters.parseDateOrDateTime(rhs.date) ?? .distantPast
            if ld != rd { return ld > rd }
            return lhs.id.uuidString > rhs.id.uuidString
        }

        let dateRangeText = startDay.flatMap { s in endDay.map { "\(s.storageText) ~ \($0.storageText)" } }
            ?? AppLocalization.string("counterparty.statement.allDates")
        let projectScopeLabel = scopeID.map { projectsByID[$0] ?? AppLocalization.string("未知项目") }
            ?? AppLocalization.string("全部项目")
        let totals = computeTotals(active, hasLinkedDocument: hasLinkedDocument)
        let subtotals = buildProjectSubtotals(active, projectsByID: projectsByID, hasLinkedDocument: hasLinkedDocument)

        return CounterpartyStatementReport(
            counterpartyName: counterpartyName,
            kindDisplayName: kindDisplayName,
            dateRangeText: dateRangeText,
            projectScopeLabel: projectScopeLabel,
            records: active,
            projectNames: projectsByID,
            projectSubtotals: subtotals,
            totalIncome: totals.income,
            totalExpense: totals.expense,
            unsettledReceivable: totals.receivable,
            unsettledPayable: totals.payable,
            missingReceiptCount: totals.missing
        )
    }

    private static func buildProjectSubtotals(
        _ active: [ProjectFinancialRecord],
        projectsByID: [UUID: String],
        hasLinkedDocument: (ProjectFinancialRecord) -> Bool
    ) -> [CounterpartyStatementProjectSubtotal] {
        Dictionary(grouping: active, by: \.projectId).map { projectID, rows in
            let sub = computeTotals(rows, hasLinkedDocument: hasLinkedDocument)
            return CounterpartyStatementProjectSubtotal(
                id: projectID,
                projectName: projectsByID[projectID] ?? AppLocalization.string("未知项目"),
                recordCount: rows.count,
                incomeAmount: sub.income,
                expenseAmount: sub.expense,
                unsettledReceivable: sub.receivable,
                unsettledPayable: sub.payable,
                missingReceiptCount: sub.missing
            )
        }
        .sorted { $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending }
    }

    private static func computeTotals(
        _ rows: [ProjectFinancialRecord],
        hasLinkedDocument: (ProjectFinancialRecord) -> Bool
    ) -> (income: MoneyValue, expense: MoneyValue, receivable: MoneyValue, payable: MoneyValue, missing: Int) {
        let income = rows.filter(\.isIncomeDirection).reduce(MoneyValue.zero) { $0 + $1.amount }
        let expense = rows.filter(\.isExpenseDirection).reduce(MoneyValue.zero) { $0 + $1.amount }
        let unsettled = rows.filter(\.isUnsettledFinancial)
        let receivable = unsettled.filter(\.isIncomeDirection).reduce(MoneyValue.zero) { $0 + $1.amount }
        let payable = unsettled.filter(\.isExpenseDirection).reduce(MoneyValue.zero) { $0 + $1.amount }
        let missing = ProjectFinancialMetrics.missingReceiptRecords(rows, hasLinkedDocument: hasLinkedDocument).count
        return (income, expense, receivable, payable, missing)
    }
}

extension ReportBuilder {
    static func makeCounterpartyStatementPDF(
        _ report: CounterpartyStatementReport,
        generatedAt: String = Formatters.displayNow()
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let maxWidth = page.width - margin * 2
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            var y = beginCounterpartyPage(context: context, page: page, margin: margin)
            y = drawCounterpartyHeader(report, generatedAt: generatedAt, at: y, margin: margin, maxWidth: maxWidth)
            y = drawCounterpartySummaryCard(report, at: y, margin: margin, maxWidth: maxWidth)
            if report.projectSubtotals.count > 1 {
                y = drawCounterpartySubtotalsTable(report.projectSubtotals, context: context, page: page, margin: margin, startY: y)
            }
            y = drawCounterpartyRecordsTable(report, context: context, page: page, margin: margin, startY: y)
            drawCounterpartySignBlock(context: context, page: page, margin: margin, startY: y)
        }
    }

    static func makeCounterpartyStatementXLSXOrThrow(_ report: CounterpartyStatementReport) throws -> Data {
        let detailSheet = counterpartyDetailXLSXSheet(report)
        let projectSheet = counterpartyProjectXLSXSheet(report)
        return try XLSXWorkbookWriter.write(sheets: [detailSheet, projectSheet])
    }

    private static func beginCounterpartyPage(
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat
    ) -> CGFloat {
        context.beginPage()
        QuotationPDFPalette.accent.setFill()
        UIBezierPath(rect: CGRect(x: margin, y: 22, width: page.width - margin * 2, height: 3)).fill()
        drawPDFBrandingFooterIfEnabled(in: page, margin: margin, context: context)
        return margin
    }

    private static func drawCounterpartyHeader(
        _ report: CounterpartyStatementReport,
        generatedAt: String,
        at startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = startY
        let title = "\(loc("counterparty.statement.pdfTitle")) — \(report.counterpartyName)"
        y = drawPDFText(title, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 17))
        let meta = [
            "\(loc("分类")): \(report.kindDisplayName)",
            "\(loc("项目")): \(report.projectScopeLabel)",
            "\(loc("范围")): \(report.dateRangeText)",
            locFormat("生成时间: %@", generatedAt)
        ].joined(separator: "  ·  ")
        y = drawPDFText(meta, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 9.5))
        return y + 6
    }

    private static func drawCounterpartySummaryCard(
        _ report: CounterpartyStatementReport,
        at y: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        let lines = [
            "\(loc("累计收入")): \(money(report.totalIncome))    \(loc("累计支出")): \(money(report.totalExpense))",
            "\(loc("应收")): \(money(report.unsettledReceivable))    \(loc("应付")): \(money(report.unsettledPayable))    \(loc("缺票")): \(report.missingReceiptCount)"
        ]
        let height = CGFloat(lines.count) * 19 + 14
        let rect = CGRect(x: margin, y: y, width: maxWidth, height: height)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 6)
        QuotationPDFPalette.totalSurface.setFill()
        path.fill()
        QuotationPDFPalette.totalBorder.setStroke()
        path.lineWidth = 0.9
        path.stroke()
        var lineY = y + 8
        for line in lines {
            (line as NSString).draw(
                in: CGRect(x: margin + 10, y: lineY, width: maxWidth - 20, height: 17),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 10.5), .foregroundColor: QuotationPDFPalette.ink]
            )
            lineY += 19
        }
        return y + height + 12
    }

    private static func drawCounterpartySubtotalsTable(
        _ subtotals: [CounterpartyStatementProjectSubtotal],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        let bottomLimit = page.height - margin - 26
        var y = drawPDFText(loc("关联项目"), at: CGPoint(x: margin, y: startY), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 11.5))
        let columns: [(title: String, width: CGFloat)] = [
            (loc("项目"), 175), (loc("累计收入"), 87), (loc("累计支出"), 87),
            (loc("应收"), 87), (loc("应付"), 87)
        ]
        y = drawPDFTableHeader(columns: columns, startX: margin, y: y, height: 24)
        for (index, item) in subtotals.enumerated() {
            let values = [
                item.projectName, money(item.incomeAmount), money(item.expenseAmount),
                money(item.unsettledReceivable), money(item.unsettledPayable)
            ]
            let rowHeight = measurePDFTableRowHeight(values: values, columns: columns, minHeight: 22)
            if y + rowHeight > bottomLimit {
                y = beginCounterpartyPage(context: context, page: page, margin: margin)
                y = drawPDFTableHeader(columns: columns, startX: margin, y: y, height: 24)
            }
            y = drawPDFTableRow(values: values, columns: columns, startX: margin, y: y, height: 22, isAlternate: index.isMultiple(of: 2))
        }
        return y + 12
    }

    private static func drawCounterpartyRecordsTable(
        _ report: CounterpartyStatementReport,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        let bottomLimit = page.height - margin - 26
        var y = startY
        if y + 54 > bottomLimit {
            y = beginCounterpartyPage(context: context, page: page, margin: margin)
        }
        y = drawPDFText(loc("counterparty.statement.recordsTitle"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 11.5))
        let columns: [(title: String, width: CGFloat)] = [
            (loc("日期"), 64), (loc("项目"), 102), (loc("收支"), 42),
            (loc("分类"), 52), (loc("金额"), 76), (loc("票号"), 72), (loc("备注"), 115)
        ]
        y = drawPDFTableHeader(columns: columns, startX: margin, y: y, height: 24)
        if report.records.isEmpty {
            let emptyRow = [loc("暂无明细"), "-", "-", "-", "-", "-", "-"]
            return drawPDFTableRow(values: emptyRow, columns: columns, startX: margin, y: y, height: 24) + 12
        }
        for (index, record) in report.records.enumerated() {
            let projectName = report.projectNames[record.projectId] ?? loc("未知项目")
            let values = [
                Formatters.displayDateText(record.date),
                projectName,
                record.normalizedDirection.displayName,
                record.normalizedCategory.displayName,
                money(record.amount),
                record.invoiceNumber.isEmpty ? "-" : record.invoiceNumber,
                record.note.isEmpty ? "-" : record.note
            ]
            let rowHeight = measurePDFTableRowHeight(values: values, columns: columns, minHeight: 22)
            if y + rowHeight > bottomLimit {
                y = beginCounterpartyPage(context: context, page: page, margin: margin)
                y = drawPDFTableHeader(columns: columns, startX: margin, y: y, height: 24)
            }
            y = drawPDFTableRow(values: values, columns: columns, startX: margin, y: y, height: 22, isAlternate: index.isMultiple(of: 2))
        }
        return y + 14
    }

    private static func drawCounterpartySignBlock(
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        var y = startY
        if y + 76 > page.height - margin - 26 {
            y = beginCounterpartyPage(context: context, page: page, margin: margin)
        }
        (loc("counterparty.statement.signLine") as NSString).draw(
            in: CGRect(x: margin, y: y + 10, width: maxWidth, height: 20),
            withAttributes: [.font: UIFont.systemFont(ofSize: 10.5), .foregroundColor: QuotationPDFPalette.ink]
        )
        (loc("counterparty.statement.disclaimer") as NSString).draw(
            in: CGRect(x: margin, y: y + 36, width: maxWidth, height: 24),
            withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: QuotationPDFPalette.muted]
        )
    }

    private static func counterpartyDetailXLSXSheet(_ report: CounterpartyStatementReport) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(loc("日期"), width: 14),
            .init(loc("项目"), width: 22),
            .init(loc("往来单位"), width: 20),
            .init(loc("收支"), width: 10),
            .init(loc("分类"), width: 12),
            .init(loc("金额"), width: 16),
            .init(loc("票号"), width: 16),
            .init(loc("状态"), width: 12),
            .init(loc("备注"), width: 28)
        ]
        var totalAmount = Decimal.zero
        var invalid = false
        let rows: [[XLSXCell]] = report.records.map { record in
            let amountCell: XLSXCell
            if let dec = record.amount.optionalDecimal {
                let signed = record.isIncomeDirection ? dec : -dec
                totalAmount = DecimalMath.add(totalAmount, signed)
                if totalAmount.isNaN { invalid = true }
                amountCell = .currency(signed)
            } else {
                invalid = true
                amountCell = .text(loc("金额待核对"))
            }
            let statusText = record.isUnsettledFinancial ? loc("未结清") : loc("已结清")
            return [
                .text(Formatters.displayDateText(record.date)),
                .text(report.projectNames[record.projectId] ?? loc("未知项目")),
                .text(report.counterpartyName),
                .text(record.normalizedDirection.displayName),
                .text(record.normalizedCategory.displayName),
                amountCell,
                .text(record.invoiceNumber),
                .text(statusText),
                .text(record.note)
            ]
        }
        let summaryRow: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(loc("合计")), .empty, .empty, .empty, .empty,
            invalid ? .text(loc("金额待核对")) : .formula("SUM(F2:F\(rows.count + 1))", cached: totalAmount, isCurrency: true),
            .empty, .empty, .empty
        ]
        return XLSXSheet(name: loc("counterparty.statement.recordsTitle"), columns: columns, rows: rows, summaryRow: summaryRow)
    }

    private static func counterpartyProjectXLSXSheet(_ report: CounterpartyStatementReport) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(loc("项目"), width: 24),
            .init(loc("累计收入"), width: 16),
            .init(loc("累计支出"), width: 16),
            .init(loc("应收"), width: 16),
            .init(loc("应付"), width: 16),
            .init(loc("缺票"), width: 10)
        ]
        func currencyCell(_ value: MoneyValue) -> XLSXCell {
            value.optionalDecimal.map(XLSXCell.currency) ?? .text(loc("金额待核对"))
        }
        let rows: [[XLSXCell]] = report.projectSubtotals.map { item in
            [
                .text(item.projectName),
                currencyCell(item.incomeAmount),
                currencyCell(item.expenseAmount),
                currencyCell(item.unsettledReceivable),
                currencyCell(item.unsettledPayable),
                .number(Decimal(item.missingReceiptCount))
            ]
        }
        let lastRow = rows.count + 1
        func sumCell(_ col: String, _ value: MoneyValue) -> XLSXCell {
            guard let dec = value.optionalDecimal else { return .text(loc("金额待核对")) }
            return .formula("SUM(\(col)2:\(col)\(lastRow))", cached: dec, isCurrency: true)
        }
        let summary: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(loc("合计")),
            sumCell("B", report.totalIncome),
            sumCell("C", report.totalExpense),
            sumCell("D", report.unsettledReceivable),
            sumCell("E", report.unsettledPayable),
            .formula("SUM(F2:F\(lastRow))", cached: Decimal(report.missingReceiptCount), isCurrency: false)
        ]
        return XLSXSheet(name: loc("关联项目"), columns: columns, rows: rows, summaryRow: summary)
    }
}
