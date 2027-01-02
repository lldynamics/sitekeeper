import Foundation

extension RealtimeSearchSuggestionBuilder {
    static func businessSuggestions(
        query: String, categories: Set<RealtimeSearchSuggestion.Category>, quotes: [QuoteItem],
        financialRecords: [ProjectFinancialRecord], drawings: [ProjectDrawing], documents: [ProjectDocument],
        projectID: UUID?, projectNameByID: [UUID: String], limit: Int, masked: Bool
    ) -> [RealtimeSearchSuggestion] {
        var results: [RealtimeSearchSuggestion] = []
        if categories.contains(.quote) {
            results += quoteSuggestions(
                query: query, quotes: quotes, projectID: projectID, projectNameByID: projectNameByID
            )
        }
        if categories.contains(.financial), !financialRecords.isEmpty {
            guard let matches = financialSuggestions(
                query: query, financialRecords: financialRecords, projectID: projectID,
                projectNameByID: projectNameByID, limit: limit, masked: masked
            ) else { return [] }
            results += matches
        }
        if categories.contains(.drawing) {
            results += drawingSuggestions(
                query: query, drawings: drawings, projectID: projectID, projectNameByID: projectNameByID
            )
        }
        if categories.contains(.file) {
            results += documentSuggestions(
                query: query, documents: documents, projectID: projectID, projectNameByID: projectNameByID
            )
        }
        return results
    }

    /// A cancelled ledger scan also discards any quotes collected before it.
    private static func financialSuggestions(
        query: String, financialRecords: [ProjectFinancialRecord], projectID: UUID?,
        projectNameByID: [UUID: String], limit: Int, masked: Bool
    ) -> [RealtimeSearchSuggestion]? {
        var matches = CategoryMatches(category: .financial, limit: limit)
        var matcher = RecordMatcher(query)
        var categoryNames: [ProjectFinancialCategory: String] = [:]
        var directions: [ProjectFinancialDirection: String] = [:]
        var amounts: [MoneyValue: String] = [:]
        for record in financialRecords {
            guard !Task.isCancelled else { return nil }
            if let projectID, record.projectId != projectID { continue }
            let projectName = projectNameByID[record.projectId] ?? ""
            let category = record.normalizedCategory
            let name = categoryNames[category] ?? category.displayName
            categoryNames[category] = name
            guard let score = matcher.score([record.invoiceNumber, record.counterparty, record.note, masked ? "" : record.amount.wireText, name, projectName]) else { continue }
            let direction = record.normalizedDirection
            let prefix = directions[direction] ?? direction.displayName
            directions[direction] = prefix
            let amount = masked ? AppPrivacyMask.placeholder : amounts[record.amount] ?? AppPrivacyMask.money(record.amount, masked: false)
            if !masked, amounts.count < 256 { amounts[record.amount] = amount }
            matches.add(record.id, score: score, title: "\(prefix) \(amount)",
                        subtitle: [projectName, record.counterparty, record.invoiceNumber, record.normalizedStatus.displayName])
        }
        return matches.results
    }

    private static func quoteSuggestions(
        query: String, quotes: [QuoteItem], projectID: UUID?, projectNameByID: [UUID: String]
    ) -> [RealtimeSearchSuggestion] {
        quotes.filter { projectID == nil || $0.projectId == projectID }.compactMap { item in
            guard !Task.isCancelled else { return nil }
            let projectName = item.projectId.flatMap { projectNameByID[$0] } ?? ""
            guard let score = matchScore(query: query, fields: [item.name, item.notes, item.versionName, item.status.displayName, projectName], allowPinyin: true) else { return nil }
            return RealtimeSearchSuggestion(
                id: "quote-\(item.id.uuidString)", category: .quote, entityId: item.id,
                title: normalizedTitle(item.name, fallback: AppLocalization.string("预结算信息")),
                subtitleParts: [projectName, item.versionName, item.status.displayName], score: score
            )
        }
    }

    private static func drawingSuggestions(
        query: String, drawings: [ProjectDrawing], projectID: UUID?, projectNameByID: [UUID: String]
    ) -> [RealtimeSearchSuggestion] {
        drawings.filter { projectID == nil || $0.projectId == projectID }.compactMap { drawing in
            guard !Task.isCancelled else { return nil }
            let projectName = projectNameByID[drawing.projectId] ?? ""
            guard let score = matchScore(query: query, fields: [drawing.name, drawing.drawingNumber, drawing.fileName, drawing.discipline, drawing.floorArea, drawing.version, drawing.note, projectName], allowPinyin: true) else { return nil }
            return RealtimeSearchSuggestion(
                id: "drawing-\(drawing.id.uuidString)", category: .drawing, entityId: drawing.id,
                title: normalizedTitle(drawing.name, fallback: drawing.fileName),
                subtitleParts: [projectName, drawing.drawingNumber, drawing.version], score: score
            )
        }
    }

    private static func documentSuggestions(
        query: String, documents: [ProjectDocument], projectID: UUID?, projectNameByID: [UUID: String]
    ) -> [RealtimeSearchSuggestion] {
        documents.filter { projectID == nil || $0.projectId == projectID }.compactMap { document in
            guard !Task.isCancelled else { return nil }
            let projectName = projectNameByID[document.projectId] ?? ""
            guard let score = matchScore(query: query, fields: [document.title, document.fileName, document.archiveNumber, document.workSection, document.responsiblePerson, document.note, document.category.displayName, projectName], allowPinyin: true) else { return nil }
            return RealtimeSearchSuggestion(
                id: "document-\(document.id.uuidString)", category: .file, entityId: document.id,
                title: normalizedTitle(document.title, fallback: document.fileName),
                subtitleParts: [projectName, document.archiveNumber, document.category.displayName], score: score
            )
        }
    }
}
