import Foundation

@MainActor
extension DataStore {
    func appendSiteTodo(_ todo: SiteTodo) {
        replaceSiteTodos(siteTodos + [todo])
    }

    func insertSiteTodoAtTop(_ todo: SiteTodo) {
        var todos = siteTodos
        todos.insert(todo, at: 0)
        replaceSiteTodos(todos)
    }

    @discardableResult
    func updateSiteTodo(_ todo: SiteTodo) -> Bool {
        var current = siteTodos
        guard let index = current.firstIndex(where: { $0.id == todo.id }) else { return false }
        current[index] = todo
        replaceSiteTodos(current)
        return true
    }

    func mergeSiteTodosByID(_ todos: [SiteTodo]) {
        replaceSiteTodos(mergedUniqueByID(siteTodos, with: todos))
    }

    func restoreSiteTodos(from deletion: DataStoreRemovalResult<SiteTodo>) {
        replaceSiteTodos(deletion.restoredItems(current: siteTodos, id: \.id))
    }

    @discardableResult
    func removeSiteTodos(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<SiteTodo> {
        let result = removeElements(
            from: siteTodos,
            ids: ids,
            id: \.id,
            replace: replaceSiteTodos,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
        if !result.isEmpty {
            let removedIDs = Set(result.removed.map(\.id))
            var drawings = projectDrawings
            var didChange = false
            for index in drawings.indices where drawings[index].linkedTodoIDs.contains(where: removedIDs.contains) {
                drawings[index].linkedTodoIDs.removeAll { removedIDs.contains($0) }
                didChange = true
            }
            if didChange {
                replaceProjectDrawings(drawings)
            }
        }
        return result
    }
}
