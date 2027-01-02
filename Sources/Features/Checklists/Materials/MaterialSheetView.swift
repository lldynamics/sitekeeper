import SwiftUI
import PhotosUI

// MARK: - Material Sheet View

struct MaterialSheetView: View {
    @Environment(DataStore.self) var store
    @State var sheetItems: [MaterialSheetItem] = []
    @State var selectedDraftID: UUID?
    @State var loadedDraftID: UUID?
    @State var isApplyingDraftState = false
    @State var showCreateDraftSheet = false
    @State var showRenameDraftSheet = false
    @State var draftTitleInput = ""
    @State var renameDraftTitleInput = ""
    @State var draftProjectIdInput: UUID?
    @State var searchText = ""
    @State private var showClearConfirm = false
    @State private var showCopyConfirm = false
    @State private var isCopying = false
    @State var pendingDeleteSheetItemIDs: Set<UUID> = []
    @State var showDeleteItemConfirm = false
    @State var exportFileURL: URL?
    @State var showExporter = false
    @State var showExportChoice = false
    @State var isExporting = false
    @State var exportTask: Task<Void, Never>?
    @State var exportOptions = MaterialSheetExportOptions()
    @State var rowPhotoSelections: [UUID: [PhotosPickerItem]] = [:]
    @State var itemExpanded: Set<UUID> = []
    @State var exportProjectName = ""
    @State var exportPreparer = ""
    @State var operationNotice: OperationToastNotice?
    @State var undoableDeletion = UndoableDeletionCoordinator()
    @FocusState var isMaterialSearchFocused: Bool

    init(initialDraftID: UUID? = nil) {
        _selectedDraftID = State(initialValue: initialDraftID)
    }

    var activeMaterialSheetDrafts: [MaterialSheetDraft] {
        MaterialSheetLogicHelpers.activeDrafts(from: store.materialSheetDrafts)
    }

    var activeMaterialSheetDraftIDs: [UUID] {
        activeMaterialSheetDrafts.map(\.id)
    }

    var selectedDraft: MaterialSheetDraft? {
        MaterialSheetLogicHelpers.selectedDraft(
            selectedDraftID: selectedDraftID,
            activeDrafts: activeMaterialSheetDrafts
        )
    }

    var priceSuggestions: [MaterialPriceEntry] {
        MaterialSheetLogicHelpers.priceSuggestions(
            keyword: searchText,
            entries: store.materialPriceEntries
        )
    }
    var librarySuggestions: [MaterialSheetSuggestion] {
        MaterialSheetSuggestion.matches(
            searchText, custom: store.userMaterials, presets: MaterialLibrary.all, hiddenPresetKeys: store.hiddenPresetKeys
        )
    }

    var hasSearchResults: Bool { !priceSuggestions.isEmpty || !librarySuggestions.isEmpty }

    private var totals: MaterialSheetTotals {
        MaterialSheetLogicHelpers.totals(for: sheetItems)
    }

    private var totalEstimateValue: MoneyValue {
        totals.estimate
    }
    private var totalLaborValue: MoneyValue {
        totals.labor
    }
    private var totalEstimateText: String {
        totals.estimateText
    }
    private var totalLaborText: String {
        totals.laborText
    }
    private var grandTotalText: String {
        totals.grandText
    }
    private var exportDateLabelText: String {
        let localizedTemplate = AppLocalization.string("导出日期: %@")
        let dateText = Formatters.date.string(from: Date())
        return String(format: localizedTemplate, dateText)
    }

