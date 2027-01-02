import Foundation
import PDFKit
import Testing
@testable import sitekeeper

@MainActor
struct PadWorkspaceStateTests {
    @Test func returningToTheSameProjectKeepsFiltersAndChangingSelectionDropsOnlyItsLocation() {
        let workspace = PadWorkspaceState()
        let first = UUID()
        let second = UUID()
        workspace.selectedProjectID = first
        workspace.projectFilters.searchText = "Tower"
        workspace.projectFilters.status = .active
        workspace.projectFilters.sort = .expectedEnd
        let location = PadWorkspaceState.ProjectLocation(mode: .assets, drawingFilter: .current)
        workspace.record(location, for: first)
        workspace.selectedProjectID = first
        workspace.reconcileProjects { $0 == first || $0 == second }
        #expect(workspace.projectLocation == location)
        workspace.selectedProjectID = second
        workspace.record(location, for: first)
        #expect(workspace.projectLocation == .init())
        #expect(workspace.projectFilters.searchText == "Tower")
        #expect(workspace.projectFilters.status == .active)
        #expect(workspace.projectFilters.sort == .expectedEnd)
        workspace.record(.init(mode: .finance, financeFilter: .unsettled), for: second)
        #expect(workspace.projectLocation.financeFilter == .unsettled)
        workspace.reconcileProjects { $0 == first }
        #expect(workspace.selectedProjectID == nil)
        #expect(workspace.projectLocation == .init())
    }

    @Test func dashboardScopeAndToolboxBelongOnlyToTheCurrentWorkspace() {
        let workspace = PadWorkspaceState()
        let projectID = UUID()
        workspace.dashboardSearch.projectID = projectID
        workspace.dashboardSearch.text = "Invoice"
        workspace.dashboardSearch.category = .financial
        workspace.toolbox.query = "dizhuan"
        workspace.toolbox.destination = .calculator(.tile)
        workspace.reconcileProjects { $0 == projectID }
        #expect(workspace.dashboardSearch.text == "Invoice")
        #expect(workspace.dashboardSearch.projectID == projectID)
        workspace.reconcileProjects { _ in false }
        #expect(workspace.dashboardSearch.projectID == nil)
        #expect(workspace.dashboardSearch.text.isEmpty)
        #expect(workspace.toolbox.destination == .calculator(.tile))
        #expect(workspace.toolbox.query == "dizhuan")
        let replacement = PadWorkspaceState()
        #expect(replacement.toolbox.destination == nil)
        #expect(replacement.toolbox.query.isEmpty)
        #expect(replacement.dashboardSearch.category == nil)
    }
}

