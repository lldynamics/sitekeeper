import Foundation
import UIKit

extension ReportBuilder {
    static func makeChangeOrderPDF(
        project: Project,
        order: ProjectChangeOrder,
        documents: [ProjectDocument],
        generatedAt: String = Formatters.displayNow()
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let companyName = UserPreferencesStore.shared
            .string(UserPreferenceKeys.companyName, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let companyPhone = UserPreferencesStore.shared
            .string(UserPreferenceKeys.companyPhone, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            drawChangeOrderDocument(
                project: project,
                order: order,
                documents: documents,
                companyName: companyName,
                companyPhone: companyPhone,
                generatedAt: generatedAt,
                context: context,
                page: page,
                margin: margin
            )
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawChangeOrderDocument(
        project: Project,
        order: ProjectChangeOrder,
        documents: [ProjectDocument],
        companyName: String,
        companyPhone: String,
        generatedAt: String,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        var y = beginChangeOrderPage(context: context, page: page, margin: margin)
        y = drawChangeOrderHeader(
            project: project, order: order, companyName: companyName, companyPhone: companyPhone,
            generatedAt: generatedAt, at: y, margin: margin, maxWidth: maxWidth
        )
        y = drawChangeOrderDetailCard(order: order, context: context, page: page, margin: margin, startY: y)
        y = drawChangeOrderAmountCard(order: order, context: context, page: page, margin: margin, startY: y)
        y = drawChangeOrderDocuments(
            project: project, order: order, documents: documents,
            context: context, page: page, margin: margin, startY: y
        )
        drawChangeOrderSignatures(context: context, page: page, margin: margin, startY: y)
    }

    private static func beginChangeOrderPage(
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

    // swiftlint:disable:next function_parameter_count
    private static func drawChangeOrderHeader(
        project: Project,
        order: ProjectChangeOrder,
        companyName: String,
        companyPhone: String,
        generatedAt: String,
        at startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = startY
        let title = "\(loc("changeOrder.pdf.title"))（\(order.kind.displayName)）"
        y = drawPDFText(title, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 19), alignment: .center)
        if !companyName.isEmpty || !companyPhone.isEmpty {
            let subtitle = [companyName, companyPhone].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            y = drawPDFText(subtitle, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10), alignment: .center)
        }
        let statusTag = order.isValidConfirmation
            ? loc("已确认（本机记录）")
            : loc("未确认，不可作为已确认金额依据")
        y = drawPDFText("【\(statusTag)】", at: CGPoint(x: margin, y: y + 2), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 10.5), alignment: .center)
        y += 8

        let metaLines = [
            "\(loc("项目")): \(project.name)",
            "\(loc("增项编号")): \(order.id.uuidString)",
            "\(loc("changeOrder.field.kind")): \(order.kind.displayName)    \(loc("确认状态")): \(order.confirmationState.displayName)",
            "\(loc("提出人")): \(order.requester.isEmpty ? locNotFilled : order.requester)    \(loc("记录日期")): \(Formatters.displayDateText(order.createdAt))",
            locFormat("生成时间: %@", generatedAt)
        ]
        return drawInfoBox(metaLines, at: y, margin: margin, maxWidth: maxWidth) + 10
    }

    private static func drawChangeOrderDetailCard(
        order: ProjectChangeOrder,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        let bottomLimit = page.height - margin - 26
        var y = startY
        y = drawPDFText(loc("增项内容"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 12))
        let contentLines = [
            "\(loc("增项标题")): \(order.title)",
            "\(loc("增项说明")): \(order.detail.isEmpty ? locNotFilled : order.detail)"
        ]
        for chunk in paginatedFieldLines(contentLines) {
            if y + 26 > bottomLimit {
                y = beginChangeOrderPage(context: context, page: page, margin: margin)
            }
            y = drawPDFText(chunk, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10.5))
        }
        return y + 10
    }

