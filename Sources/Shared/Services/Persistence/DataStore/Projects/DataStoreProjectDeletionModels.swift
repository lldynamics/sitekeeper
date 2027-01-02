import Foundation

struct DataStoreProjectDeletionSnapshot {
    let projects: [Project]
    let materialItems: [MaterialItem]
    let quoteItems: [QuoteItem]
    let laborRecords: [LaborRecord]
    let dailyLogs: [DailyLog]
    let historyRecords: [HistoryRecord]
    let progressTasks: [ProgressTask]
    let siteTodos: [SiteTodo]
    let projectDrawings: [ProjectDrawing]
    let projectContacts: [ProjectContact]
    let projectFinancialRecords: [ProjectFinancialRecord]
    let projectDocuments: [ProjectDocument]
    let quickNotes: [QuickNote]
    let projectWarehouseMovements: [ProjectWarehouseMovement]
    let materialSheetDrafts: [MaterialSheetDraft]
}

struct DataStoreProjectDeletionResult {
    let projectId: UUID
    let snapshot: DataStoreProjectDeletionSnapshot
    let removedProject: Project?
    let deletedRecordCount: Int
    let source: ObjectIdentifier
    let epoch: UInt64
    let revision: UInt64
    let files: DataStoreProjectFileCleanupResult

    var isEmpty: Bool { removedProject == nil }
}

enum ProjectDeletionError: LocalizedError, Equatable {
    case outdated, saveFailed, undoSaveFailed, cleanupDeferred

    var errorDescription: String? {
        switch self {
        case .outdated: AppLocalization.string("数据已变化，请重新核对清理范围。")
        case .saveFailed: AppLocalization.string("project.delete.saveFailed")
        case .undoSaveFailed: AppLocalization.string("project.delete.undoSaveFailed")
        case .cleanupDeferred: AppLocalization.string("project.delete.cleanupDeferred")
        }
    }
}

extension DataStore {
    /// A timeout, another deletion and leaving the list can all commit before autosave.
    /// Never infer durability from elapsed time or from a completed save in a different epoch.
    func commitProjectDeletion(_ deletion: DataStoreProjectDeletionResult) async throws {
        guard isCurrentDeletion(deletion) else { throw ProjectDeletionError.outdated }
        do {
            try Task.checkCancellation()
            // Even after autosave, the actor verifies the current file before accepting a no-op.
            try await flushSaveOrThrow()
        } catch {
            guard isCurrentDeletion(deletion) else { throw ProjectDeletionError.outdated }
            if lastPersistedMutationRevision < deletion.revision {
                restoreProjectCascade(deletion)
                throw ProjectDeletionError.saveFailed
            }
            throw ProjectDeletionError.cleanupDeferred
        }
        guard isCurrentDeletion(deletion) else { throw ProjectDeletionError.outdated }
        guard !hasUnpersistedMutations, lastPersistedMutationRevision >= deletion.revision else {
            throw ProjectDeletionError.cleanupDeferred
        }
        do {
            try await withCleanupLease {
                try await cleanupDeletedProject(deletion)
            }
        } catch {
            StorageIssueLog.recordEvent("project.delete.cleanup_deferred", category: .fileStorage, error: error)
            throw ProjectDeletionError.cleanupDeferred
        }
    }

    /// The removal may already be on disk while the four-second undo banner is visible.
    /// A failed undo save must leave the restored rows editable and eligible for retry.
    func undoProjectDeletion(_ deletion: DataStoreProjectDeletionResult) async throws {
        guard isCurrentDeletion(deletion) else { throw ProjectDeletionError.outdated }
        restoreProjectCascade(deletion)
        let restoredRevision = mutationRevision
        do {
            try await flushSaveOrThrow()
        } catch {
            guard canEditBusinessData, persistenceEpoch == deletion.epoch,
                  projects.contains(where: { $0.id == deletion.projectId }) else { throw ProjectDeletionError.outdated }
            if hasUnpersistedMutations { scheduleSave() }
            throw ProjectDeletionError.undoSaveFailed
        }
        guard canEditBusinessData, persistenceEpoch == deletion.epoch,
              lastPersistedMutationRevision >= restoredRevision,
              projects.contains(where: { $0.id == deletion.projectId }) else { throw ProjectDeletionError.outdated }
    }

    private func isCurrentDeletion(_ deletion: DataStoreProjectDeletionResult) -> Bool {
        canEditBusinessData && !deletion.isEmpty && deletion.source == ObjectIdentifier(self)
            && persistenceEpoch == deletion.epoch && mutationRevision >= deletion.revision
            && !projects.contains { $0.id == deletion.projectId }
    }

