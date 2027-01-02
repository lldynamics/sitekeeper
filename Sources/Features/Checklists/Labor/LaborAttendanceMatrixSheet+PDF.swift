import SwiftUI

extension LaborAttendanceMatrixSheet {
    private struct SettlementRow {
        let cells: [ReportBuilder.QuotationPDFLayout.Text]
        let lineHeight: CGFloat
        var lines: Range<Int>

        var height: CGFloat { max(28, CGFloat(lines.count) * lineHeight + 12) }
    }

    func generateSettlementPDF(summary: MonthAttendanceSummary) -> ShareablePDF? {
        guard summary.canExportSettlement else { return nil }
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let columns: [(title: String, width: CGFloat, align: NSTextAlignment)] = [
            (AppLocalization.string("labor.attendance.teamCol"), 128, .left),
            (AppLocalization.string("labor.attendance.workloadCol"), 195, .left),
            (AppLocalization.string("labor.attendance.totalAmountCol"), 100, .right),
            (AppLocalization.string("labor.attendance.unsettledCol"), 100, .right)
        ]
        let (rows, grandTotal, grandUnsettled) = buildSettlementRows(summary: summary, columns: columns)
        let pages = paginateSettlementRows(rows, pageHeight: pageRect.height, margin: margin, headerHeight: 28)
        let projectName = selectedProjectId.flatMap { id in store.projects.first(where: { $0.id == id })?.name }
            ?? AppLocalization.string("全部项目")
        let pdfData = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { context in
            for (pageIndex, pageRows) in pages.enumerated() {
                drawSettlementPage(
                    context: context, pageRect: pageRect, margin: margin, columns: columns,
                    pageRows: pageRows, pageIndex: pageIndex, totalPages: pages.count,
                    projectName: projectName, grandTotal: grandTotal, grandUnsettled: grandUnsettled
                )
            }
        }
        return writeSettlementPDF(pdfData)
    }

    private func buildSettlementRows(
        summary: MonthAttendanceSummary,
        columns: [(title: String, width: CGFloat, align: NSTextAlignment)]
    ) -> ([SettlementRow], MoneyValue, MoneyValue) {
        let rowFont = UIFont.systemFont(ofSize: 10.5)
        var grandTotal = MoneyValue.zero
        var grandUnsettled = MoneyValue.zero
        let rows: [SettlementRow] = summary.teams.filter { summary.recordedDays[$0] != nil }.map { team in
            let deduction = summary.deductionAmount(for: team)
            let deductionSuffix = deduction.isPositive
                ? " · \(AppLocalization.string("labor.advance.short")) -\(ReportBuilder.money(deduction))"
                : ""
            let workload = workloadBreakdownText(workdays: summary.totalWorkdays(for: team), hours: summary.totalHours(for: team))
                + pendingUnitText(summary.unconfirmed[team])
                + deductionSuffix
            let total = summary.netAmount(for: team)
            let unsettled = summary.unsettledAmount(for: team)
            grandTotal += total
            grandUnsettled += unsettled
            let values = [teamLabel(team), workload, ReportBuilder.money(total), ReportBuilder.money(unsettled)]
            let cells = columns.enumerated().map { index, column in
                let color = index == 3 && unsettled.isPositive
                    ? ReportBuilder.QuotationPDFPalette.accent : ReportBuilder.QuotationPDFPalette.ink
                return ReportBuilder.QuotationPDFLayout.Text(
                    values[index], width: column.width - 12, font: rowFont, color: color, alignment: column.align
                )
            }
            let lineHeight = cells.map(\.lineHeight).max() ?? ceil(rowFont.lineHeight)
            let count = max(1, cells.map(\.lines.count).max() ?? 0)
            return SettlementRow(cells: cells, lineHeight: lineHeight, lines: 0..<count)
        }
        return (rows, grandTotal, grandUnsettled)
    }