    var body: some View {
        AppReviewWorkspace(primaryTitle: AppLocalization.string("编辑材料"), secondaryTitle: AppLocalization.string("核对明细")) {
            materialSheetList
        } secondary: {
            MaterialSheetReviewView(items: sheetItems)
        }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !sheetItems.isEmpty {
                    MaterialSheetReviewTotal(items: sheetItems)
                }
            }
            .navigationTitle(AppLocalization.string("材料单"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                materialSheetToolbar
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar {
                    AppKeyboard.dismiss()
                }
            }
            .alert(AppLocalization.string("复制到材料清单？"), isPresented: $showCopyConfirm) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("保存到材料清单"), action: copyToMaterialList)
            } message: {
                Text(AppLocalization.string("复制名称、规格、数量、单位、单价、供应商和项目。人工费、使用部位、备注和照片只保留在原单。重复复制会新增记录。"))
            }
            .materialSheetPresentations(
                showExportChoice: $showExportChoice,
                exportFileURL: $exportFileURL,
                showExporter: $showExporter,
                onCleanupExportFile: cleanupExportFileIfNeeded,
                showCreateDraftSheet: $showCreateDraftSheet,
                draftTitleInput: $draftTitleInput,
                draftProjectIdInput: $draftProjectIdInput,
                projects: store.projects,
                onCreateDraft: { title, projectId in
                    createDraftAndSelect(title: title, projectId: projectId)
                },
                showRenameDraftSheet: $showRenameDraftSheet,
                renameDraftTitleInput: $renameDraftTitleInput,
                onRenameDraft: { title in
                    renameSelectedDraft(to: title)
                },
                showClearConfirm: $showClearConfirm,
                sheetItemCount: sheetItems.count,
                onConfirmClear: {
                    clearCurrentSheetItemsWithUndo()
                },
                showDeleteItemConfirm: $showDeleteItemConfirm,
                pendingDeleteItemCount: pendingDeleteSheetItemIDs.count,
                onConfirmDeleteItems: confirmDeleteSheetItems,
                onCancelDeleteItems: {
                    pendingDeleteSheetItemIDs.removeAll()
                }
            )
            .onAppear {
                ensureDraftSelection()
            }
            .onChange(of: activeMaterialSheetDraftIDs) { _, _ in
                ensureDraftSelection()
            }
            .onChange(of: selectedDraftID) { _, _ in
                loadSelectedDraftIntoEditor()
            }
            .onChange(of: sheetItems) { _, _ in
                persistCurrentDraft()
            }
            .onChange(of: exportProjectName) { _, _ in
                persistCurrentDraft()
            }
            .onChange(of: exportPreparer) { _, _ in
                persistCurrentDraft()
            }
            .operationToast(notice: $operationNotice)
            .onDisappear {
                exportTask?.cancel()
                undoableDeletion.flushPendingCommit()
            }
    }
}

