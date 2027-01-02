import SwiftUI

extension LaborRecordView {
    // MARK: - 导出配置

    func openLaborExport() {
        exportProjectFilter = projectFilter
        exportTeamFilter = ""
        exportWorkTypeFilter = ""
        exportSignature = nil
        exportSignerName = ""
        exportPayload = nil
        exportAfterDismiss = false
        showExportConfig = true
    }

    func finishLaborExportConfiguration() {
        exportSignature = nil
        exportSignerName = ""
        guard exportAfterDismiss else { return }
        exportAfterDismiss = false
        switch exportFormat {
        case .signedPDF: showExporter = exportPayload != nil
        case .xlsx: performXLSXExport()
        case .csv: performCSVExport()
        case .html: performHTMLExport()
        }
    }

    private var exportScope: LaborSettlementScope {
        LaborSettlementScope(
            projectID: exportProjectFilter, team: exportTeamFilter, trade: exportWorkTypeFilter,
            start: CalendarDay(date: exportStartDate), end: CalendarDay(date: exportEndDate),
            signerName: exportSignerName, records: store.laborRecords, projects: store.projects
        )
    }

    var laborExportSheet: some View {
        let scope = exportScope
        return AppBusinessFormSheet(
            title: AppLocalization.string("导出人工记录"),
            primaryActionTitle: String(format: AppLocalization.string("导出 %@"), exportFormat.displayName),
            isPrimaryActionDisabled: scope.records.isEmpty || (exportFormat == .signedPDF && !scope.canExportSettlement),
            onCancel: { showExportConfig = false },
            onPrimaryAction: {
                guard scope == exportScope, !scope.records.isEmpty else {
                    exportSignature = nil
                    return
                }
                if exportFormat == .signedPDF, !prepareSettlementPDF(scope) { return }
                exportAfterDismiss = true
                showExportConfig = false
            }
        ) {
            exportFilters
            if scope.records.isEmpty {
                Text(AppLocalization.string("暂无人工记录")).foregroundStyle(.secondary)
            } else if exportFormat == .signedPDF {
                signatureSection(scope)
            }
        }
        .onChange(of: scope) { _, newScope in
            guard exportSignature != nil, exportSignature?.scope != newScope else { return }
            exportSignature = nil
        }
        .onChange(of: exportFormat) { _, _ in
            exportSignature = nil
            exportSignerName = ""
        }
    }

    private func performCSVExport() {
        let records = exportScope.records
        var rows = [ReportBuilder.csv([
            AppLocalization.string("日期"),
            AppLocalization.string("项目"),
            AppLocalization.string("工种"),
            AppLocalization.string("班组"),
            AppLocalization.string("人数"),
            AppLocalization.string("数量"),
            AppLocalization.string("单位"),
            AppLocalization.string("工价"),
            AppLocalization.string("合计"),
            AppLocalization.string("labor.advance.column"),
            AppLocalization.string("labor.netPayable.column"),
            AppLocalization.string("已结算"),
            AppLocalization.string("备注")
        ])]
        rows += records.map { r in
            let project = store.projects.first { $0.id == r.projectId }?.name ?? ""
            return ReportBuilder.csv([
                r.date,
                project,
                r.workType,
                r.teamName,
                r.workers,
                r.hours,
                r.workloadUnit.displayName,
                r.unitRate,
                LaborRecordExportBuilder.rawAmount(LaborSettlementScope.amount(r)),
                LaborRecordExportBuilder.rawAmount(ReportBuilder.laborAdvanceDeduction(r)),
                LaborRecordExportBuilder.rawAmount(ReportBuilder.laborNetPayable(r)),
                r.isSettled ? AppLocalization.string("是") : AppLocalization.string("否"),
                r.note
            ])
        }
        let data = ReportBuilder.csvData(rows: rows)
        exportPayload = ExportPayload(data: data, contentType: .commaSeparatedText, defaultFilename: AppLocalization.string("人工记录.csv"))
        showExporter = true
    }

    private func performXLSXExport() {
        let records = exportScope.records
        let data: Data
        do {
            data = try ReportBuilder.makeLaborXLSXOrThrow(records: records, projects: store.projects)
        } catch {
            operationNotice = .info(error.localizedDescription)
            return
        }
        exportPayload = ExportPayload(
            data: data,
            contentType: ExportFormat.xlsxContentType,
            defaultFilename: AppLocalization.string("labor_export_xlsx_filename")
        )
        showExporter = true
    }

