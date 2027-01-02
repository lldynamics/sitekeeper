import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct QuickMaterialSwitchTests {
    private var price: MaterialPriceEntry {
        MaterialPriceEntry(name: "水泥", specification: "P.O 42.5", brand: "品牌甲", unit: "吨",
                           referencePrice: NumericInputSupport.money("500"), supplier: "供应商甲")
    }

    private func catalog(unit: String, specification: String = "P.O 42.5") throws -> MaterialSheetSuggestion {
        let item = UserMaterial(name: "水泥", specification: specification, unit: unit)
        return try #require(MaterialSheetSuggestion.matches("水泥", custom: [item], presets: [], hiddenPresetKeys: []).first)
    }

    @Test func replacingTonPriceWithKilogramMaterialDoesNotCommitStaleCost() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quick-material-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let project = Project(name: "材料录入", location: "", status: .active)
        try store.createProject(project)
        let drafts = BusinessDraftStore(root: directory.appendingPathComponent("drafts"))
        var draft = QuickEntryDraft(kind: .material, projectID: project.id)
        draft.quantity = "50"
        draft.purchaseStatus = .purchased
        draft.selectMaterialPrice(price)
        #expect(draft.unitPrice == "500")
        try drafts.save(draft, key: draft.key)
        var resumed = try #require(try drafts.load(QuickEntryDraft.self, key: draft.key))
        resumed.selectCatalogMaterial(try catalog(unit: "kg"))
        #expect(resumed.isValid)
        #expect(resumed.unitPrice.isEmpty && resumed.brand.isEmpty && resumed.supplier.isEmpty)
        try drafts.save(resumed, key: resumed.key)
        try await resumed.commit(to: store, drafts: drafts)
        let item = try #require(store.materialItems.first { $0.id == draft.id })
        #expect(item.unit == "kg" && item.quantity == 50 && item.purchaseStatus == .purchased)
        #expect(item.unitPrice.isEmpty && item.brand.isEmpty && item.supplier.isEmpty)
        #expect(try drafts.load(QuickEntryDraft.self, key: draft.key) == nil)
    }

    @Test func manualUnitEditAfterRestartClearsEvenAdjustedPriceButPreservesTypedSupplier() throws {
        var draft = QuickEntryDraft(kind: .material, projectID: UUID())
        draft.selectMaterialPrice(price)
        draft.supplier = "手填供应商"
        draft.unitPrice = "490"
        var restored = try JSONDecoder().decode(QuickEntryDraft.self, from: JSONEncoder().encode(draft))
        restored.unit = "kg"
        #expect(restored.unitPrice.isEmpty && restored.brand.isEmpty)
        #expect(restored.supplier == "手填供应商")
        restored.unitPrice = "0.49"
        restored.unit = " KG "
        #expect(restored.unitPrice == "0.49")
        restored.unit = ""
        restored.unit = "袋"
        #expect(restored.unitPrice.isEmpty)
    }

    @Test func matchingCatalogEntryKeepsEditsButDifferentSpecificationInvalidatesPrice() throws {
        var draft = QuickEntryDraft(kind: .material, projectID: UUID())
        draft.selectMaterialPrice(price)
        draft.brand = "手填品牌"
        draft.unitPrice = "510"
        draft.selectCatalogMaterial(try catalog(unit: "吨", specification: " p.o   42.5 "))
        #expect(draft.unitPrice == "510" && draft.brand == "手填品牌")
        draft.selectCatalogMaterial(try catalog(unit: "吨", specification: "P.O 32.5"))
        #expect(draft.unitPrice.isEmpty && draft.brand.isEmpty && draft.supplier.isEmpty)
        draft.selectMaterialPrice(price)
        #expect(draft.unitPrice == "500" && draft.supplier == price.supplier && draft.brand == price.brand)
        draft.name = "砂浆"
        #expect(draft.unitPrice.isEmpty && draft.brand.isEmpty && draft.supplier.isEmpty)
    }

    @Test func legacyDraftWithoutProvenanceAndQuoteRemainReadable() throws {
        for kind in [QuickEntryKind.material, .quote] {
            var original = QuickEntryDraft(kind: kind, projectID: UUID())
            original.name = price.name
            original.specification = price.specification
            original.unit = price.unit
            original.unitPrice = "500"
            original.brand = price.brand
            original.supplier = price.supplier
            var draft = try JSONDecoder().decode(QuickEntryDraft.self, from: JSONEncoder().encode(original))
            #expect(draft == original)
            draft.selectCatalogMaterial(try catalog(unit: "kg"))
            if kind == .material {
                #expect(draft.unitPrice.isEmpty && draft.brand.isEmpty && draft.supplier.isEmpty)
            } else {
                #expect(draft == original)
                draft.unit = "kg"
                #expect(draft.unitPrice == "500")
            }
        }
    }
}
