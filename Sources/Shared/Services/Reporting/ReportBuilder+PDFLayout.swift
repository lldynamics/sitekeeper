import AVFoundation
import Foundation
import UIKit

extension ReportBuilder {
    static let photoWallColumns = 2
    static let photoWallRows = 3

    static func photoWallPageCount(for itemCount: Int) -> Int {
        itemCount > 0 ? 1 + (itemCount - 1) / (photoWallRows * photoWallColumns) : 0
    }

    enum PhotoWallSource {
        case thumbnail
        case fieldReport(precedingPages: Int)

        var isFieldReport: Bool {
            if case .fieldReport = self { return true }
            return false
        }

        func image(for fileName: String) -> UIImage? {
            switch self {
            case .thumbnail: return PhotoStorage.thumbnail(for: fileName)
            case .fieldReport:
                // A cached thumbnail must not stand in for missing or unreadable evidence.
                let url = PhotoStorage.fileURL(for: fileName)
                return ThumbnailImageDecoder.decode(at: url, maxPixelSize: 768).map { UIImage(cgImage: $0.image) }
            }
        }
    }

    static func drawPhotoWallPages(
        title: String,
        items: [ReportPhotoItem],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        source: PhotoWallSource = .thumbnail
    ) {
        let colCount = photoWallColumns
        let rowCount = photoWallRows
        let cardGap: CGFloat = 12
        let cardWidth = (page.width - margin * 2 - cardGap) / CGFloat(colCount)
        let cardHeight: CGFloat = 220
        let sortedItems = source.isFieldReport ? items : items.sorted { lhs, rhs in
            if lhs.date == rhs.date { return lhs.projectName < rhs.projectName }
            return lhs.date > rhs.date
        }

        var index = 0
        while index < max(sortedItems.count, 1) {
            context.beginPage()
            drawPDFBrandingFooterIfEnabled(in: page, margin: margin, context: context)
            let maxWidth = page.width - margin * 2
            _ = drawPDFText(title, at: CGPoint(x: margin, y: 32), maxWidth: maxWidth, font: UIFont.boldSystemFont(ofSize: 18), alignment: .center)
            _ = drawPDFText(locFormat("生成时间: %@", Formatters.displayNow()), at: CGPoint(x: margin, y: 58), maxWidth: maxWidth, font: UIFont.systemFont(ofSize: 10), alignment: .center)
            if sortedItems.isEmpty {
                _ = drawPDFText(loc("暂无照片"), at: CGPoint(x: margin, y: 120), maxWidth: maxWidth, font: UIFont.systemFont(ofSize: 13), alignment: .center)
                break
            }

            for row in 0..<rowCount {
                for col in 0..<colCount {
                    guard index < sortedItems.count else { continue }
                    let item = sortedItems[index]
                    let x = margin + CGFloat(col) * (cardWidth + cardGap)
                    let y = 90 + CGFloat(row) * (cardHeight + 14)
                    let cardRect = CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
                    UIBezierPath(roundedRect: cardRect, cornerRadius: 8).stroke()
                    let imageRect = CGRect(x: x + 8, y: y + 8, width: cardWidth - 16, height: 146)
                    guard !Task.isCancelled else { return }
                    drawWallImage(item, in: imageRect, source: source)
                    drawPhotoCaption(item, in: cardRect, number: source.isFieldReport ? index + 1 : nil)
                    index += 1
                }
            }
            if case let .fieldReport(precedingPages) = source {
                drawPDFPageNumber(precedingPages + photoWallPageCount(for: index),
                                  total: precedingPages + photoWallPageCount(for: items.count), page: page, margin: margin)
            }
        }
    }

    private static func drawPhotoCaption(_ item: ReportPhotoItem, in card: CGRect, number: Int?) {
        guard let number else {
            let x = card.minX + 8
            let width = card.width - 16
            let font = UIFont.systemFont(ofSize: 10)
            var y = drawPDFText("\(item.date) · \(item.projectName)", at: CGPoint(x: x, y: card.minY + 160), maxWidth: width, font: font)
            if y < card.maxY - 14 {
                y = drawPDFText(locFormat("标签: %@", item.tag), at: CGPoint(x: x, y: y + 2), maxWidth: width, font: font)
            }
            if y < card.maxY - 14 {
                let note = item.note.isEmpty ? loc("备注: -") : locFormat("备注: %@", item.note)
                _ = drawPDFText(note, at: CGPoint(x: x, y: y + 2), maxWidth: width, font: font)
            }
            return
        }
        let lines = ["#\(number) · \(item.date) · \(item.projectName)", locFormat("标签: %@", item.tag),
                     item.note.isEmpty ? loc("备注: -") : locFormat("备注: %@", item.note)]
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        for (offset, text) in lines.enumerated() {
            let area = CGRect(x: card.minX + 8, y: card.minY + 160 + CGFloat(offset) * 18, width: card.width - 16, height: 17)
            (text as NSString).draw(in: area, withAttributes: [.font: UIFont.systemFont(ofSize: 10), .paragraphStyle: paragraph])
        }
    }

