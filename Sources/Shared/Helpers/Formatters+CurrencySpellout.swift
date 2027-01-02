import Foundation

extension Formatters {
    /// 中文大写金额转换（用于现场防手滑录错大写校验）
    static func chineseCurrencySpellout(_ text: String, language: AppLanguage = .chinese) -> String? {
        if language == .english { return nil }
        let isTraditional = language == .traditionalChinese
        let clean = NumericInputSupport.normalizeSeparators(in: text).filter { !$0.isWhitespace }
        guard !clean.isEmpty,
              let decimal = DataValueParser.decimalValueIfPresent(from: clean, requiresEntireString: true),
              !decimal.isNaN, decimal >= 0, decimal < 100_000_000_000 else {
            return nil
        }

        var source = decimal
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &source, 2, .plain)
        if rounded == 0 { return "零元整" }

        var scaled = Decimal.zero
        var hundred = Decimal(100)
        NSDecimalMultiply(&scaled, &rounded, &hundred, .plain)
        let totalCents = NSDecimalNumber(decimal: scaled).int64Value
        let integerPart = totalCents / 100
        let jiao = Int((totalCents % 100) / 10)
        let fen = Int(totalCents % 10)

        let digits = isTraditional
            ? ["零", "壹", "貳", "參", "肆", "伍", "陸", "柒", "捌", "玖"]
            : ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
        var result = spellChineseIntegerSections(integerPart, digits: digits, traditional: isTraditional)
        if jiao == 0 && fen == 0 {
            result += "整"
        } else {
            if jiao > 0 {
                result += digits[jiao] + "角"
            } else if integerPart > 0 && fen > 0 {
                result += "零"
            }
            result += fen > 0 ? (digits[fen] + "分") : "整"
        }
        return result
    }

    private static func spellChineseIntegerSections(
        _ integerPart: Int64,
        digits: [String],
        traditional: Bool
    ) -> String {
        guard integerPart > 0 else { return "" }
        let sections: [(Int, String)] = [
            (Int(integerPart / 100_000_000), traditional ? "億" : "亿"),
            (Int((integerPart / 10_000) % 10_000), traditional ? "萬" : "万"),
            (Int(integerPart % 10_000), "")
        ]
        var output = ""
        var hasHigher = false
        var needsZero = false
        for (section, unit) in sections {
            if section == 0 {
                if hasHigher { needsZero = true }
                continue
            }
            if hasHigher && (needsZero || section < 1_000) {
                output += digits[0]
            }
            output += spellFourDigitSection(section, digits: digits) + unit
            hasHigher = true
            needsZero = false
        }
        return output + "元"
    }

    private static func spellFourDigitSection(_ section: Int, digits: [String]) -> String {
        let units = ["仟", "佰", "拾", ""]
        let divisors = [1_000, 100, 10, 1]
        var text = ""
        var pendingZero = false
        for (index, divisor) in divisors.enumerated() {
            let digit = (section / divisor) % 10
            if digit == 0 {
                if !text.isEmpty { pendingZero = true }
            } else {
                if pendingZero {
                    text += digits[0]
                    pendingZero = false
                }
                text += digits[digit] + units[index]
            }
        }
        return text
    }
}
