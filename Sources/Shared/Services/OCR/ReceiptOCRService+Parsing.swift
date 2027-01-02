import Foundation

extension ReceiptOCRService {
    static func parseStructuredResult(from text: String, qrPayloads: [String] = []) -> ReceiptOCRResult {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { normalizeLine(String($0)) }
            .filter { !$0.isEmpty }
        var amountCandidates = parseAmountCandidates(from: lines)
        var date = parseDate(from: lines)
        var invoiceNumber = parseInvoiceNumber(from: lines)
        let qrInvoice = qrPayloads.compactMap(parseChinaInvoiceQRCode).first
        if let qr = qrInvoice {
            invoiceNumber = qr.invoiceNumber
            if let qrDate = qr.date {
                date = qrDate
            }
            if let qrAmount = qr.amount {
                mergeQRAmount(qrAmount, into: &amountCandidates)
            }
        }
        return ReceiptOCRResult(
            amount: amountCandidates.first?.amount,
            amountCandidates: amountCandidates,
            date: date,
            counterparty: parseCounterparty(from: lines),
            invoiceNumber: invoiceNumber,
            lineItems: parseDeliveryLineItems(from: lines),
            recognizedText: lines.joined(separator: "\n"),
            qrInvoicePayload: qrInvoice
        )
    }

    private static func mergeQRAmount(_ qrAmount: String, into candidates: inout [ReceiptOCRAmountCandidate]) {
        let qrDecimal = Decimal(string: qrAmount, locale: Locale(identifier: "en_US_POSIX")) ?? 0
        let hasLargerTaxInclusiveTotal = candidates.first.map { first in
            let firstDecimal = Decimal(string: first.amount, locale: Locale(identifier: "en_US_POSIX")) ?? 0
            return first.sourceLine.contains("价税合计") && firstDecimal > qrDecimal
        } ?? false
        let qrCandidate = ReceiptOCRAmountCandidate(
            amount: qrAmount,
            confidence: hasLargerTaxInclusiveTotal ? 0.88 : 0.96,
            sourceLine: "QR: ¥\(qrAmount)"
        )
        candidates.removeAll { $0.amount == qrAmount }
        if hasLargerTaxInclusiveTotal {
            candidates.insert(qrCandidate, at: min(1, candidates.count))
        } else {
            candidates.insert(qrCandidate, at: 0)
        }
        if candidates.count > 5 {
            candidates = Array(candidates.prefix(5))
        }
    }

    private static func parseDeliveryLineItems(from lines: [String]) -> [ReceiptOCRLineItem] {
        let excludedKeywords = [
            "合计", "总计", "小计", "价税合计", "金额", "税率", "税额", "发票", "开票", "收款", "付款",
            "地址", "电话", "账号", "开户行", "税号", "名称", "数量", "单价", "日期", "备注", "签字", "盖章",
            "送货单", "出库单", "入库单", "No.", "NO."
        ]
        // Sort units longest-first and reject trailing alphanumerics so "10m2" / "15m3" are
        // never split into unit "m" + bogus price "2" / "3".
        let units = "m3|m2|M3|M2|㎡|㎥|pcs|PCS|kg|KG|公斤|千克|立方|平方|袋|吨|米|m|M|根|张|片|箱|盒|桶|套|个|只|组|卷|块|方|台|把|瓶|包|盘|捆"
        let pattern = #"^([^¥￥]{2,32}?)(?:\s+(?:[xX×\*]\s*)?|\s*[xX×\*]\s*|(?<=[\p{Han}\)\]】])\s*)(\d+(?:\.\d{1,3})?)\s*("# + units + #")(?![A-Za-z0-9²³])(?:\s*[¥￥]?\s*(\d+(?:\.\d{1,2})?))?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var items: [ReceiptOCRLineItem] = []
        var seen = Set<String>()
        for line in lines {
            if excludedKeywords.contains(where: { line.contains($0) }) { continue }
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  match.numberOfRanges >= 4,
                  let nameRange = Range(match.range(at: 1), in: line),
                  let qtyRange = Range(match.range(at: 2), in: line),
                  let unitRange = Range(match.range(at: 3), in: line) else { continue }
            let name = line[nameRange]
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·•-—:：、,，.")))
            guard name.count >= 2,
                  !name.contains("公司"),
                  name.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { continue }
            let qty = String(line[qtyRange])
            let unit = String(line[unitRange])
            var unitPrice: String?
            if match.numberOfRanges >= 5,
               match.range(at: 4).location != NSNotFound,
               let priceRange = Range(match.range(at: 4), in: line) {
                unitPrice = String(line[priceRange])
            }
            let dedupKey = "\(name)|\(qty)|\(unit)"
            guard seen.insert(dedupKey).inserted else { continue }
            items.append(ReceiptOCRLineItem(
                name: name,
                quantity: qty,
                unit: unit,
                unitPrice: unitPrice,
                sourceLine: line
            ))
            if items.count >= 20 { break }
        }
        return items
    }

