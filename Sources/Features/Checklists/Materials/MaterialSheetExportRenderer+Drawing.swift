import Foundation
import UIKit

extension MaterialSheetExportRenderer {
    static func drawDocumentHeader(template: ExportTemplate, at origin: CGPoint, width: CGFloat) -> CGFloat {
        var y = origin.y
        y = drawText(
            template.title,
            at: CGPoint(x: origin.x, y: y),
            w: width,
            f: .boldSystemFont(ofSize: 21),
            a: .center,
            color: titleColor
        ) + 2
        accentColor.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 1.2
        path.move(to: CGPoint(x: origin.x, y: y))
        path.addLine(to: CGPoint(x: origin.x + width, y: y))
        path.stroke()
        y += 10
        return y
    }

    static func drawSummarySection(
        _ rows: [(label: String, value: String)],
        at origin: CGPoint,
        width: CGFloat
    ) -> CGFloat {
        var y = drawSectionTitle(text("materialSheet.export.projectSummary"), at: origin, width: width)
        let cellWidth = width / 2
        let rowHeight: CGFloat = 24
        for pairIndex in stride(from: 0, to: rows.count, by: 2) {
            for offset in 0..<2 {
                let index = pairIndex + offset
                guard rows.indices.contains(index) else { continue }
                let rect = CGRect(
                    x: origin.x + CGFloat(offset) * cellWidth,
                    y: y,
                    width: cellWidth,
                    height: rowHeight
                )
                drawSummaryCell(label: rows[index].label, value: rows[index].value, in: rect)
            }
            y += rowHeight
        }
        return y + 10
    }

    static func closingHeight(template: ExportTemplate, options: MaterialSheetExportOptions, width: CGFloat) -> CGFloat {
        let totals = drawTotalsSection(template: template, options: options, at: CGPoint(x: 0, y: 10), width: width, measureOnly: true)
        return drawSignatureSection(template: template, at: CGPoint(x: 0, y: totals + 12), width: width, measureOnly: true)
    }

    static func drawTotalsSection(
        template: ExportTemplate,
        options: MaterialSheetExportOptions,
        at origin: CGPoint,
        width: CGFloat,
        measureOnly: Bool = false
    ) -> CGFloat {
        var y = origin.y
        if options.showPrice, template.totalEstimate.isPositive {
            y = drawText(
                "\(text("materialSheet.export.estimateTotal")): \(amountDisplay(template.totalEstimate, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .systemFont(ofSize: 10),
                color: bodyColor, measureOnly: measureOnly
            )
        }
        if options.showLabor, template.totalLabor.isPositive {
            y = drawText(
                "\(text("materialSheet.export.laborTotal")): \(amountDisplay(template.totalLabor, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .systemFont(ofSize: 10),
                color: bodyColor, measureOnly: measureOnly
            )
        }
        if template.grandTotal.isPositive {
            y = drawText(
                "\(text("materialSheet.export.grandTotal")): \(amountDisplay(template.grandTotal, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .boldSystemFont(ofSize: 12),
                color: titleColor, measureOnly: measureOnly
            )
        }
        return y
    }

    static func drawSignatureSection(template: ExportTemplate, at origin: CGPoint, width: CGFloat, measureOnly: Bool = false) -> CGFloat {
        var y = measureOnly ? origin.y + 28 : drawSectionTitle(text("materialSheet.export.signatureArea"), at: origin, width: width)
        let labels = [
            text("materialSheet.export.preparedBy"),
            text("materialSheet.export.receivedBy"),
            text("materialSheet.export.signatureDate")
        ]
        let values = [template.preparer.isEmpty ? "" : template.preparer, "", ""]
        let cellWidth = width / CGFloat(labels.count)
        let rowHeight: CGFloat = 42
        for index in labels.indices {
            let rect = CGRect(x: origin.x + CGFloat(index) * cellWidth, y: y, width: cellWidth, height: rowHeight)
            if !measureOnly { drawSignatureCell(label: labels[index], value: values[index], in: rect) }
        }
        y += rowHeight + 10
        return drawText(
            format("materialSheet.export.generatedBy", AppBrand.displayName),
            at: CGPoint(x: origin.x, y: y),
            w: width,
            f: .systemFont(ofSize: 8),
            a: .center,
            color: mutedColor, measureOnly: measureOnly
        )
    }

    static func drawImageDocumentHeader(template: ExportTemplate, at origin: CGPoint, width: CGFloat) -> CGFloat {
        var y = origin.y
        y = drawImageText(
            template.title,
            at: CGPoint(x: origin.x, y: y),
            w: width,
            f: .boldSystemFont(ofSize: 24),
            a: .center,
            color: titleColor
        ) + 2
        accentColor.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 1.4
        path.move(to: CGPoint(x: origin.x, y: y))
        path.addLine(to: CGPoint(x: origin.x + width, y: y))
        path.stroke()
        return y + 10
    }

