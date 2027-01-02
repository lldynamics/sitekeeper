import Foundation

@MainActor
extension DataStore {
    func repairMissingDrawing(_ original: ProjectDrawing, from url: URL) async throws -> ProjectDrawing {
        func currentDrawing() throws -> ProjectDrawing {
            try requireMaintenanceAllowed()
            guard let live = projectDrawings.first(where: { $0.id == original.id }),
                  live.projectId == original.projectId, live.fileName == original.fileName,
                  live.fileType == original.fileType, !DrawingStorage.exists(fileName: live.fileName) else {
                throw PersistenceBlockedError(message: AppLocalization.string("drawing_repair_stale"))
            }
            return live
        }

        _ = try currentDrawing()
        let imported = try await FileIOTaskRunner.run(priority: .userInitiated) {
            try DrawingStorage.saveImportedFileOrThrow(from: url, projectId: original.projectId)
        }
        var installed = false
        defer {
            if !installed {
                do {
                    try DataStoreDeferredFileCleanup.deleteDrawingFilesOrThrow(
                        [imported.fileName], summary: "drawing.repair_cleanup"
                    )
                } catch {
                    StorageIssueLog.recordEvent("drawing.repair_cleanup_failed", category: .fileStorage, error: error)
                }
            }
        }
        try Task.checkCancellation()
        var live = try currentDrawing()
        let expected = live.fileType.isEmpty ? (live.fileName as NSString).pathExtension : live.fileType
        guard expected.isEmpty || expected.lowercased() == imported.fileType,
              DrawingStorage.fileSize(for: imported.fileName) > 0 else {
            throw PersistenceBlockedError(message: AppLocalization.string("drawing_repair_invalid"))
        }
        live.fileName = imported.fileName
        live.fileType = imported.fileType
        live.fileAvailabilityStatus = .available
        live.fileAvailabilityCheckedAt = .now()
        live.externalOpenFailedAt = .empty
        live.externalOpenFailureReason = ""
        installed = updateProjectDrawing(live)
        guard installed else { throw PersistenceBlockedError(message: AppLocalization.string("drawing_repair_stale")) }
        // Keep the file and pending mutation together if autosave needs to retry.
        try await flushSaveOrThrow()
        return live
    }

    func appendProjectDrawing(_ drawing: ProjectDrawing) {
        replaceProjectDrawings(projectDrawings + [drawing])
    }

    @discardableResult
    func updateProjectDrawing(_ drawing: ProjectDrawing) -> Bool {
        var current = projectDrawings
        guard let index = current.firstIndex(where: { $0.id == drawing.id }) else { return false }
        current[index] = drawing
        replaceProjectDrawings(current)
        return true
    }

    @discardableResult
    func mutateProjectDrawing(
        id: UUID,
        _ mutation: (inout ProjectDrawing) -> Void
    ) -> Bool {
        var current = projectDrawings
        guard let index = current.firstIndex(where: { $0.id == id }) else { return false }
        mutation(&current[index])
        replaceProjectDrawings(current)
        return true
    }

    func mergeProjectDrawingsByID(_ drawings: [ProjectDrawing]) {
        guard !drawings.isEmpty else { return }
        var current = projectDrawings
        var existingIDs = Set(current.map(\.id))
        for drawing in drawings where existingIDs.insert(drawing.id).inserted {
            current.append(drawing)
        }
        replaceProjectDrawings(current)
    }

    @discardableResult
    func removeProjectDrawings(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<ProjectDrawing> {
        guard !ids.isEmpty else {
            return DataStoreRemovalResult(
                snapshot: projectDrawings,
                removed: [],
                audit: audit,
                deferredFileCleanup: deferredFileCleanup
            )
        }
        return removeProjectDrawingElements(
            from: projectDrawings,
            where: { ids.contains($0.id) },
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }

    @discardableResult
    func removeProjectDrawings(
        where shouldRemove: (ProjectDrawing) -> Bool,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<ProjectDrawing> {
        removeProjectDrawingElements(
            from: projectDrawings,
            where: shouldRemove,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }

    @discardableResult
    private func removeProjectDrawingElements(
        from current: [ProjectDrawing],
        where shouldRemove: (ProjectDrawing) -> Bool,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<ProjectDrawing> {
        let removed = current.filter(shouldRemove)
        guard !removed.isEmpty else {
            return DataStoreRemovalResult(
                snapshot: current,
                removed: [],
                audit: audit,
                deferredFileCleanup: deferredFileCleanup
            )
        }

        let deleted = Set(removed.map(\.id))
        var survivors = current.filter { !deleted.contains($0.id) }
        for index in survivors.indices {
            guard let links = survivors[index].cadWorkspace?.references else { continue }
            survivors[index].cadWorkspace?.references = links.filter { !deleted.contains($0.value) }
        }
        replaceProjectDrawings(survivors)
        var todos = siteTodos
        var changed = false
        for index in todos.indices where todos[index].cadAnchor.map({ deleted.contains($0.drawingID) }) == true {
            todos[index].cadAnchor = nil
            changed = true
        }
        if changed { replaceSiteTodos(todos) }

        let result = DataStoreRemovalResult(
            snapshot: current,
            removed: removed,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup
        )
        if recordsAuditImmediately {
            result.recordAuditStarted()
            result.performDeferredFileCleanup()
            result.recordAuditSucceeded()
        }
        return result
    }
}
