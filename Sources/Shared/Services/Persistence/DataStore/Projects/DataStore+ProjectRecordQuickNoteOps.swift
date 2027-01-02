import Foundation

@MainActor
extension DataStore {
    func appendQuickNote(_ note: QuickNote) {
        replaceQuickNotes(quickNotes + [note])
    }

    func insertQuickNoteAtTop(_ note: QuickNote) {
        var notes = quickNotes
        notes.insert(note, at: 0)
        replaceQuickNotes(notes)
    }

    @discardableResult
    func updateQuickNote(_ note: QuickNote) -> Bool {
        var current = quickNotes
        guard let index = current.firstIndex(where: { $0.id == note.id }) else { return false }
        current[index] = note
        replaceQuickNotes(current)
        return true
    }

    func mergeQuickNotesByID(_ notes: [QuickNote]) {
        replaceQuickNotes(mergedUniqueByID(quickNotes, with: notes))
    }

    @discardableResult
    func removeQuickNotes(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<QuickNote> {
        removeElements(
            from: quickNotes,
            ids: ids,
            id: \.id,
            replace: replaceQuickNotes,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }
}

extension DataStore {
    /// Only remove still-identical inserts on failure. A restore or later edit owns
    /// its own data even when it happens while the persistence actor is busy.
    func commitQuickNoteConversion<Item: Identifiable & Encodable>(
        _ items: [Item],
        noteID: UUID,
        projectID: UUID,
        current: () -> [Item],
        append: (Item) -> Void,
        remove: (Set<UUID>) -> Void,
        persist: (() async throws -> Void)? = nil
    ) async throws where Item.ID == UUID {
        try requireBusinessWritesAllowed()
        let ids = Set(items.map(\.id))
        guard !items.isEmpty, ids.count == items.count,
              !current().contains(where: { ids.contains($0.id) }),
              quickNotes.contains(where: { $0.id == noteID }),
              projects.contains(where: { $0.id == projectID }) else { throw BusinessWorkflowError.staleSource }
        let epoch = persistenceEpoch
        var fingerprints: [UUID: Data] = [:]
        for item in items {
            guard let data = BusinessDraftStore.fingerprint(item) else { throw BusinessWorkflowError.staleSource }
            fingerprints[item.id] = data
        }
        items.forEach(append)
        do {
            if let persist { try await persist() } else { try await flushSaveOrThrow() }
        } catch {
            if epoch == persistenceEpoch, canEditBusinessData {
                let rollback = current().compactMap { item -> UUID? in
                    guard let submitted = fingerprints[item.id], submitted == BusinessDraftStore.fingerprint(item) else { return nil }
                    return item.id
                }
                if !rollback.isEmpty {
                    remove(Set(rollback))
                    scheduleSave()
                }
            }
            throw error
        }
        guard epoch == persistenceEpoch, ids.isSubset(of: Set(current().map(\.id))),
              quickNotes.contains(where: { $0.id == noteID }) else { throw BusinessWorkflowError.staleSource }
    }
}
