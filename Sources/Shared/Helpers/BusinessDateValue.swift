import Foundation

/// A civil day is independent of a time zone. Resolve it only for a calendar
/// operation, never by inventing an original capture time.
struct CalendarDay: Hashable, Sendable, Comparable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    init?(year: Int, month: Int, day: Int) {
        guard Self.isValidGregorian(year: year, month: month, day: day) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    init?(_ text: String) {
        guard let parsed = Self.parseASCII(text) else { return nil }
        self.init(year: parsed.year, month: parsed.month, day: parsed.day)
    }

    private static func isValidGregorian(year: Int, month: Int, day: Int) -> Bool {
        guard (1...9999).contains(year), (1...12).contains(month), day >= 1 else { return false }
        let maxDay: Int
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        return day <= maxDay
    }

    private static func parseASCII(_ text: String) -> (year: Int, month: Int, day: Int)? {
        let bytes = Array(text.utf8)
        let count = bytes.count
        guard count >= 8, count <= 10 else { return nil }
        func digit(_ byte: UInt8) -> Int? {
            byte >= 48 && byte <= 57 ? Int(byte - 48) : nil
        }
        func isSep(_ byte: UInt8) -> Bool { byte == 45 || byte == 47 } // '-' or '/'
        guard let y0 = digit(bytes[0]), let y1 = digit(bytes[1]),
              let y2 = digit(bytes[2]), let y3 = digit(bytes[3]),
              isSep(bytes[4]) else { return nil }
        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        var idx = 5
        guard idx < count, let m0 = digit(bytes[idx]) else { return nil }
        idx += 1
        var month = m0
        if idx < count, let m1 = digit(bytes[idx]) {
            month = month * 10 + m1
            idx += 1
        }
        guard idx < count, isSep(bytes[idx]) else { return nil }
        idx += 1
        guard idx < count, let d0 = digit(bytes[idx]) else { return nil }
        idx += 1
        var day = d0
        if idx < count, let d1 = digit(bytes[idx]) {
            day = day * 10 + d1
            idx += 1
        }
        guard idx == count else { return nil }
        return (year, month, day)
    }

    init(date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    var storageText: String { String(format: "%04d-%02d-%02d", year, month, day) }
    var description: String { storageText }

    func date(in timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.year, from: date) == year,
              calendar.component(.month, from: date) == month,
              calendar.component(.day, from: date) == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

/// Typed business date with a narrow, lossless legacy wire boundary. Valid
/// historical values keep their exact source text until a native edit replaces
/// them. Unknown text remains unresolved and never becomes today's date.
struct BusinessDateValue: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    private enum Kind: Hashable, Sendable {
        case empty
        case day(CalendarDay)
        case instant(Date)
        case unresolved(String)
    }

    private let kind: Kind
    private let legacyEncoding: String?

    private init(kind: Kind, legacyEncoding: String? = nil) {
        self.kind = kind
        self.legacyEncoding = legacyEncoding
    }

    static let empty = Self(kind: .empty)
    static func day(_ day: CalendarDay) -> Self { Self(kind: .day(day)) }
    static func instant(_ date: Date) -> Self {
        // The v3 wire contract represents new clock instants to milliseconds.
        let normalized = Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
        return Self(kind: .instant(normalized))
    }
    static func unresolved(_ text: String) -> Self { Self(kind: .unresolved(text)) }
    static func now() -> Self { .instant(Date()) }
    static func today(timeZone: TimeZone = .current) -> Self { .day(CalendarDay(date: Date(), timeZone: timeZone)) }

    /// Used only when input or legacy JSON crosses into the domain.
    init(legacyText: String) {
        let text = legacyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            self.init(kind: .empty, legacyEncoding: legacyText.isEmpty ? nil : legacyText)
        } else if let day = CalendarDay(text) {
            self.init(kind: .day(day), legacyEncoding: legacyText)
        } else if text.contains(":"), let date = Formatters.parseDateOrDateTime(text) {
            self.init(kind: .instant(date), legacyEncoding: legacyText)
        } else {
            self.init(kind: .unresolved(legacyText))
        }
    }

    var isEmpty: Bool {
        if case .empty = kind { return true }
        return false
    }

    var isResolved: Bool {
        switch kind {
        case .day, .instant: return true
        case .empty, .unresolved: return false
        }
    }

    var includesTime: Bool {
        if case .instant = kind { return true }
        return false
    }

    var storageText: String { legacyEncoding ?? canonicalText }
    var description: String { storageText }

    private var canonicalText: String {
        switch kind {
        case .empty: return ""
        case let .day(day): return day.storageText
        case let .instant(date):
            return Self.isoCodec.string(from: date)
        case let .unresolved(text): return text
        }
    }

    /// Stable storage/query ordering, independent of legacy separators or offsets.
    var sortKey: String {
        switch kind {
        case .empty: return ""
        case let .unresolved(text): return "!" + text
        case .day, .instant: return canonicalText
        }
    }

    var isDay: Bool {
        if case .day = kind { return true }
        return false
    }

    func date(in timeZone: TimeZone = .current) -> Date? {
        switch kind {
        case let .day(day): return day.date(in: timeZone)
        case let .instant(date): return date
        case .empty, .unresolved: return nil
        }
    }

    func calendarDay(in timeZone: TimeZone = .current) -> CalendarDay? {
        switch kind {
        case let .day(day): return day
        case let .instant(date): return CalendarDay(date: date, timeZone: timeZone)
        case .empty, .unresolved: return nil
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.kind == rhs.kind }
    func hash(into hasher: inout Hasher) { hasher.combine(kind) }
    static func < (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.kind, rhs.kind) {
        case let (.day(left), .day(right)): return left < right
        case let (.instant(left), .instant(right)): return left < right
        case (.empty, .empty): return false
        case (.empty, _): return true
        case (_, .empty): return false
        case let (.unresolved(left), .unresolved(right)): return left < right
        case (.unresolved, _): return true
        case (_, .unresolved): return false
        default:
            return mixedDatePrecedes(lhs, rhs)
        }
    }

    private static func mixedDatePrecedes(_ lhs: Self, _ rhs: Self) -> Bool {
        let utc = TimeZone(secondsFromGMT: 0)!
        guard let left = lhs.date(in: utc), let right = rhs.date(in: utc) else { return false }
        if left != right { return left < right }
        if case .day = lhs.kind { return true }
        return false
    }

    private static let isoCodec = ISOCodec()
    private final class ISOCodec: @unchecked Sendable {
        private let lock = NSLock()
        private let formatter: ISO8601DateFormatter
        init() {
            formatter = ISO8601DateFormatter()
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }
        func string(from date: Date) -> String {
            lock.lock()
            defer { lock.unlock() }
            return formatter.string(from: date)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(legacyText: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageText)
    }
}

extension DateFormatter {
    /// Typed dates already carry their meaning; no string parse is performed.
    func date(from value: BusinessDateValue) -> Date? {
        value.date(in: timeZone ?? .current)
    }
}
