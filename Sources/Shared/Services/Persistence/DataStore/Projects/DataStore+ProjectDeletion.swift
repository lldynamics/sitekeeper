import Foundation

@MainActor
extension DataStore {
    private func projectDeletionSnapshot() -> DataStoreProjectDeletionSnapshot {
        DataStoreProjectDeletionSnapshot(
            projects: projects,
            materialItems: materialItems,
            quoteItems: quoteItems,
            laborRecords: laborRecords,
            dailyLogs: dailyLogs,
            historyRecords: historyRecords,
            progressTasks: progressTasks,
            siteTodos: siteTodos,
            projectDrawings: projectDrawings,
            projectContacts: projectContacts,
            projectFinancialRecords: projectFinancialRecords,
            projectDocuments: projectDocuments,
            quickNotes: quickNotes,
            projectWarehouseMovements: projectWarehouseMovements,
            materialSheetDrafts: materialSheetDrafts
        )
    }

    private func projectDeletionFileCleanup(
        projectId: UUID,
        snapshot: DataStoreProjectDeletionSnapshot,
        logs: [DailyLog],
        todos: [SiteTodo],
        drawings: [ProjectDrawing],
        documents: [ProjectDocument],
        quickNotes: [QuickNote]
    ) -> DataStoreProjectFileCleanupResult {
        let survivingLogs = snapshot.dailyLogs.filter { $0.projectId != projectId }
        let survivingTodos = snapshot.siteTodos.filter { $0.projectId != projectId }
        let survivingPhotos = PhotoStorage.referencedFileNames(
            logs: survivingLogs, todos: survivingTodos, projects: snapshot.projects.filter { $0.id != projectId }
        )
        let candidatePhotos = PhotoStorage.referencedFileNames(
            logs: logs, todos: todos, projects: snapshot.projects.filter { $0.id == projectId }
        )

        let survivingDrawings = Set(
            snapshot.projectDrawings
                .filter { $0.projectId != projectId }
                .map(\.fileName)
        )
        let survivingDocuments = Set(
            snapshot.projectDocuments
                .filter { $0.projectId != projectId }
                .map(\.fileName)
        )

        let extraMethodAttachments = constructionMethods.flatMap(\.attachments)
            + constructionMethods.flatMap(\.tutorialAttachments)
        let survivingQuickNotes = snapshot.quickNotes.filter { $0.projectId != projectId }
        let survivingAttachments = QuickNoteAttachmentStorage.referencedFileNames(
            for: survivingQuickNotes,
            extraAttachments: extraMethodAttachments
        )
        let candidateAttachments = quickNotes.flatMap { $0.attachments.map(\.fileName) }

        return DataStoreProjectFileCleanupResult(
            photoFileNames: candidatePhotos.excludingFileAliases(in: survivingPhotos),
            quickNoteAttachmentFileNames: Set(candidateAttachments.excludingFileAliases(in: survivingAttachments)),
            projectDocumentFileNames: Set(documents.map(\.fileName).excludingFileAliases(in: survivingDocuments)),
            drawingFileNames: Set(drawings.map(\.fileName).excludingFileAliases(in: survivingDrawings))
        )
    }

    private func restoredSnapshotItems<Item: Identifiable>(
        snapshot: [Item],
        current: [Item],
        prependNewItems: Bool = false,
        matching wasDeleted: (Item) -> Bool
    ) -> [Item] where Item.ID: Hashable {
        let snapshotIDs = Set(snapshot.map(\.id))
        var currentByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in snapshot where wasDeleted(item) && currentByID[item.id] == nil {
            currentByID[item.id] = item
        }
        let restoredSnapshot = snapshot.compactMap { currentByID[$0.id] }
        let newItems = current.filter { !snapshotIDs.contains($0.id) }
        return prependNewItems ? (newItems + restoredSnapshot) : (restoredSnapshot + newItems)
    }

    func relatedDataCount(for projectId: UUID) -> Int {
        let summary = projectStore.projectActivitySummary(for: projectId)
        return financeStore.materialItems(for: projectId).count
            + financeStore.quoteItems(for: projectId).count
            + financeStore.laborRecords(for: projectId).count
            + summary.dailyLogCount
            + historyRecords.filter { $0.projectId == projectId }.count
            + summary.progressTaskCount
            + summary.todoCount
            + projectStore.projectDrawings(for: projectId).count
            + projectStore.projectContacts(for: projectId).count
            + projectStore.projectFinancialRecords(for: projectId).count
            + summary.documentCount
            + projectStore.quickNotes(for: projectId).count
            + projectStore.projectWarehouseMovements(for: projectId).count
            + materialLibraryStore.materialSheetDraftCount(for: projectId)
    }