    static func drawImageSummarySection(
        _ rows: [(label: String, value: String)],
        at origin: CGPoint,
        width: CGFloat
    ) -> CGFloat {
        var y = drawImageSectionTitle(text("materialSheet.export.projectSummary"), at: origin, width: width)
        let cellWidth = width / 2
        let rowHeight: CGFloat = 25
        for pairIndex in stride(from: 0, to: rows.count, by: 2) {
            for offset in 0..<2 {
                let index = pairIndex + offset
                guard rows.indices.contains(index) else { continue }
                let rect = CGRect(
                    x: origin.x + CGFloat(offset) * cellWidth,
                    y: y,
                    width: cellWidth,
                    height: rowHeight
                )
                drawSummaryCell(label: rows[index].label, value: rows[index].value, in: rect, fontSize: 11)
            }
            y += rowHeight
        }
        return y + 10
    }

    static func drawImageTotalsSection(
        template: ExportTemplate,
        options: MaterialSheetExportOptions,
        at origin: CGPoint,
        width: CGFloat
    ) -> CGFloat {
        var y = origin.y
        if options.showPrice, template.totalEstimate.isPositive {
            y = drawImageText(
                "\(text("materialSheet.export.estimateTotal")): \(amountDisplay(template.totalEstimate, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .systemFont(ofSize: 12),
                color: bodyColor
            )
        }
        if options.showLabor, template.totalLabor.isPositive {
            y = drawImageText(
                "\(text("materialSheet.export.laborTotal")): \(amountDisplay(template.totalLabor, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .systemFont(ofSize: 12),
                color: bodyColor
            )
        }
        if template.grandTotal.isPositive {
            y = drawImageText(
                "\(text("materialSheet.export.grandTotal")): \(amountDisplay(template.grandTotal, currencyDisplayMode: template.currencyDisplayMode))",
                at: CGPoint(x: origin.x, y: y),
                w: width,
                f: .boldSystemFont(ofSize: 15),
                color: titleColor
            )
        }
        return y
    }

    static func drawImageSignatureSection(template: ExportTemplate, at origin: CGPoint, width: CGFloat) -> CGFloat {
        var y = drawImageSectionTitle(text("materialSheet.export.signatureArea"), at: origin, width: width)
        let labels = [
            text("materialSheet.export.preparedBy"),
            text("materialSheet.export.receivedBy"),
            text("materialSheet.export.signatureDate")
        ]
        let values = [template.preparer.isEmpty ? "" : template.preparer, "", ""]
        let cellWidth = width / CGFloat(labels.count)
        let rowHeight: CGFloat = 46
        for index in labels.indices {
            let rect = CGRect(x: origin.x + CGFloat(index) * cellWidth, y: y, width: cellWidth, height: rowHeight)
            drawSignatureCell(label: labels[index], value: values[index], in: rect, fontSize: 11)
        }
        y += rowHeight + 8
        return drawImageText(
            format("materialSheet.export.generatedBy", AppBrand.displayName),
            at: CGPoint(x: origin.x, y: y),
            w: width,
            f: .systemFont(ofSize: 10),
            a: .center,
            color: mutedColor
        )
    }