    private func prepareSettlementPDF(_ scope: LaborSettlementScope) -> Bool {
        guard scope.canExportSettlement, exportSignature == nil || exportSignature?.scope == scope else {
            exportSignature = nil
            return false
        }
        let image = exportSignature?.strokes.renderImage()
        guard exportSignature == nil || image != nil else { return false }
        let data = LaborRecordExportBuilder.makeSettlementPDF(
            records: scope.records,
            projects: store.projects,
            projectName: scope.projectID.flatMap { scope.projectNames[$0] },
            teamFilter: scope.team.isEmpty ? nil : scope.team,
            dateRangeText: "\(scope.start.storageText) ~ \(scope.end.storageText)",
            signerName: scope.signerName, signatureImage: image, signedAt: exportSignature?.signedAt ?? ""
        )
        guard !data.isEmpty else { return false }
        exportPayload = ExportPayload(
            data: data,
            contentType: .pdf,
            defaultFilename: AppLocalization.string("labor_export_signed_pdf_filename")
        )
        return true
    }

    private func performHTMLExport() {
        let records = exportScope.records
        let data = LaborRecordExportBuilder.makeHTML(
            records: records,
            projects: store.projects
        )
        exportPayload = ExportPayload(data: data, contentType: .html, defaultFilename: AppLocalization.string("人工记录表.html"))
        showExporter = true
    }
}

enum LaborRecordExportBuilder {
    static func rawAmount(_ amount: MoneyValue) -> String {
        amount.isValid ? ReportBuilder.amountRaw(amount) : AppLocalization.string("金额待核对")
    }

    private static func money(_ amount: MoneyValue) -> String {
        amount.isValid ? ReportBuilder.money(amount) : AppLocalization.string("金额待核对")
    }

    private static func workloadSummary(_ records: [LaborRecord]) -> String {
        LaborWorkloadUnit.allCases.compactMap { unit -> String? in
            let sum = records.filter { $0.workloadUnit == unit }.reduce(QuantityValue.zero) {
                $0 + ($1.hours.isValid ? $1.totalWorkload : QuantityValue(.nan))
            }
            guard !sum.isZero else { return nil }
            return LaborSettlementTotals.workloadText(sum, unit: unit.quoteUnit ?? unit.displayName)
        }.joined(separator: " · ")
    }

    static func makeHTML(
        records: [LaborRecord],
        projects: [Project],
        exportTime: String = Formatters.displayNow()
    ) -> Data {
        let totals = LaborSettlementTotals(records)
        var summaryParts = [
            "\(records.count)\(AppLocalization.string("条"))",
            workloadSummary(records),
            "\(AppLocalization.string("合计")) \(money(totals.total))"
        ]
        if totals.deduction.isPositive || !totals.deduction.isValid {
            summaryParts.append("\(AppLocalization.string("labor.advance.column")) -\(money(totals.deduction))")
            summaryParts.append("\(AppLocalization.string("labor.netPayable.column")) \(money(totals.net))")
        }
        summaryParts.append("\(AppLocalization.string("待结算")) \(money(totals.unsettled))")
        summaryParts = summaryParts.filter { !$0.isEmpty }

        var html = """
        <!DOCTYPE html><html><head><meta charset="UTF-8">
        <style>body{font-family:-apple-system,Helvetica;padding:20px;}
        h3{color:#333;}table{border-collapse:collapse;width:100%;margin:10px 0;}
        th{background:#f5f5f5;border:1px solid #ddd;padding:8px;text-align:left;font-size:13px;}
        td{border:1px solid #ddd;padding:7px;font-size:12px;}
        .settled{color:#2E8B3E;}.unsettled{color:#E5661A;}
        .summary{color:#666;font-size:13px;margin:8px 0;}
        .total{font-weight:bold;color:#E5661A;}</style></head><body>
        <h3>\(ReportBuilder.escapeHTML(AppLocalization.string("人工记录报表")))</h3>
        <p class="summary">\(ReportBuilder.escapeHTML(summaryParts.joined(separator: " · ")))</p>
        <table><tr><th>\(AppLocalization.string("日期"))</th><th>\(AppLocalization.string("项目"))</th><th>\(AppLocalization.string("工种"))</th><th>\(AppLocalization.string("班组"))</th><th>\(AppLocalization.string("人数"))</th><th>\(AppLocalization.string("数量"))</th><th>\(AppLocalization.string("单位"))</th><th>\(AppLocalization.string("工价"))</th><th>\(AppLocalization.string("合计"))</th><th>\(AppLocalization.string("labor.advance.column"))</th><th>\(AppLocalization.string("labor.netPayable.column"))</th><th>\(AppLocalization.string("状态"))</th></tr>
        """
        for r in records {
            let project = projects.first { $0.id == r.projectId }?.name ?? ""
            let statusClass = r.isSettled ? "settled" : "unsettled"
            let status = r.isSettled ? AppLocalization.string("已结算") : AppLocalization.string("待结算")
            let cells = [r.date, project, r.workType, r.teamName, r.workers, r.hours, r.workloadUnit.displayName, r.unitRate]
                .map { "<td>\(ReportBuilder.escapeHTML(String(describing: $0)))</td>" }
                .joined()
            let amounts = [LaborSettlementScope.amount(r), ReportBuilder.laborAdvanceDeduction(r), ReportBuilder.laborNetPayable(r)]
            html += "<tr>\(cells)\(amountCells(amounts))<td class=\"\(statusClass)\">\(ReportBuilder.escapeHTML(status))</td></tr>"
        }
        let summaryCells = amountCells([totals.total, totals.deduction, totals.net])
        html += "<tr><td colspan=\"8\" style=\"text-align:right;font-weight:bold;\">\(ReportBuilder.escapeHTML(AppLocalization.string("合计")))</td>\(summaryCells)<td></td></tr>"
        html += "</table><p class=\"summary\">\(ReportBuilder.escapeHTML(String(format: AppLocalization.string("导出时间: %@"), exportTime)))</p></body></html>"

        return html.data(using: .utf8) ?? Data()
    }

