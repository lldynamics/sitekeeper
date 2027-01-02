import SwiftUI

extension DocumentArchiveChecklistItem {
    var tint: Color {
        if isMissing || returnedCount > 0 { return .appWarning }
        if actionCount > 0 { return .appPrimaryAction }
        return .appSuccess
    }
}

extension ProjectDocumentCategory {
    var documentPresentation: (filter: DocumentCategoryFilter, systemImage: String) {
        switch self {
        case .constructionTechnical: return (.constructionTechnical, "doc.text.magnifyingglass")
        case .constructionMaterial: return (.constructionMaterial, "shippingbox.fill")
        case .constructionSurvey: return (.constructionSurvey, "ruler.fill")
        case .constructionRecord: return (.constructionRecord, "book.pages.fill")
        case .constructionTest: return (.constructionTest, "testtube.2")
        case .constructionManagement: return (.constructionManagement, "person.2.badge.gearshape.fill")
        case .processAcceptance: return (.processAcceptance, "checklist.checked")
        case .completionAcceptance: return (.completionAcceptance, "checkmark.seal.fill")
        case .invoice: return (.invoice, "doc.richtext.fill")
        case .receipt: return (.receipt, AppSymbol.receiptFilled)
        case .paymentRequest: return (.paymentRequest, "doc.text.fill")
        case .contract: return (.contract, "signature")
        case .acceptance: return (.acceptance, "checkmark.seal.fill")
        case .other: return (.other, "folder.fill")
        case .construction: return (.legacyConstruction, "hammer.fill")
        }
    }
}

enum DocumentCategoryFilter: String, CaseIterable {
    case all
    case constructionArchive
    case constructionTechnical
    case constructionMaterial
    case constructionSurvey
    case constructionRecord
    case constructionTest
    case constructionManagement
    case processAcceptance
    case completionAcceptance
    case businessArchive
    case paymentRequest
    case contract
    case invoice
    case receipt
    case legacyConstruction
    case acceptance
    case other

    var displayName: String {
        switch self {
        case .all:
            return AppLocalization.string("全部")
        case .constructionArchive:
            return AppLocalization.string("全部施工资料")
        case .constructionTechnical:
            return AppLocalization.string("施工技术")
        case .constructionMaterial:
            return AppLocalization.string("施工物资")
        case .constructionSurvey:
            return AppLocalization.string("施工测量")
        case .constructionRecord:
            return AppLocalization.string("施工记录")
        case .constructionTest:
            return AppLocalization.string("施工试验")
        case .constructionManagement:
            return AppLocalization.string("施工管理")
        case .processAcceptance:
            return AppLocalization.string("过程验收")
        case .completionAcceptance:
            return AppLocalization.string("竣工验收")
        case .businessArchive:
            return AppLocalization.string("商务/财务")
        case .paymentRequest:
            return AppLocalization.string("请款资料")
        case .contract:
            return AppLocalization.string("合同")
        case .invoice:
            return AppLocalization.string("发票")
        case .receipt:
            return AppLocalization.string("收据")
        case .legacyConstruction:
            return AppLocalization.string("施工资料")
        case .acceptance:
            return AppLocalization.string("验收资料")
        case .other:
            return AppLocalization.string("其他资料")
        }
    }

    init(category: ProjectDocumentCategory) {
        self = category.documentPresentation.filter
    }

    func matches(_ document: ProjectDocument) -> Bool {
        switch self {
        case .all:
            return true
        case .constructionArchive:
            return document.category.isConstructionArchive
        case .businessArchive:
            return document.category.isBusinessArchive
        default:
            return self == Self(category: document.category)
        }
    }
}

enum DocumentRelationFilter: String, CaseIterable {
    case all
    case linked
    case unlinked

    var displayName: String {
        switch self {
        case .all:
            return AppLocalization.string("全部")
        case .linked:
            return AppLocalization.string("已关联账目")
        case .unlinked:
            return AppLocalization.string("未关联账目")
        }
    }

    func matches(_ document: ProjectDocument) -> Bool {
        switch self {
        case .all:
            return true
        case .linked:
            return document.linkedFinancialRecordId != nil
        case .unlinked:
            return document.linkedFinancialRecordId == nil
        }
    }
}

typealias DocumentFinancialMatch = ProjectDocumentMatchSuggestion