    static func drawSectionTitle(_ title: String, at origin: CGPoint, width: CGFloat) -> CGFloat {
        let rect = CGRect(x: origin.x, y: origin.y, width: width, height: 22)
        sectionFillColor.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 4).fill()
        _ = drawText(
            title,
            at: CGPoint(x: rect.minX + 8, y: rect.minY + 4),
            w: rect.width - 16,
            f: .boldSystemFont(ofSize: 10),
            color: titleColor
        )
        return rect.maxY + 6
    }

    static func drawImageSectionTitle(_ title: String, at origin: CGPoint, width: CGFloat) -> CGFloat {
        let rect = CGRect(x: origin.x, y: origin.y, width: width, height: 24)
        sectionFillColor.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 5).fill()
        _ = drawImageText(
            title,
            at: CGPoint(x: rect.minX + 9, y: rect.minY + 4),
            w: rect.width - 18,
            f: .boldSystemFont(ofSize: 12),
            color: titleColor
        )
        return rect.maxY + 6
    }

    static func drawSummaryCell(label: String, value: String, in rect: CGRect, fontSize: CGFloat = 9) {
        tableBorderColor.setStroke()
        UIBezierPath(rect: rect).stroke()
        let labelWidth = min(CGFloat(74), rect.width * 0.36)
        drawCellText(label, in: CGRect(x: rect.minX + 4, y: rect.minY + 5, width: labelWidth, height: rect.height - 8), font: .boldSystemFont(ofSize: fontSize), color: mutedColor)
        drawCellText(value, in: CGRect(x: rect.minX + labelWidth + 8, y: rect.minY + 5, width: rect.width - labelWidth - 12, height: rect.height - 8), font: .systemFont(ofSize: fontSize), color: bodyColor)
    }

    static func drawSignatureCell(label: String, value: String, in rect: CGRect, fontSize: CGFloat = 9) {
        tableBorderColor.setStroke()
        UIBezierPath(rect: rect).stroke()
        drawCellText(label, in: CGRect(x: rect.minX + 6, y: rect.minY + 6, width: rect.width - 12, height: 14), font: .systemFont(ofSize: fontSize), color: mutedColor)
        let baselineY = rect.maxY - 13
        tableBorderColor.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 0.8
        path.move(to: CGPoint(x: rect.minX + 8, y: baselineY))
        path.addLine(to: CGPoint(x: rect.maxX - 8, y: baselineY))
        path.stroke()
        if !value.isEmpty {
            drawCellText(value, in: CGRect(x: rect.minX + 8, y: rect.minY + 22, width: rect.width - 16, height: 14), font: .systemFont(ofSize: fontSize), color: bodyColor)
        }
    }

    static func drawImageText(
        _ text: String,
        at origin: CGPoint,
        w: CGFloat,
        f: UIFont,
        a: NSTextAlignment = .left,
        color: UIColor = bodyColor
    ) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = a
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: f,
            .paragraphStyle: paragraph,
            .foregroundColor: color
        ]
        let attributedString = NSAttributedString(string: text, attributes: attributes)
        let rect = attributedString.boundingRect(
            with: CGSize(width: w, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let height = ceil(rect.height)
        attributedString.draw(in: CGRect(x: origin.x, y: origin.y, width: w, height: height))
        return origin.y + max(18, height + 4)
    }

    static func drawImageHeader(_ columns: [ExportColumn], x: CGFloat, y: CGFloat, h: CGFloat) -> CGFloat {
        var currentX = x
        for column in columns {
            let rect = CGRect(x: currentX, y: y, width: column.width, height: h)
            tableHeaderFillColor.setFill()
            UIBezierPath(rect: rect).fill()
            tableBorderColor.setStroke()
            UIBezierPath(rect: rect).stroke()
            drawCellText(column.title, in: CGRect(x: rect.minX + 4, y: rect.minY + 5, width: rect.width - 8, height: rect.height - 8), font: .boldSystemFont(ofSize: 11), color: titleColor)
            currentX += column.width
        }
        return y + h
    }

    static func drawImageRow(_ values: [String], _ columns: [ExportColumn], x: CGFloat, y: CGFloat, h: CGFloat) -> CGFloat {
        var currentX = x
        for (index, column) in columns.enumerated() {
            let rect = CGRect(x: currentX, y: y, width: column.width, height: h)
            tableBorderColor.setStroke()
            UIBezierPath(rect: rect).stroke()
            let value = values.indices.contains(index) ? values[index] : ""
            drawCellText(value, in: CGRect(x: rect.minX + 4, y: rect.minY + 5, width: rect.width - 8, height: rect.height - 8), font: .systemFont(ofSize: 11), color: bodyColor)
            currentX += column.width
        }
        return y + h
    }

    static func drawText(
        _ text: String,
        at origin: CGPoint,
        w: CGFloat,
        f: UIFont,
        a: NSTextAlignment = .left,
        color: UIColor = bodyColor,
        measureOnly: Bool = false
    ) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = a
        paragraph.lineBreakMode = .byWordWrapping
        let attributes = NSAttributedString(
            string: text,
            attributes: [.font: f, .paragraphStyle: paragraph, .foregroundColor: color]
        )
        let rect = attributes.boundingRect(
            with: CGSize(width: w, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let height = ceil(rect.height)
        if !measureOnly { attributes.draw(in: CGRect(x: origin.x, y: origin.y, width: w, height: height)) }
        return origin.y + max(16, height + 3)
    }

    static func drawHeader(_ columns: [ExportColumn], x: CGFloat, y: CGFloat, h: CGFloat) -> CGFloat {
        var currentX = x
        for column in columns {
            let rect = CGRect(x: currentX, y: y, width: column.width, height: h)
            tableHeaderFillColor.setFill()
            UIBezierPath(rect: rect).fill()
            tableBorderColor.setStroke()
            UIBezierPath(rect: rect).stroke()
            drawCellText(column.title, in: CGRect(x: rect.minX + 3, y: rect.minY + 5, width: rect.width - 6, height: rect.height - 6), font: .boldSystemFont(ofSize: 9), color: titleColor)
            currentX += column.width
        }
        return y + h
    }

    static func drawRow(_ values: [String], _ columns: [ExportColumn], x: CGFloat, y: CGFloat, h: CGFloat) -> CGFloat {
        var currentX = x
        for (index, column) in columns.enumerated() {
            let rect = CGRect(x: currentX, y: y, width: column.width, height: h)
            tableBorderColor.setStroke()
            UIBezierPath(rect: rect).stroke()
            let value = values.indices.contains(index) ? values[index] : ""
            drawCellText(value, in: CGRect(x: rect.minX + 3, y: rect.minY + 5, width: rect.width - 6, height: rect.height - 6), font: .systemFont(ofSize: 9), color: bodyColor)
            currentX += column.width
        }
        return y + h
    }

    static func drawCellText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            .foregroundColor: color
        ]
        NSAttributedString(string: text, attributes: attributes).draw(in: rect)
    }
}
