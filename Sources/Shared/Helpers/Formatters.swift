import Foundation

/// 全局格式化工具，消除各计算器视图中的 fmt() / now() 重复
enum Formatters {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let formatterCache = BusinessDateFormatterCache()
    private static let isoFormatterCache = ISO8601FormatterCache()
    private static let numberFormatterCache = CachedNumberFormatterStore()
    private static let fileByteCountCache = CachedByteCountFormatterStore()
    private static let fallbackDateFormats = [
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-M-d HH:mm:ss",
        "yyyy-M-d HH:mm",
        "yyyy-M-d",
        "yyyy/MM/dd HH:mm:ss",
        "yyyy/MM/dd HH:mm",
        "yyyy/MM/dd"
    ]

    // Local UI display and calendar-day entry. Use timestamp(_:) to persist instants;
    // a zone-less display string must never become a new storage timestamp.
    static var dateTime: DateFormatter { dateTimeFormatter() }
    static var date: DateFormatter { dateFormatter() }

    static func dateFormatter(timeZone: TimeZone = .current) -> DateFormatter {
        formatterCache.formatter("yyyy-MM-dd", timeZone: timeZone)
    }

    static func dateTimeFormatter(timeZone: TimeZone = .current) -> DateFormatter {
        formatterCache.formatter("yyyy-MM-dd HH:mm", timeZone: timeZone)
    }

    static func parseDateOrDateTime(_ value: BusinessDateValue, timeZone: TimeZone = .current) -> Date? {
        value.date(in: timeZone)
    }

    static func displayDateText(_ value: BusinessDateValue, timeZone: TimeZone = .current) -> String {
        guard value.includesTime, let date = value.date(in: timeZone) else { return value.storageText }
        return dateTimeFormatter(timeZone: timeZone).string(from: date)
    }

    static func isLater(_ lhs: BusinessDateValue, than rhs: BusinessDateValue) -> Bool { lhs > rhs }

    /// Zone-less date-times were written as UTC by v2. Keep that interpretation
    /// regardless of the current device zone; date-only values are calendar days.
    static func parseDateOrDateTime(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        switch parseASCIIUTCTimestamp(normalized) {
        case .parsed(let date):
            return date
        case .invalidDateTime:
            return nil
        case .unmatched:
            break
        }
        if normalized.contains("T") {
            return isoFormatterCache.date(from: normalized)
        }
        let utc = TimeZone(secondsFromGMT: 0)!
        let timestampFormatter = formatterCache.formatter("yyyy-MM-dd HH:mm:ss'Z'", timeZone: utc)
        if normalized.hasSuffix("Z"), let value = timestampFormatter.date(from: normalized) { return value }
        let formats = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd"] + fallbackDateFormats
        for format in formats {
            let zone = format.contains("HH") ? utc : timeZone
            let formatter = formatterCache.formatter(format, timeZone: zone)
            if let value = formatter.date(from: normalized) { return value }
        }
        return nil
    }

    /// Explicit UTC storage timestamp. Its prefix remains sortable with legacy UTC text.
    static func timestamp(_ date: Date) -> String {
        formatterCache.formatter("yyyy-MM-dd HH:mm:ss'Z'", timeZone: TimeZone(secondsFromGMT: 0)!).string(from: date)
    }

    static func now() -> String { timestamp(Date()) }

    /// Local wall-clock text for people reading a generated document. Never persist it.
    static func displayNow() -> String { dateTimeFormatter().string(from: Date()) }

    static func displayDateText(_ text: String, timeZone: TimeZone = .current) -> String {
        guard text.contains(":"), let value = parseDateOrDateTime(text, timeZone: timeZone) else { return text }
        return dateTimeFormatter(timeZone: timeZone).string(from: value)
    }

    /// Friendly relative or short date for timeline and dashboard badges
    static func displayRelativeOrShortDate(
        _ value: BusinessDateValue, timeZone: TimeZone = .current, now: Date = Date()
    ) -> String {
        guard let date = value.date(in: timeZone) else { return value.storageText }
        return relativeDate(date, includesTime: value.includesTime, timeZone: timeZone, now: now)
    }

    static func displayRelativeOrShortDate(_ text: String, timeZone: TimeZone = .current, now: Date = Date()) -> String {
        guard let date = parseDateOrDateTime(text, timeZone: timeZone) else { return text }
        return relativeDate(date, includesTime: text.contains(":"), timeZone: timeZone, now: now)
    }

    private static func relativeDate(_ date: Date, includesTime: Bool, timeZone: TimeZone, now: Date) -> String {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            if includesTime {
                let timeFormatter = formatterCache.formatter("HH:mm", timeZone: timeZone)
                return "\(AppLocalization.string("今天")) \(timeFormatter.string(from: date))"
            }
            return AppLocalization.string("今天")
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                  calendar.isDate(date, inSameDayAs: yesterday) {
            if includesTime {
                let timeFormatter = formatterCache.formatter("HH:mm", timeZone: timeZone)
                return "\(AppLocalization.string("昨天")) \(timeFormatter.string(from: date))"
            }
            return AppLocalization.string("昨天")
        } else {
            let monthDayFormatter = formatterCache.formatter(includesTime ? "MM-dd HH:mm" : "MM-dd", timeZone: timeZone)
            return monthDayFormatter.string(from: date)
        }
    }

