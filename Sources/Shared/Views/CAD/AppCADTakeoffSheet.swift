import SwiftUI

struct AppCADTakeoffSheet: View {
    @Environment(\.dismiss) var dismiss
    @Environment(DataStore.self) private var store: DataStore?
    let drawingName: String
    let activeLayoutName: String
    let defaultProjectID: UUID?
    let calibrationFactor: Double
    let isDarkBackground: Bool
    let drawingID: UUID?
    let warning: String?
    let report: CADTakeoffReport
    var referenceLayout: CADLayoutSnapshot?
    var referenceLayers: Set<UInt16> = []
    @State private var referenceData: Data?
    let onFadeFocusLayer: (UInt16) -> Void
    let onHighlightBlock: (String?) -> Void

    enum SortMode: String, CaseIterable {
        case quantity, entities, name

        var title: String {
            switch self {
            case .quantity: return AppLocalization.string("按工程量")
            case .entities: return AppLocalization.string("按图元数")
            case .name: return AppLocalization.string("按名称")
            }
        }
    }

    @State var searchText = ""
    @State var selectedMetric: CADTakeoffMetric = .length
    @State var includeBothMetrics = false
    @State var sortMode: SortMode = .quantity
    @State var selectedLayerIDs: Set<UInt16> = []
    @State var selectedBlockNames: Set<String> = []
    @State private var showProjectPicker = false
    @State private var exportNotice: String?
    @State private var exportedCSVURL: URL?