    private static func drawWallImage(_ item: ReportPhotoItem, in imageRect: CGRect, source: PhotoWallSource) {
        autoreleasepool {
            if let image = source.image(for: item.fileName) {
                let targetRect = (image.size.width > 0 && image.size.height > 0)
                    ? AVMakeRect(aspectRatio: image.size, insideRect: imageRect)
                    : imageRect
                image.draw(in: targetRect)
            } else {
                UIColor(white: 0.9, alpha: 1).setFill()
                UIBezierPath(rect: imageRect).fill()
                if source.isFieldReport {
                    _ = drawPDFText(loc("图片已丢失或不可读取"), at: CGPoint(x: imageRect.minX, y: imageRect.midY - 8),
                                    maxWidth: imageRect.width, font: .systemFont(ofSize: 11), alignment: .center)
                }
            }
        }
    }

    static func drawPDFText(
        _ text: String,
        at origin: CGPoint,
        maxWidth: CGFloat,
        font: UIFont,
        alignment: NSTextAlignment = .left
    ) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        let rect = attr.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let height = ceil(rect.height)
        attr.draw(with: CGRect(x: origin.x, y: origin.y, width: maxWidth, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return origin.y + max(18, height + 4)
    }

    static func drawPDFTableHeader(
        columns: [(title: String, width: CGFloat)],
        startX: CGFloat,
        y: CGFloat,
        height: CGFloat
    ) -> CGFloat {
        var x = startX
        for column in columns {
            let rect = CGRect(x: x, y: y, width: column.width, height: height)
            let path = UIBezierPath(rect: rect)
            QuotationPDFPalette.surface.setFill()
            path.fill()
            QuotationPDFPalette.rule.setStroke()
            path.lineWidth = 0.75
            path.stroke()
            let attr = NSAttributedString(
                string: column.title,
                attributes: [.font: UIFont.boldSystemFont(ofSize: 9.5), .foregroundColor: QuotationPDFPalette.ink]
            )
            let textRect = CGRect(x: rect.minX + 4, y: rect.minY + 5, width: max(0, rect.width - 8), height: max(0, rect.height - 8))
            attr.draw(in: textRect)
            x += column.width
        }
        return y + height
    }

    static func measurePDFTableRowHeight(
        values: [any CustomStringConvertible],
        columns: [(title: String, width: CGFloat)],
        minHeight: CGFloat = 24
    ) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 9.5)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        var maxTextHeight: CGFloat = 0
        for (index, column) in columns.enumerated() {
            let value = values.indices.contains(index) ? values[index].description : ""
            let attr = NSAttributedString(
                string: value,
                attributes: [.font: font, .paragraphStyle: paragraph]
            )
            let cellWidth = max(4, column.width - 8)
            let measured = attr.boundingRect(
                with: CGSize(width: cellWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            maxTextHeight = max(maxTextHeight, ceil(measured.height))
        }
        return max(minHeight, maxTextHeight + 10)
    }

    static func drawPDFTableRow(
        values: [any CustomStringConvertible],
        columns: [(title: String, width: CGFloat)],
        startX: CGFloat,
        y: CGFloat,
        height: CGFloat,
        isAlternate: Bool = false
    ) -> CGFloat {
        let rowHeight = measurePDFTableRowHeight(values: values, columns: columns, minHeight: height)
        var x = startX
        let font = UIFont.systemFont(ofSize: 9.5)
        for (index, column) in columns.enumerated() {
            let rect = CGRect(x: x, y: y, width: column.width, height: rowHeight)
            let path = UIBezierPath(rect: rect)
            if isAlternate {
                QuotationPDFPalette.zebra.setFill()
                path.fill()
            }
            QuotationPDFPalette.rule.setStroke()
            path.lineWidth = 0.6
            path.stroke()
            let value = values.indices.contains(index) ? values[index].description : ""
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attr = NSAttributedString(
                string: value,
                attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: QuotationPDFPalette.ink]
            )
            attr.draw(
                with: CGRect(x: rect.minX + 4, y: rect.minY + 5, width: max(0, rect.width - 8), height: max(0, rect.height - 10)),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            x += column.width
        }
        return y + rowHeight
    }

    private struct PDFLineLayoutItem {
        let attributed: NSAttributedString
        let height: CGFloat
    }

    private static func paginatePDFLines(
        _ lines: [String],
        page: CGRect,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> [[PDFLineLayoutItem]] {
        let bottomLimit = page.height - 48
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        var pages: [[PDFLineLayoutItem]] = [[]]
        var y = margin
        for line in lines {
            let isHeading = isReportLineHeading(line)
            let font = line.isEmpty
                ? UIFont.systemFont(ofSize: 6)
                : UIFont.systemFont(ofSize: isHeading ? 15 : 11, weight: isHeading ? .semibold : .regular)
            let color = isHeading ? QuotationPDFPalette.ink : UIColor(white: 0.16, alpha: 1)
            let attr = NSAttributedString(
                string: line,
                attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: color]
            )
            let measured = attr.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            let drawHeight = ceil(measured.height)
            if y > margin && y + drawHeight > bottomLimit {
                pages.append([])
                y = margin
            }
            pages[pages.count - 1].append(PDFLineLayoutItem(attributed: attr, height: drawHeight))
            y += max(16, drawHeight + 6)
        }
        return pages
    }

    static func pdfData(lines: [String]) -> Data {
        pdfData(lines: lines, trailingPages: 0).data
    }

    static func pdfData(lines: [String], trailingPages: Int) -> (data: Data, pageCount: Int) {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let maxWidth = page.width - margin * 2
        let pages = paginatePDFLines(lines, page: page, margin: margin, maxWidth: maxWidth)
        let totalPages = pages.count + trailingPages
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for (pageIndex, pageItems) in pages.enumerated() {
                context.beginPage()
                drawPDFBrandingFooterIfEnabled(in: page, margin: margin, context: context)
                var drawY = margin
                for item in pageItems {
                    item.attributed.draw(
                        with: CGRect(x: margin, y: drawY, width: maxWidth, height: item.height),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        context: nil
                    )
                    drawY += max(16, item.height + 6)
                }
                drawPDFPageNumber(pageIndex + 1, total: totalPages, page: page, margin: margin)
            }
        }
        return (data, pages.count)
    }