@MainActor
@Suite(SharedSandbox())
struct ToolboxAuditRegressionTests {
    @Test func supplierAndBrandIdentitySurvivePriceUpdates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let first = entry(brand: "Alpha", supplier: "North", price: 11)
        store.upsertMaterialPriceEntry(first)
        store.upsertMaterialPriceEntry(entry(brand: "Beta", supplier: "North", price: 8))
        store.upsertMaterialPriceEntry(entry(brand: "Alpha", supplier: "South", price: 6))
        store.upsertMaterialPriceEntry(entry(brand: " alpha ", supplier: " north ", price: 14))
        #expect(store.materialPriceEntries.count == 3)
        let updated = try #require(store.materialPriceEntries.first { $0.id == first.id })
        #expect(updated.referencePrice == 14)
        let library = MaterialLibraryStore()
        library.setMaterialPriceEntries(store.materialPriceEntries.reversed().map { $0 })
        let key = MaterialIdentity.key(name: "Pipe", specification: "DN20", unit: "m")
        #expect(library.priceEntryByKey[key]?.referencePrice == 6)
        var item = MaterialSheetItem(name: "Pipe", specification: "DN20", unit: "m", quantity: "1", unitPrice: "")
        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: item, entries: store.materialPriceEntries) == "6")
        item.supplier = "North"
        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: item, entries: store.materialPriceEntries) == "8")
        try await store.flushSaveOrThrow()
    }

    private func entry(brand: String, supplier: String, price: MoneyValue) -> MaterialPriceEntry {
        MaterialPriceEntry(name: "Pipe", specification: "DN20", brand: brand, unit: "m", referencePrice: price, supplier: supplier)
    }

    @Test func comparisonSeparatesSpecsAndKeepsUnnamedPurchasesOutOfRankings() throws {
        let quotes = [entry(brand: "A", supplier: "North", price: 12), entry(brand: "A", supplier: " ", price: 10)]
        let purchase = MaterialItem(name: "Pipe", quantity: 1, unit: "m", unitPrice: 120, specification: "DN50", supplier: "East")
        let groups = MaterialPriceComparisonService.buildGroups(priceEntries: quotes, projectMaterials: [purchase], projects: [])
        #expect(groups.count == 2)
        let group = try #require(groups.first { $0.observations.count == 2 })
        #expect(group.minPrice == 10)
        #expect(group.maxPrice == 12)
        #expect(group.supplierRankings.map(\.supplierName) == ["North"])
        #expect(group.observations.contains { $0.supplierName.isEmpty })
        #expect(MaterialPriceComparisonService.buildGroups(
            priceEntries: quotes, projectMaterials: [purchase], projects: [], onlyMultiSupplier: true
        ).isEmpty)
    }

    @Test func invalidPackIdentifiersSchemaAndTitleAreRejected() throws {
        func pack(_ id: String, title: String = "Pipe") -> RemoteConstructionMethodPack {
            RemoteConstructionMethodPack(
                id: id, sourceSlug: "test", sourceURL: "/test", sourceVersion: "1", title: title,
                trade: "plumbing", versionName: "V1", publishStatus: "", tutorialBody: "", procedureSteps: [],
                qualityChecklist: [], safetyChecklist: [], relatedStandards: [], relatedTemplates: [], relatedArticles: [],
                tags: [], updatedAt: ""
            )
        }
        func payload(_ packs: [RemoteConstructionMethodPack], version: Int = 1) -> RemoteConstructionMethodPackPayload {
            RemoteConstructionMethodPackPayload(schemaVersion: version, generatedAt: "", count: packs.count, packs: packs)
        }
        for invalid in [payload([pack("")]), payload([pack("  ")]), payload([pack("x"), pack("x")]),
                        payload([pack("x", title: " ")]), payload([pack("x")], version: 2)] {
            #expect(throws: URLError.self) { try ConstructionMethodPackLimits.validate(invalid) }
        }
        let local = ConstructionMethod(title: "Pipe", trade: "plumbing")
        let remote = pack("x")
        try ConstructionMethodPackLimits.validate(payload([remote]))
        #expect(remote.existingMethod(in: [local]) == nil)
        #expect(pack("").existingMethod(in: [local]) == nil)
        let imported = remote.constructionMethod(existing: nil)
        #expect(remote.existingMethod(in: [local, imported])?.id == imported.id)
    }

    @Test func onlyWebLinksWithoutCredentialsRemainInteractive() {
        for raw in ["https:relative", "tel:123", "shortcuts://run", "https://name:pw@example.invalid/"] {
            #expect(ConstructionMethodLinks.webURL(raw) == nil)
        }
        let text = ConstructionMethodLinks.rendered("[normal](https://example.invalid/ok) [call](tel:123)")
        let links = text.runs.compactMap { $0[AttributeScopes.FoundationAttributes.LinkAttribute.self]?.absoluteString }
        #expect(links == ["https://example.invalid/ok"])
    }

    @Test func restoredDraftCleansOnlyFilesOwnedByTheSession() throws {
        let old = QuickNoteAttachment(kind: .photo, fileName: "old.jpg")
        let added = QuickNoteAttachment(kind: .photo, fileName: "new.jpg")
        let method = ConstructionMethod(tutorialAttachments: [old])
        var draft = ConstructionMethodEditDraft(
            title: "Pipe", trade: "", versionName: "", publishStatus: .draft, tutorialBody: "",
            tutorialAttachments: [old, added], procedureSteps: [], qualityChecklist: [], safetyChecklist: [], updatedAt: 0
        )
        #expect(draft.addedFileNames(relativeTo: method) == ["new.jpg"])
        draft.sessionAddedFileNames = ["old.jpg", "new.jpg", "unrelated.jpg"]
        let data = try JSONEncoder().encode(draft)
        let decoded = try JSONDecoder().decode(ConstructionMethodEditDraft.self, from: data)
        #expect(decoded.addedFileNames(relativeTo: method) == ["new.jpg"])
    }

    @Test func csvPreservesInchSymbolsQuotedFieldsAndWindowsNewlines() {
        let source = "name,qty,price\r\n4\" Pipe,2,14\r\n\"valve, 2\"\"\",3,8\r\n"
        let preview = QuotationSpreadsheetImporter.parse(source)
        #expect(preview.validRows.map(\.name) == ["4\" Pipe", "valve, 2\""])
        #expect(preview.validRows.map(\.unitPrice) == [14, 8])
        #expect(QuotationSpreadsheetImporter.parse("name,qty\n\"unclosed,5").error != nil)
    }

    @Test func csvFileAndPasteAreBothBounded() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = "name,qty\nPipe,1"
        try Data(sample.utf8).write(to: file)
        #expect(try QuotationSpreadsheetImporter.readText(from: file) == sample)
        let oversized = String(repeating: "x", count: QuotationSpreadsheetImporter.maximumBytes + 1)
        try Data(oversized.utf8).write(to: file)
        #expect(throws: CocoaError.self) { try QuotationSpreadsheetImporter.readText(from: file) }
        #expect(QuotationSpreadsheetImporter.parse(oversized).error != nil)
        #expect(QuotationSpreadsheetImporter.parse(String(repeating: ",", count: 129)).error != nil)
        #expect(QuotationSpreadsheetImporter.parse(String(repeating: "a\n", count: 10_002)).error != nil)
    }

    @Test func hiddenPresetDoesNotHideCustomMaterialWithSameName() {
        let preset = CommonMaterial(name: "Wire", specification: "4", unit: "m", category: .wire)
        let custom = UserMaterial(name: "Wire", specification: "4", unit: "m", category: "Custom power")
        for key in [MaterialLibraryLogicHelpers.materialKey(preset), MaterialLibraryLogicHelpers.legacyMaterialKey(preset)] {
            let rows = MaterialSheetSuggestion.matches("Wire", custom: [custom], presets: [preset], hiddenPresetKeys: [key])
            #expect(rows.map(\.id) == [custom.id.uuidString])
            #expect(rows.map(\.source) == ["Custom power"])
        }
    }

    @Test func invalidReferencePriceCannotEnterDraft() {
        let row = PendingMaterialAppendContext(name: "Pipe", specification: "", unit: "m", key: "p",
                                              defaultBrand: "", defaultSupplier: "", defaultUnitPrice: "-5")
        let result = MaterialLibraryLogicHelpers.computeAppendComputation(
            contexts: [row], quantityText: "1", noteText: "", targetMode: .create, targetDraftID: nil,
            targetProjectID: nil, draftTitleInput: "", drafts: [], projects: [], now: .now(), unitPriceResolver: { $0.defaultUnitPrice }
        )
        if case .success = result { Issue.record("Invalid price was saved") }
    }

    @Test func materialSearchPreservesSourceAfterEditingAndRestoring() throws {
        let preset = CommonMaterial(name: "Pipe", specification: "DN20", unit: "m", category: .waterPipe)
        let custom = UserMaterial(name: preset.name, specification: preset.specification, unit: preset.unit, category: "Local")
        let matches = MaterialSheetSuggestion.matches("Pipe", custom: [custom], presets: [preset], hiddenPresetKeys: [])
        var quote = entry(brand: "Alpha", supplier: "North", price: 14)
        quote.category = "Stock"
        var items = matches.map(MaterialSheetItem.init(suggestion:))
        items.append(MaterialSheetItem(priceEntry: quote))
        items[items.count - 1].quantity = "3"
        let draft = MaterialSheetDraft()
        let saved = try #require(MaterialSheetLogicHelpers.persistingDrafts(
            selectedDraftID: draft.id, drafts: [draft], sheetItems: items,
            exportProjectName: "", exportPreparer: "", exportDate: "2026-10-01", now: .now()
        )?.first)
        let decoded = try JSONDecoder().decode(MaterialSheetDraft.self, from: JSONEncoder().encode(saved))
        let restored = MaterialSheetLogicHelpers.draftEditorState(draft: decoded, projects: []).sheetItems
        #expect(restored == items)
        #expect(restored.contains { $0.source?.customID == custom.id && $0.source?.category == "Local" })
        #expect(restored.contains { $0.source?.presetID == preset.id && $0.source?.category == preset.category.rawValue })
        let priced = try #require(restored.first { $0.source?.priceEntryID == quote.id })
        #expect(priced.brand == "Alpha" && priced.supplier == "North" && priced.source?.category == "Stock")
        let other = entry(brand: "Beta", supplier: "North", price: 2)
        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: priced, entries: [other]) == nil)
        #expect(MaterialSheetLogicHelpers.suggestedUnitPrice(for: priced, entries: [other, quote]) == "14")
        let copy = try #require(MaterialSheetLogicHelpers.materialListCopies([priced], projectID: nil)?.first)
        #expect(copy.brand == "Alpha" && copy.supplier == "North" && copy.quantity.wireText == "3")
    }

    @Test func batchAndRecentMaterialsDistinguishPresetAndCustomSources() throws {
        typealias Library = MaterialLibraryLogicHelpers
        let preset = CommonMaterial(name: "Pipe", specification: "DN20", unit: "m", category: .waterPipe)
        let custom = UserMaterial(name: preset.name, specification: preset.specification, unit: preset.unit, category: "Local")
        let price = entry(brand: "Alpha", supplier: "North", price: 14)
        let a = PendingMaterialAppendContext(preset, price: price)
        let b = PendingMaterialAppendContext(custom, price: price)
        let both = Library.toggledBatchSelection(selectedByKey: [a.key: a], context: b)
        #expect(both.count == 2)
        let recent = Library.recentMaterials(keys: [b.key, a.key, Library.materialKey(preset)], presets: [preset], userMaterials: [custom])
        #expect(recent.map(\.key) == [b.key, a.key])
        let result = Library.computeAppendComputation(
            contexts: [a, b], quantityText: "1", noteText: "", targetMode: .create, targetDraftID: nil,
            targetProjectID: nil, draftTitleInput: "", drafts: [], projects: [], now: .now(), unitPriceResolver: { $0.defaultUnitPrice }
        )
        guard case .success(let output) = result else {
            Issue.record("Expected both library sources in the draft")
            return
        }
        let draft = try #require(output.drafts.first)
        #expect(Set(draft.items.map(\.id)).count == 2)
        #expect(draft.items.first?.source?.presetID == preset.id)
        #expect(draft.items.last?.source?.customID == custom.id)
        #expect(draft.items.allSatisfy { $0.source?.priceEntryID == price.id && $0.brand == "Alpha" && $0.supplier == "North" })
    }

    @Test func legacyRowsRemainUnlinkedAndPartialBackupsExcludePrivateSourceIDs() throws {
        let old = try JSONDecoder().decode(MaterialSheetDraftItem.self, from: Data(#"{"name":"Old","supplier":"North"}"#.utf8))
        let manual = MaterialSheetItem(draftItem: old).draftItem
        #expect(manual.source == nil && manual.brand == nil && manual.supplier == "North")
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manual))
        let json = try #require(encoded as? [String: Any])
        #expect(json["source"] == nil && json["brand"] == nil)
        let project = Project(name: "Site", location: "")
        let price = entry(brand: "Alpha", supplier: "North", price: 14)
        let custom = UserMaterial(name: price.name, specification: price.specification, unit: price.unit, category: "Local")
        var row = MaterialSheetItem(priceEntry: price).draftItem
        row.source = .custom(custom, price: price)
        let full = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [project], dailyLogs: [], historyRecords: [],
            templates: [], materialPriceEntries: [price], materialSheetDrafts: [MaterialSheetDraft(projectId: project.id, items: [row])],
            userMaterials: [custom]
        )
        let roundTrip = try JSONDecoder().decode(BackupSnapshot.self, from: JSONEncoder().encode(full))
        #expect(roundTrip.schemaVersion == full.schemaVersion)
        #expect(roundTrip.materialSheetDrafts.first?.items.first?.source == row.source)
        let handoff = try #require(ProjectHandoffPackageService.makeProjectSnapshot(projectID: project.id, from: full))
        for partial in [handoff, full.applyingCloudBackupContentOptions(.init(includeKnowledgeBase: false))] {
            let item = try #require(partial.materialSheetDrafts.first?.items.first)
            #expect(item.source?.customID == nil && item.source?.priceEntryID == nil)
            #expect(item.source?.category == "Local" && item.brand == "Alpha" && item.supplier == "North")
        }
    }

    @Test func finalMaterialPageKeepsTotalsAndSignatureAboveFooter() throws {
        let items = (1...23).map { MaterialSheetItem(name: "Pipe \($0)", specification: "", unit: "m", quantity: "1", unitPrice: "12", laborCost: "3") }
        let pdf = MaterialSheetExportRenderer.generatePDF(sheetItems: items, options: .internalCosts, exportProjectName: "Project", exportPreparer: "QA")
        let document = try #require(PDFDocument(data: pdf))
        #expect(document.pageCount >= 2)
        let last = try #require(document.page(at: document.pageCount - 1))
        let text = try #require(last.string)
        #expect(text.contains("Pipe 23"))
        #expect(text.contains(MaterialSheetExportRenderer.text("materialSheet.export.signatureArea")))
    }
}