    var filteredLayers: [CADLayerTakeoffSummary] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty
            ? report.layerSummaries
            : report.layerSummaries.filter { $0.layerName.localizedCaseInsensitiveContains(trimmed) }
        switch sortMode {
        case .quantity:
            return base.sorted { $0.quantity(for: selectedMetric) > $1.quantity(for: selectedMetric) }
        case .entities:
            return base.sorted { $0.entityCount > $1.entityCount }
        case .name:
            return base.sorted { $0.layerName.localizedStandardCompare($1.layerName) == .orderedAscending }
        }
    }

    func isEligible(_ row: CADLayerTakeoffSummary) -> Bool {
        if includeBothMetrics {
            return row.totalLengthMeters > 1e-4 || row.totalAreaSquareMeters > 1e-4
        }
        return row.quantity(for: selectedMetric) > 1e-4
    }

    var eligibleFilteredIDs: Set<UInt16> {
        Set(filteredLayers.filter { isEligible($0) }.map(\.id))
    }

    private var selectedLayerItems: [CADLayerTakeoffSummary] {
        report.layerSummaries.filter { selectedLayerIDs.contains($0.id) && isEligible($0) }
    }

    private var selectedBlockItems: [CADBlockSummaryGroup] {
        report.blockSummaries.filter { selectedBlockNames.contains($0.name) }
    }

    private var hasSelectedImports: Bool {
        !selectedLayerItems.isEmpty || !selectedBlockItems.isEmpty
    }

    private var procurementRequirements: [CADRequirement] {
        var reqs: [CADRequirement] = []
        for row in selectedLayerItems {
            if includeBothMetrics {
                let both = row.totalLengthMeters > 1e-4 && row.totalAreaSquareMeters > 1e-4
                if row.totalLengthMeters > 1e-4 {
                    reqs.append(CADRequirement(
                        id: "length/" + row.layerName,
                        title: row.layerName,
                        amount: NumericInputSupport.quantity(String(format: "%.6f", row.totalLengthMeters)),
                        unit: CADTakeoffMetric.length.unitSymbol
                    ))
                }
                if row.totalAreaSquareMeters > 1e-4 {
                    reqs.append(CADRequirement(
                        id: "area/" + row.layerName,
                        title: both ? row.layerName + "（面积）" : row.layerName,
                        amount: NumericInputSupport.quantity(String(format: "%.6f", row.totalAreaSquareMeters)),
                        unit: CADTakeoffMetric.area.unitSymbol
                    ))
                }
            } else {
                reqs.append(CADRequirement(
                    id: selectedMetric.rawValue + "/" + row.layerName,
                    title: row.layerName,
                    amount: NumericInputSupport.quantity(String(format: "%.6f", row.quantity(for: selectedMetric))),
                    unit: selectedMetric.unitSymbol
                ))
            }
        }
        reqs.append(contentsOf: selectedBlockItems.map(CADRequirement.block))
        return reqs
    }

    var body: some View {
        NavigationStack {
            List {
                if let exportNotice {
                    Section {
                        Label(exportNotice, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.appSuccess)
                    }
                }
                if let warning { Text(warning).foregroundStyle(Color.appWarning) }
                overviewSection
                if let drawingID, warning == nil {
                    CADProcurementLink(drawingID: drawingID, layout: activeLayoutName, inputs: procurementRequirements)
                }
                layerListSection
                blockSummarySection
            }
            .padReview(AppLocalization.string("cad_takeoff_title"), referenceTitle: AppLocalization.string("review.plot")) {
                Group {
                    if let referenceData { ReviewPDFDataView(data: referenceData) } else { ProgressView() }
                }
                .task(id: referenceLayout?.id) {
                    guard let layout = referenceLayout else { return }
                    let options = AppCADVectorPDFExporter.Options(drawingTitle: drawingName, visibleLayers: referenceLayers)
                    let data = await Task.detached(priority: .utility) {
                        AppCADVectorPDFExporter.buildPDF(layout: layout, options: options)
                    }.cancellationLinkedValue
                    if !Task.isCancelled { referenceData = data }
                }
            }
            .searchable(text: $searchText, prompt: AppLocalization.string("cad_preview_layers_search"))
            .navigationTitle(AppLocalization.string("cad_takeoff_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let csvURL = exportedCSVURL {
                        ShareLink(item: csvURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(AppLocalization.string("cad_takeoff_export_csv"))
                    }
                    if warning == nil && store != nil && !report.layerSummaries.isEmpty {
                        Button(AppLocalization.string("cad_block_import_material")) {
                            triggerImportToMaterialSheet()
                        }
                        .disabled(store?.canEditBusinessData != true || !hasSelectedImports)
                    }
                }
            }
            .confirmationDialog(
                AppLocalization.string("cad_block_pick_project"),
                isPresented: $showProjectPicker,
                titleVisibility: .visible
            ) {
                if let store {
                    ForEach(store.projects) { project in
                        Button(project.name) {
                            commitImport(to: project, store: store)
                        }
                    }
                }
                Button(AppLocalization.string("取消"), role: .cancel) {}
            }
            .onAppear { prepareCSVExport() }
            .onDisappear { cleanupCSVExport() }
        }
        .reviewSheetSizing()
    }
}

