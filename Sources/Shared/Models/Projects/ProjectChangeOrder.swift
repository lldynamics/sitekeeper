import Foundation

/// An independent field record. Its amounts never change the project's contract or ledger.
struct ProjectChangeOrder: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case addition
        case deduction

        var displayName: String {
            switch self {
            case .addition: return AppLocalization.string("changeOrder.kind.addition")
            case .deduction: return AppLocalization.string("changeOrder.kind.deduction")
            }
        }

        var signPrefix: String {
            switch self {
            case .addition: return "+"
            case .deduction: return "-"
            }
        }
    }

    enum ConfirmationState: String, CaseIterable, Codable, Sendable {
        case draft, pendingConfirmation, confirmed, declined

        var displayName: String {
            switch self {
            case .draft: return AppLocalization.string("增项草稿")
            case .pendingConfirmation: return AppLocalization.string("增项待确认")
            case .confirmed: return AppLocalization.string("增项已确认")
            case .declined: return AppLocalization.string("增项不采用")
            }
        }
    }

    var id: UUID
    var title: String
    var detail: String
    var kind: Kind
    var proposedAmount: MoneyValue
    var confirmedAmount: MoneyValue
    var requester: String
    var createdAt: BusinessDateValue
    var confirmationState: ConfirmationState
    var confirmedBy: String
    var confirmedAt: BusinessDateValue?
    var confirmationNote: String
    /// References only; the original documents remain owned by their project.
    var documentIDs: [UUID]

    init(id: UUID = UUID(), title: String, detail: String = "", proposedAmount: MoneyValue = .empty,
         confirmedAmount: MoneyValue = .empty, requester: String = "", createdAt: BusinessDateValue = .now(),
         confirmationState: ConfirmationState = .draft, confirmedBy: String = "",
         confirmedAt: BusinessDateValue? = nil, confirmationNote: String = "", documentIDs: [UUID] = [],
         kind: Kind = .addition) {
        self.id = id
        self.title = title
        self.detail = detail
        self.kind = kind
        self.proposedAmount = proposedAmount
        self.confirmedAmount = confirmedAmount
        self.requester = requester
        self.createdAt = createdAt
        self.confirmationState = confirmationState
        self.confirmedBy = confirmedBy
        self.confirmedAt = confirmedAt
        self.confirmationNote = confirmationNote
        self.documentIDs = documentIDs
    }

    enum CodingKeys: String, CodingKey {
        case id, title, detail, kind, proposedAmount, confirmedAmount, requester, createdAt
        case confirmationState, confirmedBy, confirmedAt, confirmationNote, documentIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        kind = try container.decodeStringEnum(Kind.self, forKey: .kind, default: .addition)
        proposedAmount = try container.decodeIfPresent(MoneyValue.self, forKey: .proposedAmount) ?? .empty
        confirmedAmount = try container.decodeIfPresent(MoneyValue.self, forKey: .confirmedAmount) ?? .empty
        requester = try container.decodeIfPresent(String.self, forKey: .requester) ?? ""
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
        confirmationState = try container.decodeStringEnum(ConfirmationState.self, forKey: .confirmationState, default: .draft)
        confirmedBy = try container.decodeIfPresent(String.self, forKey: .confirmedBy) ?? ""
        confirmedAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .confirmedAt)
        confirmationNote = try container.decodeIfPresent(String.self, forKey: .confirmationNote) ?? ""
        documentIDs = try container.decodeIfPresent([UUID].self, forKey: .documentIDs) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(detail, forKey: .detail)
        if kind != .addition { try container.encode(kind.rawValue, forKey: .kind) }
        try container.encode(proposedAmount, forKey: .proposedAmount)
        try container.encode(confirmedAmount, forKey: .confirmedAmount)
        try container.encode(requester, forKey: .requester)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(confirmationState.rawValue, forKey: .confirmationState)
        try container.encode(confirmedBy, forKey: .confirmedBy)
        try container.encodeIfPresent(confirmedAt, forKey: .confirmedAt)
        try container.encode(confirmationNote, forKey: .confirmationNote)
        try container.encode(documentIDs, forKey: .documentIDs)
    }

    var isValidConfirmation: Bool {
        confirmationState == .confirmed
            && confirmedAmount.isValid && !confirmedAmount.isNegative
            && !confirmedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && confirmedAt?.isResolved == true
    }

    static func netReferenceTotal(contract: MoneyValue, orders: [ProjectChangeOrder]) -> (
        confirmedAdditions: MoneyValue,
        confirmedDeductions: MoneyValue,
        pendingAdditions: MoneyValue,
        pendingDeductions: MoneyValue,
        netConfirmedDelta: Decimal?,
        estimatedContract: Decimal?
    ) {
        let confirmed = orders.filter { $0.confirmationState == .confirmed }
        let pending = orders.filter { $0.confirmationState == .pendingConfirmation }
        let confirmedAdd = confirmed.filter { $0.kind == .addition }.reduce(MoneyValue.zero) { $0 + $1.confirmedAmount }
        let confirmedDed = confirmed.filter { $0.kind == .deduction }.reduce(MoneyValue.zero) { $0 + $1.confirmedAmount }
        let pendingAdd = pending.filter { $0.kind == .addition }.reduce(MoneyValue.zero) { $0 + $1.proposedAmount }
        let pendingDed = pending.filter { $0.kind == .deduction }.reduce(MoneyValue.zero) { $0 + $1.proposedAmount }
        let netDelta: Decimal? = {
            guard let add = confirmedAdd.optionalDecimal, let ded = confirmedDed.optionalDecimal else { return nil }
            let diff = DecimalMath.subtract(add, ded)
            return diff.isNaN ? nil : diff
        }()
        let estimated: Decimal? = {
            guard !contract.isEmpty, let base = contract.optionalDecimal, let delta = netDelta else { return nil }
            let total = DecimalMath.add(base, delta)
            return total.isNaN ? nil : total
        }()
        return (confirmedAdd, confirmedDed, pendingAdd, pendingDed, netDelta, estimated)
    }

    func validate(projectID: UUID, documents: [ProjectDocument]) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.titleRequired
        }
        guard [proposedAmount, confirmedAmount].allSatisfy({ $0.isEmpty || ($0.isValid && !$0.isNegative) }) else {
            throw ValidationError.invalidAmount
        }
        let available = Set(documents.filter { $0.projectId == projectID }.map(\.id))
        guard Set(documentIDs).count == documentIDs.count, Set(documentIDs).isSubset(of: available) else {
            throw ValidationError.unavailableDocument
        }
        if confirmationState == .confirmed {
            guard confirmedAmount.isValid, !confirmedAmount.isNegative,
                  !confirmedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  confirmedAt?.isResolved == true else { throw ValidationError.confirmationRequired }
        }
    }

    enum ValidationError: LocalizedError {
        case titleRequired, invalidAmount, unavailableDocument, confirmationRequired

        var errorDescription: String? {
            switch self {
            case .titleRequired: return AppLocalization.string("请填写增项标题。")
            case .invalidAmount: return AppLocalization.string("增项金额须为有效的非负数，未确定时可留空。")
            case .unavailableDocument: return AppLocalization.string("关联资料已失效或不属于当前项目，请重新选择。")
            case .confirmationRequired: return AppLocalization.string("记录确认前，请填写有效确认金额、记录人和确认日期。")
            }
        }
    }
}
