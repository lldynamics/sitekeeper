import Foundation

@MainActor
enum DrawingIssueSaveService {
    /// Persist the issue and its drawing link together before closing the editor.
    /// A failed write rolls back only the records still matching this attempt.
    static func save(_ todo: SiteTodo, drawing: ProjectDrawing, store: DataStore,
                     persist: (() async throws -> Void)? = nil) async throws {
        await store.awaitInitialLoad()
        guard store.canEditBusinessData, todo.projectId == drawing.projectId,
              store.projects.contains(where: { $0.id == drawing.projectId }),
              let current = store.projectDrawings.first(where: { $0.id == drawing.id }),
              current.projectId == drawing.projectId else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        }
        guard !store.siteTodos.contains(where: { $0.id == todo.id }) else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        }
        let epoch = store.persistenceEpoch
        var updated = current
        if !updated.linkedTodoIDs.contains(todo.id) { updated.linkedTodoIDs.append(todo.id) }
        if updated.issueStatus == .none { updated.issueStatus = .open }
        if updated.issueNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { updated.issueNote = todo.title }
        store.insertSiteTodoAtTop(todo)
        store.updateProjectDrawing(updated)
        store.scheduleSave()
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
        } catch {
            guard store.persistenceEpoch == epoch else { throw error }
            rollback(todo, original: current, updated: updated, store: store)
            throw error
        }
    }

    private static func rollback(
        _ todo: SiteTodo, original current: ProjectDrawing, updated: ProjectDrawing, store: DataStore
    ) {
        if let live = store.siteTodos.first(where: { $0.id == todo.id }),
           BusinessDraftStore.fingerprint(live) == BusinessDraftStore.fingerprint(todo) {
            store.removeSiteTodos(ids: [todo.id])
            // Removing a todo also unlinks it, so comparing the entire drawing here would always fail.
            if var drawing = store.projectDrawings.first(where: { $0.id == current.id }),
               drawing.projectId == current.projectId {
                if drawing.issueStatus == updated.issueStatus { drawing.issueStatus = current.issueStatus }
                if drawing.issueNote == updated.issueNote { drawing.issueNote = current.issueNote }
                store.updateProjectDrawing(drawing)
            }
            store.scheduleSave()
        }
    }
}
