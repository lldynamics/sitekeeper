import CoreText
import UIKit

extension ReportBuilder {
    enum QuotationPDFPalette {
        static let accent = UIColor(red: 0.863, green: 0.337, blue: 0.051, alpha: 1) // #DC560D
        static let ink = UIColor(red: 0.090, green: 0.129, blue: 0.173, alpha: 1) // #17212C
        static let muted = UIColor(red: 0.322, green: 0.376, blue: 0.427, alpha: 1) // #52606D
        static let surface = UIColor(red: 0.957, green: 0.965, blue: 0.976, alpha: 1) // #F4F6F9
        static let zebra = UIColor(red: 0.980, green: 0.984, blue: 0.992, alpha: 1) // #FAFBFD
        static let rule = UIColor(red: 0.875, green: 0.894, blue: 0.918, alpha: 1) // #DFE4EA
        static let totalSurface = UIColor(red: 1.000, green: 0.953, blue: 0.922, alpha: 1) // #FFF3EB
        static let totalBorder = UIColor(red: 0.949, green: 0.788, blue: 0.678, alpha: 1) // #F2C9AD
    }

    struct QuotationPDFLayout {
        let context: UIGraphicsPDFRendererContext
        let content: CGRect
        var y: CGFloat
        let drawFooter: () -> Void

        private mutating func nextPage() {
            drawFooter()
            context.beginPage()
            y = content.minY
            drawAccentRule(y: max(18, content.minY - 12), height: 2)
        }

        mutating func drawAccentRule(y ruleY: CGFloat, height: CGFloat = 3) {
            let bar = CGRect(x: content.minX, y: ruleY, width: content.width, height: height)
            QuotationPDFPalette.accent.setFill()
            UIBezierPath(roundedRect: bar, cornerRadius: height / 2).fill()
        }

        mutating func drawMetaCard(_ pairs: [(String, String)]) {
            guard !pairs.isEmpty else { return }
            let paddingX: CGFloat = 12
            let paddingY: CGFloat = 8
            let innerWidth = content.width - paddingX * 2
            let font = UIFont.systemFont(ofSize: 9.5)
            let lines = pairs.map { label, value in
                Text("\(label)\(value)", width: innerWidth, font: font, gap: 0, color: QuotationPDFPalette.ink)
            }
            let bodyHeight = lines.reduce(CGFloat(0)) { $0 + CGFloat($1.lines.count) * $1.lineHeight + 3 } - 3
            let cardHeight = max(32, paddingY * 2 + bodyHeight)
            // A card taller than a fresh page must flow line by line before the table.
            if cardHeight > content.height {
                for entry in lines { draw(entry) }
                y += 12
                return
            }
            if y + cardHeight > content.maxY { nextPage() }
            let rect = CGRect(x: content.minX, y: y, width: content.width, height: cardHeight)
            QuotationPDFPalette.surface.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
            QuotationPDFPalette.rule.setStroke()
            let border = UIBezierPath(roundedRect: rect, cornerRadius: 6)
            border.lineWidth = 0.6
            border.stroke()

            var lineY = y + paddingY
            for entry in lines {
                for line in entry.lines {
                    line.draw(at: CGPoint(x: content.minX + paddingX, y: lineY))
                    lineY += entry.lineHeight
                }
                lineY += 3
            }
            y += cardHeight + 12
        }

        mutating func draw(_ text: Text, centered: Bool = false) {
            if text.height <= content.height && y + text.height > content.maxY { nextPage() }
            for line in text.lines {
                if y + text.lineHeight > content.maxY { nextPage() }
                let width = line.size().width
                let x: CGFloat
                if centered || text.alignment == .center {
                    x = content.midX - width / 2
                } else if text.alignment == .right {
                    x = content.maxX - width
                } else {
                    x = content.minX
                }
                line.draw(at: CGPoint(x: x, y: y))
                y += text.lineHeight
            }
            y += text.spacingAfter
        }

