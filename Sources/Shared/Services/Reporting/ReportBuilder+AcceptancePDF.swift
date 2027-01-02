import AVFoundation
import Foundation
import UIKit

struct AcceptancePhotoAttachment: Sendable {
    let fileName: String
    let dateText: String
    let tagText: String
    let note: String
}

extension ReportBuilder {
    static func makeAcceptancePDF(
        project: Project,
        record: ProjectAcceptanceRecord,
        photos: [AcceptancePhotoAttachment],
        imagesByFileName: [String: UIImage] = [:],
        generatedAt: String = Formatters.displayNow()
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let maxWidth = page.width - margin * 2
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            var y = beginAcceptancePage(context: context, page: page, margin: margin)
            y = drawAcceptanceHeader(
                project: project,
                record: record,
                photoCount: photos.count,
                generatedAt: generatedAt,
                at: y,
                margin: margin,
                maxWidth: maxWidth
            )
            y = drawAcceptanceItemsTable(
                record.items,
                context: context,
                page: page,
                margin: margin,
                startY: y
            )
            drawAcceptanceConclusionAndSign(
                record: record,
                context: context,
                page: page,
                margin: margin,
                startY: y
            )
            if !photos.isEmpty {
                drawAcceptancePhotoPages(
                    project: project,
                    record: record,
                    photos: photos,
                    imagesByFileName: imagesByFileName,
                    context: context,
                    page: page,
                    margin: margin
                )
            }
        }
    }

    private static func beginAcceptancePage(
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
    private static func drawAcceptanceHeader(
        project: Project,
        record: ProjectAcceptanceRecord,
        photoCount: Int,
        generatedAt: String,
        at startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = startY
        let title = "\(project.name) · \(record.title)"
        y = drawPDFText(title, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 18))
        let meta = "\(generatedAt) · \(loc("acceptance.template.photoCount")): \(photoCount)"
        y = drawPDFText(meta, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10))
        y += 6

        let location = record.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let inspector = record.inspector.trimmingCharacters(in: .whitespacesAndNewlines)
        let infoLines = [
            "\(loc("acceptance.field.location")): \(location.isEmpty ? locNotFilled : location)",
            "\(loc("acceptance.field.inspector")): \(inspector.isEmpty ? locNotFilled : inspector)    \(loc("日期")): \(fieldReportDate(record.inspectedAt))",
            String(format: loc("acceptance.pdf.passProgressFormat"), Int64(record.passedCount), Int64(record.items.count))
        ]
        let boxHeight = CGFloat(infoLines.count) * 18 + 14
        let cardRect = CGRect(x: margin, y: y, width: maxWidth, height: boxHeight)
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 6)
        QuotationPDFPalette.surface.setFill()
        cardPath.fill()
        QuotationPDFPalette.rule.setStroke()
        cardPath.lineWidth = 0.75
        cardPath.stroke()

        var lineY = y + 8
        for line in infoLines {
            (line as NSString).draw(
                in: CGRect(x: margin + 10, y: lineY, width: maxWidth - 20, height: 16),
                withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: QuotationPDFPalette.ink]
            )
            lineY += 18
        }
        return y + boxHeight + 12
    }

    private static func drawAcceptanceItemsTable(
        _ items: [ProjectAcceptanceChecklistItem],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let columns: [(title: String, width: CGFloat)] = [
            ("#", 32),
            (loc("acceptance.template.checklist"), 261),
            (loc("状态"), 70),
            (loc("备注"), 160)
        ]
        let bottomLimit = page.height - margin - 26
        var y = drawPDFTableHeader(columns: columns, startX: margin, y: startY, height: 26)
        for (index, item) in items.enumerated() {
            let statusText = item.isPassed ? loc("acceptance.item.passed") : loc("acceptance.item.pending")
            let values: [String] = [
                "\(index + 1)",
                item.title,
                statusText,
                item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "-" : item.note
            ]
            let rowHeight = measurePDFTableRowHeight(values: values, columns: columns, minHeight: 24)
            if y + rowHeight > bottomLimit {
                y = beginAcceptancePage(context: context, page: page, margin: margin)
                y = drawPDFTableHeader(columns: columns, startX: margin, y: y, height: 26)
            }
            y = drawPDFTableRow(
                values: values,
                columns: columns,
                startX: margin,
                y: y,
                height: 24,
                isAlternate: index.isMultiple(of: 2)
            )
        }
        return y + 14
    }

    private static func drawAcceptanceConclusionAndSign(
        record: ProjectAcceptanceRecord,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        let bottomLimit = page.height - margin - 26
        var y = startY
        let conclusion = record.conclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        if !conclusion.isEmpty {
            let text = "\(loc("acceptance.field.conclusion")): \(conclusion)"
            if y + 54 > bottomLimit {
                y = beginAcceptancePage(context: context, page: page, margin: margin)
            }
            y = drawPDFText(text, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10.5))
            y += 10
        }
        if y + 72 > bottomLimit {
            y = beginAcceptancePage(context: context, page: page, margin: margin)
        }
        let signAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5),
            .foregroundColor: QuotationPDFPalette.muted
        ]
        (loc("acceptance.template.signatureLine") as NSString)
            .draw(in: CGRect(x: margin, y: y + 12, width: maxWidth, height: 22), withAttributes: signAttrs)
        (loc("acceptance.pdf.disclaimer") as NSString).draw(
            in: CGRect(x: margin, y: y + 40, width: maxWidth, height: 20),
            withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: QuotationPDFPalette.muted]
        )
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawAcceptancePhotoPages(
        project: Project,
        record: ProjectAcceptanceRecord,
        photos: [AcceptancePhotoAttachment],
        imagesByFileName: [String: UIImage],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        let colCount = 2
        let rowCount = 3
        let gap: CGFloat = 12
        let cardWidth = (maxWidth - gap) / CGFloat(colCount)
        let cardHeight: CGFloat = 216
        var index = 0
        while index < photos.count {
            var y = beginAcceptancePage(context: context, page: page, margin: margin)
            let header = "\(project.name) · \(record.title) — \(loc("acceptance.pdf.photoSection"))"
            y = drawPDFText(header, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 13))
            y += 6
            for row in 0..<rowCount {
                for col in 0..<colCount {
                    guard index < photos.count else { break }
                    let photo = photos[index]
                    let cardRect = CGRect(
                        x: margin + CGFloat(col) * (cardWidth + gap),
                        y: y + CGFloat(row) * (cardHeight + 12),
                        width: cardWidth,
                        height: cardHeight
                    )
                    drawAcceptancePhotoCard(photo, image: imagesByFileName[photo.fileName], in: cardRect)
                    index += 1
                }
            }
        }
    }

    private static func drawAcceptancePhotoCard(
        _ photo: AcceptancePhotoAttachment,
        image: UIImage?,
        in cardRect: CGRect
    ) {
        let path = UIBezierPath(roundedRect: cardRect, cornerRadius: 8)
        QuotationPDFPalette.rule.setStroke()
        path.lineWidth = 0.75
        path.stroke()
        let imageRect = CGRect(x: cardRect.minX + 8, y: cardRect.minY + 8, width: cardRect.width - 16, height: 144)
        let resolvedImage = image ?? PhotoStorage.thumbnail(for: photo.fileName)
        if let resolvedImage, resolvedImage.size.width > 0, resolvedImage.size.height > 0 {
            let fitted = AVMakeRect(aspectRatio: resolvedImage.size, insideRect: imageRect)
            resolvedImage.draw(in: fitted)
        } else {
            UIColor(white: 0.93, alpha: 1).setFill()
            UIBezierPath(roundedRect: imageRect, cornerRadius: 4).fill()
            let missingAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10),
                .foregroundColor: QuotationPDFPalette.muted
            ]
            (loc("照片文件缺失") as NSString).draw(
                in: CGRect(x: imageRect.minX + 8, y: imageRect.midY - 8, width: imageRect.width - 16, height: 18),
                withAttributes: missingAttrs
            )
        }
        let caption1 = "\(photo.dateText) · \(photo.tagText)"
        let caption2 = photo.note.isEmpty ? loc("备注: -") : locFormat("备注: %@", photo.note)
        let captionAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9.5),
            .foregroundColor: QuotationPDFPalette.ink
        ]
        (caption1 as NSString).draw(
            in: CGRect(x: cardRect.minX + 8, y: imageRect.maxY + 6, width: cardRect.width - 16, height: 16),
            withAttributes: captionAttrs
        )
        (caption2 as NSString).draw(
            in: CGRect(x: cardRect.minX + 8, y: imageRect.maxY + 24, width: cardRect.width - 16, height: 28),
            withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: QuotationPDFPalette.muted]
        )
    }
}
