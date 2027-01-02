import Foundation
import UIKit

enum MaterialSheetExportRenderer {
    struct ExportTemplate {
        var title: String
        var projectName: String
        var preparer: String
        var exportDate: String
        var itemCount: Int
        var totalEstimate: MoneyValue
        var totalLabor: MoneyValue
        var currencyDisplayMode: ExportCurrencyDisplayMode

        var projectDisplayName: String {
            projectName.isEmpty ? text("materialSheet.export.notFilled") : projectName
        }

        var preparerDisplayName: String {
            preparer.isEmpty ? text("materialSheet.export.notFilled") : preparer
        }

        var grandTotal: MoneyValue {
            totalEstimate + totalLabor
        }

        var summaryRows: [(label: String, value: String)] {
            [
                (text("materialSheet.export.projectName"), projectDisplayName),
                (text("materialSheet.export.exportDate"), exportDate),
                (text("materialSheet.export.preparedBy"), preparerDisplayName),
                (
                    text("materialSheet.export.itemCount"),
                    format("materialSheet.export.itemCount.value", Int64(itemCount))
                )
            ]
        }
    }

    private static func drawPageHeader(
        template: ExportTemplate, columns: [ExportColumn], totalWidth: CGFloat, rowHeight: CGFloat
    ) -> CGFloat {
        var y: CGFloat = 14
        y = drawImageDocumentHeader(template: template, at: CGPoint(x: 14, y: y), width: totalWidth - 28)
        y = drawImageSummarySection(template.summaryRows, at: CGPoint(x: 14, y: y), width: totalWidth - 28)
        y = drawImageSectionTitle(text("materialSheet.export.detailTable"), at: CGPoint(x: 14, y: y), width: totalWidth - 28)
        y = drawImageHeader(columns, x: 14, y: y, h: rowHeight)
        return y
    }

    struct ExportColumn {
        var title: String
        var width: CGFloat
    }