    private static func amountCells(_ amounts: [MoneyValue]) -> String {
        amounts.map { "<td class=\"total\">\(ReportBuilder.escapeHTML(money($0)))</td>" }.joined()
    }

    static func makeSettlementPDF(
        records: [LaborRecord],
        projects: [Project],
        projectName: String? = nil,
        teamFilter: String? = nil,
        dateRangeText: String,
        signerName: String = "",
        signatureImage: UIImage? = nil,
        signedAt: String = ""
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let content = page.insetBy(dx: 36, dy: 36)
        let projectNames = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let totals = LaborSettlementTotals(records)
        let summaryLines = settlementSummaryLines(
            records: records, totals: totals, projectName: projectName, teamFilter: teamFilter, dateRangeText: dateRangeText
        )
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var layout = ReportBuilder.QuotationPDFLayout(context: context, content: content, y: content.minY, drawFooter: {})
            layout.draw(.init(AppLocalization.string("labor_settlement_pdf_title"), width: content.width,
                              font: .boldSystemFont(ofSize: 16), gap: 6))
            for line in summaryLines {
                layout.draw(.init(line, width: content.width, font: .systemFont(ofSize: 10)))
            }
            layout.drawTable(records.map { row($0, projectNames: projectNames) }, columns: columns, summary: [])
            if layout.y + 150 > content.maxY {
                context.beginPage()
                layout.y = content.minY
            }
            drawSignatureBlock(
                at: layout.y, margin: content.minX, width: content.width,
                signerName: signerName, signatureImage: totals.isValid ? signatureImage : nil, signedAt: signedAt
            )
        }
    }

    private static var columns: [(title: String, width: CGFloat)] {
        [
            (AppLocalization.string("日期"), 66), (AppLocalization.string("工程"), 45),
            (AppLocalization.string("班组"), 42), (AppLocalization.string("工种"), 58),
            (AppLocalization.string("数量"), 52), (AppLocalization.string("单价"), 56),
            (AppLocalization.string("合计"), 43), (AppLocalization.string("labor.advance.column"), 59),
            (AppLocalization.string("labor.netPayable.column"), 55), (AppLocalization.string("状态"), 47)
        ]
    }

    private static func row(_ record: LaborRecord, projectNames: [UUID: String]) -> [String] {
        let project = record.projectId.flatMap { projectNames[$0] } ?? ""
        let workload = "\(record.workers.isEmpty ? "1" : record.workers.wireText)×\(record.hours.wireText)\(record.workloadUnit.displayName)"
        return [
            record.date.storageText, project, record.teamName, record.workType,
            workload, record.unitRate.wireText, money(LaborSettlementScope.amount(record)),
            money(ReportBuilder.laborAdvanceDeduction(record)), money(ReportBuilder.laborNetPayable(record)),
            record.isSettled ? AppLocalization.string("已结算") : AppLocalization.string("待结算")
        ]
    }

    private static func settlementSummaryLines(
        records: [LaborRecord],
        totals: LaborSettlementTotals,
        projectName: String?,
        teamFilter: String?,
        dateRangeText: String
    ) -> [String] {
        let unconfirmedCount = records.filter { $0.workloadUnit == .legacyUnspecified }.count
        var lines: [String] = [
            String(format: AppLocalization.string("labor_settlement_pdf_range_fmt"), dateRangeText)
        ]
        var scopeParts: [String] = []
        if let projectName, !projectName.isEmpty { scopeParts.append("\(AppLocalization.string("项目")): \(projectName)") }
        if let teamFilter, !teamFilter.isEmpty { scopeParts.append("\(AppLocalization.string("班组")): \(teamFilter)") }
        if !scopeParts.isEmpty { lines.append(scopeParts.joined(separator: "  |  ")) }
        let statParts = [
            "\(records.count)\(AppLocalization.string("条"))",
            workloadSummary(records),
            "\(AppLocalization.string("合计")) \(money(totals.total))",
            "\(AppLocalization.string("已结算")) \(money(totals.settled))",
            "\(AppLocalization.string("待结算")) \(money(totals.unsettled))"
        ].filter { !$0.isEmpty }
        lines.append(statParts.joined(separator: "  ·  "))
        if totals.deduction.isPositive || !totals.deduction.isValid {
            lines.append("\(AppLocalization.string("labor.advance.column")): -\(money(totals.deduction))  ·  \(AppLocalization.string("labor.netPayable.column")): \(money(totals.net))")
        }
        if !totals.isValid { lines.append(AppLocalization.string("cost_basis_incomplete")) }
        if unconfirmedCount > 0 {
            lines.append(String(format: AppLocalization.string("labor_settlement_pdf_unconfirmed_warning_fmt"), Int64(unconfirmedCount)))
        }
        return lines
    }
}