        mutating func drawTotalBanner(_ text: Text) {
            let paddingX: CGFloat = 12
            let paddingY: CGFloat = 7
            let height = max(32, CGFloat(text.lines.count) * text.lineHeight + paddingY * 2)
            if y + height > content.maxY { nextPage() }
            let rect = CGRect(x: content.minX, y: y, width: content.width, height: height)
            QuotationPDFPalette.totalSurface.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
            QuotationPDFPalette.totalBorder.setStroke()
            let border = UIBezierPath(roundedRect: rect, cornerRadius: 6)
            border.lineWidth = 0.75
            border.stroke()

            var lineY = y + paddingY
            for line in text.lines {
                let x = content.maxX - paddingX - line.size().width
                line.draw(at: CGPoint(x: x, y: lineY))
                lineY += text.lineHeight
            }
            y += height + text.gap
        }

        private mutating func tableHeader(
            columns: [(title: String, width: CGFloat)],
            alignments: [NSTextAlignment]
        ) -> Row {
            var titles = columns.map { $0.title }
            let header = Row(titles, columns: columns, alignments: alignments, isHeader: true)
            // Keep at least half the page for data. Exceptionally long headings
            // flow once above the table and repeat by column number on each page.
            let limit = max(1, header.linesFitting(in: content.height / 2))
            guard header.lineCount > limit else { return header }
            for index in titles.indices where header.cells[index].lines.count > limit {
                let label = "#\(index + 1)"
                draw(Text("\(label)  \(titles[index])", width: content.width, font: .systemFont(ofSize: 9, weight: .semibold)))
                titles[index] = label
            }
            return Row(titles, columns: columns, alignments: alignments, isHeader: true)
        }

        private struct Row {
            private let verticalPadding: CGFloat = 10
            private let isHeader: Bool
            let cells: [Text]
            let lineCount: Int
            let lineHeight: CGFloat

            init(_ values: [String], columns: [(title: String, width: CGFloat)], alignments: [NSTextAlignment], isHeader: Bool = false) {
                self.isHeader = isHeader
                let font = isHeader ? UIFont.systemFont(ofSize: 9, weight: .semibold) : UIFont.systemFont(ofSize: 9.5)
                let color = isHeader ? QuotationPDFPalette.muted : QuotationPDFPalette.ink
                cells = zip(values, columns.enumerated()).map { value, pair in
                    let align = alignments.indices.contains(pair.offset) ? alignments[pair.offset] : .left
                    return Text(value, width: max(8, pair.element.width - 10), font: font, color: color, alignment: align)
                }
                lineCount = max(1, cells.map(\.lines.count).max() ?? 0)
                lineHeight = cells.map(\.lineHeight).max() ?? ceil(font.lineHeight)
            }

            func height(for count: Int) -> CGFloat {
                max(isHeader ? 25 : 24, verticalPadding + CGFloat(count) * lineHeight)
            }

            func linesFitting(in available: CGFloat) -> Int {
                Int((available - verticalPadding) / lineHeight)
            }

            func draw(
                _ range: Range<Int>,
                columns: [(title: String, width: CGFloat)],
                at origin: CGPoint,
                totalWidth: CGFloat,
                isStriped: Bool
            ) {
                let rowHeight = height(for: range.count)
                let rowRect = CGRect(x: origin.x, y: origin.y, width: totalWidth, height: rowHeight)
                if isHeader {
                    QuotationPDFPalette.surface.setFill()
                    UIBezierPath(roundedRect: rowRect, cornerRadius: 4).fill()
                } else if isStriped {
                    QuotationPDFPalette.zebra.setFill()
                    UIBezierPath(rect: rowRect).fill()
                }
                // Align all heading cells to the same baselines. Centering a short
                // heading between two lines makes PDF text selection join those lines.
                let top = isHeader ? (rowHeight - CGFloat(lineCount) * lineHeight) / 2 : 5
                var x = origin.x
                for (cell, column) in zip(cells, columns) {
                    for index in range where index < cell.lines.count {
                        let line = cell.lines[index]
                        let offset = CGFloat(index - range.lowerBound) * lineHeight
                        let drawX: CGFloat
                        switch cell.alignment {
                        case .right:
                            drawX = x + column.width - 5 - line.size().width
                        case .center:
                            drawX = x + (column.width - line.size().width) / 2
                        default:
                            drawX = x + 5
                        }
                        line.draw(at: CGPoint(x: drawX, y: origin.y + top + offset))
                    }
                    x += column.width
                }
                (isHeader ? QuotationPDFPalette.accent : QuotationPDFPalette.rule).setStroke()
                let divider = UIBezierPath()
                divider.move(to: CGPoint(x: origin.x, y: origin.y + rowHeight))
                divider.addLine(to: CGPoint(x: origin.x + totalWidth, y: origin.y + rowHeight))
                divider.lineWidth = isHeader ? 1.25 : 0.6
                divider.stroke()
            }
        }

