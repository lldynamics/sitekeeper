import Foundation

struct XLSXColumn: Sendable {
    let title: String
    let width: Double

    init(_ title: String, width: Double = 16) {
        self.title = title
        self.width = max(width, 6)
    }
}

enum XLSXCell: Sendable {
    case empty
    case text(String)
    case number(Decimal)
    case currency(Decimal)
    case formula(String, cached: Decimal?, isCurrency: Bool)
}

struct XLSXSheet: Sendable {
    let name: String
    let columns: [XLSXColumn]
    let rows: [[XLSXCell]]
    let summaryRow: [XLSXCell]?

    init(name: String, columns: [XLSXColumn], rows: [[XLSXCell]], summaryRow: [XLSXCell]? = nil) {
        self.name = name
        self.columns = columns
        self.rows = rows
        self.summaryRow = summaryRow
    }
}

/// Lightweight, dependency-free OOXML (.xlsx) workbook writer backed by `StreamingZipArchiveWriter`.
/// Supports frozen header rows, currency/number styles, column widths and Excel `=SUM(...)` formulas.
enum XLSXWorkbookWriter {
    static func write(sheets rawSheets: [XLSXSheet]) throws -> Data {
        let sheets = normalizedSheetNames(rawSheets.isEmpty ? [XLSXSheet(name: "Sheet1", columns: [], rows: [])] : rawSheets)
        let zipURL = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "sitekeeper-xlsx")
        defer {
            _ = try? FileOps.removeIfExists(
                at: zipURL,
                strategy: .permanent,
                context: .init(event: "xlsx.temp_cleanup", category: .fileStorage, source: "XLSXWorkbookWriter.write")
            )
        }
        var zip = try StreamingZipArchiveWriter(fileURL: zipURL, limits: nil)
        try zip.addFile(path: "[Content_Types].xml", data: Data(contentTypesXML(sheetCount: sheets.count).utf8))
        try zip.addFile(path: "_rels/.rels", data: Data(rootRelsXML().utf8))
        try zip.addFile(path: "xl/workbook.xml", data: Data(workbookXML(sheets: sheets).utf8))
        try zip.addFile(path: "xl/_rels/workbook.xml.rels", data: Data(workbookRelsXML(sheetCount: sheets.count).utf8))
        try zip.addFile(path: "xl/styles.xml", data: Data(stylesXML().utf8))
        for (index, sheet) in sheets.enumerated() {
            try zip.addFile(path: "xl/worksheets/sheet\(index + 1).xml", data: Data(worksheetXML(sheet).utf8))
        }
        let finishedURL = try zip.finish()
        return try Data(contentsOf: finishedURL)
    }

    static func columnLetter(for zeroBasedIndex: Int) -> String {
        var index = zeroBasedIndex + 1
        var chars: [Character] = []
        while index > 0 {
            let rem = (index - 1) % 26
            chars.append(Character(UnicodeScalar(65 + rem)!))
            index = (index - 1) / 26
        }
        return String(chars.reversed())
    }

    static func escapeXML(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x26: out.append("&amp;")
            case 0x3C: out.append("&lt;")
            case 0x3E: out.append("&gt;")
            case 0x22: out.append("&quot;")
            case 0x27: out.append("&apos;")
            case 0x09, 0x0A, 0x0D, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                out.unicodeScalars.append(scalar)
            default:
                continue
            }
        }
        return out
    }

    private static func normalizedSheetNames(_ sheets: [XLSXSheet]) -> [XLSXSheet] {
        let forbidden = CharacterSet(charactersIn: "\\/?*[]:")
        var used = Set<String>()
        return sheets.enumerated().map { idx, sheet in
            let cleaned = sheet.name
                .components(separatedBy: forbidden)
                .joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'")))
            let base = cleaned.isEmpty ? "Sheet\(idx + 1)" : String(cleaned.prefix(28))
            var candidate = base
            var suffix = 2
            while !used.insert(candidate.lowercased()).inserted {
                candidate = "\(String(base.prefix(25)))_\(suffix)"
                suffix += 1
            }
            return XLSXSheet(name: candidate, columns: sheet.columns, rows: sheet.rows, summaryRow: sheet.summaryRow)
        }
    }

    private static func contentTypesXML(sheetCount: Int) -> String {
        let overrides = (1...sheetCount).map { idx in
            "<Override PartName=\"/xl/worksheets/sheet\(idx).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        \(overrides)</Types>
        """
    }

    private static func rootRelsXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        </Relationships>
        """
    }

    private static func workbookXML(sheets: [XLSXSheet]) -> String {
        let items = sheets.enumerated().map { idx, sheet in
            "<sheet name=\"\(escapeXML(sheet.name))\" sheetId=\"\(idx + 1)\" r:id=\"rId\(idx + 1)\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets>\(items)</sheets></workbook>
        """
    }

    private static func workbookRelsXML(sheetCount: Int) -> String {
        let sheetRels = (1...sheetCount).map { idx in
            "<Relationship Id=\"rId\(idx)\" Type=" +
                "\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" " +
                "Target=\"worksheets/sheet\(idx).xml\"/>"
        }.joined()
        let styleRel = "<Relationship Id=\"rId\(sheetCount + 1)\" Type=" +
            "\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(sheetRels)\(styleRel)</Relationships>
        """
    }

    // Style indices: 0=default, 1=header, 2=number(0.##), 3=currency(#,##0.00), 4=summary text, 5=summary currency, 6=summary number
    private static func stylesXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <numFmts count="2">\
        <numFmt numFmtId="164" formatCode="#,##0.00"/>\
        <numFmt numFmtId="165" formatCode="0.###"/>\
        </numFmts>\
        <fonts count="2">\
        <font><sz val="11"/><name val="PingFang SC"/></font>\
        <font><b/><sz val="11"/><color rgb="FF1F2937"/><name val="PingFang SC"/></font>\
        </fonts>\
        <fills count="3">\
        <fill><patternFill patternType="none"/></fill>\
        <fill><patternFill patternType="gray125"/></fill>\
        <fill><patternFill patternType="solid"><fgColor rgb="FFEAF1FB"/><bgColor indexed="64"/></patternFill></fill>\
        </fills>\
        <borders count="3">\
        <border><left/><right/><top/><bottom/><diagonal/></border>\
        <border><left style="thin"><color rgb="FFD1D5DB"/></left><right style="thin"><color rgb="FFD1D5DB"/></right><top style="thin"><color rgb="FFD1D5DB"/></top><bottom style="medium"><color rgb="FF94A3B8"/></bottom><diagonal/></border>\
        <border><left/><right/><top style="thin"><color rgb="FF64748B"/></top><bottom style="double"><color rgb="FF475569"/></bottom><diagonal/></border>\
        </borders>\
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
        <cellXfs count="7">\
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
        <xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>\
        <xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
        <xf numFmtId="0" fontId="1" fillId="0" borderId="2" xfId="0" applyFont="1" applyBorder="1"/>\
        <xf numFmtId="164" fontId="1" fillId="0" borderId="2" xfId="0" applyFont="1" applyBorder="1" applyNumberFormat="1"/>\
        <xf numFmtId="165" fontId="1" fillId="0" borderId="2" xfId="0" applyFont="1" applyBorder="1" applyNumberFormat="1"/>\
        </cellXfs></styleSheet>
        """
    }

    private static func worksheetXML(_ sheet: XLSXSheet) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetViews><sheetView workbookViewId="0">\
        <pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>\
        </sheetView></sheetViews>
        """
        if !sheet.columns.isEmpty {
            xml.append("<cols>")
            for (idx, col) in sheet.columns.enumerated() {
                let colNum = idx + 1
                xml.append("<col min=\"\(colNum)\" max=\"\(colNum)\" width=\"\(String(format: "%.1f", col.width))\" customWidth=\"1\"/>")
            }
            xml.append("</cols>")
        }
        xml.append("<sheetData>")
        if !sheet.columns.isEmpty {
            xml.append(rowXML(rowIndex: 1, cells: sheet.columns.map { .text($0.title) }, isHeader: true, isSummary: false))
        }
        var currentRow = sheet.columns.isEmpty ? 1 : 2
        for row in sheet.rows {
            xml.append(rowXML(rowIndex: currentRow, cells: row, isHeader: false, isSummary: false))
            currentRow += 1
        }
        if let summary = sheet.summaryRow {
            xml.append(rowXML(rowIndex: currentRow, cells: summary, isHeader: false, isSummary: true))
        }
        xml.append("</sheetData></worksheet>")
        return xml
    }

    private static func rowXML(rowIndex: Int, cells: [XLSXCell], isHeader: Bool, isSummary: Bool) -> String {
        var out = "<row r=\"\(rowIndex)\">"
        for (colIdx, cell) in cells.enumerated() {
            let ref = "\(columnLetter(for: colIdx))\(rowIndex)"
            out.append(cellXML(ref: ref, cell: cell, isHeader: isHeader, isSummary: isSummary))
        }
        out.append("</row>")
        return out
    }

    private static func cellXML(ref: String, cell: XLSXCell, isHeader: Bool, isSummary: Bool) -> String {
        switch cell {
        case .empty:
            let style = isSummary ? 4 : (isHeader ? 1 : 0)
            return style == 0 ? "" : "<c r=\"\(ref)\" s=\"\(style)\"/>"
        case .text(let value):
            let style = isHeader ? 1 : (isSummary ? 4 : 0)
            let styleAttr = style == 0 ? "" : " s=\"\(style)\""
            return "<c r=\"\(ref)\" t=\"inlineStr\"\(styleAttr)><is><t xml:space=\"preserve\">\(escapeXML(value))</t></is></c>"
        case .number(let decimal):
            let style = isSummary ? 6 : 2
            return "<c r=\"\(ref)\" s=\"\(style)\"><v>\(plainDecimal(decimal))</v></c>"
        case .currency(let decimal):
            let style = isSummary ? 5 : 3
            return "<c r=\"\(ref)\" s=\"\(style)\"><v>\(plainDecimal(decimal))</v></c>"
        case let .formula(expr, cached, isCurrency):
            let style = isSummary ? (isCurrency ? 5 : 6) : (isCurrency ? 3 : 2)
            let cachedXML = cached.map { "<v>\(plainDecimal($0))</v>" } ?? ""
            return "<c r=\"\(ref)\" s=\"\(style)\"><f>\(escapeXML(expr))</f>\(cachedXML)</c>"
        }
    }

    private static func plainDecimal(_ value: Decimal) -> String {
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 6, .plain)
        return NSDecimalString(&rounded, Locale(identifier: "en_US_POSIX"))
    }
}
