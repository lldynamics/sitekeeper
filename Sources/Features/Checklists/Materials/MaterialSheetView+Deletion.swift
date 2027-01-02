import SwiftUI
import PhotosUI

extension MaterialSheetView {
    func photoSelectionBinding(for itemId: UUID) -> Binding<[PhotosPickerItem]> {
        Binding(
            get: { rowPhotoSelections[itemId] ?? [] },
            set: { newItems in
                rowPhotoSelections[itemId] = newItems
                guard !newItems.isEmpty else { return }
                Task {
                    await attachSelectedPhoto(itemId: itemId, items: newItems)
                }
            }
        )
    }

    @MainActor
    func attachSelectedPhoto(itemId: UUID, items: [PhotosPickerItem]) async {
        defer {
            rowPhotoSelections[itemId] = []
        }
        guard let first = items.first, let draftID = loadedDraftID else { return }
        guard let image = await ImageDownsampleService.pickerImage(first),
              let data = ImageDownsampleService.downsampledJPEGData(image, maxPixelSize: 1_200, compressionQuality: 0.75),
              store.canEditBusinessData, loadedDraftID == draftID, selectedDraftID == draftID,
              let idx = sheetItems.firstIndex(where: { $0.id == itemId }) else { return }
        var proposed = sheetItems
        proposed[idx].attachmentData = data
        proposed[idx].attachmentFileName = "照片.jpg"
        guard persistCurrentDraft(replacingItems: proposed) else { return }
        sheetItems = proposed
        // A successful capture can reuse space freed by a pending deletion.
        undoableDeletion.flushPendingCommit()
    }

    func requestDeleteSheetItems(ids: [UUID]) {
        let normalizedIDs = MaterialSheetLogicHelpers.normalizedDeleteIDs(ids)
        guard !normalizedIDs.isEmpty else { return }
        pendingDeleteSheetItemIDs = normalizedIDs
        showDeleteItemConfirm = true
    }

    func confirmDeleteSheetItems() {
        let ids = pendingDeleteSheetItemIDs
        guard !ids.isEmpty else { return }
        let count = MaterialSheetLogicHelpers.deletedItemCount(ids: ids, sheetItems: sheetItems)
        queueSheetItemDeletion(
            ids: ids,
            message: String(format: AppLocalization.string("已删除 %lld 项材料单项目"), Int64(count)),
            auditSummary: String(format: AppLocalization.string("删除材料单项目 %lld 项"), Int64(count))
        )
        pendingDeleteSheetItemIDs.removeAll()
    }

    func clearCurrentSheetItemsWithUndo(
        message: String = AppLocalization.string("已清空材料单"),
        auditSummary: String? = nil,
        onUndoExtra: (() -> Void)? = nil
    ) {
        let ids = Set(sheetItems.map(\.id))
        guard !ids.isEmpty else { return }
        queueSheetItemDeletion(
            ids: ids,
            message: message,
            auditSummary: auditSummary ?? String(format: AppLocalization.string("清空材料单 %lld 项"), Int64(ids.count)),
            onUndoExtra: onUndoExtra
        )
    }

    func queueSheetItemDeletion(
        ids: Set<UUID>,
        message: String,
        auditSummary: String,
        onUndoExtra: (() -> Void)? = nil
    ) {
        guard store.canEditBusinessData, let targetDraftID = selectedDraftID, loadedDraftID == targetDraftID else { return }
        let beforeDeletion = store.materialSheetDrafts
        let snapshot = sheetItems
        let deletedItems = snapshot.filter { ids.contains($0.id) }
        guard !deletedItems.isEmpty else { return }

        let previousExpanded = itemExpanded
        let previousPhotoSelections = rowPhotoSelections
        sheetItems.removeAll { ids.contains($0.id) }
        itemExpanded.subtract(ids)
        rowPhotoSelections = rowPhotoSelections.filter { !ids.contains($0.key) }

        undoableDeletion.queue(
            notice: $operationNotice,
            message: message,
            undoMessage: AppLocalization.string("已恢复材料单内容"),
            commit: {
                persistCurrentDraft()
            },
            undo: {
                var drafts = store.materialSheetDrafts
                guard store.canEditBusinessData, let idx = drafts.firstIndex(where: { $0.id == targetDraftID }) else { return }
                let editingTarget = loadedDraftID == targetDraftID && selectedDraftID == targetDraftID
                let restored = UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: editingTarget ? sheetItems : drafts[idx].items.map(MaterialSheetItem.init(draftItem:)),
                    deletedIDs: ids
                )
                drafts[idx].items = restored.map(\.draftItem)
                drafts[idx].updatedAt = .now()
                // An undo may bring back an original, oversized legacy photo.
                guard MaterialSheetPhotoBudget.permitsEdit(drafts, replacing: beforeDeletion) else { return }
                store.replaceMaterialSheetDrafts(drafts)
                if editingTarget {
                    sheetItems = restored
                    itemExpanded = previousExpanded
                    rowPhotoSelections = previousPhotoSelections
                }
                onUndoExtra?()
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: auditSummary,
                detail: materialSheetItemAuditDetail(deletedItems),
                source: "MaterialSheetView"
            )
        )
    }

    func materialSheetItemAuditDetail(_ items: [MaterialSheetItem]) -> String {
        MaterialSheetLogicHelpers.materialSheetItemAuditDetail(items)
    }
}
