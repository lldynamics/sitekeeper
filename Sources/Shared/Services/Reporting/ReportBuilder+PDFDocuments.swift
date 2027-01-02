import Foundation
import UIKit

extension ReportBuilder {
    static func scopedBusinessMoney(_ amount: MoneyValue?) -> String {
        guard let amount, amount.isValid else { return loc("cost_basis_unknown") }
        return money(amount)
    }

    // Keep ledger figures searchable and copyable using the same decimal format as data exports.
    private static func archiveLedgerMoney(_ amount: MoneyValue?) -> String {
        guard let amount, amount.isValid else { return loc("cost_basis_unknown") }
        return money(amount, currencyDisplayMode: .preferred)
    }

    private static func groupedQuoteMoney(_ amount: MoneyValue?) -> String {
        guard let amount, amount.isValid else { return loc("cost_basis_unknown") }
        return AppCurrency.display(decimal: amount.decimal)
    }

    static func makeQuotationPDF(
        title: String,
        items: [QuoteItem],
        projects: [Project]
    ) -> Data {
        let validityDays = max(1, UserPreferencesStore.shared.int(UserPreferenceKeys.quoteValidityDays, default: 15))
        let validUntil = Formatters.date.string(
            from: Calendar.current.date(byAdding: .day, value: validityDays, to: Date()) ?? Date()
        )
        let projectAddress = resolvedSingleProjectAddress(items: items, projects: projects) ?? locNotFilled
        let companyName = UserPreferencesStore.shared.string(UserPreferenceKeys.companyName, default: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let companyPhone = UserPreferencesStore.shared.string(UserPreferenceKeys.companyPhone, default: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let companyAddress = UserPreferencesStore.shared.string(UserPreferenceKeys.companyAddress, default: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let termsText = UserPreferencesStore.shared.string(UserPreferenceKeys.quoteTermsTemplate, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bankInfo = UserPreferencesStore.shared.string(UserPreferenceKeys.quoteBankAccountInfo, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let meta = QuotationDocumentMeta(
            companyName: companyName.isEmpty ? locNotFilled : companyName,
            companyPhone: companyPhone.isEmpty ? locNotFilled : companyPhone,
            companyAddress: companyAddress.isEmpty ? locNotFilled : companyAddress,
            customerName: locNotFilled,
            projectAddress: projectAddress,
            validUntil: validUntil,
            signerName: loc("项目负责人"),
            termsText: termsText,
            bankAccountInfo: bankInfo
        )
        return makeQuotationPDF(title: title, items: items, projects: projects, meta: meta)
    }

    static func makeQuotationPDF(
        title: String,
        items: [QuoteItem],
        projects: [Project],
        meta: QuotationDocumentMeta,
        includeCredit: Bool = isPDFBrandingFooterEnabled,
        logo: UIImage? = nil
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let margin: CGFloat = 36
        let maxWidth = page.width - margin * 2

        let projectName = resolvedProjectName(items: items, projects: projects)

        return renderer.pdfData { context in
            context.beginPage()
            var y: CGFloat = 34
            var content = page.insetBy(dx: margin, dy: margin)
            if includeCredit { content.size.height -= 24 }
            var layout = QuotationPDFLayout(context: context, content: content, y: y) {
                guard includeCredit else { return }
                let line = CGRect(x: margin, y: page.height - margin - 18, width: maxWidth, height: 18)
                _ = drawPDFText(loc("quote.credit"), at: line.origin, maxWidth: maxWidth,
                                font: UIFont.systemFont(ofSize: 9), alignment: .center)
                linkFooter(line, in: page, context: context)
            }
            layout.drawAccentRule(y: 22, height: 3)
            if let logo, logo.size.width > 0, logo.size.height > 0 {
                let scale = min(130 / logo.size.width, 38 / logo.size.height)
                let size = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
                logo.draw(in: CGRect(x: page.midX - size.width / 2, y: y, width: size.width, height: size.height))
                y += size.height + 8
                layout.y = y
            }
            let style = QuotationStyle(maxWidth: maxWidth)
            style.drawHeader(title, meta: meta, projectName: projectName, layout: &layout)
            style.drawItems(items, meta: meta, layout: &layout)
            layout.drawFooter()
        }
    }

    private struct QuotationStyle {
        let maxWidth: CGFloat

        func text(
            _ value: String,
            _ size: CGFloat,
            weight: UIFont.Weight = .regular,
            color: UIColor = QuotationPDFPalette.ink,
            gap: CGFloat = 0,
            alignment: NSTextAlignment = .left
        ) -> QuotationPDFLayout.Text {
            QuotationPDFLayout.Text(
                value,
                width: maxWidth,
                font: UIFont.systemFont(ofSize: size, weight: weight),
                gap: gap,
                color: color,
                alignment: alignment
            )
        }

        func drawHeader(
            _ title: String, meta: QuotationDocumentMeta, projectName: String,
            layout: inout QuotationPDFLayout
        ) {
            layout.draw(text(title, 21, weight: .bold, color: QuotationPDFPalette.ink, gap: 2), centered: true)
            layout.draw(text(meta.companyName, 10.5, weight: .medium, color: QuotationPDFPalette.muted), centered: true)
            layout.draw(text(locFormat("电话: %@    地址: %@", meta.companyPhone, meta.companyAddress), 9.5, color: QuotationPDFPalette.muted, gap: 8), centered: true)

            layout.drawMetaCard([
                ("", locFormat("客户名称: %@", meta.customerName)),
                ("", locFormat("项目名称: %@", projectName)),
                ("", locFormat("项目地址: %@", meta.projectAddress)),
                ("", locFormat("报价日期: %@    有效期至: %@", Formatters.date.string(from: Date()), meta.validUntil))
            ])
        }

        func drawItems(_ items: [QuoteItem], meta: QuotationDocumentMeta, layout: inout QuotationPDFLayout) {
            let amounts = QuotationReferenceSummary(items: items).amounts
            let taxText = groupedQuoteMoney(amounts?.tax)
            let taxAndDiscountLine: String = {
                if let discount = amounts?.discount, discount > .zero {
                    return locFormat("quote.pdf.taxAndDiscountSummary.format", taxText, groupedQuoteMoney(discount))
                }
                return locFormat("quote.pdf.taxSummary.format", taxText)
            }()
            var footerLines: [QuotationPDFLayout.Text] = []
            let trimmedTerms = meta.termsText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTerms.isEmpty {
                footerLines.append(text(loc("quote.terms.pdfHeader"), 10, weight: .semibold, color: QuotationPDFPalette.ink, gap: 2))
                footerLines.append(text(trimmedTerms, 9.2, color: QuotationPDFPalette.muted, gap: 8))
            }
            let trimmedBank = meta.bankAccountInfo.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedBank.isEmpty {
                footerLines.append(text(loc("quote.bank.pdfHeader"), 10, weight: .semibold, color: QuotationPDFPalette.ink, gap: 2))
                footerLines.append(text(trimmedBank, 9.2, color: QuotationPDFPalette.muted, gap: 10))
            }
            footerLines.append(text(locFormat("签字确认: %@____________________", meta.signerName), 11, color: QuotationPDFPalette.ink))

            drawQuotationTable(
                items,
                in: &layout,
                summary: [
                    text(locFormat("小计: %@", groupedQuoteMoney(amounts?.subtotal)), 10.5, color: QuotationPDFPalette.muted, alignment: .right),
                    text(taxAndDiscountLine, 10.5, color: QuotationPDFPalette.muted, gap: 4, alignment: .right)
                ],
                highlightedTotal: text(
                    locFormat("合计: %@", groupedQuoteMoney(amounts?.total)),
                    14,
                    weight: .bold,
                    color: QuotationPDFPalette.accent,
                    gap: 14,
                    alignment: .right
                ),
                footerLines: footerLines
            )
        }
    }

    private static func drawQuotationTable(
        _ items: [QuoteItem],
        in layout: inout QuotationPDFLayout,
        summary: [QuotationPDFLayout.Text],
        highlightedTotal: QuotationPDFLayout.Text,
        footerLines: [QuotationPDFLayout.Text]
    ) {
        // 英文长表头需要容纳两侧各 5 pt 的内边距，表格总宽仍为 523 pt。
        let english = AppLanguage.current.resourceLanguageCode == AppLanguage.english.rawValue
        let columns: [(title: String, width: CGFloat)] = [
            (loc("quote.table.item"), english ? 106 : 124), (loc("单位"), 38),
            (loc("数量"), english ? 54 : 44), (loc("单价"), 62),
            (loc("税率"), english ? 54 : 42), (loc("折扣"), english ? 54 : 42),
            (loc("金额"), 76), (loc("备注"), english ? 79 : 95)
        ]
        let alignments: [NSTextAlignment] = [.left, .center, .right, .right, .right, .right, .right, .left]
        let rows: [[String]] = quotationTableRows(items)

        layout.drawTable(
            rows,
            columns: columns,
            alignments: alignments,
            summary: summary,
            highlightedTotal: highlightedTotal,
            footerLines: footerLines
        )
    }

    static func quotationTableRows(_ items: [QuoteItem]) -> [[String]] {
        guard !items.isEmpty else {
            return [[loc("暂无明细"), "-", "-", "-", "-", "-", "-", "-"]]
        }
        let hasSections = items.contains { !$0.sectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard hasSections else {
            return items.map(quotationItemRow(_:))
        }
        var sectionOrder: [String] = []
        var grouped: [String: [QuoteItem]] = [:]
        let fallback = loc("quote.section.other")
        for item in items {
            let trimmed = item.sectionName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.isEmpty ? fallback : trimmed
            if grouped[key] == nil { sectionOrder.append(key) }
            grouped[key, default: []].append(item)
        }
        var rows: [[String]] = []
        for section in sectionOrder {
            let sectionItems = grouped[section] ?? []
            rows.append(["【\(section)】", "", "", "", "", "", "", ""])
            rows.append(contentsOf: sectionItems.map(quotationItemRow(_:)))
            let sectionSummary = QuotationReferenceSummary(items: sectionItems)
            let subText = groupedQuoteMoney(sectionSummary.amounts?.total)
            rows.append([
                String(format: loc("quote.section.subtotalFormat"), section),
                "", "", "", "", "", subText, ""
            ])
        }
        return rows
    }

    private static func quotationItemRow(_ item: QuoteItem) -> [String] {
        [
            item.name,
            item.unit,
            item.quantity.description,
            groupedQuoteMoney(item.unitPrice.isValid ? item.unitPrice : nil),
            "\(item.taxRate)%",
            "\(item.discountRate)%",
            groupedQuoteMoney(ProjectBusinessQuoteMetrics.strictAmount(item)),
            item.notes
        ]
    }

    static func makePhotoWallPDFAsync(title: String, items: [ReportPhotoItem]) async -> Data {
        guard !Task.isCancelled else { return Data() }
        let worker = Task.detached(priority: .userInitiated) {
            renderPhotoWallPDF(title: title, items: items)
        }
        return await withTaskCancellationHandler {
            let pdf = await worker.value
            return Task.isCancelled ? Data() : pdf
        } onCancel: {
            worker.cancel()
        }
    }

    static func makeProjectArchiveReportPDF(
        project: Project,
        materials: [MaterialItem],
        quotes: [QuoteItem],
        labor: [LaborRecord],
        logs: [DailyLog],
        tasks: [ProgressTask],
        todos: [SiteTodo],
        drawings: [ProjectDrawing] = [],
        contacts: [ProjectContact] = [],
        financialRecords: [ProjectFinancialRecord] = [],
        documents: [ProjectDocument] = [],
        warehouseMovements: [ProjectWarehouseMovement] = [],
        quickNotes: [QuickNote] = [],
        paidAmountOverride: MoneyValue? = nil
    ) -> Data {
        let contract = project.contractAmount
        let quoteScope = ProjectBusinessQuoteMetrics(project: project, quotes: quotes)
        let costScope = ProjectCostBasisMetrics.summary(project: project, materials: materials, labor: labor, records: financialRecords)
        let projectRecords = financialRecords.filter { $0.projectId == project.id }
        let financialSummary = ProjectFinancialMetrics.summary(projectRecords)
        let income = financialSummary.income
        let incomeIsComplete = projectRecords.filter { $0.countsInBusinessMetrics && $0.isIncomeDirection }
            .allSatisfy { $0.amount.isValid && !$0.amount.isNegative } && income.isValid
        let balance: MoneyValue? = {
            guard incomeIsComplete, let expense = costScope.formalExpense else { return nil }
            let value = income - expense
            return value.isValid ? value : nil
        }()
        let paid = paidAmountOverride ?? ProjectFinancialMetrics.paidAmount(project: project, records: projectRecords)
        let documentChecklist = DocumentArchiveChecklistSnapshot(
            documents: documents,
            requiredCategories: project.requiredDocumentCategories
        )
        let progress = tasks.isEmpty ? 0 : tasks.reduce(0) { $0 + $1.clampedCompletion } / Double(tasks.count)
        let photosCount = logs.reduce(0) { $0 + $1.photoAttachments.count }

        var lines = projectArchiveHeader(project)
        lines.append(loc("二、经营汇总"))
        let unpaidText = contract.isValid && paid.isValid
            ? money(ProjectFinancialMetrics.unpaidAmount(contractAmount: contract, paidAmount: paid)) : "—"
        lines.append(locFormat("合同金额: %@  已收: %@  未收: %@", contract.isEmpty ? "—" : money(contract), money(paid), unpaidText))
        lines.append(locFormat("report_scope_quote_format", quoteScope.selectedVersion ?? loc("quote_business_selection_none"),
                               scopedBusinessMoney(quoteScope.amount), scopedBusinessMoney(quoteScope.allVersionsAmount)))
        lines.append(locFormat("report_scope_cost_format", scopedBusinessMoney(costScope.material.amount), scopedBusinessMoney(costScope.labor.amount)))
        lines.append(locFormat("记账收入: %@  记账支出: %@  账面结余: %@",
                               archiveLedgerMoney(incomeIsComplete ? income : nil),
                               archiveLedgerMoney(costScope.formalExpense), archiveLedgerMoney(balance)))
        lines.append(locFormat("毛利估算: %@", scopedBusinessMoney(costScope.estimatedProfit(contract: contract))))
        lines.append(loc("cost_basis_explanation"))
        lines.append(locFormat("已收金额来源: %@；手填历史和正式收款不会相加。", ProjectPaidAmountExplanation(project: project, records: financialRecords).source.displayName))
        lines.append("")
        lines.append(loc("三、资料完整度"))
        lines.append(locFormat("施工日志: %lld 条  现场照片: %lld 张  进度平均: %lld%%", Int64(logs.count), Int64(photosCount), Int64(progress * 100)))
        lines.append(locFormat("材料: %lld 条  预结算: %lld 条  人工: %lld 条  仓库流水: %lld 条", Int64(materials.count), Int64(quotes.count), Int64(labor.count), Int64(warehouseMovements.count)))
        lines.append(locFormat("票据/资料: %lld 份  图纸: %lld 份  联系人: %lld 位  随手记: %lld 条", Int64(documents.count), Int64(drawings.count), Int64(contacts.count), Int64(quickNotes.count)))
        lines.append(locFormat("施工资料清单: 覆盖 %lld/%lld 类  缺项 %lld 类  待处理 %lld 份", Int64(documentChecklist.coveredCount), Int64(documentChecklist.requiredCount), Int64(documentChecklist.missingCount), Int64(documentChecklist.actionCount)))
        lines += projectArchivePendingLines(todos: todos, tasks: tasks, financialRecords: financialRecords, documents: documents)
        return pdfData(lines: lines)
    }

    private static func projectArchiveHeader(_ project: Project) -> [String] {
        var lines: [String] = []
        lines.append(locFormat("%@ 项目归档报告", project.name))
        lines.append(locFormat("生成时间: %@", Formatters.displayNow()))
        lines.append("")
        lines.append(loc("一、项目概况"))
        lines.append(locFormat("地址: %@", project.location.isEmpty ? locNotFilled : project.location))
        lines.append(locFormat("客户: %@  电话: %@", project.customerName.isEmpty ? locNotFilled : project.customerName, project.customerPhone.isEmpty ? "-" : project.customerPhone))
        lines.append(locFormat("负责人: %@", project.managerName.isEmpty ? locNotFilled : project.managerName))
        lines.append(locFormat("状态: %@  工期: %@ 至 %@", project.status.displayName, project.startDate.isEmpty ? "-" : project.startDate.storageText, project.expectedEndDate.isEmpty ? "-" : project.expectedEndDate.storageText))
        lines.append("")
        return lines
    }

    private static func projectArchivePendingLines(
        todos: [SiteTodo],
        tasks: [ProgressTask],
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument]
    ) -> [String] {
        let openTodos = todos.filter { !$0.isDone }
        let overdueTodos = todos.filter(\.isOverdue)
        let overdueTasks = tasks.filter { task in
            guard task.clampedCompletion < 1,
                  let due = Formatters.date.date(from: task.dueDate) else { return false }
            return due < Calendar.current.startOfDay(for: Date())
        }
        let dueReminders = financialRecords.filter { $0.countsInBusinessMetrics && $0.isDueReminderOpen }
        let missingReceipts = financialRecords.filter { record in
            guard record.countsInBusinessMetrics, record.requiresAttachment else { return false }
            let linkedByRecord = !record.linkedDocumentIds.isEmpty
            let linkedByDocument = documents.contains { $0.linkedFinancialRecordId == record.id }
            return !(linkedByRecord || linkedByDocument)
        }
        var lines = ["", loc("四、归档前待处理")]
        if openTodos.isEmpty && overdueTasks.isEmpty && dueReminders.isEmpty && missingReceipts.isEmpty {
            lines.append(loc("无未完成待办、逾期进度、到期提醒或缺票账目。"))
        } else {
            lines.append(locFormat("未完成待办: %lld 项，其中逾期 %lld 项", Int64(openTodos.count), Int64(overdueTodos.count)))
            lines.append(locFormat("逾期进度: %lld 项", Int64(overdueTasks.count)))
            lines.append(locFormat("应收/应付提醒: %lld 笔", Int64(dueReminders.count)))
            lines.append(locFormat("缺票账目: %lld 笔", Int64(missingReceipts.count)))
        }
        if !dueReminders.isEmpty {
            lines.append("")
            lines.append(loc("五、应收/应付提醒"))
            lines += dueReminders.sorted(by: { $0.dueDate < $1.dueDate }).prefix(12).map {
                "- \($0.dueDate)  \($0.normalizedDirection.displayName) \(money($0.amount))  \($0.counterparty)  \($0.normalizedReminderStatus.displayName)"
            }
        }
        if !openTodos.isEmpty {
            lines.append("")
            lines.append(loc("六、未完成待办"))
            lines += openTodos.sorted(by: { $0.dueDate < $1.dueDate }).prefix(12).map {
                "- \($0.dueDate)  \($0.title)  \($0.owner)"
            }
        }
        return lines
    }

    static func renderPhotoWallPDF(
        title: String,
        items: [ReportPhotoItem],
        source: PhotoWallSource = .thumbnail
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            drawPhotoWallPages(
                title: title,
                items: items,
                context: context,
                page: page,
                margin: 36,
                source: source
            )
        }
    }

    private static func resolvedProjectName(items: [QuoteItem], projects: [Project]) -> String {
        guard Set(items.map(\.projectId)).count <= 1 else { return loc("多个项目") }
        let names = Set(items.compactMap { item in
            item.projectId.flatMap { pid in projects.first(where: { $0.id == pid })?.name }
        })
        if names.isEmpty { return loc("未指定") }
        if names.count == 1 { return names.first ?? loc("未指定") }
        return loc("多个项目")
    }

    private static func resolvedSingleProjectAddress(items: [QuoteItem], projects: [Project]) -> String? {
        let ids = Set(items.map(\.projectId))
        guard ids.count == 1, let id = ids.first else { return nil }
        return projects.first(where: { $0.id == id })?.location
    }
}