    @discardableResult
    func removeProjectCascade(_ projectId: UUID) -> DataStoreProjectDeletionResult {
        let snapshot = projectDeletionSnapshot()
        guard canEditBusinessData, let removedProject = snapshot.projects.first(where: { $0.id == projectId }) else {
            return DataStoreProjectDeletionResult(
                projectId: projectId, snapshot: snapshot, removedProject: nil, deletedRecordCount: 0,
                source: ObjectIdentifier(self), epoch: persistenceEpoch, revision: mutationRevision,
                files: DataStoreProjectFileCleanupResult()
            )
        }
        let projectLogs = snapshot.dailyLogs.filter { $0.projectId == projectId }
        let projectHistoryRecords = snapshot.historyRecords.filter { $0.projectId == projectId }
        let projectTodos = snapshot.siteTodos.filter { $0.projectId == projectId }
        let projectDrawingItems = snapshot.projectDrawings.filter { $0.projectId == projectId }
        let projectDocumentItems = snapshot.projectDocuments.filter { $0.projectId == projectId }
        let projectQuickNotes = snapshot.quickNotes.filter { $0.projectId == projectId }
        let fileCleanup = projectDeletionFileCleanup(
            projectId: projectId,
            snapshot: snapshot,
            logs: projectLogs,
            todos: projectTodos,
            drawings: projectDrawingItems,
            documents: projectDocumentItems,
            quickNotes: projectQuickNotes
        )

        let contacts = survivingContacts(afterRemoving: projectId, from: snapshot)
        let deletedRecordCount = deletedRowCount(
            projectId, snapshot: snapshot,
            linkedRowCount: projectLogs.count + projectHistoryRecords.count + projectTodos.count
                + projectDrawingItems.count + projectDocumentItems.count + projectQuickNotes.count
                + (snapshot.projectContacts.count - contacts.count)
        )

        removeProjectRows(projectId, from: snapshot, contacts: contacts)

        return DataStoreProjectDeletionResult(
            projectId: projectId, snapshot: snapshot, removedProject: removedProject, deletedRecordCount: deletedRecordCount,
            source: ObjectIdentifier(self), epoch: persistenceEpoch, revision: mutationRevision, files: fileCleanup
        )
    }

    private func survivingContacts(
        afterRemoving projectId: UUID, from snapshot: DataStoreProjectDeletionSnapshot
    ) -> [ProjectContact] {
        let live = Set(snapshot.projects.map(\.id)).subtracting([projectId])
        return snapshot.projectContacts.compactMap { contact in
            var cleaned = contact
            cleaned.relatedProjectIds.removeAll { $0 == projectId }
            if contact.projectId == projectId {
                guard let promoted = cleaned.relatedProjectIds.first(where: live.contains) else { return nil }
                cleaned.projectId = promoted
                cleaned.relatedProjectIds.removeAll { $0 == promoted }
            }
            return cleaned
        }
    }

    private func removeProjectRows(
        _ projectId: UUID, from snapshot: DataStoreProjectDeletionSnapshot, contacts: [ProjectContact]
    ) {
        replaceMaterialItems(snapshot.materialItems.filter { $0.projectId != projectId })
        replaceQuoteItems(snapshot.quoteItems.filter { $0.projectId != projectId })
        replaceLaborRecords(snapshot.laborRecords.filter { $0.projectId != projectId })
        projectStore.withBatchUpdates {
            replaceDailyLogs(snapshot.dailyLogs.filter { $0.projectId != projectId })
            replaceHistoryRecords(snapshot.historyRecords.filter { $0.projectId != projectId })
            replaceProgressTasks(snapshot.progressTasks.filter { $0.projectId != projectId })
            replaceSiteTodos(snapshot.siteTodos.filter { $0.projectId != projectId })
            replaceProjectDrawings(snapshot.projectDrawings.filter { $0.projectId != projectId })
            replaceProjectContacts(contacts)
            replaceProjectFinancialRecords(snapshot.projectFinancialRecords.filter { $0.projectId != projectId })
            replaceProjectDocuments(snapshot.projectDocuments.filter { $0.projectId != projectId })
            replaceQuickNotes(snapshot.quickNotes.filter { $0.projectId != projectId })
            replaceProjectWarehouseMovements(snapshot.projectWarehouseMovements.filter { $0.projectId != projectId })
            replaceMaterialSheetDrafts(snapshot.materialSheetDrafts.filter { $0.projectId != projectId })
            replaceProjects(snapshot.projects.filter { $0.id != projectId })
        }
    }