    private func cleanupDeletedProject(_ deletion: DataStoreProjectDeletionResult) async throws {
        guard isCurrentDeletion(deletion), !hasUnpersistedMutations else { throw ProjectDeletionError.outdated }
        let revision = mutationRevision
        let url = storeURL
        let candidates = deletion.files
        if candidates.totalFileCount > 0 {
            let live = makeSnapshot(includePhotoFiles: false)
            let moved = try await FileIOTaskRunner.run {
                try candidates.quarantineUnreferencedFiles(in: live, storeURL: url)
            }
            // Ordinary edits remain possible under a cleanup lease. If anything changed
            // while the worker was moving files, put them back before releasing the lease.
            guard isCurrentDeletion(deletion), revision == mutationRevision,
                  !Task.isCancelled, draftsStillExclude(moved) else {
                await Task.detached(priority: .userInitiated) {
                    for entry in moved {
                        do { try FileQuarantineStore.restore(entry) } catch {
                            StorageIssueLog.recordEvent("project.delete.restore_failed", category: .fileStorage, error: error)
                        }
                    }
                }.value
                throw ProjectDeletionError.cleanupDeferred
            }
            let drawings = moved.filter { $0.category == .drawing }
            if !drawings.isEmpty {
                AppCADViewStateStore.discard(for: drawings.map { URL(fileURLWithPath: $0.originalPath) })
            }
        }
        // Draft removal is irreversible. Keep the final ID check and FIFO discard
        // together, with no suspension where an edit or restore could reuse an ID.
        try discardDeletedProjectDrafts(deletion)
    }

    private func draftsStillExclude(_ entries: [FileQuarantineEntry]) -> Bool {
        let photos = entries.filter { $0.category == .photoOriginal || $0.category == .photoThumbnail }
        if !photos.isEmpty {
            guard let keys = try? BusinessDraftStore.scoped(to: storeURL).pendingPhotoKeys(),
                  !photos.contains(where: { keys.contains(AttachmentStoragePath.comparisonKey($0.originalFileName)) }) else {
                return false
            }
        }
        let notes = entries.filter { $0.category == .quickNoteAttachment }.map(\.originalFileName)
        return notes.isEmpty || notes.excludingFileAliases(in: QuickNoteAttachmentStorage.referencedFileNames(for: [])).count == notes.count
    }

    private func discardDeletedProjectDrafts(_ deletion: DataStoreProjectDeletionResult) throws {
        let drafts = BusinessDraftStore.scoped(to: storeURL)
        let projectID = deletion.projectId
        let old = deletion.snapshot
        let logs = Set(dailyLogs.map(\.id))
        let todos = Set(siteTodos.map(\.id))
        let records = Set(projectFinancialRecords.map(\.id))
        for kind in QuickEntryKind.allCases { try drafts.discard(key: .quick(kind, projectID: projectID)) }
        for key in [BusinessDraftStore.Key.daily(projectID: projectID), .finance(projectID: projectID), .todo(projectID: projectID)] {
            try drafts.discard(key: key)
        }
        for log in old.dailyLogs where log.projectId == projectID && !logs.contains(log.id) {
            try drafts.discard(key: .dailyEdit(log.id))
        }
        for todo in old.siteTodos where todo.projectId == projectID && !todos.contains(todo.id) {
            try drafts.discard(key: .todoEdit(todo.id))
        }
        for record in old.projectFinancialRecords where record.projectId == projectID && !records.contains(record.id) {
            try drafts.discard(key: .financeEdit(record.id))
        }
    }
}

private extension DataStoreProjectFileCleanupResult {
    func quarantineUnreferencedFiles(in live: BackupSnapshot, storeURL: URL) throws -> [FileQuarantineEntry] {
        var requests: [FileQuarantineStore.QuarantineRequest] = []
        func add(_ names: Set<String>, _ category: FileQuarantineCategory, resolve: (String) throws -> URL) throws {
            for name in names where !name.isEmpty {
                try Task.checkCancellation()
                requests.append(.init(sourceURL: try resolve(name), category: category, originalFileName: name))
            }
        }
        if !photoFileNames.isEmpty {
            let livePhotos = PhotoStorage.referencedFileNames(logs: live.dailyLogs, todos: live.siteTodos, projects: live.projects)
            let drafts = try BusinessDraftStore.scoped(to: storeURL).pendingPhotoKeys()
            let unused = photoFileNames.excludingFileAliases(in: livePhotos).filter {
                !drafts.contains(AttachmentStoragePath.comparisonKey($0))
            }
            try add(unused, .photoOriginal, resolve: PhotoStorage.validatedFileURL(for:))
            try add(unused, .photoThumbnail, resolve: PhotoStorage.validatedThumbnailFileURL(for:))
        }
        let drawings = drawingFileNames.excludingFileAliases(in: live.projectDrawings.map(\.fileName))
        let documents = projectDocumentFileNames.excludingFileAliases(in: live.projectDocuments.map(\.fileName))
        let attachments = QuickNoteAttachmentStorage.referencedFileNames(
            for: live.quickNotes,
            extraAttachments: live.constructionMethods.flatMap { $0.attachments + $0.tutorialAttachments }
        )
        try add(drawings, .drawing, resolve: DrawingStorage.validatedFileURL(for:))
        try add(documents, .projectDocument, resolve: ProjectDocumentStorage.validatedFileURL(for:))
        try add(quickNoteAttachmentFileNames.excludingFileAliases(in: attachments),
                .quickNoteAttachment, resolve: QuickNoteAttachmentStorage.validatedFileURL(for:))
        try Task.checkCancellation()
        return try FileQuarantineStore.quarantineGroupAtomically(requests).movedEntries
    }
}