extension MaterialSheetView {
    @ToolbarContentBuilder
    private var materialSheetToolbar: some ToolbarContent {
        if !sheetItems.isEmpty {
            ToolbarItem(id: "material-sheet-more", placement: .topBarTrailing) {
                materialSheetMoreMenu
                    .accessibilityIdentifier("material-sheet-more-menu")
            }
        }
        ToolbarItem(id: "material-sheet-create", placement: .topBarTrailing) {
            Button {
                prepareCreateDraftSheet()
            } label: {
                Label(AppLocalization.string("新建材料单"), systemImage: "plus")
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel(AppLocalization.string("新建材料单"))
            .accessibilityIdentifier("material-sheet-create")
        }
    }

    private var materialSheetList: some View {
        List {
            AnyView(materialSheetDraftSelector)
            archivedDraftMenu
            AnyView(materialSheetSearch)
            AnyView(currentMaterialSection).disabled(!store.canEditBusinessData)
            if !sheetItems.isEmpty {
                AnyView(exportHeaderSection).disabled(!store.canEditBusinessData)
            }
            if !sheetItems.isEmpty {
                AnyView(exportColumnToggleSection)
            }
            if totalEstimateValue.isPositive || totalLaborValue.isPositive {
                AnyView(summarySection)
            }
        }
    }

    private var materialSheetDraftSelector: some View {
        MaterialSheetDraftSelectorSection(
            activeDrafts: activeMaterialSheetDrafts,
            selectedDraftID: $selectedDraftID,
            selectedDraft: selectedDraft,
            draftDisplayName: { draft in
                draftDisplayName(draft)
            },
            projectName: { projectId in
                projectName(for: projectId)
            },
            onCreateDraft: {
                prepareCreateDraftSheet()
            },
            onFocusMaterialSearch: {
                focusMaterialSearch()
            },
            onPrepareRenameDraft: {
                prepareRenameDraftSheet()
            },
            onArchiveSelectedDraft: {
                archiveSelectedDraft()
            }
        )
    }

    private var materialSheetSearch: some View {
        MaterialSheetSearchSection(
            searchText: $searchText,
            isMaterialSearchFocused: $isMaterialSearchFocused,
            hasSearchResults: hasSearchResults,
            priceSuggestions: priceSuggestions,
            librarySuggestions: librarySuggestions,
            librarySearchRow: { entry in
                AnyView(librarySearchRow(entry: entry))
            },
            presetSearchRow: { material in
                AnyView(presetSearchRow(material: material))
            }
        )
    }

    private var exportHeaderSection: some View {
        MaterialSheetExportHeaderSection(
            exportProjectName: $exportProjectName,
            exportPreparer: $exportPreparer,
            exportDateLabelText: exportDateLabelText
        )
    }

    private var materialSheetMoreMenu: some View {
        MaterialSheetMoreMenu(
            isExporting: isExporting || isCopying,
            imagePages: MaterialSheetExportRenderer.imagePageCount(sheetItems.count),
            onExportPDF: exportAsPDF,
            onExportCSV: exportAsCSV,
            onExportImage: exportAsImage,
            onSaveToMaterialList: { showCopyConfirm = true },
            onClearSheet: {
                showClearConfirm = true
            }
        )
    }
}

extension MaterialSheetView {
    private func copyToMaterialList() {
        guard !isCopying, store.canEditBusinessData, let draft = selectedDraft,
              draft.id == selectedDraftID, draft.projectId.map({ id in store.projects.contains { $0.id == id } }) ?? true,
              let copies = MaterialSheetLogicHelpers.materialListCopies(sheetItems, projectID: draft.projectId) else {
            operationNotice = .info(AppLocalization.string("请核对材料名称、项目和金额，数量必须大于零。"))
            return
        }
        undoableDeletion.flushPendingCommit()
        guard persistCurrentDraft() else { return }
        store.mergeMaterialItemsByID(copies)
        store.scheduleSave()
        isCopying = true
        Task { @MainActor in
            defer { isCopying = false }
            do {
                try await store.flushSaveOrThrow()
                operationNotice = .info(AppLocalization.string("已复制到材料清单，原材料单已保留。"))
            } catch {
                // A write may already have reached disk. Keep the original draft and do not silently retry a copy.
                operationNotice = .info(error.localizedDescription)
            }
        }
    }

    // MARK: - Helpers

    private func focusMaterialSearch() {
        searchText = ""
        isMaterialSearchFocused = true
    }

    func addToSheet(_ newItem: MaterialSheetItem) {
        guard store.canEditBusinessData else { return }
        guard InputValidator.validate(newItem.unitPrice, kind: .amount, requirement: .optionalNonNegative).isValid else {
            operationNotice = .info(AppLocalization.string("金额待核对"))
            return
        }
        if selectedDraft == nil {
            let now = BusinessDateValue.now()
            let newDraft = MaterialSheetLogicHelpers.makeDraft(
                title: "", projectId: store.currentEntryProjectID, projects: store.projects,
                now: now, items: [newItem.draftItem]
            )
            guard store.insertMaterialSheetDraftAtTop(newDraft) else {
                operationNotice = .info(MaterialSheetPhotoBudget.limitMessage)
                return
            }
            store.scheduleSave()
            selectedDraftID = newDraft.id
            sheetItems = [newItem]
            exportProjectName = newDraft.exportProjectName
            return
        }
        sheetItems.append(newItem)
    }
}

private extension MaterialSheetView {
    var exportColumnToggleSection: some View {
        MaterialSheetExportColumnToggleSection(exportOptions: $exportOptions)
    }

    var summarySection: some View {
        MaterialSheetSummarySection(
            totalEstimateValue: totalEstimateValue,
            totalLaborValue: totalLaborValue,
            totalEstimateText: totalEstimateText,
            totalLaborText: totalLaborText,
            grandTotalText: grandTotalText
        )
    }
}