        mutating func drawTable(
            _ rows: [[String]],
            columns: [(title: String, width: CGFloat)],
            alignments: [NSTextAlignment] = [],
            summary: [Text],
            highlightedTotal: Text? = nil,
            footerLines: [Text] = []
        ) {
            let header = tableHeader(columns: columns, alignments: alignments)
            let headerHeight = header.height(for: header.lineCount)
            let summaryGap: CGFloat = 12
            let totalExtra = highlightedTotal.map { max(32, CGFloat($0.lines.count) * $0.lineHeight + 14) + $0.gap } ?? 0
            let tailHeight = summary.reduce(summaryGap) { $0 + $1.height }
                + totalExtra
                + footerLines.reduce(CGFloat(0)) { $0 + $1.height }
            let pageCapacity = content.height - headerHeight
            var needsHeader = true
            let totalWidth = columns.reduce(CGFloat(0)) { $0 + $1.width }
            for (index, values) in rows.enumerated() {
                let row = Row(values, columns: columns, alignments: alignments)
                let reserve = index == rows.count - 1 && tailHeight + row.height(for: 1) <= pageCapacity ? tailHeight : 0
                let fullHeight = row.height(for: row.lineCount) + reserve
                // Keep an ordinary row intact. Split only if a fresh page cannot hold it.
                let required = fullHeight <= pageCapacity ? fullHeight : row.height(for: 1)
                if y + (needsHeader ? headerHeight : 0) + required > content.maxY {
                    nextPage()
                    needsHeader = true
                }
                var start = 0
                while start < row.lineCount {
                    if needsHeader {
                        header.draw(0..<header.lineCount, columns: columns, at: CGPoint(x: content.minX, y: y),
                                    totalWidth: content.width, isStriped: false)
                        y += headerHeight
                        needsHeader = false
                    }
                    let remaining = row.lineCount - start
                    let available = content.maxY - y
                    let room = row.height(for: remaining) <= available ? available - reserve : available
                    let count = min(remaining, max(1, row.linesFitting(in: room)))
                    row.draw(
                        start..<(start + count),
                        columns: columns,
                        at: CGPoint(x: content.minX, y: y),
                        totalWidth: totalWidth,
                        isStriped: index.isMultiple(of: 2) == false
                    )
                    y += row.height(for: count)
                    start += count
                    if start < row.lineCount {
                        nextPage()
                        needsHeader = true
                    }
                }
            }
            y += summaryGap
            for text in summary { draw(text) }
            if let highlightedTotal { drawTotalBanner(highlightedTotal) }
            for line in footerLines { draw(line) }
        }
    }
}

extension ReportBuilder.QuotationPDFLayout {
    // Use the same measured lines for pagination and drawing, including explicit
    // line breaks and words wider than a column. Core Text offsets are UTF-16.
    struct Text {
        let lines: [NSAttributedString]
        let lineHeight: CGFloat
        let gap: CGFloat
        let alignment: NSTextAlignment

        init(
            _ string: String,
            width: CGFloat,
            font: UIFont,
            gap: CGFloat = 0,
            color: UIColor = ReportBuilder.QuotationPDFPalette.ink,
            alignment: NSTextAlignment = .left
        ) {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let source = string as NSString
            let text = NSAttributedString(string: string, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            var result: [NSAttributedString] = []
            var offset = 0
            var height = font.lineHeight
            while offset < text.length {
                let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
                let count = suggested > 0 ? suggested : source.rangeOfComposedCharacterSequence(at: offset).length
                // A hard break ends this line. Measuring it again would add a second, empty line.
                let part = source.substring(with: NSRange(location: offset, length: count))
                let line = NSAttributedString(string: part.trimmingCharacters(in: .newlines), attributes: attributes)
                result.append(line)
                height = max(height, line.size().height)
                offset += count
            }
            lines = result
            lineHeight = ceil(height)
            self.gap = gap
            self.alignment = alignment
        }

        var spacingAfter: CGFloat { max(4, 16 - CGFloat(lines.count) * lineHeight) + gap }
        var height: CGFloat { CGFloat(lines.count) * lineHeight + spacingAfter }
    }
}
