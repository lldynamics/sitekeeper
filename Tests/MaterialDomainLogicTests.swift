import Foundation
import Testing
@testable import sitekeeper

@MainActor
struct MaterialDomainLogicTests {
    @Test func materialSheetDraftIndexBuildsPerProject() {
        let store = MaterialLibraryStore()
        let projectA = UUID()
        let projectB = UUID()

        store.setMaterialSheetDrafts([
            MaterialSheetDraft(title: "A-1", projectId: projectA),
            MaterialSheetDraft(title: "A-2", projectId: projectA),
            MaterialSheetDraft(title: "B-1", projectId: projectB),
            MaterialSheetDraft(title: "No Project", projectId: nil)
        ])

        #expect(store.materialSheetDraftCount(for: projectA) == 2)
        #expect(store.materialSheetDraftCount(for: projectB) == 1)
        #expect(store.materialSheetDrafts(for: projectA).count == 2)
        #expect(store.materialSheetDrafts(for: UUID()).isEmpty)
    }

    @Test func materialSheetDraftIndexRebuildsAfterReplacement() {
        let store = MaterialLibraryStore()
        let projectA = UUID()
        let projectB = UUID()

        store.setMaterialSheetDrafts([
            MaterialSheetDraft(title: "A", projectId: projectA),
            MaterialSheetDraft(title: "B", projectId: projectB)
        ])
        store.setMaterialSheetDrafts([
            MaterialSheetDraft(title: "B-2", projectId: projectB)
        ])

        #expect(store.materialSheetDraftCount(for: projectA) == 0)
        #expect(store.materialSheetDrafts(for: projectA).isEmpty)
        #expect(store.materialSheetDraftCount(for: projectB) == 1)
    }

    @Test func financeStorePriceSpikeIgnoreToggleAffectsVisibleRiskCount() throws {
        let projectId = UUID()
        let financeStore = FinanceStore()
        financeStore.setMaterialItems([
            MaterialItem(
                name: "BV 线",
                quantity: NumericInputSupport.quantity("1"),
                unit: "卷",
                unitPrice: NumericInputSupport.money("100"),
                arrivalDate: BusinessDateValue(legacyText: "2026-05-01"),
                projectId: projectId
            ),
            MaterialItem(
                name: "BV 线",
                quantity: NumericInputSupport.quantity("1"),
                unit: "卷",
                unitPrice: NumericInputSupport.money("250"),
                arrivalDate: BusinessDateValue(legacyText: "2026-05-10"),
                projectId: projectId
            )
        ])

        #expect(financeStore.materialPriceSpikeCount(for: projectId) == 1)
        let detail = try #require(financeStore.materialPriceSpikeDetails(for: projectId, includeIgnored: true).first)
        #expect(!detail.isIgnored)

        financeStore.setMaterialPriceSpikeIgnored(true, for: detail.id)
        #expect(financeStore.materialPriceSpikeCount(for: projectId) == 0)
        #expect(financeStore.materialPriceSpikeDetails(for: projectId).isEmpty)
        let ignoredDetail = try #require(financeStore.materialPriceSpikeDetails(for: projectId, includeIgnored: true).first)
        #expect(ignoredDetail.isIgnored)

        financeStore.setMaterialPriceSpikeIgnored(false, for: detail.id)
        #expect(financeStore.materialPriceSpikeCount(for: projectId) == 1)
    }

    @Test func materialPriceSuggestionRequiresMatchingNormalizedUnitAndSpecification() {
        let item = MaterialSheetItem(
            name: "  水泥 ",
            specification: "P.O   42.5",
            unit: "kg",
            quantity: "100",
            unitPrice: ""
        )
        let entries = [
            MaterialPriceEntry(name: "水泥", specification: "P.O 42.5", unit: "吨", referencePrice: NumericInputSupport.money("500")),
            MaterialPriceEntry(name: "水泥", specification: "P.O 42.5", unit: "KG", referencePrice: NumericInputSupport.money("0.5")),
            MaterialPriceEntry(name: "水泥", specification: "P.O 32.5", unit: "kg", referencePrice: NumericInputSupport.money("0.4"))
        ]

        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: item, entries: entries) == "0.5")
    }

    @Test func materialPriceSuggestionDoesNotGuessAcrossUnits() {
        let item = MaterialSheetItem(
            name: "水泥",
            specification: "P.O 42.5",
            unit: "kg",
            quantity: "100",
            unitPrice: ""
        )
        let entries = [
            MaterialPriceEntry(name: "水泥", specification: "P.O 42.5", unit: "吨", referencePrice: NumericInputSupport.money("500"))
        ]

        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: item, entries: entries) == nil)
    }

    @Test func sameDayMaterialPriceSpikeDetectsIncreaseAndIgnoresDrop() {
        let projectID = UUID()
        let day = BusinessDateValue(legacyText: "2026-10-15")
        let financeStore = FinanceStore()
        financeStore.setMaterialItems([
            MaterialItem(name: "铜线", quantity: NumericInputSupport.quantity("10"), unit: "盘", unitPrice: NumericInputSupport.money("100"), specification: "2.5", arrivalDate: day, projectId: projectID),
            MaterialItem(name: "铜线", quantity: NumericInputSupport.quantity("10"), unit: "盘", unitPrice: NumericInputSupport.money("150"), specification: "2.5", arrivalDate: day, projectId: projectID),
            MaterialItem(name: "水管", quantity: NumericInputSupport.quantity("10"), unit: "根", unitPrice: NumericInputSupport.money("150"), specification: "DN25", arrivalDate: day, projectId: projectID),
            MaterialItem(name: "水管", quantity: NumericInputSupport.quantity("10"), unit: "根", unitPrice: NumericInputSupport.money("100"), specification: "DN25", arrivalDate: day, projectId: projectID)
        ])

        let spikes = financeStore.materialPriceSpikeDetails(for: projectID)
        #expect(spikes.count == 1)
        #expect(spikes.first?.materialName == "铜线")
    }

    @Test func materialSheetInitialDraftSelectionLoadsFirstActiveDraftItems() {
        let project = Project(name: "工地A", location: "")
        let draftItem = MaterialSheetDraftItem(
            name: "BV2.5",
            unit: "m",
            quantity: NumericInputSupport.quantity("100"),
            unitPrice: NumericInputSupport.money("2.5")
        )
        let archived = MaterialSheetDraft(title: "已归档", projectId: project.id, isArchived: true, items: [], updatedAt: BusinessDateValue(legacyText: "2026-10-16"))
        let older = MaterialSheetDraft(title: "旧草稿", projectId: project.id, isArchived: false, items: [], updatedAt: BusinessDateValue(legacyText: "2026-10-14"))
        let newer = MaterialSheetDraft(title: "新草稿", projectId: project.id, isArchived: false, items: [draftItem], updatedAt: BusinessDateValue(legacyText: "2026-10-15"))

        let active = MaterialSheetLogicHelpers.activeDrafts(from: [archived, older, newer])
        let selectedID = MaterialSheetLogicHelpers.resolvedSelectedDraftID(currentSelectedDraftID: nil, activeDraftIDs: active.map(\.id))
        #expect(selectedID == newer.id)

        let selected = active.first { $0.id == selectedID }!
        let state = MaterialSheetLogicHelpers.draftEditorState(draft: selected, projects: [project])
        #expect(state.sheetItems.count == 1)
        #expect(state.sheetItems.first?.name == "BV2.5")
        #expect(state.exportProjectName == "工地A")
    }
}
