import Foundation
import CoreGraphics

struct ConstructionMethodKnowledgeLink: Identifiable, Codable, Hashable, Sendable {
    var title: String
    var href: String

    var id: String {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedHref = href.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(normalizedTitle)|\(normalizedHref)"
    }

    init(title: String = "", href: String = "") {
        self.title = title
        self.href = href
    }
}

struct ConstructionMethod: Identifiable, Codable, Sendable {
    enum PublishStatus: String, CaseIterable, Codable, Sendable {
        case draft = "草稿"
        case published = "已发布"
        case deprecated = "已废止"

        var displayName: String {
            switch self {
            case .draft:
                return AppLocalization.string("construction_method_publish_status_draft")
            case .published:
                return AppLocalization.string("construction_method_publish_status_published")
            case .deprecated:
                return AppLocalization.string("construction_method_publish_status_deprecated")
            }
        }
    }

    enum TutorialTextSize: String, CaseIterable, Codable, Sendable {
        case small
        case normal
        case large
        case extraLarge

        var displayName: String {
            switch self {
            case .small: return AppLocalization.string("construction_method_tutorial_text_size_small")
            case .normal: return AppLocalization.string("construction_method_tutorial_text_size_normal")
            case .large: return AppLocalization.string("construction_method_tutorial_text_size_large")
            case .extraLarge: return AppLocalization.string("construction_method_tutorial_text_size_extra_large")
            }
        }

        var scale: CGFloat {
            switch self {
            case .small: return 0.92
            case .normal: return 1.0
            case .large: return 1.12
            case .extraLarge: return 1.24
            }
        }
    }

