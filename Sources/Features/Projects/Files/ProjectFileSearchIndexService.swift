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
    private struct Bigram: Hashable, Sendable {
        let first: Character
        let second: Character
    }
    private let bigramIndex: [Bigram: [Int]]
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

    private static func makeBigramIndex(rows: [ProjectFileSearchIndexRow]) throws -> [Bigram: [Int]] {
        var result: [Bigram: [Int]] = [:]
        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            var previous: Character?
            for character in row.searchableText {
                if let previous {
                    let pair = Bigram(first: previous, second: character)
                    // Rows arrive in sorted order. A repeated pair can only duplicate the tail.
                    appendPosting(index, to: &result[pair, default: []])
                }
                previous = character
            }
        }
        return result
    }

    private static func appendPosting(_ index: Int, to postings: inout [Int]) {
        if postings.last != index { postings.append(index) }
    }

    private func matchingIDs(for normalized: String) throws -> [String] {
        // Every match must contain the rarest bigram. Its posting list is already in result order.
        var candidates: [Int]?
        var previous: Character?
        for character in normalized {
            defer { previous = character }
            guard let previous else { continue }
            let pair = Bigram(first: previous, second: character)
            guard let postings = bigramIndex[pair] else { return [] }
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