    static func timestampToken() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmm"
        return formatter.string(from: Date())
    }

    static func generatePDF(
        sheetItems: [MaterialSheetItem],
        options: MaterialSheetExportOptions,
        exportProjectName: String,
        exportPreparer: String
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let margin: CGFloat = 30
        let maxWidth = page.width - margin * 2
        let columns = activeColumns(options: options, pageWidth: page.width)
        let rowHeight: CGFloat = 22
        let template = makeTemplate(options: options, sheetItems: sheetItems,
                                    exportProjectName: exportProjectName, exportPreparer: exportPreparer)

        return renderer.pdfData { context in
            func beginPage() {
                context.beginPage()
                UIColor.white.setFill()
                context.cgContext.fill(page)
                ReportBuilder.drawPDFBrandingFooterIfEnabled(in: page, margin: margin, context: context)
            }
            beginPage()
            let contentBottom = page.height - margin
            let closing = closingHeight(template: template, options: options, width: maxWidth)

            var y: CGFloat = 30
            y = drawDocumentHeader(template: template, at: CGPoint(x: margin, y: y), width: maxWidth)
            y = drawSummarySection(template.summaryRows, at: CGPoint(x: margin, y: y), width: maxWidth)
            y = drawSectionTitle(text("materialSheet.export.detailTable"), at: CGPoint(x: margin, y: y), width: maxWidth)
            y = drawHeader(columns, x: margin, y: y, h: rowHeight)

            if sheetItems.isEmpty {
                y = drawRow(emptyRowValues(columns: columns), columns, x: margin, y: y, h: rowHeight)
            } else {
                for (index, item) in sheetItems.enumerated() {
                    let reserved = index == sheetItems.count - 1 ? closing : 0
                    if y + rowHeight + reserved > contentBottom {
                        beginPage()
                        y = 44
                        y = drawHeader(columns, x: margin, y: y, h: rowHeight)
                    }
                    var rowValues = itemRowValues(
                        item,
                        options: options,
                        currencyDisplayMode: template.currencyDisplayMode
                    )
                    rowValues[0] = "\(index + 1)"
                    y = drawRow(rowValues, columns, x: margin, y: y, h: rowHeight)
                }
            }

            if y + closing > contentBottom {
                beginPage()
                y = 44
            }
            y = drawTotalsSection(template: template, options: options, at: CGPoint(x: margin, y: y + 10), width: maxWidth)
            _ = drawSignatureSection(template: template, at: CGPoint(x: margin, y: y + 12), width: maxWidth)
        }
    }

    static func generateCSV(
        sheetItems: [MaterialSheetItem],
        options: MaterialSheetExportOptions
    ) -> String {
        let currencyDisplayMode = currentCurrencyDisplayMode()
        var lines = [csvHeader(options: options)]
        for (index, item) in sheetItems.enumerated() {
            lines.append(csvItemRow(item, index: index, options: options, currencyDisplayMode: currencyDisplayMode))
        }
        return lines.joined(separator: "\n")
    }

    static let rowsPerImage = 48

    static func imagePageCount(_ count: Int) -> Int {
        count <= 0 ? 1 : (count - 1) / rowsPerImage + 1
    }

    static func writeImages(_ items: [MaterialSheetItem], options: MaterialSheetExportOptions,
                            project: String, preparer: String) throws -> URL {
        let pages = imagePageCount(items.count)
        let template = makeTemplate(options: options, sheetItems: items, exportProjectName: project, exportPreparer: preparer)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("material_sheet_\(timestampToken())_\(UUID().uuidString.prefix(6))")
            .appendingPathExtension(pages == 1 ? "png" : "zip")
        var complete = false
        defer {
            if !complete {
                _ = try? FileOps.removeIfExists(at: url, context: .init(event: "material_sheet.cancel_export",
                    category: .fileStorage, source: "MaterialSheetExportRenderer.writeImages"))
            }
        }
        var archive = pages > 1 ? try StreamingZipArchiveWriter(fileURL: url) : nil
        for page in 0..<pages {
            try Task.checkCancellation()
            let offset = page * rowsPerImage
            let end = min(offset + rowsPerImage, items.count)
            try autoreleasepool {
                var pageTemplate = template
                if pages > 1 {
                    pageTemplate.title += " · " + String(format: AppLocalization.string("sheet.page"),
                                                            Int64(page + 1), Int64(pages))
                }
                guard let data = generateImage(sheetItems: Array(items[offset..<end]), options: options,
                                               exportProjectName: project, exportPreparer: preparer,
                                               pageTemplate: pageTemplate, offset: offset, last: page + 1 == pages)
                else { throw CocoaError(.fileWriteUnknown) }
                if pages == 1 {
                    try data.write(to: url, options: .atomic)
                } else {
                    try archive?.addFile(path: String(format: "page-%04d.png", page + 1), data: data)
                }
            }
        }
        _ = try archive?.finish()
        _ = BackupArchiveSecurity.applyDataProtection(to: url)
        complete = true
        return url
    }
}

