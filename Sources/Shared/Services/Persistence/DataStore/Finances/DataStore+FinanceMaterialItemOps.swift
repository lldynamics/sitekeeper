import Foundation

@MainActor
extension DataStore {
    func appendMaterialItem(_ item: MaterialItem) {
        financeStore.appendMaterialItem(item)
    }

    @discardableResult
    func updateMaterialItem(_ item: MaterialItem) -> Bool {
        financeStore.updateMaterialItem(item)
    }

    func mergeMaterialItemsByID(_ items: [MaterialItem]) {
        replaceMaterialItems(mergedUniqueByID(materialItems, with: items))
    }

    func restoreMaterialItems(from deletion: DataStoreRemovalResult<MaterialItem>) {
        replaceMaterialItems(deletion.restoredItems(current: materialItems, id: \.id))
    }

    @discardableResult
    func removeMaterialItems(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<MaterialItem> {
        removeElements(
            from: materialItems,
            ids: ids,
            id: \.id,
            replace: replaceMaterialItems,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }
}
