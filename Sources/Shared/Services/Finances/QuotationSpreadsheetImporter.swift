import Foundation

struct QuotationSpreadsheetImportRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let rowNumber: Int
    let name: String
    let sectionName: String
    let unit: String
    let quantity: QuantityValue
    let unitPrice: MoneyValue
    let taxRate: QuantityValue
    let discountRate: QuantityValue
    let notes: String

    init(
        id: UUID = UUID(),
        rowNumber: Int,
        name: String,
        sectionName: String,
        unit: String,
        quantity: QuantityValue,
        unitPrice: MoneyValue,
        taxRate: QuantityValue,
        discountRate: QuantityValue,
        notes: String
    ) {
        self.id = id
        self.rowNumber = rowNumber
        self.name = name
        self.sectionName = sectionName
        self.unit = unit
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.taxRate = taxRate
        self.discountRate = discountRate
        self.notes = notes
    }
}

struct QuotationSpreadsheetSkippedRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let rowNumber: Int
    let reason: String
    let rawSummary: String

    init(id: UUID = UUID(), rowNumber: Int, reason: String, rawSummary: String) {
        self.id = id
        self.rowNumber = rowNumber
        self.reason = reason
        self.rawSummary = rawSummary
    }
}

struct QuotationSpreadsheetImportPreview: Equatable, Sendable {
    let validRows: [QuotationSpreadsheetImportRow]
    let skippedRows: [QuotationSpreadsheetSkippedRow]
    let detectedHeader: Bool
    var error: String?

    static let empty = Self(validRows: [], skippedRows: [], detectedHeader: false)

    static var unreadable: Self {
        Self(validRows: [], skippedRows: [], detectedHeader: false, error: AppLocalization.string("无法读取或文件过大"))
    }
}

enum QuotationSpreadsheetImporter {
    private struct ColumnMap {
        var name: Int?
        var section: Int?
        var unit: Int?
        var quantity: Int?
        var unitPrice: Int?
        var taxRate: Int?
        var discountRate: Int?
        var notes: Int?

        var hasAnyKnownHeader: Bool {
            name != nil || quantity != nil || unitPrice != nil || unit != nil || section != nil
        }
    }

    static var sampleCSVTemplate: String {
        AppLocalization.string("quote.csv.sampleTemplate")
    }