private extension AppCADTakeoffSheet {
    private func prepareCSVExport() {
        guard warning == nil, !report.isEmpty else { return }
        let csv = CADTakeoffBuilder.buildCSV(
            report: report,
            drawingName: drawingName,
            layoutName: activeLayoutName,
            calibrationFactor: calibrationFactor
        )
        let safeStem = CADTakeoffBuilder.sanitizedExportFileStem(drawingName)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeStem)-takeoff-\(UUID().uuidString.prefix(6)).csv")
        if (try? csv.data(using: .utf8)?.write(to: url, options: .atomic)) != nil {
            _ = BackupArchiveSecurity.applyDataProtection(to: url)
            exportedCSVURL = url
        }
    }

    private func cleanupCSVExport() {
        guard let url = exportedCSVURL else { return }
        exportedCSVURL = nil
        _ = try? FileOps.removeIfExists(
            at: url,
            context: .init(
                event: "cad.takeoff_csv.cleanup_temp",
                category: .fileStorage,
                source: "AppCADTakeoffSheet"
            )
        )
    }

    private func triggerImportToMaterialSheet() {
        guard let store, hasSelectedImports else { return }
        if let targetID = defaultProjectID,
           let project = store.projects.first(where: { $0.id == targetID }) {
            commitImport(to: project, store: store)
            return
        }
        if store.projects.count == 1, let only = store.projects.first {
            commitImport(to: only, store: store)
            return
        }
        if store.projects.isEmpty {
            commitStandaloneDraft(store: store)
            return
        }
        showProjectPicker = true
    }

    private func commitImport(to project: Project, store: DataStore) {
        guard store.canEditBusinessData else { return }
        let now = Formatters.now()
        let items = makeDraftItems()
        let title = String(format: AppLocalization.string("cad_takeoff_material_draft_title"), drawingName)
        store.insertMaterialSheetDraftAtTop(MaterialSheetDraft(
            title: title,
            projectId: project.id,
            exportProjectName: project.name,
            items: items,
            createdAt: BusinessDateValue(legacyText: now),
            updatedAt: BusinessDateValue(legacyText: now)
        ))
        store.scheduleSave()
        AppHaptics.success()
        exportNotice = String(
            format: AppLocalization.string("cad_takeoff_success"),
            Int64(items.count),
            project.name
        )
        selectedLayerIDs.removeAll()
        selectedBlockNames.removeAll()
    }

    private func commitStandaloneDraft(store: DataStore) {
        guard store.canEditBusinessData else { return }
        let now = Formatters.now()
        let items = makeDraftItems()
        let title = String(format: AppLocalization.string("cad_takeoff_material_draft_title"), drawingName)
        store.insertMaterialSheetDraftAtTop(MaterialSheetDraft(
            title: title,
            projectId: nil,
            exportProjectName: "",
            items: items,
            createdAt: BusinessDateValue(legacyText: now),
            updatedAt: BusinessDateValue(legacyText: now)
        ))
        store.scheduleSave()
        AppHaptics.success()
        exportNotice = String(
            format: AppLocalization.string("cad_block_import_success_standalone"),
            Int64(items.count)
        )
        selectedLayerIDs.removeAll()
        selectedBlockNames.removeAll()
    }

    private func makeDraftItems() -> [MaterialSheetDraftItem] {
        let note = String(format: AppLocalization.string("cad_takeoff_note"), drawingName, activeLayoutName)
        var items: [MaterialSheetDraftItem] = []
        for row in selectedLayerItems {
            if includeBothMetrics {
                let both = row.totalLengthMeters > 1e-4 && row.totalAreaSquareMeters > 1e-4
                if row.totalLengthMeters > 1e-4 {
                    items.append(MaterialSheetDraftItem(
                        name: row.layerName,
                        unit: CADTakeoffMetric.length.unitSymbol,
                        quantity: NumericInputSupport.quantity(String(format: "%.6f", row.totalLengthMeters)),
                        note: note
                    ))
                }
                if row.totalAreaSquareMeters > 1e-4 {
                    items.append(MaterialSheetDraftItem(
                        name: both ? row.layerName + "（面积）" : row.layerName,
                        unit: CADTakeoffMetric.area.unitSymbol,
                        quantity: NumericInputSupport.quantity(String(format: "%.6f", row.totalAreaSquareMeters)),
                        note: note
                    ))
                }
            } else {
                let qtyText = String(format: "%.6f", row.quantity(for: selectedMetric))
                items.append(MaterialSheetDraftItem(
                    name: row.layerName,
                    unit: selectedMetric.unitSymbol,
                    quantity: NumericInputSupport.quantity(qtyText),
                    note: note
                ))
            }
        }
        let blockUnit = AppLocalization.string("cad_block_default_unit")
        for block in selectedBlockItems {
            items.append(MaterialSheetDraftItem(
                name: block.name,
                unit: blockUnit,
                quantity: NumericInputSupport.quantity("\(block.count)"),
                note: note
            ))
        }
        return items
    }
}