    static func isLater(_ lhs: String, than rhs: String) -> Bool {
        (parseDateOrDateTime(lhs) ?? .distantPast) > (parseDateOrDateTime(rhs) ?? .distantPast)
    }

    /// 数字格式化（小数位可配）
    static func number(_ v: Double, minFraction: Int = 0, maxFraction: Int = 3) -> String {
        numberFormatterCache.string(
            from: NSNumber(value: v),
            localeIdentifier: posixLocale.identifier,
            usesGroupingSeparator: true,
            minFraction: minFraction,
            maxFraction: maxFraction
        ) ?? String(v)
    }

    static func decimalString(
        _ number: NSNumber,
        locale: Locale = posixLocale,
        usesGroupingSeparator: Bool = false,
        minFraction: Int = 0,
        maxFraction: Int = 3
    ) -> String? {
        numberFormatterCache.string(
            from: number,
            localeIdentifier: locale.identifier,
            usesGroupingSeparator: usesGroupingSeparator,
            minFraction: minFraction,
            maxFraction: maxFraction
        )
    }

    static func fileSize(_ byteCount: Int64) -> String {
        fileByteCountCache.string(fromByteCount: byteCount)
    }

    /// 两位小数金额
    static func money(_ value: Decimal) -> String { money(decimal: value) }

    static func money(decimal value: Decimal) -> String {
        guard !value.isNaN else { return "" }
        var source = value
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &source, 2, .plain)
        let text = NSDecimalNumber(decimal: rounded).stringValue
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 1 { return text + ".00" }
        return text + String(repeating: "0", count: max(0, 2 - parts[1].count))
    }

    /// 带千分位的两位小数金额（保持 Decimal 精度，仅用于界面与可读报表展示）
    static func groupedMoney(decimal value: Decimal) -> String {
        let raw = money(decimal: value)
        guard !raw.isEmpty else { return "" }
        let isNegative = raw.hasPrefix("-")
        let unsigned = isNegative ? raw.dropFirst() : raw[...]
        let parts = unsigned.split(separator: ".", omittingEmptySubsequences: false)
        let intChars = Array(parts[0])
        var grouped = ""
        grouped.reserveCapacity(intChars.count + intChars.count / 3)
        for (index, char) in intChars.enumerated() {
            if index > 0 && (intChars.count - index).isMultiple(of: 3) {
                grouped.append(",")
            }
            grouped.append(char)
        }
        let fraction = parts.count > 1 ? ".\(parts[1])" : ""
        return (isNegative ? "-" : "") + grouped + fraction
    }

    // DateFormatter supports concurrent formatting. The lock protects cache creation;
    // callers treat returned formatters as read-only, as with the previous static formatters.
    private final class BusinessDateFormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [String: DateFormatter] = [:]

        func formatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
            lock.lock()
            defer { lock.unlock() }
            let frozenZone = TimeZone(identifier: timeZone.identifier) ?? timeZone
            let key = frozenZone.identifier + "|" + format
            if let cached = formatters[key] { return cached }
            let formatter = DateFormatter()
            formatter.locale = posixLocale
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = frozenZone
            formatter.dateFormat = format
            formatters[key] = formatter
            return formatter
        }
    }
}

private extension Formatters {
    enum FastUTCParseResult {
        case parsed(Date)
        case invalidDateTime
        case unmatched
    }

    /// Zero-allocation parser for standard UTC timestamps (`YYYY-MM-DDTHH:MM:SS(.f+)?Z`
    /// and `YYYY-MM-DD HH:MM:SSZ`), avoiding ICU `ISO8601DateFormatter` init during bulk decode.
    static func parseASCIIUTCTimestamp(_ text: String) -> FastUTCParseResult {
        let utf8 = text.utf8
        guard utf8.count >= 20, utf8.last == 0x5A else { return .unmatched }
        var index = utf8.startIndex
        guard let year = readFixedDigits(4, in: utf8, index: &index),
              consumeASCII(0x2D, in: utf8, index: &index),
              let month = readFixedDigits(2, in: utf8, index: &index),
              consumeASCII(0x2D, in: utf8, index: &index),
              let day = readFixedDigits(2, in: utf8, index: &index),
              index < utf8.endIndex else { return .unmatched }
        let separator = utf8[index]
        guard separator == 0x54 || separator == 0x20 else { return .unmatched }
        index = utf8.index(after: index)
        guard let hour = readFixedDigits(2, in: utf8, index: &index),
              consumeASCII(0x3A, in: utf8, index: &index),
              let minute = readFixedDigits(2, in: utf8, index: &index),
              consumeASCII(0x3A, in: utf8, index: &index),
              let second = readFixedDigits(2, in: utf8, index: &index),
              let fraction = readOptionalFraction(in: utf8, index: &index),
              consumeASCII(0x5A, in: utf8, index: &index),
              index == utf8.endIndex else { return .unmatched }
        guard let days = gregorianDaysSinceEpoch(year: year, month: month, day: day),
              (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            return .invalidDateTime
        }
        let seconds = Double(days * 86_400 + hour * 3_600 + minute * 60 + second) + fraction
        return .parsed(Date(timeIntervalSince1970: seconds))
    }

