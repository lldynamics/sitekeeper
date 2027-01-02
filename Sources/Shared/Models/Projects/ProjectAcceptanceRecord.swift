import Foundation

struct ProjectAcceptanceChecklistItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var isPassed: Bool
    var note: String

    init(
        id: UUID = UUID(),
        title: String,
        isPassed: Bool = false,
        note: String = ""
    ) {
        self.id = id
        self.title = title
        self.isPassed = isPassed
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case id, title, isPassed, note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        isPassed = try container.decodeIfPresent(Bool.self, forKey: .isPassed) ?? false
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

struct ProjectAcceptanceRecord: Identifiable, Codable, Equatable, Sendable {
    struct PresetTemplate: Identifiable, Sendable {
        let id: String
        let titleKey: String
        let itemKeys: [String]
        let defaultDocumentCategory: ProjectDocumentCategory
    }

    static let builtInTemplates: [PresetTemplate] = [
        .init(
            id: "mep",
            titleKey: "acceptance.template.mep",
            itemKeys: [
                "acceptance.item.mep.pressure",
                "acceptance.item.mep.insulation",
                "acceptance.item.mep.pipeLayout",
                "acceptance.item.mep.boxLevel"
            ],
            defaultDocumentCategory: .processAcceptance
        ),
        .init(
            id: "waterproof",
            titleKey: "acceptance.template.waterproof",
            itemKeys: [
                "acceptance.item.waterproof.coat",
                "acceptance.item.waterproof.flood48",
                "acceptance.item.waterproof.ceilingBack",
                "acceptance.item.waterproof.drain"
            ],
            defaultDocumentCategory: .processAcceptance
        ),
        .init(
            id: "ceiling",
            titleKey: "acceptance.template.ceiling",
            itemKeys: [
                "acceptance.item.ceiling.hanger",
                "acceptance.item.ceiling.joint",
                "acceptance.item.ceiling.fireproof",
                "acceptance.item.ceiling.access"
            ],
            defaultDocumentCategory: .processAcceptance
        ),
        .init(
            id: "handover",
            titleKey: "acceptance.template.handover",
            itemKeys: [
                "acceptance.item.handover.circuits",
                "acceptance.item.handover.drainage",
                "acceptance.item.handover.finish",
                "acceptance.item.handover.docs"
            ],
            defaultDocumentCategory: .completionAcceptance
        )
    ]

    var id: UUID
    var templateID: String
    var title: String
    var location: String
    var inspector: String
    var inspectedAt: BusinessDateValue
    var conclusion: String
    var items: [ProjectAcceptanceChecklistItem]
    /// Single-leaf file names referencing existing photos in the same project's daily logs.
    var photoFileNames: [String]
    /// Optional archived ProjectDocument ID created when exporting/archiving this record.
    var archivedDocumentID: UUID?
    var createdAt: BusinessDateValue
    var updatedAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        templateID: String = "custom",
        title: String,
        location: String = "",
        inspector: String = "",
        inspectedAt: BusinessDateValue = .today(),
        conclusion: String = "",
        items: [ProjectAcceptanceChecklistItem] = [],
        photoFileNames: [String] = [],
        archivedDocumentID: UUID? = nil,
        createdAt: BusinessDateValue = .now(),
        updatedAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.templateID = templateID
        self.title = title
        self.location = location
        self.inspector = inspector
        self.inspectedAt = inspectedAt
        self.conclusion = conclusion
        self.items = items
        self.photoFileNames = photoFileNames
        self.archivedDocumentID = archivedDocumentID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, templateID, title, location, inspector, inspectedAt, conclusion
        case items, photoFileNames, archivedDocumentID, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        templateID = try container.decodeIfPresent(String.self, forKey: .templateID) ?? "custom"
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        location = try container.decodeIfPresent(String.self, forKey: .location) ?? ""
        inspector = try container.decodeIfPresent(String.self, forKey: .inspector) ?? ""
        inspectedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .inspectedAt) ?? .empty
        conclusion = try container.decodeIfPresent(String.self, forKey: .conclusion) ?? ""
        items = try container.decodeIfPresent([ProjectAcceptanceChecklistItem].self, forKey: .items) ?? []
        photoFileNames = try container.decodeIfPresent([String].self, forKey: .photoFileNames) ?? []
        archivedDocumentID = try container.decodeIfPresent(UUID.self, forKey: .archivedDocumentID)
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
        updatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .updatedAt) ?? .empty
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(templateID, forKey: .templateID)
        try container.encode(title, forKey: .title)
        try container.encode(location, forKey: .location)
        try container.encode(inspector, forKey: .inspector)
        try container.encode(inspectedAt, forKey: .inspectedAt)
        try container.encode(conclusion, forKey: .conclusion)
        try container.encode(items, forKey: .items)
        if !photoFileNames.isEmpty { try container.encode(photoFileNames, forKey: .photoFileNames) }
        try container.encodeIfPresent(archivedDocumentID, forKey: .archivedDocumentID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    var passedCount: Int {
        items.filter(\.isPassed).count
    }

    var archiveCategory: ProjectDocumentCategory {
        Self.builtInTemplates.first(where: { $0.id == templateID })?.defaultDocumentCategory ?? .processAcceptance
    }

    static func makeFromTemplate(_ template: PresetTemplate) -> ProjectAcceptanceRecord {
        ProjectAcceptanceRecord(
            templateID: template.id,
            title: AppLocalization.string(String.LocalizationValue(template.titleKey)),
            items: template.itemKeys.map { key in
                ProjectAcceptanceChecklistItem(title: AppLocalization.string(String.LocalizationValue(key)))
            }
        )
    }

    func validate(projectID: UUID, documents: [ProjectDocument]) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.titleRequired
        }
        guard !items.isEmpty, items.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw ValidationError.itemsRequired
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw ValidationError.duplicateItem
        }
        guard Set(photoFileNames).count == photoFileNames.count,
              photoFileNames.allSatisfy({ !$0.isEmpty && !$0.contains("/") && !$0.contains("\\") && $0 != "." && $0 != ".." }) else {
            throw ValidationError.invalidPhotoReference
        }
        if let docID = archivedDocumentID {
            let existsInProject = documents.contains { $0.id == docID && $0.projectId == projectID }
            guard existsInProject else { throw ValidationError.unavailableDocument }
        }
    }

    enum ValidationError: LocalizedError {
        case titleRequired, itemsRequired, duplicateItem, invalidPhotoReference, unavailableDocument

        var errorDescription: String? {
            switch self {
            case .titleRequired: return AppLocalization.string("acceptance.validation.titleRequired")
            case .itemsRequired: return AppLocalization.string("acceptance.validation.itemsRequired")
            case .duplicateItem: return AppLocalization.string("acceptance.validation.duplicateItem")
            case .invalidPhotoReference: return AppLocalization.string("acceptance.validation.invalidPhoto")
            case .unavailableDocument: return AppLocalization.string("关联资料已失效或不属于当前项目，请重新选择。")
            }
        }
    }
}
