import Foundation

extension RealtimeSearchSuggestionBuilder {
    // A result outside its own category's first N cannot enter the global first N.
    // Build localized subtitles only for rows that actually enter this prefix.
    struct CategoryMatches {
        let category: RealtimeSearchSuggestion.Category
        let limit: Int
        var results: [RealtimeSearchSuggestion] = []

        mutating func add(_ id: UUID, score: Int, title: @autoclosure () -> String,
                          subtitle: @autoclosure () -> [String]) {
            let bounded = limit <= 64
            let cutoff = bounded && results.count == limit ? results.last : nil
            if let cutoff, score < cutoff.score { return }
            let label = title()
            if let cutoff, score == cutoff.score {
                let order = label == cutoff.title ? ComparisonResult.orderedSame : label.localizedStandardCompare(cutoff.title)
                if order == .orderedDescending { return }
                if order == .orderedSame, "\(category.rawValue)-\(id.uuidString)" >= cutoff.id { return }
            }
            let item = RealtimeSearchSuggestion(
                id: "\(category.rawValue)-\(id.uuidString)", category: category, entityId: id,
                title: label, subtitleParts: subtitle(), score: score
            )
            guard bounded else {
                results.append(item)
                return
            }
            let index = results.firstIndex { ranksBefore(item, $0) } ?? results.endIndex
            results.insert(item, at: index)
            if results.count > limit { results.removeLast() }
        }
    }

    /// Per-query only. Dates, project names and ledger categories recur across thousands of rows.
    struct RecordMatcher {
        let query: String
        private let multipleTerms: Bool
        private var scores: [String: Int] = [:]

        init(_ query: String) {
            self.query = query
            multipleTerms = query.contains(where: \.isWhitespace)
        }

        mutating func score(_ fields: [String]) -> Int? {
            if multipleTerms { return matchScore(query: query, fields: fields) }
            var best = 0
            for field in fields where !field.isEmpty {
                if let cached = scores[field] {
                    best = max(best, cached)
                } else {
                    let score = fieldScore(query: query, field: field, canTryPinyin: false)
                    if scores.count < 512, field.utf8.count <= 128 { scores[field] = score }
                    best = max(best, score)
                }
                if best == 300 { return best }
            }
            return best > 0 ? best : nil
        }
    }

    static func matchScore(query: String, fields: [String], allowPinyin: Bool = false) -> Int? {
        if let direct = singleTermScore(query: query, fields: fields, allowPinyin: allowPinyin) {
            return direct
        }
        guard query.contains(where: \.isWhitespace) else { return nil }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard terms.count > 1 else { return nil }
        var total = 0
        for term in terms {
            guard !Task.isCancelled,
                  let termScore = singleTermScore(query: term, fields: fields, allowPinyin: allowPinyin) else {
                return nil
            }
            total += termScore
        }
        return max(total / terms.count - 10, 100)
    }

    private static func singleTermScore(query: String, fields: [String], allowPinyin: Bool) -> Int? {
        var bestScore = 0
        let canTryPinyin = allowPinyin && isASCIIPinyinQuery(query)
        for field in fields {
            guard !Task.isCancelled else { return nil }
            bestScore = max(bestScore, fieldScore(query: query, field: field, canTryPinyin: canTryPinyin))
            if bestScore == 300 { break }
        }
        return bestScore > 0 ? bestScore : nil
    }

    private static func fieldScore(query: String, field: String, canTryPinyin: Bool) -> Int {
        guard !field.isEmpty else { return 0 }
        let normalized = trimmed(field).lowercased()
        guard !normalized.isEmpty else { return 0 }
        if normalized == query { return 300 }
        if normalized.hasPrefix(query) { return 220 }
        if normalized.contains(query) { return 140 }
        if canTryPinyin, normalized.count <= 40, containsHanCharacter(normalized) {
            return SearchPinyinIndexCache.shared.matchScore(asciiQuery: query, text: normalized)
        }
        return 0
    }

    private static func trimmed(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else { return text }
        let whitespace = CharacterSet.whitespacesAndNewlines
        guard whitespace.contains(first) || whitespace.contains(last) else { return text }
        return text.trimmingCharacters(in: whitespace)
    }

    private static func isASCIIPinyinQuery(_ query: String) -> Bool {
        var hasLetter = false
        for scalar in query.unicodeScalars {
            let v = scalar.value
            if v >= 97 && v <= 122 {
                hasLetter = true
            } else if !(v >= 48 && v <= 57) {
                return false
            }
        }
        return hasLetter
    }

    private static func containsHanCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
        }
    }

    static func normalizedTitle(_ raw: String, fallback: @autoclosure () -> String) -> String {
        let title = trimmed(raw)
        return title.isEmpty ? fallback() : title
    }
}

/// Bounded process-wide cache for Mandarin full-pinyin and initial keys on short catalog strings.
private final class SearchPinyinIndexCache: @unchecked Sendable {
    static let shared = SearchPinyinIndexCache()

    private struct Keys {
        let full: String
        let initials: String
    }

    private let lock = NSLock()
    private let maxEntries = 4_096
    private var entries: [String: Keys] = [:]

    func matchScore(asciiQuery: String, text: String) -> Int {
        let keys = keys(for: text)
        if keys.initials == asciiQuery || keys.full == asciiQuery {
            return 210
        }
        if keys.initials.hasPrefix(asciiQuery) || keys.full.hasPrefix(asciiQuery) {
            return 180
        }
        if keys.initials.contains(asciiQuery) || keys.full.contains(asciiQuery) {
            return 125
        }
        return 0
    }

    private func keys(for text: String) -> Keys {
        if let cached = lock.withLock({ entries[text] }) {
            return cached
        }
        let latin = text.applyingTransform(.mandarinToLatin, reverse: false) ?? text
        let folded = latin.folding(
            options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let syllables = folded.split { !$0.isLetter && !$0.isNumber }
        let full = syllables.joined()
        let initials = String(syllables.compactMap(\.first))
        let computed = Keys(full: full, initials: initials)
        lock.withLock {
            if entries.count >= maxEntries {
                entries.removeAll(keepingCapacity: true)
            }
            entries[text] = computed
        }
        return computed
    }
}
