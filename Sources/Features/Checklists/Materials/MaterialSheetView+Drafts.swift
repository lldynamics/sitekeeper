import SwiftUI

extension MaterialSheetView {
    var currentMaterialSection: some View {
        Section {
            currentMaterialSectionContent
        } header: {
            currentMaterialSheetHeader
        }
    }

    @ViewBuilder
    var currentMaterialSectionContent: some View {
        if sheetItems.isEmpty {
            emptyMaterialSheetPlaceholder
        } else {
            ForEach($sheetItems) { $item in
                materialItemRow($item)
            }
            .onDelete { offsets in
                let ids = offsets.compactMap { sheetItems.indices.contains($0) ? sheetItems[$0].id : nil }
                requestDeleteSheetItems(ids: ids)
            }
        }
    }

    var emptyMaterialSheetPlaceholder: some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(AppLocalization.string("材料单为空"))
                    .foregroundStyle(.secondary)
                Text(AppLocalization.string("在上方搜索材料库添加"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 20)
            Spacer()
        }
    }

    @ViewBuilder
    var currentMaterialSheetHeader: some View {
        MaterialSheetCurrentHeader(itemCountText: currentMaterialSheetItemCountText)
    }

    var currentMaterialSheetItemCountText: String? {
        guard !sheetItems.isEmpty else { return nil }
        return String(format: AppLocalization.string("%lld 项"), Int64(sheetItems.count))
    }

    func draftDisplayName(_ draft: MaterialSheetDraft) -> String {
        MaterialSheetLogicHelpers.draftDisplayName(draft)
    }

    func projectName(for projectId: UUID) -> String? {
        MaterialSheetLogicHelpers.projectName(for: projectId, projects: store.projects)
    }

    func defaultDraftTitle(projectId: UUID?) -> String {
        MaterialSheetLogicHelpers.defaultDraftTitle(
            projectId: projectId,
            projects: store.projects
        )
    }

    func prepareCreateDraftSheet() {
        let input = MaterialSheetLogicHelpers.createDraftSheetInput(
            selectedDraft: selectedDraft,
            projects: store.projects
        )
        draftProjectIdInput = store.currentEntryProjectID ?? input.projectID
        draftTitleInput = defaultDraftTitle(projectId: draftProjectIdInput)
        showCreateDraftSheet = true
    }

    func prepareRenameDraftSheet() {
        guard let selectedDraft else { return }
        renameDraftTitleInput = draftDisplayName(selectedDraft)
        showRenameDraftSheet = true
    }

    func createDraftAndSelect(title: String, projectId: UUID?) {
        guard store.canEditBusinessData else { return }
        let newDraft = MaterialSheetLogicHelpers.makeDraft(
            title: title,
            projectId: projectId,
            projects: store.projects,
            now: .now(),
            items: []
        )
        guard store.insertMaterialSheetDraftAtTop(newDraft) else { return }
        store.scheduleSave()
        selectedDraftID = newDraft.id
    }

    func renameSelectedDraft(to title: String) {
        guard store.canEditBusinessData else { return }
        guard let drafts = MaterialSheetLogicHelpers.renamedDrafts(
            selectedDraftID: selectedDraftID,
            title: title,
            drafts: store.materialSheetDrafts,
            now: .now()
        ) else { return }
        guard store.applyMaterialSheetEdit(drafts) else { return }
        store.scheduleSave()
    }

    func archiveSelectedDraft() {
        guard store.canEditBusinessData else { return }
        guard let context = MaterialSheetLogicHelpers.archiveContext(
            selectedDraftID: selectedDraftID,
            drafts: store.materialSheetDrafts,
            now: .now()
        ) else { return }
        guard store.applyMaterialSheetEdit(context.updatedDrafts) else { return }
        store.scheduleSave()

        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(
                format: AppLocalization.string("已归档材料单「%@」"),
                draftDisplayName(context.archivedDraft)
            ),
            undoMessage: AppLocalization.string("已恢复材料单草稿"),
            commit: {
                store.scheduleSave()
            },
            undo: {
                restoreArchivedDraft(id: context.archivedDraft.id)
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("归档材料单草稿"),
                detail: draftDisplayName(context.archivedDraft),
                source: "MaterialSheetView"
            )
        )
    }

    @ViewBuilder
    var archivedDraftMenu: some View {
        let drafts = MaterialSheetLogicHelpers.archivedDrafts(in: store.materialSheetDrafts)
        if !drafts.isEmpty {
            Section(AppLocalization.string("已归档")) {
                Menu {
                    ForEach(drafts) { draft in
                        Button(MaterialSheetLogicHelpers.archivedDraftTitle(draft)) {
                            undoableDeletion.flushPendingCommit()
                            restoreArchivedDraft(id: draft.id)
                        }
                    }
                } label: {
                    Label(AppLocalization.string("恢复草稿"), systemImage: "archivebox")
                }
                .disabled(!store.canEditBusinessData)
                .accessibilityIdentifier("material-sheet-restore-photo-draft")
            }
        }
    }

    private func restoreArchivedDraft(id: UUID) {
        guard store.canEditBusinessData,
              let drafts = MaterialSheetLogicHelpers.restoringArchivedDraft(
                id: id, drafts: store.materialSheetDrafts, now: .now()
              ), store.applyMaterialSheetEdit(drafts) else { return }
        selectedDraftID = id
        loadSelectedDraftIntoEditor()
        store.scheduleSave()
        operationNotice = .info(AppLocalization.string("已恢复材料单草稿"))
    }

    func ensureDraftSelection() {
        if activeMaterialSheetDrafts.isEmpty {
            selectedDraftID = nil
            loadedDraftID = nil
            isApplyingDraftState = true
            sheetItems = []
            exportProjectName = ""
            exportPreparer = ""
            itemExpanded.removeAll()
            rowPhotoSelections.removeAll()
            pendingDeleteSheetItemIDs.removeAll()
            isApplyingDraftState = false
            return
        }
        selectedDraftID = MaterialSheetLogicHelpers.resolvedSelectedDraftID(
            currentSelectedDraftID: selectedDraftID,
            activeDraftIDs: activeMaterialSheetDraftIDs
        )
        if loadedDraftID != selectedDraftID {
            loadSelectedDraftIntoEditor()
        }
    }

    func loadSelectedDraftIntoEditor() {
        loadedDraftID = selectedDraftID
        guard let selectedDraft else { return }
        let editorState = MaterialSheetLogicHelpers.draftEditorState(
            draft: selectedDraft,
            projects: store.projects
        )
        isApplyingDraftState = true
        sheetItems = editorState.sheetItems
        exportProjectName = editorState.exportProjectName
        exportPreparer = editorState.exportPreparer
        itemExpanded.removeAll()
        rowPhotoSelections.removeAll()
        pendingDeleteSheetItemIDs.removeAll()
        isApplyingDraftState = false
    }

    @discardableResult
    func persistCurrentDraft(replacingItems proposed: [MaterialSheetItem]? = nil) -> Bool {
        guard store.canEditBusinessData, !isApplyingDraftState, loadedDraftID == selectedDraftID,
              let drafts = MaterialSheetLogicHelpers.persistingDrafts(
                selectedDraftID: selectedDraftID,
                drafts: store.materialSheetDrafts,
                sheetItems: proposed ?? sheetItems,
                exportProjectName: exportProjectName,
                exportPreparer: exportPreparer,
                exportDate: Formatters.date.string(from: Date()),
                now: .now()
              ) else { return false }
        guard store.applyMaterialSheetEdit(drafts) else {
            if proposed == nil { loadSelectedDraftIntoEditor() }
            operationNotice = .info(MaterialSheetPhotoBudget.limitMessage)
            return false
        }
        store.scheduleSave()
        return true
    }
}
