import Foundation
import UniformTypeIdentifiers

struct ExportContentOptions {
    var includeMaterials = true
    var includeQuotes = true
    var includeLabor = true
    var includeDailyLogs = true
    var includeProgress = true
    var includeTodos = true
    var includeProjectFinance = true
    var includeProjectDocuments = true
    var includeProjectContacts = true
    var includeProjectDrawings = true
    var includeWarehouseMovements = true
    var includeQuickNotes = true
    // Only a legacy full workbook requested without explicit UI choices includes this by default.
    var includeProjectOverview: Bool?
    var exportsProjectOverview: Bool {
        includeProjectOverview ?? (includeMaterials && includeQuotes && includeLabor && includeDailyLogs &&
            includeProgress && includeTodos && includeProjectFinance && includeProjectDocuments &&
            includeProjectContacts && includeProjectDrawings && includeWarehouseMovements && includeQuickNotes)
    }
    var includeOperationAuditLogs = false
    var operationAuditEntries: [OperationAuditEntry] = []
    var currencyDisplayMode = ExportCurrencyDisplayMode.defaultMode
}

enum ExportCurrencyDisplayMode: String, CaseIterable, Identifiable, Codable {
    case cny
    case hkd
    case twd
    case usd
    case eur
    case system
    case numberOnly = "number_only"

    static let defaultMode: ExportCurrencyDisplayMode = .cny

    static var preferred: ExportCurrencyDisplayMode {
        StringEnumFallback.value(
            UserPreferencesStore.shared.currentCurrencyModeRaw,
            default: defaultMode
        )
    }

    var id: String { rawValue }

    var currencySymbol: String {
        switch self {
        case .cny: return "¥"
        case .hkd: return "HK$"
        case .twd: return "NT$"
        case .usd: return "$"
        case .eur: return "€"
        case .numberOnly: return ""
        case .system: return Locale.autoupdatingCurrent.currencySymbol ?? "¥"
        }
    }

    var currencyCode: String {
        switch self {
        case .cny: return "CNY"
        case .hkd: return "HKD"
        case .twd: return "TWD"
        case .usd: return "USD"
        case .eur: return "EUR"
        case .numberOnly: return "CNY"
        case .system: return Locale.autoupdatingCurrent.currency?.identifier ?? "CNY"
        }
    }

    var usesChineseSpellout: Bool {
        switch self {
        case .cny, .hkd, .twd, .numberOnly:
            return true
        case .usd, .eur, .system:
            return false
        }
    }

    var displayName: String {
        switch self {
        case .cny:
            return AppLocalization.string("人民币（¥）")
        case .hkd:
            return AppLocalization.string("currency.mode.hkd")
        case .twd:
            return AppLocalization.string("currency.mode.twd")
        case .usd:
            return AppLocalization.string("美元（$）")
        case .eur:
            return AppLocalization.string("欧元（€）")
        case .system:
            return AppLocalization.string("跟随系统地区")
        case .numberOnly:
            return AppLocalization.string("仅数字")
        }
    }

    func format(decimal value: Decimal) -> String {
        let raw = Formatters.money(decimal: value)
        switch self {
        case .numberOnly:
            return raw
        case .system:
            return value.formatted(.currency(code: currencyCode)
                .precision(.fractionLength(2)).locale(.autoupdatingCurrent))
        case .cny, .hkd, .twd, .usd, .eur:
            let symbol = currencySymbol
            return raw.hasPrefix("-") ? "-\(symbol)\(raw.dropFirst())" : symbol + raw
        }
    }

    func formatGrouped(decimal value: Decimal) -> String {
        let raw = Formatters.groupedMoney(decimal: value)
        switch self {
        case .numberOnly:
            return raw
        case .system:
            return value.formatted(.currency(code: currencyCode)
                .precision(.fractionLength(2)).locale(.autoupdatingCurrent))
        case .cny, .hkd, .twd, .usd, .eur:
            let symbol = currencySymbol
            return raw.hasPrefix("-") ? "-\(symbol)\(raw.dropFirst())" : symbol + raw
        }
    }
}

enum AppCurrency {
    static var current: ExportCurrencyDisplayMode {
        ExportCurrencyDisplayMode.preferred
    }

    static var symbol: String {
        current.currencySymbol
    }

    static func display(decimal value: Decimal) -> String {
        current.formatGrouped(decimal: value)
    }

    static func display(_ value: MoneyValue) -> String {
        guard !value.isEmpty else { return "" }
        guard value.isValid else { return "—" }
        return display(decimal: value.decimal)
    }
}

struct ExportPayload: Sendable {
    var data: Data
    var sourceFileURL: URL?
    var contentType: UTType
    var defaultFilename: String

    init(data: Data, contentType: UTType, defaultFilename: String) {
        self.data = data
        self.sourceFileURL = nil
        self.contentType = contentType
        self.defaultFilename = defaultFilename
    }

    init(fileURL: URL, contentType: UTType, defaultFilename: String) {
        self.data = Data()
        self.sourceFileURL = fileURL
        self.contentType = contentType
        self.defaultFilename = defaultFilename
    }
}

extension UTType {
    static var zipArchive: UTType {
        UTType.zip
    }

    static var tabSeparatedText: UTType {
        UTType(filenameExtension: "tsv", conformingTo: .text) ?? .plainText
    }

    static var vCard: UTType {
        UTType(filenameExtension: "vcf", conformingTo: .data) ?? .data
    }
}

struct QuotationDocumentMeta {
    var companyName: String
    var companyPhone: String
    var companyAddress: String
    var customerName: String
    var projectAddress: String
    var validUntil: String
    var signerName: String
    var termsText: String = ""
    var bankAccountInfo: String = ""
}

struct ReportPhotoItem {
    var date: BusinessDateValue
    var projectName: String
    var tag: String
    var note: String
    var fileName: String
}

enum ProjectPackageArchiveError: LocalizedError {
    case cancelled

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return AppLocalization.string("已取消交付包导出。")
        }
    }
}

struct ProjectPackageExportProgress {
    let completedSteps: Int
    let totalSteps: Int
    let currentItem: String

    var fractionCompleted: Double {
        guard totalSteps > 0 else { return 0 }
        return min(max(Double(completedSteps) / Double(totalSteps), 0), 1)
    }
}
