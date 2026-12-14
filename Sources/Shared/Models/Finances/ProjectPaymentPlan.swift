import Foundation

struct ProjectPaymentInstallment: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var dueDate: BusinessDateValue
    var amount: MoneyValue
    var isRetention = false

    init(
        id: UUID = UUID(),
        title: String,
        dueDate: BusinessDateValue,
        amount: MoneyValue,
        isRetention: Bool = false
    ) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.amount = amount
        self.isRetention = isRetention
    }

    enum CodingKeys: String, CodingKey {
        case id, title, dueDate, amount, isRetention
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        dueDate = try container.decodeIfPresent(BusinessDateValue.self, forKey: .dueDate) ?? .empty
        amount = try container.decodeIfPresent(MoneyValue.self, forKey: .amount) ?? .empty
        isRetention = try container.decodeIfPresent(Bool.self, forKey: .isRetention) ?? false
    }
}

struct ProjectPaymentPlan: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var direction: ProjectFinancialDirection
    var counterparty: String
    var installments: [ProjectPaymentInstallment]
    var isArchived = false
    var remindersEnabled = false
    var createdAt = BusinessDateValue.now()

    init(
        id: UUID = UUID(),
        title: String,
        direction: ProjectFinancialDirection,
        counterparty: String,
        installments: [ProjectPaymentInstallment],
        isArchived: Bool = false,
        remindersEnabled: Bool = false,
        createdAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.title = title
        self.direction = direction
        self.counterparty = counterparty
        self.installments = installments
        self.isArchived = isArchived
        self.remindersEnabled = remindersEnabled
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, direction, counterparty, installments, isArchived, remindersEnabled, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        direction = try container.decodeStringEnum(ProjectFinancialDirection.self, forKey: .direction, default: .income)
        counterparty = try container.decodeIfPresent(String.self, forKey: .counterparty) ?? ""
        installments = try container.decodeIfPresent([ProjectPaymentInstallment].self, forKey: .installments) ?? []
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        remindersEnabled = try container.decodeIfPresent(Bool.self, forKey: .remindersEnabled) ?? false
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
    }
}

struct ProjectPaymentAllocation: Codable, Equatable, Sendable {
    var planID: UUID
    var installmentID: UUID
}