    var id = UUID()
    var title: String
    var trade: String
    var versionName: String
    var publishStatus: PublishStatus
    var tutorialBody: String
    // Legacy compatibility only: editor no longer applies per-tutorial global text scaling.
    var tutorialTextSize: TutorialTextSize
    var tutorialAttachments: [QuickNoteAttachment]
    var procedureSteps: [String]
    var qualityChecklist: [String]
    var safetyChecklist: [String]
    var attachments: [QuickNoteAttachment]
    var sourceID: String
    var sourceURL: String
    var sourceVersion: String
    var sourceUpdatedAt: BusinessDateValue
    var relatedStandards: [String]
    var relatedTemplates: [ConstructionMethodKnowledgeLink]
    var relatedArticles: [ConstructionMethodKnowledgeLink]
    var updatedAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        title: String = "",
        trade: String = "",
        versionName: String = "V1",
        publishStatus: PublishStatus = .draft,
        tutorialBody: String = "",
        tutorialTextSize: TutorialTextSize = .normal,
        tutorialAttachments: [QuickNoteAttachment] = [],
        steps: String = "",
        qualityStandard: String = "",
        safetyNotes: String = "",
        procedureSteps: [String] = [],
        qualityChecklist: [String] = [],
        safetyChecklist: [String] = [],
        attachments: [QuickNoteAttachment] = [],
        sourceID: String = "",
        sourceURL: String = "",
        sourceVersion: String = "",
        sourceUpdatedAt: BusinessDateValue = .empty,
        relatedStandards: [String] = [],
        relatedTemplates: [ConstructionMethodKnowledgeLink] = [],
        relatedArticles: [ConstructionMethodKnowledgeLink] = [],
        updatedAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.title = title
        self.trade = trade
        self.versionName = versionName
        self.publishStatus = publishStatus
        self.tutorialBody = tutorialBody
        self.tutorialTextSize = tutorialTextSize
        self.tutorialAttachments = tutorialAttachments
        self.procedureSteps = procedureSteps.isEmpty ? Self.parseLines(steps) : Self.normalizeList(procedureSteps)
        self.qualityChecklist = qualityChecklist.isEmpty ? Self.parseLines(qualityStandard) : Self.normalizeList(qualityChecklist)
        self.safetyChecklist = safetyChecklist.isEmpty ? Self.parseLines(safetyNotes) : Self.normalizeList(safetyChecklist)
        self.attachments = attachments
        self.sourceID = sourceID
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
        self.sourceUpdatedAt = sourceUpdatedAt
        self.relatedStandards = Self.normalizeList(relatedStandards)
        self.relatedTemplates = Self.normalizeLinks(relatedTemplates)
        self.relatedArticles = Self.normalizeLinks(relatedArticles)
        self.updatedAt = updatedAt
    }

    var steps: String {
        get { procedureSteps.joined(separator: "\n") }
        set { procedureSteps = Self.parseLines(newValue) }
    }

    var qualityStandard: String {
        get { qualityChecklist.joined(separator: "\n") }
        set { qualityChecklist = Self.parseLines(newValue) }
    }

    var safetyNotes: String {
        get { safetyChecklist.joined(separator: "\n") }
        set { safetyChecklist = Self.parseLines(newValue) }
    }

    enum CodingKeys: String, CodingKey {
        case id, title, trade, versionName, publishStatus, tutorialBody, tutorialTextSize, tutorialAttachments
        case steps, qualityStandard, safetyNotes
        case procedureSteps, qualityChecklist, safetyChecklist
        case attachments, sourceID, sourceURL, sourceVersion, sourceUpdatedAt
        case relatedStandards, relatedTemplates, relatedArticles
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        trade = try container.decodeIfPresent(String.self, forKey: .trade) ?? ""
        versionName = try container.decodeIfPresent(String.self, forKey: .versionName) ?? "V1"
        publishStatus = try container.decodeStringEnum(PublishStatus.self, forKey: .publishStatus, default: .draft)
        tutorialBody = try container.decodeIfPresent(String.self, forKey: .tutorialBody) ?? ""
        tutorialTextSize = try container.decodeStringEnum(TutorialTextSize.self, forKey: .tutorialTextSize, default: .normal)
        tutorialAttachments = try container.decodeIfPresent([QuickNoteAttachment].self, forKey: .tutorialAttachments) ?? []
        let legacySteps = try container.decodeIfPresent(String.self, forKey: .steps) ?? ""
        let legacyQuality = try container.decodeIfPresent(String.self, forKey: .qualityStandard) ?? ""
        let legacySafety = try container.decodeIfPresent(String.self, forKey: .safetyNotes) ?? ""
        procedureSteps = Self.normalizeList(try container.decodeIfPresent([String].self, forKey: .procedureSteps) ?? Self.parseLines(legacySteps))
        qualityChecklist = Self.normalizeList(try container.decodeIfPresent([String].self, forKey: .qualityChecklist) ?? Self.parseLines(legacyQuality))
        safetyChecklist = Self.normalizeList(try container.decodeIfPresent([String].self, forKey: .safetyChecklist) ?? Self.parseLines(legacySafety))
        attachments = try container.decodeIfPresent([QuickNoteAttachment].self, forKey: .attachments) ?? []
        sourceID = try container.decodeIfPresent(String.self, forKey: .sourceID) ?? ""
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        sourceVersion = try container.decodeIfPresent(String.self, forKey: .sourceVersion) ?? ""
        sourceUpdatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .sourceUpdatedAt) ?? .empty
        relatedStandards = Self.normalizeList(
            try container.decodeIfPresent([String].self, forKey: .relatedStandards) ?? []
        )
        relatedTemplates = Self.normalizeLinks(
            try container.decodeIfPresent([ConstructionMethodKnowledgeLink].self, forKey: .relatedTemplates) ?? []
        )
        relatedArticles = Self.normalizeLinks(
            try container.decodeIfPresent([ConstructionMethodKnowledgeLink].self, forKey: .relatedArticles) ?? []
        )
        updatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .updatedAt) ?? .empty
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(trade, forKey: .trade)
        try container.encode(versionName, forKey: .versionName)
        try container.encode(publishStatus, forKey: .publishStatus)
        try container.encode(tutorialBody, forKey: .tutorialBody)
        // Keep decoding legacy fields, but stop writing them for new data.
        try container.encode(tutorialAttachments, forKey: .tutorialAttachments)
        try container.encode(procedureSteps, forKey: .procedureSteps)
        try container.encode(qualityChecklist, forKey: .qualityChecklist)
        try container.encode(safetyChecklist, forKey: .safetyChecklist)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(sourceID, forKey: .sourceID)
        try container.encode(sourceURL, forKey: .sourceURL)
        try container.encode(sourceVersion, forKey: .sourceVersion)
        try container.encode(sourceUpdatedAt, forKey: .sourceUpdatedAt)
        try container.encode(relatedStandards, forKey: .relatedStandards)
        try container.encode(relatedTemplates, forKey: .relatedTemplates)
        try container.encode(relatedArticles, forKey: .relatedArticles)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    private static func parseLines(_ raw: String) -> [String] {
        raw
            .split(whereSeparator: \.isNewline)
            .map { item in
                item.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"^\d+[\.\、\)]\s*"#, with: "", options: .regularExpression)
            }
            .filter { !$0.isEmpty }
    }

    private static func normalizeList(_ list: [String]) -> [String] {
        list
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func normalizeLinks(_ links: [ConstructionMethodKnowledgeLink]) -> [ConstructionMethodKnowledgeLink] {
        var seen = Set<String>()
        var normalized: [ConstructionMethodKnowledgeLink] = []
        for link in links {
            let title = link.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let href = link.href.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty else { continue }
            let displayTitle = title.isEmpty ? href : title
            let dedupeKey = "\(displayTitle)|\(href)"
            guard seen.insert(dedupeKey).inserted else { continue }
            normalized.append(ConstructionMethodKnowledgeLink(title: displayTitle, href: href))
        }
        return normalized
    }
}