    static func normalizeLine(_ line: String) -> String {
        line
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "　", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseAmountCandidates(from lines: [String]) -> [ReceiptOCRAmountCandidate] {
        var bestByAmount: [String: (amount: Decimal, score: Double, sourceLine: String)] = [:]

        for line in lines {
            let sanitizedLine = strippingDatesAndPageNumbers(from: line)
            for (amount, score) in numberCandidates(in: sanitizedLine) {
                let amountText = moneyText(from: amount)
                if let existing = bestByAmount[amountText], existing.score >= score {
                    continue
                }
                bestByAmount[amountText] = (amount, score, line)
            }
        }

        return bestByAmount
            .values
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.amount > rhs.amount
                }
                return lhs.score > rhs.score
            }
            .prefix(5)
            .map { value in
                ReceiptOCRAmountCandidate(
                    amount: moneyText(from: value.amount),
                    confidence: value.score,
                    sourceLine: value.sourceLine
                )
            }
    }

    // Rank the label immediately preceding this amount, not every number on the
    // same line. A large tax-inclusive total must never be penalized for its size.
    private static let keywordWeights: [(String, Double)] = [
        ("价税合计", 0.93), ("含税金额", 0.90), ("小写", 0.89),
        ("收款金额", 0.84), ("付款金额", 0.84), ("合计金额", 0.82),
        ("合计", 0.80), ("总计", 0.80), ("实收", 0.78), ("实付", 0.78),
        ("应收", 0.72), ("应付", 0.72), ("金额", 0.66),
        ("税额", 0.12), ("税率", 0.08), ("数量", 0.08), ("单价", 0.14)
    ]

    private static func amountScore(prefix: Substring, suffix: Substring) -> Double {
        let context = String(prefix.suffix(28))
        var lastLabelEnd = context.startIndex
        var score = 0.36
        for (keyword, weight) in keywordWeights {
            if let range = context.range(of: keyword, options: .backwards), range.upperBound > lastLabelEnd {
                lastLabelEnd = range.upperBound
                score = weight
            }
        }
        if context.contains("￥") || context.contains("¥") || suffix.hasPrefix("元") {
            score += 0.06
        }
        return score
    }

    private static func parseDate(from lines: [String]) -> String? {
        let dateKeywords = ["开票日期", "日期", "交易日期", "记账日期", "发生日期"]
        for line in lines where dateKeywords.contains(where: { line.contains($0) }) {
            if let date = extractDate(from: line) {
                return date
            }
        }
        for line in lines {
            if let date = extractDate(from: line) {
                return date
            }
        }
        return nil
    }

    private static func parseCounterparty(from lines: [String]) -> String? {
        let regex = try? NSRegularExpression(
            pattern: "(销售方名称|购买方名称|销售方|购买方|销方名称|购方名称|收款方|付款方|单位名称|公司名称|对方单位|名称)\\s*[:：]\\s*(.+)$",
            options: [.caseInsensitive]
        )
        for line in lines {
            guard let regex,
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  match.numberOfRanges >= 3,
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            let value = line[valueRange]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidCounterparty(String(value)) {
                return String(value)
            }
        }

        for line in lines.prefix(12) where line.contains("公司") || line.contains("有限") {
            if isValidCounterparty(line) {
                return line
            }
        }
        return nil
    }

    private static func parseInvoiceNumber(from lines: [String]) -> String? {
        let patterns = [
            "(发票号码|票据号码|单据编号|票号|No\\.?|NO\\.?)[：:\\s]*([A-Za-z0-9\\-]{6,24})",
            "(发票代码)[：:\\s]*([A-Za-z0-9\\-]{6,24})"
        ]
        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            for line in lines {
                guard let regex,
                      let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      match.numberOfRanges >= 3,
                      let valueRange = Range(match.range(at: 2), in: line) else { continue }
                let value = line[valueRange].trimmingCharacters(in: .whitespacesAndNewlines)
                if value.count >= 6 {
                    return value
                }
            }
        }
        return nil
    }

    private static func strippingDatesAndPageNumbers(from line: String) -> String {
        let patterns = [
            "(?:19|20)\\d{2}\\s*[年\\-\\./]\\s*\\d{1,2}\\s*[月\\-\\./]\\s*\\d{1,2}\\s*日?",
            "(?:19|20)\\d{2}\\s*年(?:\\s*\\d{1,2}\\s*月)?",
            #"(?i)(?:发票号码?|发票代码|票据号码?|单据编号|票号|税号|校验码|税务登记号|电话|账号|\bNo\.?)[:：\s]*[A-Za-z0-9\-]+"#,
            // Page headers can be the only embedded text in a scanned PDF.
            // Strip just the counter so the total on the same line survives.
            #"(?:第|共)\s*\d+(?:\s*[/／]\s*\d+)?\s*[页頁]"#,
            #"(?i)\bpage\s+\d+(?:\s*(?:of|/)\s*\d+)?\b"#
        ]
        var sanitized = line
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let fullRange = NSRange(sanitized.startIndex..., in: sanitized)
            sanitized = regex.stringByReplacingMatches(in: sanitized, range: fullRange, withTemplate: " ")
        }
        return sanitized
    }

    private static let amountPattern = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z.−-])(?<![0-9][,，])(?:[0-9]{1,3}(?:[,，][0-9]{3})+|[0-9]+)(?:\.[0-9]{1,2})?(?![0-9A-Za-z.]|[,，][0-9]|\s*[%％])"#
    )

    private static func numberCandidates(in line: String) -> [(Decimal, Double)] {
        guard let regex = amountPattern else { return [] }
        let range = NSRange(line.startIndex..., in: line)
        var previousEnd = line.startIndex
        return regex.matches(in: line, range: range).compactMap { match in
            guard let valueRange = Range(match.range, in: line) else { return nil }
            let prefix = line[previousEnd..<valueRange.lowerBound]
            previousEnd = valueRange.upperBound
            let cleaned = line[valueRange]
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "，", with: "")
            guard let amount = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
                  amount > 0, amount < 100_000_000 else { return nil }
            let score = amountScore(prefix: prefix, suffix: line[previousEnd...])
            return (amount, score)
        }
    }

    private static func moneyText(from decimal: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: decimal)) ?? "\(decimal)"
    }

    private static func extractDate(from text: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: "((?:19|20)\\d{2})\\s*[年\\-\\./]\\s*(\\d{1,2})\\s*[月\\-\\./]\\s*(\\d{1,2})\\s*日?",
            options: []
        ) else {
            return nil
        }
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 4,
              let yearRange = Range(match.range(at: 1), in: text),
              let monthRange = Range(match.range(at: 2), in: text),
              let dayRange = Range(match.range(at: 3), in: text),
              let year = Int(text[yearRange]),
              let month = Int(text[monthRange]),
              let day = Int(text[dayRange]) else {
            return nil
        }
        return CalendarDay(year: year, month: month, day: day)?.storageText
    }

    private static func isValidCounterparty(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 40 else { return false }
        let blockers = ["税号", "地址", "电话", "开户行", "账号", "机器编号", "校验码"]
        guard blockers.allSatisfy({ !trimmed.contains($0) }) else { return false }
        return true
    }

    static func parseChinaInvoiceQRCode(_ payload: String) -> ReceiptQRInvoicePayload? {
        let parts = payload
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count >= 6, parts[0] == "01" else { return nil }
        let code = parts[2]
        let number = parts[3]
        guard number.count >= 8, number.count <= 24,
              number.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let amountText: String?
        if parts[4].range(of: #"^[0-9]+(?:\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
           let decimal = Decimal(string: parts[4], locale: Locale(identifier: "en_US_POSIX")),
           decimal > 0, decimal < 100_000_000 {
            amountText = moneyText(from: decimal)
        } else {
            amountText = nil
        }
        let dateText = parseCompactInvoiceDate(parts[5])
        return ReceiptQRInvoicePayload(
            invoiceCode: code.isEmpty ? nil : code,
            invoiceNumber: number,
            amount: amountText,
            date: dateText
        )
    }

    private static func parseCompactInvoiceDate(_ raw: String) -> String? {
        let digits = raw.filter(\.isASCII).filter(\.isNumber)
        guard digits.count == 8,
              let year = Int(digits.prefix(4)),
              let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.suffix(2)) else {
            return extractDate(from: raw)
        }
        return CalendarDay(year: year, month: month, day: day)?.storageText
    }
}
