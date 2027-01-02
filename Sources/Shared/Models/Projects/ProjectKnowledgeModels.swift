import Foundation
import CoreGraphics

enum QuickNoteAttachmentKind: String, CaseIterable, Codable, Sendable {
    case photo
    case video
    case audio
    case drawing
    case file

    var title: String {
        switch self {
        case .photo: return AppLocalization.string("quick_note_attachment_kind_photo")
        case .video: return AppLocalization.string("quick_note_attachment_kind_video")
        case .audio: return AppLocalization.string("quick_note_attachment_kind_audio")
        case .drawing: return AppLocalization.string("quick_note_attachment_kind_drawing")
        case .file: return AppLocalization.string("quick_note_attachment_kind_file")
        }
    }

    var systemImage: String {
        switch self {
        case .photo: return "photo"
        case .video: return "video"
        case .audio: return "waveform"
        case .drawing: return "pencil.and.outline"
        case .file: return "paperclip"
        }
    }
}

struct QuickNoteAttachment: Identifiable, Codable, Sendable {
    var id = UUID()
    var kind: String
    var fileName: String
    var originalName: String
    var createdAt: BusinessDateValue
    var durationSeconds: Double?

    init(
        id: UUID = UUID(),
        kind: QuickNoteAttachmentKind,
        fileName: String,
        originalName: String = "",
        createdAt: BusinessDateValue = .now(),
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.kind = kind.rawValue
        self.fileName = fileName
        self.originalName = originalName
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
    }

    var attachmentKind: QuickNoteAttachmentKind {
        StringEnumFallback.value(kind, default: .photo)
    }

    var displayName: String {
        originalName.isEmpty ? fileName : originalName
    }

    var displayDurationSeconds: Int? {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 else { return nil }
        return Int(exactly: durationSeconds.rounded(.towardZero))
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, fileName, originalName, createdAt, durationSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? QuickNoteAttachmentKind.photo.rawValue
        fileName = try container.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        originalName = try container.decodeIfPresent(String.self, forKey: .originalName) ?? ""
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
        let rawDuration = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        durationSeconds = (rawDuration?.isFinite == true) ? rawDuration : nil
    }
}

struct QuickNote: Identifiable, Codable, Sendable {
    var id = UUID()
    var title: String
    var content: String
    var projectId: UUID?
    var createdAt: BusinessDateValue
    var updatedAt: BusinessDateValue
    var attachments: [QuickNoteAttachment]

    init(
        id: UUID = UUID(),
        title: String = "",
        content: String = "",
        projectId: UUID? = nil,
        createdAt: BusinessDateValue = .now(),
        updatedAt: BusinessDateValue = .now(),
        attachments: [QuickNoteAttachment] = []
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.projectId = projectId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.attachments = attachments
    }

    enum CodingKeys: String, CodingKey {
        case id, title, content, projectId, createdAt, updatedAt, attachments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        projectId = try container.decodeIfPresent(UUID.self, forKey: .projectId)
        let decodedCreatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
        createdAt = decodedCreatedAt
        updatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .updatedAt) ?? decodedCreatedAt
        attachments = try container.decodeIfPresent([QuickNoteAttachment].self, forKey: .attachments) ?? []
    }
}

struct MaterialPriceEntry: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var specification: String
    var brand: String
    var unit: String
    @NonNegativeDecimal var referencePrice: MoneyValue
    var supplier: String
    var category: String
    var note: String
    var updatedAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        name: String = "",
        specification: String = "",
        brand: String = "",
        unit: String = "",
        referencePrice: MoneyValue = .empty,
        supplier: String = "",
        category: String = "",
        note: String = "",
        updatedAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.name = name
        self.specification = specification
        self.brand = brand
        self.unit = unit
        self.referencePrice = referencePrice
        self.supplier = supplier
        self.category = category
        self.note = note
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, specification, brand, unit, referencePrice, supplier, category, note, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        specification = try container.decodeIfPresent(String.self, forKey: .specification) ?? ""
        brand = try container.decodeIfPresent(String.self, forKey: .brand) ?? ""
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
        _referencePrice = NonNegativeDecimal(
            wrappedValue: try container.decodeIfPresent(MoneyValue.self, forKey: .referencePrice) ?? .empty
        )
        supplier = try container.decodeIfPresent(String.self, forKey: .supplier) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        updatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .updatedAt) ?? .empty
    }
}

struct UserMaterial: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var specification: String
    var unit: String
    var category: String

    init(
        id: UUID = UUID(),
        name: String = "",
        specification: String = "",
        unit: String = "",
        category: String = ""
    ) {
        self.id = id
        self.name = name
        self.specification = specification
        self.unit = unit
        self.category = category
    }

    enum CodingKeys: String, CodingKey {
        case id, name, specification, unit, category
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        specification = try container.decodeIfPresent(String.self, forKey: .specification) ?? ""
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
    }
}

struct SupplierProfile: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var category: String
    var contact: String
    var phone: String
    var address: String
    var note: String
    var updatedAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        name: String = "",
        category: String = "",
        contact: String = "",
        phone: String = "",
        address: String = "",
        note: String = "",
        updatedAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.contact = contact
        self.phone = phone
        self.address = address
        self.note = note
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, category, contact, phone, address, note, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        contact = try container.decodeIfPresent(String.self, forKey: .contact) ?? ""
        phone = try container.decodeIfPresent(String.self, forKey: .phone) ?? ""
        address = try container.decodeIfPresent(String.self, forKey: .address) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        updatedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .updatedAt) ?? .empty
    }
}

struct ProjectTemplate: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var category: TemplateCategory
    var content: String

    init(
        id: UUID = UUID(),
        name: String,
        category: TemplateCategory,
        content: String
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.content = content
    }

    enum CodingKeys: String, CodingKey {
        case id, name, category, content
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        category = try container.decodeStringEnum(TemplateCategory.self, forKey: .category, default: .quotation)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
    }
}

extension ProjectTemplate {
    private static let documentChecklistContentHeader = "sitekeeper_document_checklist_template_v1"

    static func documentChecklistTemplate(
        id: UUID = UUID(),
        name: String,
        categories: [ProjectDocumentCategory]
    ) -> ProjectTemplate {
        ProjectTemplate(
            id: id,
            name: name,
            category: .projectDocumentChecklist,
            content: documentChecklistContent(categories: categories)
        )
    }

    var documentChecklistCategories: [ProjectDocumentCategory]? {
        guard category == .projectDocumentChecklist else { return nil }
        let categories = content
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != Self.documentChecklistContentHeader }
            .compactMap(ProjectDocumentCategory.documentChecklistTemplateCategory(from:))
        guard !categories.isEmpty else { return nil }
        return ProjectDocumentCategory.normalizedConstructionArchiveRequirements(categories)
    }

    private static func documentChecklistContent(categories: [ProjectDocumentCategory]) -> String {
        let normalizedCategories = ProjectDocumentCategory.normalizedConstructionArchiveRequirements(categories)
        return ([documentChecklistContentHeader] + normalizedCategories.map(\.rawValue)).joined(separator: "\n")
    }
}
