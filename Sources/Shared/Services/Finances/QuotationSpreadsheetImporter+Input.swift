import Foundation

extension QuotationSpreadsheetImporter {
    static let maximumBytes = 2 * 1024 * 1024
    private static let maximumRows = 10_001 // Includes a possible header.
    private static let maximumColumns = 128
    private static let maximumCells = 150_000

    static func readText(from url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let block = try handle.read(upToCount: min(64 * 1024, maximumBytes + 1 - data.count)), !block.isEmpty {
            try Task.checkCancellation()
            data.append(block)
            guard data.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        }
        guard let text = decodeText(from: data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        guard text.utf8.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        return text
    }

    private static func appendBoundary(
        _ character: Character, rows: inout [[String]], row: inout [String], cellCount: Int
    ) -> Bool {
        guard row.count <= maximumColumns, cellCount <= maximumCells else { return false }
        if character.isNewline {
            rows.append(row)
            row = []
        }
        return rows.count <= maximumRows
    }

    static func parseDelimitedMatrix(_ text: String, delimiter: Character) -> [[String]]? {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var cellCount = 0
        var quoted = false
        var characters = text.makeIterator()
        var next = characters.next()
        while let character = next {
            next = characters.next()
            guard !Task.isCancelled else { return nil }
            if quoted {
                if character == "\"", next != "\"" {
                    quoted = false
                    continue
                }
                if character == "\"" { next = characters.next() }
                field.append(character)
            } else if character == "\"", field.isEmpty {
                quoted = true
            } else if character == delimiter || character.isNewline {
                row.append(field)
                field = ""
                cellCount += 1
                guard appendBoundary(character, rows: &rows, row: &row, cellCount: cellCount) else { return nil }
            } else {
                field.append(character)
            }
        }
        guard !quoted else { return nil }
        return finishMatrix(rows: rows, row: row, field: field, cellCount: cellCount)
    }

    private static func finishMatrix(rows: [[String]], row: [String], field: String, cellCount: Int) -> [[String]]? {
        var rows = rows, row = row
        if !field.isEmpty || !row.isEmpty {
            guard row.count < maximumColumns, cellCount < maximumCells, rows.count < maximumRows else { return nil }
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}
