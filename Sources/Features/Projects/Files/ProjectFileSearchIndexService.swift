import Foundation

struct ProjectFileSearchIndexRow: Sendable {
    let id: String
    let searchableText: String
    let sortDate: Date
}

actor ProjectFileSearchIndexService {
    private static let queryCacheLimit = 64
    private static let cachedIDLimit = 131_072

    private let indexRows: [ProjectFileSearchIndexRow]
    private let bigramIndex: [String: [Int]]
    private var queryCache: [String: [String]] = [:]
    private var queryCacheOrder: [String] = []
    private var cachedIDCount = 0

    init(rows: [ProjectFileSearchIndexRow]) throws {
        indexRows = try rows.map { row in
            try Task.checkCancellation()
            return ProjectFileSearchIndexRow(
                id: row.id,
                searchableText: Self.normalizedKeyword(row.searchableText),
                sortDate: row.sortDate
            )
        }.sorted { $0.sortDate > $1.sortDate }
        bigramIndex = try Self.makeBigramIndex(rows: indexRows)
    }

    private static func normalizedKeyword(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
    }

    func search(keyword: String) throws -> [String] {
        try Task.checkCancellation()
        let normalized = Self.normalizedKeyword(keyword)
        guard !normalized.isEmpty else { return [] }
        if let cached = queryCache[normalized] {
            return cached
        }

        let ids = try matchingIDs(for: normalized)
        if ids.count <= Self.cachedIDLimit {
            while queryCacheOrder.count == Self.queryCacheLimit || cachedIDCount > Self.cachedIDLimit - ids.count {
                let expired = queryCacheOrder.removeFirst()
                cachedIDCount -= queryCache.removeValue(forKey: expired)?.count ?? 0
            }
            queryCacheOrder.append(normalized)
            queryCache[normalized] = ids
            cachedIDCount += ids.count
        }
        return ids
    }

    private static func bigrams(in text: String) -> Set<String> {
        var result: Set<String> = []
        var previous: Character?
        for character in text {
            if let previous {
                result.insert(String(previous) + String(character))
            }
            previous = character
        }
        return result
    }

    private static func makeBigramIndex(rows: [ProjectFileSearchIndexRow]) throws -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            for bigram in bigrams(in: row.searchableText) {
                result[bigram, default: []].append(index)
            }
        }
        return result
    }

    private func matchingIDs(for normalized: String) throws -> [String] {
        // Every match must contain the rarest bigram. Its posting list is already in result order.
        var candidates: [Int]?
        for bigram in Self.bigrams(in: normalized) {
            guard let postings = bigramIndex[bigram] else { return [] }
            if postings.count < (candidates?.count ?? Int.max) {
                candidates = postings
            }
        }

        var matches: [String] = []
        // Single-character queries have no bigrams and use the full collection.
        for offset in 0..<(candidates?.count ?? indexRows.count) {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            let row = indexRows[candidates?[offset] ?? offset]
            if row.searchableText.contains(normalized) {
                matches.append(row.id)
            }
        }
        return matches
    }
}