    private func deletedRowCount(
        _ projectId: UUID, snapshot: DataStoreProjectDeletionSnapshot, linkedRowCount: Int
    ) -> Int {
        1 + linkedRowCount
            + snapshot.materialItems.filter { $0.projectId == projectId }.count
            + snapshot.quoteItems.filter { $0.projectId == projectId }.count
            + snapshot.laborRecords.filter { $0.projectId == projectId }.count
            + snapshot.progressTasks.filter { $0.projectId == projectId }.count
            + snapshot.projectFinancialRecords.filter { $0.projectId == projectId }.count
            + snapshot.projectWarehouseMovements.filter { $0.projectId == projectId }.count
            + snapshot.materialSheetDrafts.filter { $0.projectId == projectId }.count
    }

    func restoreProjectCascade(_ deletion: DataStoreProjectDeletionResult) {
        guard !deletion.isEmpty, deletion.source == ObjectIdentifier(self),
              deletion.epoch == persistenceEpoch, canEditBusinessData else { return }
        let snapshot = deletion.snapshot
        let projectID = deletion.projectId
        replaceMaterialItems(restoredSnapshotItems(snapshot: snapshot.materialItems, current: materialItems) { $0.projectId == projectID })
        replaceQuoteItems(restoredSnapshotItems(snapshot: snapshot.quoteItems, current: quoteItems) { $0.projectId == projectID })
        replaceLaborRecords(restoredSnapshotItems(snapshot: snapshot.laborRecords, current: laborRecords) { $0.projectId == projectID })
        projectStore.withBatchUpdates {
            replaceProjects(restoredSnapshotItems(snapshot: snapshot.projects, current: projects) { $0.id == projectID })
            replaceDailyLogs(restoredSnapshotItems(snapshot: snapshot.dailyLogs, current: dailyLogs, prependNewItems: true) { $0.projectId == projectID })
            replaceHistoryRecords(restoredSnapshotItems(snapshot: snapshot.historyRecords, current: historyRecords, prependNewItems: true) { $0.projectId == projectID })
            replaceProgressTasks(restoredSnapshotItems(snapshot: snapshot.progressTasks, current: progressTasks) { $0.projectId == projectID })
            replaceSiteTodos(restoredSnapshotItems(snapshot: snapshot.siteTodos, current: siteTodos, prependNewItems: true) { $0.projectId == projectID })
            replaceProjectDrawings(restoredSnapshotItems(snapshot: snapshot.projectDrawings, current: projectDrawings) { $0.projectId == projectID })
            restoreProjectDeletionContacts(snapshot, projectID: projectID)
            replaceProjectFinancialRecords(
                restoredSnapshotItems(snapshot: snapshot.projectFinancialRecords, current: projectFinancialRecords) { $0.projectId == projectID }
            )
            replaceProjectDocuments(restoredSnapshotItems(snapshot: snapshot.projectDocuments, current: projectDocuments) { $0.projectId == projectID })
            replaceQuickNotes(restoredSnapshotItems(snapshot: snapshot.quickNotes, current: quickNotes) { $0.projectId == projectID })
            replaceProjectWarehouseMovements(
                restoredSnapshotItems(snapshot: snapshot.projectWarehouseMovements, current: projectWarehouseMovements) { $0.projectId == projectID }
            )
            replaceMaterialSheetDrafts(
                restoredSnapshotItems(snapshot: snapshot.materialSheetDrafts, current: materialSheetDrafts, prependNewItems: true) { $0.projectId == projectID }
            )
        }
    }

    private func restoreProjectDeletionContacts(_ snapshot: DataStoreProjectDeletionSnapshot, projectID: UUID) {
        let retained = survivingContacts(afterRemoving: projectID, from: snapshot)
        let retainedByID = Dictionary(retained.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let original = Dictionary(snapshot.projectContacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let restored = restoredSnapshotItems(snapshot: snapshot.projectContacts, current: projectContacts) {
            retainedByID[$0.id] == nil
        }
        replaceProjectContacts(restored.map { contact in
            guard let previous = original[contact.id], previous.isLinked(to: projectID),
                  !contact.isLinked(to: projectID), let retained = retainedByID[contact.id] else { return contact }
            var updated = contact
            if contact.projectId == retained.projectId && contact.relatedProjectIds == retained.relatedProjectIds {
                updated.projectId = previous.projectId
                updated.relatedProjectIds = previous.relatedProjectIds
            } else {
                updated.relatedProjectIds.append(projectID)
            }
            return updated
        })
    }

    func deleteProject(_ projectId: UUID) async throws {
        try requireMaintenanceAllowed()
        let deletion = removeProjectCascade(projectId)
        if !deletion.isEmpty { try await commitProjectDeletion(deletion) }
    }
}