    private static func drawPDFPageNumber(_ number: Int, total: Int, page: CGRect, margin: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        ("\(number) / \(total)" as NSString).draw(
            in: CGRect(x: margin, y: page.height - 34, width: page.width - margin * 2, height: 12),
            withAttributes: [.font: UIFont.systemFont(ofSize: 8.5), .foregroundColor: QuotationPDFPalette.muted, .paragraphStyle: paragraph]
        )
    }

    static var isPDFBrandingFooterEnabled: Bool {
        UserPreferencesStore.shared.bool(
            UserPreferenceKeys.pdfExportBrandingFooterEnabled,
            default: false
        )
    }

    static func pdfBrandingFooterText(language: AppLanguage? = nil) -> String {
        let brandName = AppLocalization.string("app_brand_display_name", language: language)
        let format = AppLocalization.string("report.pdf.brandingFooter.format", language: language)
        return String(format: format, brandName)
    }

    static func drawPDFBrandingFooterIfEnabled(
        in page: CGRect,
        margin: CGFloat = 36,
        context: UIGraphicsPDFRendererContext? = nil,
        language: AppLanguage? = nil
    ) {
        guard isPDFBrandingFooterEnabled else { return }
        let footerText = pdfBrandingFooterText(language: language)
        guard !footerText.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8.5),
            .foregroundColor: UIColor(white: 0.55, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let footerRect = CGRect(
            x: margin,
            y: page.height - 20,
            width: max(0, page.width - margin * 2),
            height: 12
        )
        (footerText as NSString).draw(in: footerRect, withAttributes: attributes)
        if let context { linkFooter(footerRect, in: page, context: context) }
    }

    static func linkFooter(_ rect: CGRect, in page: CGRect, context: UIGraphicsPDFRendererContext) {
        // UIKit draws from the top, PDF link annotations are measured from the bottom.
        var link = rect
        link.origin.y = page.minY + page.maxY - rect.maxY
        context.setURL(AppStoreLinks.appStoreURL, for: link)
    }

    private static func isReportLineHeading(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-"), !trimmed.hasPrefix("   -") else { return false }
        if trimmed.count > 36 { return false }
        if trimmed.contains(":") { return false }
        if trimmed.rangeOfCharacter(from: .decimalDigits) == nil { return true }
        return trimmed.hasPrefix("1.") || trimmed.hasPrefix("2.") || trimmed.hasPrefix("3.") || trimmed.hasPrefix("4.") || trimmed.hasPrefix("5.")
    }
}
