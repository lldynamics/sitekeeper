import Foundation
import Testing
@testable import sitekeeper

// The PNG and ZIP round trip runs in the iOS test target, with the real UIKit renderer.
extension LargeDataOptimizationTests {
    @Test func longNamesOnPageBoundaryLeaveRoomForSignatures() throws {
        let long = String(repeating: "材料明细及工程签名", count: 24)
        let rows = (1...49).map { MaterialSheetItem(name: "\($0)" + long, specification: long, unit: "m",
                                                    quantity: "2", unitPrice: "100", laborCost: "80") }
        let url = try MaterialSheetExportRenderer.writeImages(rows, options: .customer, project: long, preparer: long)
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try SimpleZipArchiveReader.read(Data(contentsOf: url))
        #expect(pages.count == 2)
        let heights = pages.map { $0.data[20..<24].reduce(0) { $0 * 256 + Int($1) } }
        #expect(heights[0] > 2 * 48 * 24)
        #expect(heights[1] > 2 * 24)
        #expect(heights[0] - heights[1] < 2 * 47 * 24)
    }

    @Test func longSheetProducesSeparateNumberedImagesWithoutOneHugeCanvas() throws {
        let rows = (1...97).map { MaterialSheetItem(name: "A\($0)", specification: "", unit: "m",
                                                    quantity: "2", unitPrice: "100", laborCost: "80") }
        #expect(MaterialSheetExportRenderer.imagePageCount(48) == 1)
        #expect(MaterialSheetExportRenderer.imagePageCount(49) == 2)
        #expect(MaterialSheetExportRenderer.generateImage(sheetItems: rows, options: .customer,
                                                        exportProjectName: "", exportPreparer: "") == nil)
        let url = try MaterialSheetExportRenderer.writeImages(rows, options: .customer, project: "Test", preparer: "")
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = try SimpleZipArchiveReader.read(Data(contentsOf: url))
        #expect(entries.map(\.path) == ["page-0001.png", "page-0002.png", "page-0003.png"])
        for entry in entries {
            #expect(entry.data.prefix(4) == Data([137, 80, 78, 71]))
            let height = entry.data[20..<24].reduce(0) { $0 * 256 + Int($1) }
            #expect(height > 0 && height <= 3200)
        }
    }
}

@MainActor
struct MaterialDomainLogicTests {
    @Test func copiesRequirePositiveQuantitiesAndPreserveSource() throws {
        let id = UUID()
        let item = MaterialSheetItem(name: "Beam", specification: "", unit: "m", quantity: "2", unitPrice: "4200",
                                     laborCost: "123", note: "draft", attachmentData: Data([1]))
        var bad = item
        for value in ["", "0", "-1", "abc"] {
            bad.quantity = value
            #expect(MaterialSheetLogicHelpers.materialListCopies([item, bad], projectID: id) == nil)
        }
        let copies = try #require(MaterialSheetLogicHelpers.materialListCopies([item], projectID: id))
        #expect(copies.count == 1 && copies[0].quantity == 2 && copies[0].projectId == id)
        #expect(copies[0].id != item.id && item.hasAttachment && item.note == "draft")
        #expect(!MaterialSheetLogicHelpers.materialItemAccessibilityLabel(item, isExpanded: false, masked: true).contains("4200"))
    }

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

extension MaterialDomainLogicTests {
    @Test func incrementalPriceGroupsMatchReplacementOnRenameAndReassignment() {
        let store = FinanceStore()
        let reference = FinanceStore()
        let a = UUID(), b = UUID()
        let date = BusinessDateValue(legacyText: "2026-10-26")
        var items = [MaterialItem]()
        func verify() {
            reference.setMaterialItems(items)
            #expect(reference.totalMaterialPriceSpikeCount == store.totalMaterialPriceSpikeCount)
            for id in [a, b] {
                #expect(reference.materialItems(for: id).map(\.id) == store.materialItems(for: id).map(\.id))
                #expect(reference.materialPriceSpikeCount(for: id) == store.materialPriceSpikeCount(for: id))
                #expect(reference.materialPriceSpikeDetails(for: id, includeIgnored: true).map(\.id)
                        == store.materialPriceSpikeDetails(for: id, includeIgnored: true).map(\.id))
            }
        }
        for i in 0..<12 {
            let item = MaterialItem(name: "砂", quantity: 1, unit: "吨", unitPrice: i % 3 == 1 ? 30 : 10,
                                    arrivalDate: date, projectId: i < 8 ? a : b)
            items.append(item)
            store.appendMaterialItem(item)
            verify()
        }
        for destination in [b, nil, a] {
            items[7].projectId = destination
            #expect(store.updateMaterialItem(items[7]))
            verify()
        }
        items[7].name = "水泥"
        #expect(store.updateMaterialItem(items[7]))
        verify()
    }
}

extension MaterialDomainLogicTests {
    @Test @MainActor func decimalPriceThresholdMatchesDisplayedWholePercent() {
        let finance = FinanceStore()
        let previous = finance.materialPriceSpikeThreshold
        defer { finance.setMaterialPriceSpikeThreshold(previous) }
        let project = UUID()
        finance.setMaterialPriceSpikeThreshold(0.1 + 0.2)
        func row(_ price: MoneyValue, _ date: String) -> MaterialItem {
            MaterialItem(name: "wire", quantity: 1, unit: "m", unitPrice: price,
                         arrivalDate: BusinessDateValue(legacyText: date), projectId: project)
        }
        finance.setMaterialItems([row(100, "2026-01-01"), row(130, "2026-01-02")])
        #expect(finance.materialPriceSpikeCount(for: project) == 1)
        finance.setMaterialItems([row(100, "2026-01-01"), row(NumericInputSupport.money("129.99"), "2026-01-02")])
        #expect(finance.materialPriceSpikeCount(for: project) == 0)
    }
}