    private static func drawChangeOrderAmountCard(
        order: ProjectChangeOrder,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        var y = startY
        if y + 110 > page.height - margin - 26 {
            y = beginChangeOrderPage(context: context, page: page, margin: margin)
        }
        func formattedAmount(_ value: MoneyValue) -> String {
            if value.isEmpty { return locNotFilled }
            guard value.isValid, !value.isNegative else { return loc("金额异常，请核对") }
            return "\(order.kind.signPrefix)\(money(value))"
        }

        var lines = [
            "\(loc("申报金额")): \(formattedAmount(order.proposedAmount))"
        ]
        if order.isValidConfirmation {
            lines.append("\(loc("确认金额")): \(formattedAmount(order.confirmedAmount))")
            lines.append("\(loc("确认记录人")): \(order.confirmedBy)    \(loc("确认记录日期")): \(order.confirmedAt.map { Formatters.displayDateText($0) } ?? locNotFilled)")
        } else {
            lines.append("\(loc("确认金额")): \(loc("未确认，不可作为已确认金额依据"))")
        }
        if !order.confirmationNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("\(loc("确认备注")): \(order.confirmationNote)")
        }
        return drawInfoBox(lines, at: y, margin: margin, maxWidth: maxWidth, highlighted: true) + 12
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawChangeOrderDocuments(
        project: Project,
        order: ProjectChangeOrder,
        documents: [ProjectDocument],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        let bottomLimit = page.height - margin - 26
        var y = startY
        if y + 48 > bottomLimit {
            y = beginChangeOrderPage(context: context, page: page, margin: margin)
        }
        y = drawPDFText(loc("关联项目资料"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 12))
        let ownDocuments = documents.filter { $0.projectId == project.id }
        if order.documentIDs.isEmpty {
            y = drawPDFText(loc("未关联资料"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10))
        } else {
            for docID in order.documentIDs {
                if y + 22 > bottomLimit {
                    y = beginChangeOrderPage(context: context, page: page, margin: margin)
                }
                let line: String
                if let doc = ownDocuments.first(where: { $0.id == docID }) {
                    line = "- \(doc.title) (\(doc.category.displayName))"
                } else {
                    line = "- \(loc("关联资料已失效，请核对原项目资料。"))"
                }
                y = drawPDFText(line, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10))
            }
        }
        return y + 14
    }

    private static func drawChangeOrderSignatures(
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        var y = startY
        if y + 130 > page.height - margin - 26 {
            y = beginChangeOrderPage(context: context, page: page, margin: margin)
        }
        let colWidth = (maxWidth - 20) / 3
        let labels = [
            loc("changeOrder.pdf.signContractor"),
            loc("changeOrder.pdf.signSupervisor"),
            loc("changeOrder.pdf.signOwner")
        ]
        for (index, label) in labels.enumerated() {
            let x = margin + CGFloat(index) * (colWidth + 10)
            let box = CGRect(x: x, y: y, width: colWidth, height: 78)
            let path = UIBezierPath(roundedRect: box, cornerRadius: 6)
            QuotationPDFPalette.surface.setFill()
            path.fill()
            QuotationPDFPalette.rule.setStroke()
            path.lineWidth = 0.75
            path.stroke()
            (label as NSString).draw(
                in: CGRect(x: x + 8, y: y + 8, width: colWidth - 16, height: 18),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 10), .foregroundColor: QuotationPDFPalette.ink]
            )
            (loc("changeOrder.pdf.signDateLine") as NSString).draw(
                in: CGRect(x: x + 8, y: y + 56, width: colWidth - 16, height: 16),
                withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: QuotationPDFPalette.muted]
            )
        }
        let disclaimer = loc("本单仅为本机记录，不代表甲方签章；增项金额独立记录，不计入合同金额、经营汇总或结算。")
        _ = drawPDFText(disclaimer, at: CGPoint(x: margin, y: y + 90), maxWidth: maxWidth, font: .systemFont(ofSize: 9))
    }

    private static func drawInfoBox(
        _ lines: [String],
        at y: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat,
        highlighted: Bool = false
    ) -> CGFloat {
        let height = CGFloat(lines.count) * 18 + 14
        let rect = CGRect(x: margin, y: y, width: maxWidth, height: height)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 6)
        (highlighted ? QuotationPDFPalette.totalSurface : QuotationPDFPalette.surface).setFill()
        path.fill()
        (highlighted ? QuotationPDFPalette.totalBorder : QuotationPDFPalette.rule).setStroke()
        path.lineWidth = highlighted ? 1 : 0.75
        path.stroke()
        var lineY = y + 8
        for (index, line) in lines.enumerated() {
            let font: UIFont = (highlighted && index == 1) ? .boldSystemFont(ofSize: 11) : .systemFont(ofSize: 10)
            let color: UIColor = (highlighted && index == 1) ? QuotationPDFPalette.accent : QuotationPDFPalette.ink
            (line as NSString).draw(
                in: CGRect(x: margin + 10, y: lineY, width: maxWidth - 20, height: 16),
                withAttributes: [.font: font, .foregroundColor: color]
            )
            lineY += 18
        }
        return y + height
    }
}
