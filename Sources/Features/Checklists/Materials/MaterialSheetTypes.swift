import Foundation

struct MaterialSheetItem: Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var specification: String
    var unit: String
    var quantity: String
    var unitPrice: String
    var laborCost: String = ""
    var brand: String = ""
    var source: MaterialSheetSource?
    var supplier: String = ""
    var usageLocation: String = ""
    var note: String = ""
    var attachmentData: Data?
    var attachmentFileName: String?

    var hasAttachment: Bool { attachmentData != nil }
    var isExpanded: Bool = false

    var sourceDescription: String {
        guard let source else { return brand }
        let category = source.presetID != nil ? MaterialCategory(rawValue: source.category)?.displayName ?? source.category : source.category
        return [category, brand, supplier].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension MaterialSheetItem {
    init(priceEntry: MaterialPriceEntry) {
        self.init(name: priceEntry.name, specification: priceEntry.specification, unit: priceEntry.unit,
                  quantity: "1", unitPrice: priceEntry.referencePrice.wireText, brand: priceEntry.brand,
                  source: MaterialSheetSource(priceEntryID: priceEntry.id, category: priceEntry.category),
                  supplier: priceEntry.supplier)
    }

    init(suggestion: MaterialSheetSuggestion) {
        self.init(name: suggestion.name, specification: suggestion.specification, unit: suggestion.unit,
                  quantity: "1", unitPrice: "", source: suggestion.catalogSource)
    }

    init(draftItem: MaterialSheetDraftItem) {
        self.init(
            id: draftItem.id,
            name: draftItem.name,
            specification: draftItem.specification,
            unit: draftItem.unit,
            quantity: draftItem.quantity.wireText,
            unitPrice: draftItem.unitPrice.wireText,
            laborCost: draftItem.laborCost.wireText,
            brand: draftItem.brand ?? "",
            source: draftItem.source,
            supplier: draftItem.supplier,
            usageLocation: draftItem.usageLocation,
            note: draftItem.note,
            attachmentData: draftItem.attachmentData,
            attachmentFileName: draftItem.attachmentFileName,
            isExpanded: false
        )
    }

    var draftItem: MaterialSheetDraftItem {
        MaterialSheetDraftItem(
            id: id,
            name: name,
            specification: specification,
            unit: unit,
            quantity: NumericInputSupport.quantity(quantity),
            unitPrice: NumericInputSupport.money(unitPrice),
            laborCost: NumericInputSupport.money(laborCost),
            brand: brand.isEmpty ? nil : brand,
            source: source,
            supplier: supplier,
            usageLocation: usageLocation,
            note: note,
            attachmentData: attachmentData,
            attachmentFileName: attachmentFileName
        )
    }
}

struct MaterialSheetSuggestion: Identifiable {
    let id: String
    let name: String
    let specification: String
    let unit: String
    let source: String
    let catalogSource: MaterialSheetSource

    static func matches(
        _ keyword: String, custom: [UserMaterial], presets: [CommonMaterial], hiddenPresetKeys: Set<String>
    ) -> [Self] {
        guard !keyword.isEmpty else { return [] }
        let userRows = SearchMatcher.filter(custom, keyword: keyword).prefix(10).map {
            Self(id: $0.id.uuidString, name: $0.name, specification: $0.specification, unit: $0.unit,
                 source: $0.category.isEmpty ? AppLocalization.string("材料库") : $0.category, catalogSource: .custom($0))
        }
        let visible = presets.filter { !MaterialLibraryLogicHelpers.isPresetHidden($0, hiddenPresetKeys: hiddenPresetKeys) }
        let presetRows = MaterialSheetLogicHelpers.librarySuggestions(keyword: keyword, materials: visible, limit: 10 - userRows.count)
        return userRows + presetRows.map {
            Self(id: $0.id, name: $0.name, specification: $0.specification, unit: $0.unit,
                 source: AppLocalization.string("预置材料"), catalogSource: .preset($0))
        }
    }
}

struct MaterialSheetExportOptions {
    static let internalCosts = Self(showLabor: true, showSupplier: true, showNote: true)
    static let customer = Self(showPrice: false)
    static let purchase = Self(showPrice: false, showSupplier: true, showLocation: false)
    var showPrice = true
    var showLabor = false
    var showSupplier = false
    var showLocation = true
    var showNote = false
}
