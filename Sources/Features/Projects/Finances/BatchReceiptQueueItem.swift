import Foundation

enum BatchReceiptOCRStatus: String, Equatable, Sendable {
    case queued
    case recognizing
    case ready
    case needsReview
    case failed
    case saved
}

struct BatchReceiptQueueItem: Identifiable {
    private enum EditedField { case category, amount, date, counterparty, invoice }
    private var edited = Set<EditedField>()
    let id: UUID
    let stagedFileURL: URL
    let fileExtension: String
    let displayLabel: String
    let pageCount: Int
    var status: BatchReceiptOCRStatus
    var direction: ProjectFinancialDirection
    var category: ProjectFinancialCategory { didSet { edited.insert(.category) } }
    var amountText: String { didSet { edited.insert(.amount) } }
    var date: BusinessDateValue { didSet { edited.insert(.date) } }
    var counterparty: String { didSet { edited.insert(.counterparty) } }
    var invoiceNumber: String { didSet { edited.insert(.invoice) } }
    var note: String
    var archiveOriginal: Bool
    var amountCandidates: [ReceiptOCRAmountCandidate]
    var ocrSummaryLines: [String]
    var errorMessage: String
    var isSelectedForPosting: Bool

    init(
        id: UUID = UUID(),
        stagedFileURL: URL,
        fileExtension: String,
        displayLabel: String,
        pageCount: Int = 1,
        status: BatchReceiptOCRStatus = .queued,
        direction: ProjectFinancialDirection = .expense,
        category: ProjectFinancialCategory = .material,
        amountText: String = "",
        date: BusinessDateValue = .now(),
        counterparty: String = "",
        invoiceNumber: String = "",
        note: String = "",
        archiveOriginal: Bool = true,
        amountCandidates: [ReceiptOCRAmountCandidate] = [],
        ocrSummaryLines: [String] = [],
        errorMessage: String = "",
        isSelectedForPosting: Bool = true
    ) {
        self.id = id
        self.stagedFileURL = stagedFileURL
        self.fileExtension = fileExtension
        self.displayLabel = displayLabel
        self.pageCount = pageCount
        self.status = status
        self.direction = direction
        self.category = ProjectFinancialCategory.normalized(category, for: direction)
        self.amountText = amountText
        self.date = date
        self.counterparty = counterparty
        self.invoiceNumber = invoiceNumber
        self.note = note
        self.archiveOriginal = archiveOriginal
        self.amountCandidates = amountCandidates
        self.ocrSummaryLines = ocrSummaryLines
        self.errorMessage = errorMessage
        self.isSelectedForPosting = isSelectedForPosting
    }

    var parsedAmount: MoneyValue {
        guard NumericInputSupport.validateCurrency(amountText).isValid else {
            return .empty
        }
        return NumericInputSupport.money(NumericInputSupport.normalizedStorageText(amountText, kind: .amount))
    }

    var isValidForPosting: Bool {
        status != .saved && status != .recognizing && parsedAmount.isValid && parsedAmount.isPositive
    }

    func makeDraftRecord(projectID: UUID, linkedDocumentIDs: [UUID] = []) -> ProjectFinancialRecord {
        ProjectFinancialRecord(
            projectId: projectID,
            date: date,
            direction: direction,
            category: ProjectFinancialCategory.normalized(category, for: direction),
            amount: parsedAmount,
            counterparty: counterparty.trimmingCharacters(in: .whitespacesAndNewlines),
            invoiceNumber: invoiceNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            linkedDocumentIds: linkedDocumentIDs,
            status: .active,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    mutating func applyOCRResult(_ result: ReceiptOCRResult) {
        let manual = edited
        defer { edited = manual }
        amountCandidates = result.amountCandidates
        ocrSummaryLines = ProjectFinancialReceiptOCRSupport.summaryLines(from: result)
        errorMessage = ""
        if !manual.contains(.amount) {
            if let amount = result.amount, !amount.isEmpty {
                amountText = amount
            } else if let firstCandidate = result.amountCandidates.first {
                amountText = firstCandidate.amount
            }
        }
        if !manual.contains(.date), let rawDate = result.date, let parsedDate = Formatters.parseDateOrDateTime(rawDate) {
            date = ProjectFinancialReceiptOCRSupport.mergeDate(parsedDate, keepingTimeOf: date)
        }
        if !manual.contains(.counterparty), let party = result.counterparty, !party.isEmpty {
            counterparty = party
        }
        if !manual.contains(.invoice), let invoice = result.invoiceNumber, !invoice.isEmpty {
            invoiceNumber = invoice
            if !manual.contains(.category), direction == .expense {
                category = .invoice
            }
        }
        status = parsedAmount.isPositive ? .ready : .needsReview
    }
}
