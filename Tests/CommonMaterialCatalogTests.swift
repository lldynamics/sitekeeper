import Testing
import Foundation
@testable import sitekeeper

struct CommonMaterialCatalogTests {
    @Test func blankSpecificationModelsAndHiddenRecentMaterials() throws {
        typealias Library = MaterialLibraryLogicHelpers
        let small = try #require(MaterialLibrary.all.first { $0.name == "86 型底盒" })
        let large = try #require(MaterialLibrary.all.first { $0.name == "118 型底盒" })
        #expect(small.specification.isEmpty && large.specification.isEmpty)
        let hidden = Library.materialKey(small)
        let visible = Library.materialKey(large)
        #expect(hidden != visible)
        #expect([hidden, visible] == ["86 型底盒||个", "118 型底盒||个"])
        #expect(hidden == Library.materialKey(name: " 86  型底盒 ", specification: " ", unit: small.unit))
        #expect(hidden != Library.materialKey(name: small.name, specification: "加深", unit: small.unit))
        #expect(hidden != Library.materialKey(name: small.name, specification: "", unit: "箱"))
        let keys = [hidden, Library.legacyMaterialKey(small), "unknown", "deleted", visible, Library.legacyMaterialKey(large)]
        for key in [hidden, Library.legacyMaterialKey(small)] {
            let presets = [small, large].filter { !Library.isPresetHidden($0, hiddenPresetKeys: [key]) }
            let recents = Library.recentMaterials(keys: keys, presets: presets, userMaterials: [])
            #expect(recents.map(\.key) == [visible])
        }
    }

    @Test func bundledCatalogLoadsExpectedMaterials() {
        let materials = MaterialLibrary.all

        #expect(materials.count == 961)
        #expect(materials.contains {
            $0.name == "BV 铜芯线"
                && $0.specification == "2.5mm²"
                && $0.unit == "卷(100m)"
                && $0.category == .wire
        })
        #expect((MaterialLibrary.byCategory[.wire] ?? []).isEmpty == false)
        #expect((MaterialLibrary.byCategory[.tools] ?? []).isEmpty == false)
    }

    @Test func catalogDecoderAcceptsStableCategoryKeys() throws {
        let data = Data(#"[{"name":"测试材料","specification":"DN20","unit":"米","category":"conduit"}]"#.utf8)
        let materials = try MaterialLibrary.decodeCatalog(from: data)

        #expect(materials.count == 1)
        #expect(materials.first?.category == .conduit)
    }
}
