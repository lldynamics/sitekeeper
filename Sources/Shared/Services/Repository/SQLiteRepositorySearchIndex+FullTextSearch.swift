import Foundation
import GRDB

extension SQLiteRepositorySearchIndex {
    static func search(
        keyword rawKeyword: String,
        projectID: UUID?,
        collections: Set<RepositoryCollection>?,
        limit: Int,
        in db: Database
    ) throws -> [RepositoryFTSSearchHit] {
        let normalized = RepositorySearch.normalize(rawKeyword)
        guard !normalized.isEmpty, limit > 0 else { return [] }
        guard let matchExpression = ftsMatchExpression(for: normalized) else { return [] }
        var clauses = ["search_index_fts MATCH ?"]
        var args: StatementArguments = [matchExpression]
        if let projectID {
            clauses.append("""
                (project_id = ? OR (collection = 'projects' AND record_id = ?) OR
                 (collection = 'projectContacts' AND record_id IN (
                  SELECT owner_id FROM record_links WHERE owner_collection = 'projectContacts'
                  AND field = 'relatedProjectIds' AND target_collection = 'projects' AND target_id = ?
                 )))
                """)
            args += [projectID.uuidString, projectID.uuidString, projectID.uuidString]
        }
        if let collections {
            guard !collections.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: collections.count).joined(separator: ", ")
            clauses.append("collection IN (\(placeholders))")
            for item in collections.sorted(by: { $0.rawValue < $1.rawValue }) {
                args += [item.rawValue]
            }
        }
        let cappedLimit = min(max(limit, 1), 200)
        args += [cappedLimit]
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT collection, record_id, project_id, title, bm25(search_index_fts) AS rank
                FROM search_index_fts
                WHERE \(clauses.joined(separator: " AND "))
                ORDER BY rank ASC, record_id ASC
                LIMIT ?
                """,
            arguments: args
        )
        return rows.compactMap { row in
            guard let collectionRaw: String = row["collection"],
                  let collection = RepositoryCollection(rawValue: collectionRaw),
                  let idRaw: String = row["record_id"],
                  let id = UUID(uuidString: idRaw) else { return nil }
            let projectRaw: String? = row["project_id"]
            return RepositoryFTSSearchHit(
                collection: collection,
                id: id,
                projectID: projectRaw.flatMap(UUID.init(uuidString:)),
                title: row["title"],
                rank: row["rank"]
            )
        }
    }

    /// Generates space-separated CJK bigrams (with trailing unigrams for indexing so single-character
    /// CJK searches work via prefix matching) and separated ASCII/alphanumeric tokens (including
    /// letter/digit boundary splits like `HRB400` -> `hrb400 hrb 400`).
    static func cjkBigrams(for text: String, includeTrailingUnigram: Bool = false) -> String {
        let scalars = Array(text.unicodeScalars)
        var tokens: [String] = []
        var run: [UnicodeScalar] = []
        func flushRun() {
            guard !run.isEmpty else { return }
            if run.count == 1 {
                tokens.append(String(run[0]))
            } else {
                for idx in 0..<(run.count - 1) {
                    tokens.append(String(run[idx]) + String(run[idx + 1]))
                }
                if includeTrailingUnigram, let last = run.last {
                    tokens.append(String(last))
                }
            }
            run.removeAll(keepingCapacity: true)
        }
        for scalar in scalars {
            if isCJK(scalar) {
                run.append(scalar)
            } else {
                flushRun()
            }
        }
        flushRun()
        return tokens.joined(separator: " ")
    }

    static func indexTokens(for text: String) -> String {
        var tokens: [String] = []
        let cjk = cjkBigrams(for: text, includeTrailingUnigram: true)
        if !cjk.isEmpty { tokens.append(cjk) }
        for asciiRun in extractASCIIRuns(from: text) {
            tokens.append(asciiRun)
            let parts = splitAlphaDigitRuns(asciiRun)
            if parts.count > 1 { tokens.append(contentsOf: parts) }
        }
        return tokens.joined(separator: " ")
    }

    static func ftsMatchExpression(for normalizedQuery: String) -> String? {
        let rawTerms = normalizedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        var clauses: [String] = []
        for term in rawTerms {
            let cjkTokens = cjkBigrams(for: term, includeTrailingUnigram: false).split(separator: " ").map(String.init)
            if !cjkTokens.isEmpty {
                let expr = cjkTokens.map { token -> String in
                    let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
                    return token.unicodeScalars.count == 1 ? "\"\(escaped)\"*" : "\"\(escaped)\""
                }.joined(separator: " AND ")
                clauses.append("bigrams:(\(expr))")
            }
            for asciiRun in extractASCIIRuns(from: term) {
                let escaped = asciiRun.replacingOccurrences(of: "\"", with: "\"\"")
                clauses.append("\"\(escaped)\"*")
            }
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " AND ")
    }

    private static func extractASCIIRuns(from text: String) -> [String] {
        var runs: [String] = []
        var current: [UnicodeScalar] = []
        func flush() {
            guard !current.isEmpty else { return }
            runs.append(String(String.UnicodeScalarView(current)))
            current.removeAll(keepingCapacity: true)
        }
        for scalar in text.unicodeScalars {
            if !isCJK(scalar) && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil) {
                current.append(scalar)
            } else {
                flush()
            }
        }
        flush()
        return runs
    }

    private static func splitAlphaDigitRuns(_ token: String) -> [String] {
        var parts: [String] = []
        var current: [UnicodeScalar] = []
        var currentIsDigit: Bool?
        for scalar in token.unicodeScalars {
            let isDigit = scalar.properties.numericType != nil
            if let prev = currentIsDigit, prev != isDigit, !current.isEmpty {
                parts.append(String(String.UnicodeScalarView(current)))
                current.removeAll(keepingCapacity: true)
            }
            current.append(scalar)
            currentIsDigit = isDigit
        }
        if !current.isEmpty { parts.append(String(String.UnicodeScalarView(current))) }
        return parts
    }

    private static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
    }
}
