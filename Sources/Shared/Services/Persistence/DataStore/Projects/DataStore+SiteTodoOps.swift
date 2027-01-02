import Foundation

@MainActor
extension DataStore {
    func appendSiteTodo(_ todo: SiteTodo) {
        projectStore.appendSiteTodoIncremental(todo)
    }

    func insertSiteTodoAtTop(_ todo: SiteTodo) {
        projectStore.insertSiteTodoAtTopIncremental(todo)
    }

    @discardableResult
    func updateSiteTodo(_ todo: SiteTodo) -> Bool {
        projectStore.updateSiteTodoIncremental(todo)
    }

    func mergeSiteTodosByID(_ todos: [SiteTodo]) {
        replaceSiteTodos(mergedUniqueByID(siteTodos, with: todos))
    }

    /// A drawing can acquire a reference while saving without changing the todo's fingerprint.
    func rollbackUnlinkedSiteTodoInserts(ids: Set<UUID>) {
        guard canEditBusinessData else { return }
        var removable = ids
        for drawing in projectDrawings {
            removable.subtract(drawing.linkedTodoIDs)
            if let workspace = drawing.pdfWorkspace {
                removable.subtract(workspace.issuePins.lazy.map(\.todoID))
            }
            if removable.isEmpty { return }
        }
        if !removable.isEmpty { removeSiteTodos(ids: removable) }
    }

    func restoreSiteTodos(from deletion: DataStoreRemovalResult<SiteTodo>) {
        replaceSiteTodos(deletion.restoredItems(current: siteTodos, id: \.id))
        restoreDrawingLinks(deletion.drawingLinks, at: \.linkedTodoIDs)
        guard !deletion.removedIssuePins.isEmpty else { return }
        var drawings = projectDrawings
        for i in drawings.indices {
            guard let pins = deletion.removedIssuePins[drawings[i].id] else { continue }
            var workspace = drawings[i].pdfWorkspace ?? PDFBlueprintWorkspace()
            let currentIDs = Set(workspace.issuePins.map(\.todoID))
            workspace.issuePins = mergedUniqueByID(workspace.issuePins, with: pins.filter { !currentIDs.contains($0.todoID) })
            drawings[i].pdfWorkspace = workspace
        }
        replaceProjectDrawings(drawings)
    }

    @discardableResult
    func removeSiteTodos(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<SiteTodo> {
        var result = removeElements(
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
            for index in drawings.indices {
                let links = drawings[index].linkedTodoIDs.filter(removedIDs.contains)
                let pins = drawings[index].pdfWorkspace?.issuePins.filter { removedIDs.contains($0.todoID) } ?? []
                if !links.isEmpty {
                    result.drawingLinks[drawings[index].id] = links
                    drawings[index].linkedTodoIDs.removeAll { removedIDs.contains($0) }
                    didChange = true
                }
                if !pins.isEmpty {
                    result.removedIssuePins[drawings[index].id] = pins
                    drawings[index].pdfWorkspace?.issuePins.removeAll { removedIDs.contains($0.todoID) }
                    didChange = true
                }
            }
            if didChange {
                replaceProjectDrawings(drawings)
            }
        }
        return result
    }
}