    static func readFixedDigits(_ count: Int, in utf8: String.UTF8View, index: inout String.UTF8View.Index) -> Int? {
        var value = 0
        for _ in 0..<count {
            guard index < utf8.endIndex else { return nil }
            let byte = utf8[index]
            guard byte >= 0x30, byte <= 0x39 else { return nil }
            index = utf8.index(after: index)
            value = value * 10 + Int(byte - 0x30)
        }
        return value
    }

    static func consumeASCII(_ ascii: UInt8, in utf8: String.UTF8View, index: inout String.UTF8View.Index) -> Bool {
        guard index < utf8.endIndex, utf8[index] == ascii else { return false }
        index = utf8.index(after: index)
        return true
    }

    static func readOptionalFraction(in utf8: String.UTF8View, index: inout String.UTF8View.Index) -> Double? {
        guard index < utf8.endIndex, utf8[index] == 0x2E else { return 0 }
        index = utf8.index(after: index)
        var fraction: Double = 0
        var scale = 0.1
        var hasDigit = false
        while index < utf8.endIndex {
            let byte = utf8[index]
            guard byte >= 0x30, byte <= 0x39 else { break }
            hasDigit = true
            fraction += Double(byte - 0x30) * scale
            scale *= 0.1
            index = utf8.index(after: index)
        }
        return hasDigit ? fraction : nil
    }

    static func gregorianDaysSinceEpoch(year: Int, month: Int, day: Int) -> Int? {
        guard (1...12).contains(month) else { return nil }
        let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        let maxDay: Int
        switch month {
        case 2: maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11: maxDay = 30
        default: maxDay = 31
        }
        guard (1...maxDay).contains(day) else { return nil }
        let adjYear = month <= 2 ? year - 1 : year
        let era = (adjYear >= 0 ? adjYear : adjYear - 399) / 400
        let yoe = adjYear - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    final class ISO8601FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private let withFractional: ISO8601DateFormatter
        private let withoutFractional: ISO8601DateFormatter

        init() {
            let utc = TimeZone(secondsFromGMT: 0)
            let fractional = ISO8601DateFormatter()
            fractional.timeZone = utc
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            withFractional = fractional

            let plain = ISO8601DateFormatter()
            plain.timeZone = utc
            plain.formatOptions = [.withInternetDateTime]
            withoutFractional = plain
        }

        func date(from text: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            if let value = withFractional.date(from: text) { return value }
            return withoutFractional.date(from: text)
        }
    }

    final class CachedNumberFormatterStore: @unchecked Sendable {
        private struct Key: Hashable {
            let localeIdentifier: String
            let usesGroupingSeparator: Bool
            let minFraction: Int
            let maxFraction: Int
        }

        private let lock = NSLock()
        private var formatters: [Key: NumberFormatter] = [:]

        func string(
            from number: NSNumber,
            localeIdentifier: String,
            usesGroupingSeparator: Bool,
            minFraction: Int,
            maxFraction: Int
        ) -> String? {
            let key = Key(
                localeIdentifier: localeIdentifier,
                usesGroupingSeparator: usesGroupingSeparator,
                minFraction: minFraction,
                maxFraction: maxFraction
            )
            lock.lock()
            defer { lock.unlock() }
            let formatter: NumberFormatter
            if let cached = formatters[key] {
                formatter = cached
            } else {
                let created = NumberFormatter()
                created.locale = Locale(identifier: localeIdentifier)
                created.numberStyle = .decimal
                created.usesGroupingSeparator = usesGroupingSeparator
                created.minimumFractionDigits = minFraction
                created.maximumFractionDigits = maxFraction
                if formatters.count >= 64 {
                    formatters.removeAll(keepingCapacity: true)
                }
                formatters[key] = created
                formatter = created
            }
            return formatter.string(from: number)
        }
    }

    final class CachedByteCountFormatterStore: @unchecked Sendable {
        private let lock = NSLock()
        private let formatter: ByteCountFormatter

        init() {
            let instance = ByteCountFormatter()
            instance.countStyle = .file
            formatter = instance
        }

        func string(fromByteCount bytes: Int64) -> String {
            lock.lock()
            defer { lock.unlock() }
            return formatter.string(fromByteCount: bytes)
        }
    }
}
