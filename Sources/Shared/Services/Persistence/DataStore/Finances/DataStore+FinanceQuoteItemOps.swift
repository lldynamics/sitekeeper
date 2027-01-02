import Foundation

@MainActor
extension DataStore {
    /// An explicit editor save must be durable before the sheet closes. On failure
    /// roll back only this edit, leaving unrelated or newer changes intact.
    func commitQuoteForm(_ item: QuoteItem, editing: Bool, persist: (() async throws -> Void)? = nil) async throws {
        try requireBusinessWritesAllowed()
        let epoch = persistenceEpoch
        let previous = quoteItems.first { $0.id == item.id }
        if editing {
            guard updateQuoteItem(item) else { throw BusinessWorkflowError.missingSource }
        } else {
            guard previous == nil else { throw BusinessWorkflowError.staleSource }
            appendQuoteItem(item)
        }
        scheduleSave()
        do {
            if let persist { try await persist() } else { try await flushSaveOrThrow() }
        } catch {
            if persistenceEpoch == epoch, let current = quoteItems.first(where: { $0.id == item.id }),
               let submitted = BusinessDraftStore.fingerprint(item),
               BusinessDraftStore.fingerprint(current) == submitted {
                if let previous { updateQuoteItem(previous) } else { removeQuoteItems(ids: [item.id]) }
                scheduleSave()
            }
            throw error
        }
    }

    func appendQuoteItem(_ item: QuoteItem) {
        replaceQuoteItems(quoteItems + [item])
    }

    @discardableResult
    func updateQuoteItem(_ item: QuoteItem) -> Bool {
        var current = quoteItems
        guard let index = current.firstIndex(where: { $0.id == item.id }) else { return false }
        current[index] = item
        replaceQuoteItems(current)
        return true
    }

    func mergeQuoteItemsByID(_ items: [QuoteItem]) {
        replaceQuoteItems(mergedUniqueByID(quoteItems, with: items))
    }

    func restoreQuoteItems(from deletion: DataStoreRemovalResult<QuoteItem>) {
        replaceQuoteItems(deletion.restoredItems(current: quoteItems, id: \.id))
    }

    @discardableResult
    func removeQuoteItems(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<QuoteItem> {
        removeElements(
            from: quoteItems,
            ids: ids,
            id: \.id,
            replace: replaceQuoteItems,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }
}
