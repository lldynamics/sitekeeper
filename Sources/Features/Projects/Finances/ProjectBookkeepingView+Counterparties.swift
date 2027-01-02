import SwiftUI

struct BookCounterpartyDirectory {
    let records: [ProjectFinancialRecord]
    let supplierProfiles: [SupplierProfile]
    let projectContacts: [ProjectContact]
    let projectCustomerName: String

    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func counterpartySummaries(hasLinkedDocument: (ProjectFinancialRecord) -> Bool) -> [BookCounterpartySummary] {
        let grouped = Dictionary(grouping: ProjectFinancialMetrics.businessRecords(records)) { record in
            Self.key(record.counterparty)
        }
        return grouped.map { key, rows in
            let name = counterpartyDisplayName(rows.first?.counterparty ?? "")
            let income = rows
                .filter { $0.normalizedDirection == .income }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let expense = rows
                .filter { $0.normalizedDirection == .expense }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let unsettledRows = rows.filter(\.isUnsettledFinancial)
            let unsettled = unsettledRows.count
            let receivable = unsettledRows
                .filter { $0.normalizedDirection == .income }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let payable = unsettledRows
                .filter { $0.normalizedDirection == .expense }
                .reduce(MoneyValue.zero) { $0 + $1.amount }
            let missingReceipts = ProjectFinancialMetrics.missingReceiptRecords(rows, hasLinkedDocument: hasLinkedDocument).count
            let match = counterpartyMatch(for: name)
            return BookCounterpartySummary(
                id: key,
                name: name,
                incomeAmount: income,
                expenseAmount: expense,
                receivableAmount: receivable,
                payableAmount: payable,
                unsettledCount: unsettled,
                missingReceiptCount: missingReceipts,
                match: match,
                kind: counterpartyKind(for: name, match: match)
            )
        }
        .sorted(by: counterpartyPrecedes)
    }

    private func counterpartyPrecedes(_ lhs: BookCounterpartySummary, _ rhs: BookCounterpartySummary) -> Bool {
        if lhs.unsettledCount != rhs.unsettledCount {
            return lhs.unsettledCount > rhs.unsettledCount
        }
        if lhs.missingReceiptCount != rhs.missingReceiptCount {
            return lhs.missingReceiptCount > rhs.missingReceiptCount
        }
        if lhs.totalOutstandingAmount != rhs.totalOutstandingAmount {
            return lhs.totalOutstandingAmount > rhs.totalOutstandingAmount
        }
        if lhs.turnoverAmount != rhs.turnoverAmount {
            return lhs.turnoverAmount > rhs.turnoverAmount
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private var unfilledCounterpartyName: String {
        AppLocalization.string("未填写单位")
    }

    func counterpartyDisplayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? unfilledCounterpartyName : trimmed
    }

    func counterpartyRecords(for key: String) -> [ProjectFinancialRecord] {
        ProjectFinancialMetrics.businessRecords(records).filter { Self.key($0.counterparty) == key }
    }

    func matchingSuppliers(for name: String) -> [SupplierProfile] {
        let source = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, source != unfilledCounterpartyName else { return [] }
        return supplierProfiles
            .filter { supplier in
                matchesCounterparty(source, supplier.name)
                    || matchesCounterparty(source, supplier.contact)
            }
            .sorted { lhs, rhs in
                lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    func matchingContacts(for name: String) -> [ProjectContact] {
        let source = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, source != unfilledCounterpartyName else { return [] }
        return projectContacts
            .filter { contact in
                matchesCounterparty(source, contact.company)
                    || matchesCounterparty(source, contact.name)
            }
            .sorted { lhs, rhs in
                if lhs.role != rhs.role {
                    return lhs.roleDisplayName.localizedStandardCompare(rhs.roleDisplayName) == .orderedAscending
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    func counterpartyMatch(for rawName: String) -> BookCounterpartyMatch {
        let source = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, source != unfilledCounterpartyName else {
            return .none
        }
        let supplier = supplierProfiles.first { supplier in
            matchesCounterparty(source, supplier.name)
        }
        let contact = projectContacts.first { contact in
            matchesCounterparty(source, contact.company)
                || matchesCounterparty(source, contact.name)
        }
        return BookCounterpartyMatch(supplier: supplier, contact: contact)
    }

    private func counterpartyKind(for name: String, match: BookCounterpartyMatch) -> BookCounterpartyKind {
        if match.supplier != nil {
            return .supplier
        }
        if let contact = match.contact {
            switch contact.normalizedRole {
            case .supplier:
                return .supplier
            case .team:
                return .team
            case .customer, .owner:
                return .customer
            case .supervisor, .other:
                return .other
            }
        }
        let customer = projectCustomerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customer.isEmpty, matchesCounterparty(name, customer) {
            return .customer
        }
        return .other
    }

    private func matchesCounterparty(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let right = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left == right
    }
}

/// Navigation destinations can outlive the originating ledger row.
struct LiveBookCounterpartyDetail: View {
    @Environment(DataStore.self) private var store
    let projectID: UUID
    let key: String
    let onEdit: (ProjectFinancialRecord) -> Void

    var body: some View {
        let projectStore = store.projectStore
        let links = ProjectFinancialReceiptLinks(documents: projectStore.projectDocuments(for: projectID))
        let directory = BookCounterpartyDirectory(
            records: projectStore.projectFinancialRecords(for: projectID).filter {
                BookCounterpartyDirectory.key($0.counterparty) == key
            },
            supplierProfiles: store.supplierProfiles,
            projectContacts: projectStore.projectContacts(for: projectID),
            projectCustomerName: projectStore.projectsByID[projectID]?.customerName ?? ""
        )
        if let summary = directory.counterpartySummaries(hasLinkedDocument: links.containsDocument(for:)).first {
            BookCounterpartyDetailView(
                summary: summary,
                records: directory.counterpartyRecords(for: key),
                projectsByID: projectStore.projectsByID.mapValues(\.name),
                suppliers: directory.matchingSuppliers(for: summary.name),
                contacts: directory.matchingContacts(for: summary.name),
                hasLinkedDocument: links.containsDocument(for:),
                onEdit: onEdit
            )
        } else {
            ContentUnavailableView(AppLocalization.string("暂无流水记录。"), systemImage: "book.closed")
        }
    }
}
