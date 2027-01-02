import Foundation
import Observation

@MainActor
@Observable
final class MaterialLibraryStore {
    @ObservationIgnored private let mutationSink: DomainStoreMutationSink

    init(mutationSink: DomainStoreMutationSink? = nil) {
        self.mutationSink = mutationSink ?? DomainStoreMutationSink()
    }

    private(set) var templates: [ProjectTemplate] = [] {
        didSet { mutationSink.didMutate("templates") }
    }
    private(set) var materialPriceEntries: [MaterialPriceEntry] = [] {
        didSet {
            mutationSink.didMutate("materialPriceEntries")
            priceEntryByKey = Self.buildPriceEntryMap(materialPriceEntries)
        }
    }
    private(set) var materialSheetDrafts: [MaterialSheetDraft] = [] {
        didSet {
            mutationSink.didMutate("materialSheetDrafts")
            materialSheetDraftsByProjectID = Self.groupedByProjectID(materialSheetDrafts) { $0.projectId }
            materialSheetDraftCountByProjectID = Self.buildCountMap(materialSheetDraftsByProjectID)
        }
    }
    private(set) var supplierProfiles: [SupplierProfile] = [] {
        didSet { mutationSink.didMutate("supplierProfiles") }
    }
    private(set) var constructionMethods: [ConstructionMethod] = [] {
        didSet {
            mutationSink.didMutate("constructionMethods")
            constructionMethodByID = Dictionary(
                constructionMethods.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }
    }
    private(set) var userMaterials: [UserMaterial] = [] {
        didSet { mutationSink.didMutate("userMaterials") }
    }
    private(set) var deletedUserMaterials: [UserMaterial] = [] {
        didSet { mutationSink.didMutate("deletedUserMaterials") }
    }
    private(set) var materialSheetDraftsByProjectID: [UUID: [MaterialSheetDraft]] = [:]
    private(set) var materialSheetDraftCountByProjectID: [UUID: Int] = [:]
    private(set) var priceEntryByKey: [String: MaterialPriceEntry] = [:]
    private(set) var constructionMethodByID: [UUID: ConstructionMethod] = [:]

    func materialSheetDrafts(for projectId: UUID) -> [MaterialSheetDraft] {
        materialSheetDraftsByProjectID[projectId] ?? []
    }

    func materialSheetDraftCount(for projectId: UUID) -> Int {
        materialSheetDraftCountByProjectID[projectId] ?? 0
    }

    private static func buildPriceEntryMap(_ entries: [MaterialPriceEntry]) -> [String: MaterialPriceEntry] {
        var map: [String: MaterialPriceEntry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            let key = MaterialIdentity.key(name: entry.name, specification: entry.specification, unit: entry.unit)
            if map[key].map({ entry.isPreferredReference(over: $0) }) ?? true {
                map[key] = entry
            }
        }
        return map
    }

    private static func groupedByProjectID<Value>(
        _ values: [Value],
        projectID: (Value) -> UUID?
    ) -> [UUID: [Value]] {
        var grouped: [UUID: [Value]] = [:]
        grouped.reserveCapacity(32)
        for value in values {
            guard let id = projectID(value) else { continue }
            grouped[id, default: []].append(value)
        }
        return grouped
    }

    private static func buildCountMap<Value>(
        _ groupedValues: [UUID: [Value]]
    ) -> [UUID: Int] {
        var countMap: [UUID: Int] = [:]
        countMap.reserveCapacity(groupedValues.count)
        for (projectId, values) in groupedValues {
            countMap[projectId] = values.count
        }
        return countMap
    }

    func setTemplates(_ value: [ProjectTemplate]) { templates = value }
    func setMaterialPriceEntries(_ value: [MaterialPriceEntry]) { materialPriceEntries = value }
    func setMaterialSheetDrafts(_ value: [MaterialSheetDraft]) { materialSheetDrafts = value }
    func setSupplierProfiles(_ value: [SupplierProfile]) { supplierProfiles = value }
    func setConstructionMethods(_ value: [ConstructionMethod]) { constructionMethods = value }
    func setUserMaterials(_ value: [UserMaterial]) { userMaterials = value }
    func setDeletedUserMaterials(_ value: [UserMaterial]) { deletedUserMaterials = value }
}

@MainActor
@Observable
final class MaterialLibraryPreferencesStore {
    @ObservationIgnored private let mutationSink: DomainStoreMutationSink

    init(mutationSink: DomainStoreMutationSink? = nil) {
        self.mutationSink = mutationSink ?? DomainStoreMutationSink()
    }

    private(set) var favoriteMaterialKeys: [String] = [] {
        didSet { mutationSink.didMutate("favoriteMaterialKeys") }
    }
    private(set) var recentMaterialKeys: [String] = [] {
        didSet { mutationSink.didMutate("recentMaterialKeys") }
    }
    private(set) var hiddenPresetKeys: Set<String> = [] {
        didSet { mutationSink.didMutate("hiddenPresetKeys") }
    }

    func setFavoriteMaterialKeys(_ value: [String]) { favoriteMaterialKeys = value }
    func setRecentMaterialKeys(_ value: [String]) { recentMaterialKeys = value }
    func setHiddenPresetKeys(_ value: Set<String>) { hiddenPresetKeys = value }
}