    private func paginateSettlementRows(
        _ rows: [SettlementRow],
        pageHeight: CGFloat,
        margin: CGFloat,
        headerHeight: CGFloat
    ) -> [[SettlementRow]] {
        let bottom = pageHeight - 52
        let continuationTop = margin + 28 + headerHeight
        var pages: [[SettlementRow]] = [[]]
        var cursorY: CGFloat = margin + 78 + headerHeight
        for row in rows {
            if cursorY + row.height > bottom, row.height <= bottom - continuationTop {
                pages.append([])
                cursorY = continuationTop
            }
            var start = row.lines.lowerBound
            while start < row.lines.upperBound {
                if cursorY + max(28, row.lineHeight + 12) > bottom {
                    pages.append([])
                    cursorY = continuationTop
                }
                let capacity = max(1, Int((bottom - cursorY - 12) / row.lineHeight))
                let end = min(start + capacity, row.lines.upperBound)
                var part = row
                part.lines = start..<end
                pages[pages.count - 1].append(part)
                cursorY += part.height
                start = end
            }
        }
        if cursorY + 110 > bottom { pages.append([]) }
        return pages
    }

    private func drawSettlementPage(
        context: UIGraphicsPDFRendererContext,
        pageRect: CGRect,
        margin: CGFloat,
        columns: [(title: String, width: CGFloat, align: NSTextAlignment)],
        pageRows: [SettlementRow],
        pageIndex: Int,
        totalPages: Int,
        projectName: String,
        grandTotal: MoneyValue,
        grandUnsettled: MoneyValue
    ) {
        let maxWidth = pageRect.width - margin * 2
        let palette = ReportBuilder.QuotationPDFPalette.self
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 20), .foregroundColor: palette.ink]
        let metaAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10.5), .foregroundColor: palette.muted]
        context.beginPage()
        palette.accent.setFill()
        UIBezierPath(rect: CGRect(x: margin, y: 22, width: maxWidth, height: 3)).fill()
        ReportBuilder.drawPDFBrandingFooterIfEnabled(in: pageRect, margin: margin, context: context)
        var y = margin
        let title = "\(AppLocalization.string("labor.attendance.pdfTitle")) (\(monthTitle))"
        if pageIndex == 0 {
            (title as NSString).draw(in: CGRect(x: margin, y: y, width: maxWidth, height: 28), withAttributes: titleAttrs)
            y += 30
            ("\(projectName) · \(Formatters.displayNow())" as NSString)
                .draw(in: CGRect(x: margin, y: y, width: maxWidth, height: 18), withAttributes: metaAttrs)
            y += 28
        } else {
            (title as NSString).draw(in: CGRect(x: margin, y: y, width: maxWidth, height: 20), withAttributes: metaAttrs)
            y += 24
        }
        if !pageRows.isEmpty {
            y = drawSettlementHeader(columns: columns, startX: margin, y: y, height: 28, font: .boldSystemFont(ofSize: 10))
            for (rowIndex, row) in pageRows.enumerated() {
                y = drawSettlementRow(row, columns: columns, startX: margin, y: y, isAlternate: rowIndex.isMultiple(of: 2))
            }
        }
        if pageIndex == totalPages - 1 {
            drawSettlementTotalCard(y: y + 16, margin: margin, maxWidth: maxWidth, grandTotal: grandTotal, grandUnsettled: grandUnsettled, metaAttrs: metaAttrs)
        }
        let pagePara = NSMutableParagraphStyle()
        pagePara.alignment = .right
        ("\(pageIndex + 1) / \(totalPages)" as NSString).draw(
            in: CGRect(x: margin, y: pageRect.height - 34, width: maxWidth, height: 12),
            withAttributes: [.font: UIFont.systemFont(ofSize: 8.5), .foregroundColor: palette.muted, .paragraphStyle: pagePara]
        )
    }

    private func drawSettlementTotalCard(
        y: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat,
        grandTotal: MoneyValue,
        grandUnsettled: MoneyValue,
        metaAttrs: [NSAttributedString.Key: Any]
    ) {
        let palette = ReportBuilder.QuotationPDFPalette.self
        let cardPath = UIBezierPath(roundedRect: CGRect(x: margin, y: y, width: maxWidth, height: 48), cornerRadius: 6)
        palette.totalSurface.setFill()
        cardPath.fill()
        palette.totalBorder.setStroke()
        cardPath.lineWidth = 1
        cardPath.stroke()
        let totalText = "\(AppLocalization.string("labor.netPayable.column")): \(ReportBuilder.money(grandTotal))"
        let unsettledText = String(format: AppLocalization.string("labor.attendance.unsettledFormat"), ReportBuilder.money(grandUnsettled))
        (totalText as NSString).draw(
            in: CGRect(x: margin + 12, y: y + 14, width: maxWidth * 0.55, height: 22),
            withAttributes: [.font: UIFont.boldSystemFont(ofSize: 13), .foregroundColor: palette.accent]
        )
        let rightPara = NSMutableParagraphStyle()
        rightPara.alignment = .right
        (unsettledText as NSString).draw(
            in: CGRect(x: margin + maxWidth * 0.5, y: y + 16, width: maxWidth * 0.5 - 12, height: 18),
            withAttributes: [.font: UIFont.boldSystemFont(ofSize: 11), .foregroundColor: palette.ink, .paragraphStyle: rightPara]
        )
        (AppLocalization.string("labor.attendance.signatureLine") as NSString)
            .draw(in: CGRect(x: margin, y: y + 72, width: maxWidth, height: 20), withAttributes: metaAttrs)
    }

    private func writeSettlementPDF(_ pdfData: Data) -> ShareablePDF? {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("labor-settlement-\(monthTitle)-\(UUID().uuidString.prefix(6)).pdf")
        do {
            try pdfData.write(to: tempURL, options: .atomic)
            _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
            AppReviewPrompter.shared.recordCompletedMilestone(.reportPrepared)
            return ShareablePDF(url: tempURL, data: pdfData)
        } catch {
            return nil
        }
    }

    private func drawSettlementHeader(
        columns: [(title: String, width: CGFloat, align: NSTextAlignment)],
        startX: CGFloat,
        y: CGFloat,
        height: CGFloat,
        font: UIFont
    ) -> CGFloat {
        let palette = ReportBuilder.QuotationPDFPalette.self
        var x = startX
        for column in columns {
            let rect = CGRect(x: x, y: y, width: column.width, height: height)
            let path = UIBezierPath(rect: rect)
            palette.surface.setFill()
            path.fill()
            palette.rule.setStroke()
            path.lineWidth = 0.75
            path.stroke()
            let para = NSMutableParagraphStyle()
            para.alignment = column.align
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: palette.ink, .paragraphStyle: para]
            (column.title as NSString).draw(
                in: CGRect(x: rect.minX + 6, y: rect.minY + 7, width: rect.width - 12, height: rect.height - 10),
                withAttributes: attrs
            )
            x += column.width
        }
        return y + height
    }

    private func drawSettlementRow(
        _ row: SettlementRow,
        columns: [(title: String, width: CGFloat, align: NSTextAlignment)],
        startX: CGFloat,
        y: CGFloat,
        isAlternate: Bool
    ) -> CGFloat {
        let palette = ReportBuilder.QuotationPDFPalette.self
        var x = startX
        for (index, column) in columns.enumerated() {
            let rect = CGRect(x: x, y: y, width: column.width, height: row.height)
            let path = UIBezierPath(rect: rect)
            if isAlternate {
                palette.zebra.setFill()
                path.fill()
            }
            palette.rule.setStroke()
            path.lineWidth = 0.6
            path.stroke()
            let cell = row.cells[index]
            for lineIndex in row.lines where lineIndex < cell.lines.count {
                let line = cell.lines[lineIndex]
                let left = column.align == .right ? rect.maxX - 6 - line.size().width : rect.minX + 6
                let top = rect.minY + 6 + CGFloat(lineIndex - row.lines.lowerBound) * row.lineHeight
                line.draw(at: CGPoint(x: left, y: top))
            }
            x += column.width
        }
        return y + row.height
    }

    func cleanupExportedPDF() {
        guard let url = exportedPDF?.url else { return }
        exportedPDF = nil
        _ = try? FileOps.removeIfExists(
            at: url,
            context: .init(
                event: "labor.settlement_pdf.cleanup_temp",
                category: .fileStorage,
                source: "LaborAttendanceMatrixSheet"
            )
        )
    }
}