    static func decodeText(from data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let decoded = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return decoded
        }
        return String(data: data, encoding: .utf16)
    }

    static func parse(_ rawText: String, defaultUnit: String = AppLocalization.string("项")) -> QuotationSpreadsheetImportPreview {
        guard rawText.utf8.count <= maximumBytes else { return .unreadable }
        let cleaned = rawText.replacingOccurrences(of: "\u{FEFF}", with: "")
        let delimiter = detectDelimiter(in: cleaned)
        guard let matrix = parseDelimitedMatrix(cleaned, delimiter: delimiter) else { return .unreadable }
        guard !matrix.isEmpty else {
            return QuotationSpreadsheetImportPreview(validRows: [], skippedRows: [], detectedHeader: false)
        }

        let headerMap = detectHeaderMap(from: matrix[0])
        let dataStartIndex = headerMap.hasAnyKnownHeader ? 1 : 0
        let resolvedMap = headerMap.hasAnyKnownHeader ? headerMap : fallbackColumnMap(sampleRow: matrix[0])

        var validRows: [QuotationSpreadsheetImportRow] = []
        var skippedRows: [QuotationSpreadsheetSkippedRow] = []

        for rowIndex in dataStartIndex..<matrix.count {
            guard !Task.isCancelled else { return .empty }
            let cells = matrix[rowIndex]
            if cells.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                continue
            }
            let rowNumber = rowIndex + 1
            switch parseRow(cells, rowNumber: rowNumber, map: resolvedMap, defaultUnit: defaultUnit) {
            case .success(let row):
                validRows.append(row)
            case .failure(let skipped):
                skippedRows.append(skipped)
            }
        }

        return QuotationSpreadsheetImportPreview(
            validRows: validRows,
            skippedRows: skippedRows,
            detectedHeader: headerMap.hasAnyKnownHeader
        )
    }

    static func makeQuoteItems(
        from rows: [QuotationSpreadsheetImportRow],
        projectId: UUID?,
        versionName: String,
        status: QuoteStatus
    ) -> [QuoteItem] {
        let trimmedVersion = versionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedVersion = trimmedVersion.isEmpty ? "V1" : trimmedVersion
        return rows.map { row in
            QuoteItem(
                name: row.name,
                unitPrice: row.unitPrice,
                quantity: row.quantity,
                unit: row.unit,
                notes: row.notes,
                taxRate: row.taxRate,
                discountRate: row.discountRate,
                versionName: resolvedVersion,
                status: status,
                customerConfirmedDate: .empty,
                contractAmount: .empty,
                projectId: projectId,
                sectionName: row.sectionName
            )
        }
    }

    private enum RowParseResult {
        case success(QuotationSpreadsheetImportRow)
        case failure(QuotationSpreadsheetSkippedRow)
    }

    private struct ParsedRowNumbers {
        let quantity: QuantityValue
        let unitPrice: MoneyValue
        let taxRate: QuantityValue
        let discountRate: QuantityValue
    }

    private static func parseRow(
        _ cells: [String],
        rowNumber: Int,
        map: ColumnMap,
        defaultUnit: String
    ) -> RowParseResult {
        let rawSummary = cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: " / ")
        let name = cellValue(cells, index: map.name)
        guard !name.isEmpty else {
            return .failure(QuotationSpreadsheetSkippedRow(
                rowNumber: rowNumber,
                reason: AppLocalization.string("quote.csv.error.missingName"),
                rawSummary: rawSummary
            ))
        }
        switch parseRowNumbers(cells, rowNumber: rowNumber, map: map, rawSummary: rawSummary) {
        case .failure(let skipped):
            return .failure(skipped.row)
        case .success(let numbers):
            let unitText = cellValue(cells, index: map.unit)
            return .success(QuotationSpreadsheetImportRow(
                rowNumber: rowNumber,
                name: name,
                sectionName: cellValue(cells, index: map.section),
                unit: unitText.isEmpty ? defaultUnit : unitText,
                quantity: numbers.quantity,
                unitPrice: numbers.unitPrice,
                taxRate: numbers.taxRate,
                discountRate: numbers.discountRate,
                notes: cellValue(cells, index: map.notes)
            ))
        }
    }

    private static func parseRowNumbers(
        _ cells: [String],
        rowNumber: Int,
        map: ColumnMap,
        rawSummary: String
    ) -> Result<ParsedRowNumbers, SkippedRowError> {
        let qtyText = cleanedNumericText(cellValue(cells, index: map.quantity))
        let priceText = cleanedNumericText(cellValue(cells, index: map.unitPrice))
        let taxText = cleanedNumericText(cellValue(cells, index: map.taxRate))
        let discountText = cleanedNumericText(cellValue(cells, index: map.discountRate))

        guard let quantity = parseQuantity(qtyText.isEmpty ? "1" : qtyText) else {
            return .failure(SkippedRowError(row: QuotationSpreadsheetSkippedRow(
                rowNumber: rowNumber, reason: AppLocalization.string("quote.csv.error.invalidQuantity"), rawSummary: rawSummary
            )))
        }
        guard let unitPrice = parseUnitPrice(priceText) else {
            return .failure(SkippedRowError(row: QuotationSpreadsheetSkippedRow(
                rowNumber: rowNumber, reason: AppLocalization.string("quote.csv.error.invalidPrice"), rawSummary: rawSummary
            )))
        }
        guard let taxRate = parseTaxRate(taxText.isEmpty ? "0" : taxText) else {
            return .failure(SkippedRowError(row: QuotationSpreadsheetSkippedRow(
                rowNumber: rowNumber, reason: AppLocalization.string("quote.csv.error.invalidTax"), rawSummary: rawSummary
            )))
        }
        guard let discountRate = parseDiscountRate(discountText.isEmpty ? "0" : discountText) else {
            return .failure(SkippedRowError(row: QuotationSpreadsheetSkippedRow(
                rowNumber: rowNumber, reason: AppLocalization.string("quote.csv.error.invalidDiscount"), rawSummary: rawSummary
            )))
        }
        return .success(ParsedRowNumbers(quantity: quantity, unitPrice: unitPrice, taxRate: taxRate, discountRate: discountRate))
    }

    private struct SkippedRowError: Error {
        let row: QuotationSpreadsheetSkippedRow
    }
}

private extension QuotationSpreadsheetImporter {

    private static func cellValue(_ cells: [String], index: Int?) -> String {
        guard let index, cells.indices.contains(index) else { return "" }
        return cells[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanedNumericText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseQuantity(_ text: String) -> QuantityValue? {
        guard InputValidator.validate(text, kind: .quantity, requirement: .requiredNonNegative).isValid else {
            return nil
        }
        return NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(text, kind: .quantity))
    }

    private static func parseUnitPrice(_ text: String) -> MoneyValue? {
        if text.isEmpty { return .empty }
        guard InputValidator.validate(text, kind: .amount, requirement: .requiredNonNegative).isValid else {
            return nil
        }
        return NumericInputSupport.money(NumericInputSupport.normalizedStorageText(text, kind: .amount))
    }

    private static func parseTaxRate(_ text: String) -> QuantityValue? {
        guard InputValidator.validate(text, kind: .taxRate, requirement: .requiredNonNegative).isValid else {
            return nil
        }
        return NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(text, kind: .taxRate))
    }

