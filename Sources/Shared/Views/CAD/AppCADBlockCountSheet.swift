import SwiftUI

struct AppCADBlockCountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store: DataStore?
    let drawingName: String
    let activeLayoutName: String
    let defaultProjectID: UUID?
    let drawingID: UUID?
    let polygon: [SIMD2<Double>]
    @State private var withinZone = false
    let canImport: Bool
    let summaries: [CADBlockSummaryGroup]
    let highlightedBlockName: String?
    let onHighlightBlock: (String?) -> Void

    @State private var searchText = ""
    @State private var selectedBlockIDs: Set<String> = []
    @State private var selectedProjectID: UUID?
    @State private var showProjectPicker = false
    @State private var exportNotice: String?

    private var scoped: [CADBlockSummaryGroup] {
        guard withinZone else { return summaries }
        return summaries.compactMap { g in
            let items = g.items.filter { CADRoom.contains($0.worldPoint, polygon: polygon) }
            return items.isEmpty ? nil : CADBlockSummaryGroup(id: g.id, name: g.name, items: items)
        }
    }

    private var filteredSummaries: [CADBlockSummaryGroup] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scoped }
        return scoped.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    private var totalInstances: Int {
        filteredSummaries.reduce(0) { $0 + $1.count }
    }

    private var selectedGroups: [CADBlockSummaryGroup] {
        scoped.filter { selectedBlockIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if polygon.count >= 3 {
                    Toggle(AppLocalization.string("cad_zone_only"), isOn: $withinZone)
                        .onChange(of: withinZone) { _, _ in selectedBlockIDs = [] }
                }
                if let drawingID, canImport {
                    CADProcurementLink(drawingID: drawingID, layout: activeLayoutName, inputs: selectedGroups.map(CADRequirement.block))
                }
                if !canImport { Text(AppLocalization.string("cad_scope_partial")).foregroundStyle(.orange) }
                if let exportNotice {
                    Section {
                        Label(exportNotice, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.appSuccess)
                    }
                }
                Section {
                    HStack {
                        Text(String(
                            format: AppLocalization.string("cad_block_count_overview"),
                            Int64(filteredSummaries.count),
                            Int64(totalInstances)
                        ))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        Spacer()
                        if highlightedBlockName != nil {
                            Button(AppLocalization.string("cad_block_clear_highlight")) {
                                onHighlightBlock(nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                if filteredSummaries.isEmpty {
                    ContentUnavailableView(
                        AppLocalization.string("cad_block_count_empty"),
                        systemImage: "square.grid.2x2"
                    )
                } else {
                    Section {
                        ForEach(filteredSummaries) { group in
                            blockRow(group)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: AppLocalization.string("cad_block_search_placeholder"))
            .navigationTitle(AppLocalization.string("cad_block_count_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
                if canImport && store != nil && !summaries.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(AppLocalization.string("cad_block_import_material")) {
                            triggerImportToMaterialSheet()
                        }
                        .disabled(store?.canEditBusinessData != true || selectedGroups.isEmpty)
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
            .onAppear {
                selectedProjectID = defaultProjectID
            }
        }
    }

    private func blockRow(_ group: CADBlockSummaryGroup) -> some View {
        let isSelected = selectedBlockIDs.contains(group.id)
        let isHighlighted = highlightedBlockName?.uppercased() == group.id
        return HStack(spacing: 10) {
            Button {
                if isSelected {
                    selectedBlockIDs.remove(group.id)
                } else {
                    selectedBlockIDs.insert(group.id)
                }
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.appPrimaryAction : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(String(format: AppLocalization.string("cad_block_instance_count"), Int64(group.count)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                onHighlightBlock(group.name)
                dismiss()
            } label: {
                Label(
                    AppLocalization.string(isHighlighted ? "cad_block_highlighted" : "cad_block_locate"),
                    systemImage: "scope"
                )
                .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(isHighlighted ? Color.appSuccess : Color.appPrimaryAction)
        }
    }

    private func triggerImportToMaterialSheet() {
        guard let store, !selectedGroups.isEmpty else { return }
        if let targetID = selectedProjectID ?? defaultProjectID,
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
        let draftItems = makeDraftItems()
        let title = String(format: AppLocalization.string("cad_block_material_draft_title"), drawingName)
        store.insertMaterialSheetDraftAtTop(MaterialSheetDraft(
            title: title,
            projectId: project.id,
            exportProjectName: project.name,
            items: draftItems,
            createdAt: BusinessDateValue(legacyText: now),
            updatedAt: BusinessDateValue(legacyText: now)
        ))
        store.scheduleSave()
        AppHaptics.success()
        exportNotice = String(
            format: AppLocalization.string("cad_block_import_success"),
            Int64(draftItems.count),
            project.name
        )
        selectedBlockIDs.removeAll()
    }

    private func commitStandaloneDraft(store: DataStore) {
        guard store.canEditBusinessData else { return }
        let now = Formatters.now()
        let draftItems = makeDraftItems()
        let title = String(format: AppLocalization.string("cad_block_material_draft_title"), drawingName)
        store.insertMaterialSheetDraftAtTop(MaterialSheetDraft(
            title: title,
            projectId: nil,
            exportProjectName: "",
            items: draftItems,
            createdAt: BusinessDateValue(legacyText: now),
            updatedAt: BusinessDateValue(legacyText: now)
        ))
        store.scheduleSave()
        AppHaptics.success()
        exportNotice = String(
            format: AppLocalization.string("cad_block_import_success_standalone"),
            Int64(draftItems.count)
        )
        selectedBlockIDs.removeAll()
    }

    private func makeDraftItems() -> [MaterialSheetDraftItem] {
        let unitLabel = AppLocalization.string("cad_block_default_unit")
        let sourceNote = String(
            format: AppLocalization.string("cad_block_material_note"),
            drawingName,
            activeLayoutName
        )
        return selectedGroups.map { group in
            MaterialSheetDraftItem(
                name: group.name,
                unit: unitLabel,
                quantity: NumericInputSupport.quantity("\(group.count)"),
                note: sourceNote
            )
        }
    }
}