private extension LaborRecordExportBuilder {
    static func drawSignatureBlock(
        at startY: CGFloat, margin: CGFloat, width: CGFloat, signerName: String, signatureImage: UIImage?, signedAt: String
    ) {
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 10.5), .foregroundColor: UIColor.black]
        let noteAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray]
        let halfW = (width - 24) * 0.5
        let leftX = margin, rightX = margin + halfW + 24
        let workerHeader = signerName.isEmpty
            ? AppLocalization.string("labor_settlement_pdf_worker_sign")
            : "\(AppLocalization.string("labor_settlement_pdf_worker_sign")): \(signerName)"
        (workerHeader as NSString).draw(in: CGRect(x: leftX, y: startY, width: halfW, height: 18), withAttributes: labelAttrs)
        let sigBox = CGRect(x: leftX, y: startY + 22, width: halfW, height: 76)
        UIColor(white: 0.96, alpha: 1).setFill()
        UIRectFill(sigBox)
        UIColor(white: 0.78, alpha: 1).setStroke()
        UIBezierPath(rect: sigBox).stroke()
        signatureImage?.draw(in: sigBox.insetBy(dx: 8, dy: 6))
        let timeLine = signatureImage == nil || signedAt.isEmpty
            ? AppLocalization.string("待签字")
            : String(format: AppLocalization.string("labor_settlement_pdf_sign_time_fmt"), signedAt)
        (timeLine as NSString).draw(in: CGRect(x: leftX, y: startY + 102, width: halfW, height: 15), withAttributes: noteAttrs)
        (AppLocalization.string("labor_settlement_pdf_manager_sign") as NSString).draw(in: CGRect(x: rightX, y: startY, width: halfW, height: 18), withAttributes: labelAttrs)
        UIColor(white: 0.78, alpha: 1).setStroke()
        UIBezierPath(rect: CGRect(x: rightX, y: startY + 22, width: halfW, height: 76)).stroke()
        (AppLocalization.string("labor_settlement_pdf_footer_disclaimer") as NSString).draw(in: CGRect(x: margin, y: startY + 124, width: width, height: 16), withAttributes: noteAttrs)
    }
}