    private static func parseDiscountRate(_ text: String) -> QuantityValue? {
        guard InputValidator.validate(text, kind: .discountRate, requirement: .requiredNonNegative).isValid,
              let decimal = DataValueParser.decimalValueIfPresent(from: text, requiresEntireString: true),
              decimal >= .zero, decimal <= 100 else {
            return nil
        }
        return NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(text, kind: .discountRate))
    }

    private static func detectDelimiter(in text: String) -> Character {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let tabs = firstLine.filter { $0 == "\t" }.count
        let commas = firstLine.filter { $0 == "," }.count
        return tabs > commas ? "\t" : ","
    }

    private static func detectHeaderMap(from headerRow: [String]) -> ColumnMap {
        var map = ColumnMap()
        for (index, rawCell) in headerRow.enumerated() {
            let normalized = rawCell
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "_", with: "")
            assignHeader(normalized, index: index, map: &map)
        }
        return map
    }

    private static func assignHeader(_ key: String, index: Int, map: inout ColumnMap) {
        if ["名称", "项目名称", "报价名称", "品名", "子目", "子目名称", "工程内容", "name", "item", "title", "description"].contains(key) {
            map.name = map.name ?? index
        } else if ["分部", "分部名称", "工种", "分类", "分组", "section", "category", "group", "trade"].contains(key) {
            map.section = map.section ?? index
        } else if ["单位", "unit", "uom"].contains(key) {
            map.unit = map.unit ?? index
        } else if ["数量", "工程量", "qty", "quantity"].contains(key) {
            map.quantity = map.quantity ?? index
        } else if ["单价", "综合单价", "报价单价", "单价¥", "price", "unitprice", "rate"].contains(key) {
            map.unitPrice = map.unitPrice ?? index
        } else if ["税率", "税率%", "税率(%)", "tax", "taxrate"].contains(key) {
            map.taxRate = map.taxRate ?? index
        } else if ["折扣", "折扣%", "折扣(%)", "discount", "discountrate"].contains(key) {
            map.discountRate = map.discountRate ?? index
        } else if ["备注", "说明", "工艺说明", "note", "notes", "remark", "remarks"].contains(key) {
            map.notes = map.notes ?? index
        }
    }

    private static func fallbackColumnMap(sampleRow: [String]) -> ColumnMap {
        // Default positional fallback: [分部, 名称, 单位, 数量, 单价, 备注] when col 3 looks numeric,
        // otherwise [名称, 数量, 单位, 单价, 分部, 备注].
        let col1Numeric = sampleRow.indices.contains(1)
            && DataValueParser.decimalValueIfPresent(from: cleanedNumericText(sampleRow[1]), requiresEntireString: true) != nil
        if col1Numeric {
            return ColumnMap(name: 0, section: 4, unit: 2, quantity: 1, unitPrice: 3, taxRate: nil, discountRate: nil, notes: 5)
        }
        return ColumnMap(name: 1, section: 0, unit: 2, quantity: 3, unitPrice: 4, taxRate: 5, discountRate: 6, notes: 7)
    }
}

struct QuotationMarginEstimate: Equatable {
    let quoteTotal: MoneyValue?
    let materialCost: MoneyValue?
    let laborCost: MoneyValue?
    let estimatedTotalCost: MoneyValue?
    let estimatedGrossProfit: MoneyValue?
    let estimatedMarginPercent: Decimal?

    init(quoteTotal: MoneyValue?, costBasis: ProjectCostBasisSummary) {
        self.quoteTotal = quoteTotal
        materialCost = costBasis.material.amount
        laborCost = costBasis.labor.amount
        if let material = costBasis.material.amount, let labor = costBasis.labor.amount {
            let totalCost = material + labor
            estimatedTotalCost = totalCost.isValid ? totalCost : nil
        } else {
            estimatedTotalCost = nil
        }
        if let quote = quoteTotal, quote.isValid, !quote.isNegative,
           let totalCost = estimatedTotalCost {
            let profit = quote - totalCost
            estimatedGrossProfit = profit.isValid ? profit : nil
            if let profit = estimatedGrossProfit, quote.isPositive {
                let rawPercent = (profit / quote) * 100
                var rounded = Decimal.zero
                var input = rawPercent
                NSDecimalRound(&rounded, &input, 1, .plain)
                estimatedMarginPercent = rounded.isNaN ? nil : rounded
            } else {
                estimatedMarginPercent = nil
            }
        } else {
            estimatedGrossProfit = nil
            estimatedMarginPercent = nil
        }
    }
}