extension MaterialSheetExportRenderer {
    static func generateImage(
        sheetItems: [MaterialSheetItem],
        options: MaterialSheetExportOptions,
        exportProjectName: String,
        exportPreparer: String,
        pageTemplate: ExportTemplate? = nil,
        offset: Int = 0,
        last: Bool = true
    ) -> Data? {
        guard sheetItems.count <= rowsPerImage else { return nil }
        let columns = activeColumns(options: options, pageWidth: 700)
        let rowHeight: CGFloat = 24
        let totalWidth = max(CGFloat(700), columns.reduce(CGFloat(20)) { $0 + $1.width } + 20)

        let template = pageTemplate ?? makeTemplate(
            options: options,
            sheetItems: sheetItems,
            exportProjectName: exportProjectName,
            exportPreparer: exportPreparer
        )

        func header() -> CGFloat {
            drawPageHeader(template: template, columns: columns, totalWidth: totalWidth, rowHeight: rowHeight)
        }

        func footer(_ start: CGFloat) -> CGFloat {
            guard last else { return start }
            var y = start
            y = drawImageTotalsSection(template: template, options: options, at: CGPoint(x: 14, y: y + 10), width: totalWidth - 28)
            return drawImageSignatureSection(template: template, at: CGPoint(x: 14, y: y + 10), width: totalWidth - 28)
        }

        // Measure with the same font metrics and wrapping as the final page.
        var totalHeight: CGFloat = 0
        _ = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in
            let rows = CGFloat(max(sheetItems.count, 1)) * rowHeight
            totalHeight = ceil(footer(header() + rows) + 14)
        }
        guard totalHeight.isFinite, totalHeight > 0, totalHeight * totalWidth <= 6_000_000 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: totalWidth, height: max(totalHeight, 220)), format: format)
        return renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: totalWidth, height: max(totalHeight, 220)))

            var y = header()

            if sheetItems.isEmpty {
                y = drawImageRow(emptyRowValues(columns: columns), columns, x: 14, y: y, h: rowHeight)
            } else {
                for (index, item) in sheetItems.enumerated() {
                    var rowValues = itemRowValues(
                        item,
                        options: options,
                        currencyDisplayMode: template.currencyDisplayMode
                    )
                    rowValues[0] = "\(offset + index + 1)"
                    y = drawImageRow(rowValues, columns, x: 14, y: y, h: rowHeight)
                }
            }

            _ = footer(y)
        }
    }

    static func makeTemplate(
        options: MaterialSheetExportOptions,
        sheetItems: [MaterialSheetItem],
        exportProjectName: String,
        exportPreparer: String
    ) -> ExportTemplate {
        ExportTemplate(
            title: text("materialSheet.export.title"),
            projectName: exportProjectName.trimmingCharacters(in: .whitespacesAndNewlines),
            preparer: exportPreparer.trimmingCharacters(in: .whitespacesAndNewlines),
            exportDate: Formatters.date.string(from: Date()),
            itemCount: sheetItems.count,
            totalEstimate: options.showPrice ? totalEstimateValue(for: sheetItems) : .zero,
            totalLabor: options.showLabor ? totalLaborValue(for: sheetItems) : .zero,
            currencyDisplayMode: currentCurrencyDisplayMode()
        )
    }

    private static func totalEstimateValue(for sheetItems: [MaterialSheetItem]) -> MoneyValue {
        sheetItems.reduce(MoneyValue.zero) { total, item in
            total + lineTotalValue(for: item)
        }
    }

    private static func totalLaborValue(for sheetItems: [MaterialSheetItem]) -> MoneyValue {
        sheetItems.reduce(MoneyValue.zero) { total, item in
            total + item.draftItem.laborCost
        }
    }

    private static func lineTotalValue(for item: MaterialSheetItem) -> MoneyValue {
        item.draftItem.quantity * item.draftItem.unitPrice
    }

    private static func activeColumns(options: MaterialSheetExportOptions, pageWidth: CGFloat) -> [ExportColumn] {
        var columns: [ExportColumn] = [
            .init(title: text("materialSheet.export.table.index"), width: 30),
            .init(title: text("materialSheet.export.table.name"), width: 110),
            .init(title: text("materialSheet.export.table.specification"), width: 64),
            .init(title: text("materialSheet.export.table.unit"), width: 30),
            .init(title: text("materialSheet.export.table.quantity"), width: 38)
        ]
        if options.showLocation {
            columns.append(.init(title: text("materialSheet.export.table.location"), width: 60))
        }
        if options.showPrice {
            columns.append(.init(title: text("materialSheet.export.table.unitPrice"), width: 50))
            columns.append(.init(title: text("materialSheet.export.table.amount"), width: 62))
        }
        if options.showLabor {
            columns.append(.init(title: text("materialSheet.export.table.laborCost"), width: 54))
        }
        if options.showSupplier {
            columns.append(.init(title: text("materialSheet.export.table.supplier"), width: 58))
        }
        if options.showNote {
            columns.append(.init(title: text("materialSheet.export.table.note"), width: 64))
        }

        let contentWidth = pageWidth - 60
        let fixedWidth = columns.enumerated().reduce(CGFloat.zero) { $0 + ($1.offset == 1 ? 0 : $1.element.width) }
        columns[1].width = max(70, contentWidth - fixedWidth)
        let factor = min(1, contentWidth / (fixedWidth + columns[1].width))
        for index in columns.indices { columns[index].width *= factor }
        return columns
    }

    private static func itemRowValues(
        _ item: MaterialSheetItem,
        options: MaterialSheetExportOptions,
        currencyDisplayMode: ExportCurrencyDisplayMode
    ) -> [String] {
        let quantity = item.quantity
        let lineTotal = lineTotalValue(for: item)
        var values: [String] = ["", item.name, item.specification, item.unit, quantity]
        if options.showLocation {
            values.append(displayText(item.usageLocation))
        }
        if options.showPrice {
            values.append(amountDisplay(NumericInputSupport.money(item.unitPrice), currencyDisplayMode: currencyDisplayMode))
            values.append(lineTotal.isPositive ? amountDisplay(lineTotal, currencyDisplayMode: currencyDisplayMode) : "-")
        }
        if options.showLabor {
            values.append(amountDisplay(NumericInputSupport.money(item.laborCost), currencyDisplayMode: currencyDisplayMode))
        }
        if options.showSupplier {
            values.append(displayText(item.supplier))
        }
        if options.showNote {
            values.append(displayText(item.note))
        }
        return values
    }

    private static func emptyRowValues(columns: [ExportColumn]) -> [String] {
        var values = Array(repeating: "-", count: columns.count)
        if values.indices.contains(1) {
            values[1] = text("materialSheet.export.noItems")
        }
        return values
    }

    private static func csvHeader(options: MaterialSheetExportOptions) -> String {
        var headers = ["index", "name", "specification", "unit", "quantity"]
        if options.showLocation {
            headers.append("usage_location")
        }
        if options.showPrice {
            headers.append(contentsOf: ["unit_price_raw", "unit_price_display", "amount_raw", "amount_display"])
        }
        if options.showLabor {
            headers.append(contentsOf: ["labor_cost_raw", "labor_cost_display"])
        }
        if options.showSupplier {
            headers.append("supplier")
        }
        if options.showNote {
            headers.append("note")
        }
        return ReportBuilder.csv(headers)
    }

    private static func csvItemRow(
        _ item: MaterialSheetItem,
        index: Int,
        options: MaterialSheetExportOptions,
        currencyDisplayMode: ExportCurrencyDisplayMode
    ) -> String {
        let lineTotal = lineTotalValue(for: item)
        var values = ["\(index + 1)", item.name, item.specification, item.unit, item.quantity]
        if options.showLocation {
            values.append(item.usageLocation)
        }
        if options.showPrice {
            values.append(parsedAmountRaw(item.unitPrice))
            values.append(amountDisplay(NumericInputSupport.money(item.unitPrice), currencyDisplayMode: currencyDisplayMode))
            values.append(lineTotal.isPositive ? amountRaw(lineTotal) : "")
            values.append(lineTotal.isPositive ? amountDisplay(lineTotal, currencyDisplayMode: currencyDisplayMode) : "")
        }
        if options.showLabor {
            values.append(parsedAmountRaw(item.laborCost))
            values.append(amountDisplay(NumericInputSupport.money(item.laborCost), currencyDisplayMode: currencyDisplayMode))
        }
        if options.showSupplier {
            values.append(item.supplier)
        }
        if options.showNote {
            values.append(item.note)
        }
        return ReportBuilder.csv(values)
    }
}
