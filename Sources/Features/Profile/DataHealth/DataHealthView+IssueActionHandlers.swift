import Foundation

extension DataHealthView {
    func performIssueAction(_ action: DataHealthIssueAction, for issue: DataHealthIssue) {
        switch action.kind {
        case .navigate:
            break
        case .repair(let repair):
            Task { await repairDataHealthIssue(issue, repair: repair) }
        case .moveOrphanFileToTrash(let file):
            Task { await moveOrphanFileToTrash(file, issue: issue) }
        case .createTodo:
            Task { await createDataHealthRepairTodo(for: issue) }
        }
    }

    private func hasRepair(_ repair: DataHealthIssueRepair, for id: String) -> Bool {
        issueSections.contains { section in
            section.items.contains { item in
                item.id == id && item.actions.contains { action in
                    if case .repair(let current) = action.kind { return repair == current }
                    return false
                }
            }
        }
    }

    func repairDataHealthIssue(_ issue: DataHealthIssue, repair: DataHealthIssueRepair) async {
        guard !isRepairing else { return }
        isRepairing = true
        defer { isRepairing = false }
        guard await store.scanDataHealthNow(reason: .manual, includeSupplementalMetrics: false) != nil else { return }
        let stillInvalid = hasRepair(repair, for: issue.id)
        do {
            try store.requireMaintenanceAllowed()
        } catch {
            AppHaptics.warning()
            operationNotice = .info(error.localizedDescription)
            return
        }
        OperationAuditLog.record(
            action: .repair,
            outcome: .started,
            summary: issue.title,
            detail: issue.detail,
            source: "DataHealthView.issueAction"
        )

        let changed = stillInvalid && applyDataHealthIssueRepair(repair)
        guard changed else {
            OperationAuditLog.record(
                action: .repair,
                outcome: .cancelled,
                summary: issue.title,
                detail: loc("该项已不存在或无需修复"),
                source: "DataHealthView.issueAction"
            )
            AppHaptics.warning()
            operationNotice = .info(loc("该项已不存在或无需修复"))
            store.runDataHealthScanNow(reason: .manual)
            return
        }

        guard await persistRepair(summary: issue.title) else { return }
        store.runDataHealthScanNow(reason: .manual)
        OperationAuditLog.record(
            action: .repair,
            outcome: .succeeded,
            summary: issue.title,
            detail: issue.detail,
            source: "DataHealthView.issueAction"
        )
        AppHaptics.success()
        operationNotice = .info(loc("已修复该项"))
    }

    func moveOrphanFileToTrash(_ file: DataHealthOrphanFile, issue: DataHealthIssue) async {
        guard !isRepairing, let confirmed = latestScan?.fileSnapshot else { return }
        isRepairing = true
        defer { isRepairing = false }
        OperationAuditLog.record(
            action: .cleanup,
            outcome: .started,
            summary: loc("移入回收站"),
            detail: file.fileName,
            source: "DataHealthView.issueAction"
        )
        do {
            try await quarantineOrphans(confirmed: confirmed, selection: file)
            store.runDataHealthScanNow(reason: .manual)
            OperationAuditLog.record(
                action: .cleanup,
                outcome: .succeeded,
                summary: issue.title,
                detail: file.fileName,
                source: "DataHealthView.issueAction"
            )
            AppHaptics.success()
            operationNotice = .info(loc("已移入回收站，可在存储清理中恢复"))
        } catch {
            store.runDataHealthScanNow(reason: .manual)
            OperationAuditLog.record(
                action: .cleanup,
                outcome: .failed,
                summary: issue.title,
                detail: "\(file.fileName): \(error.localizedDescription)",
                source: "DataHealthView.issueAction"
            )
            AppHaptics.error()
            operationNotice = .info(error.localizedDescription)
        }
    }

    /// Use the same recoverable, revision-checked file transaction as project cleanup.
    func quarantineOrphans(confirmed: DataHealthScanFileSnapshot, selection: DataHealthOrphanFile? = nil) async throws {
        let days = UserPreferencesStore.shared.int(
            UserPreferenceKeys.storageCleanupTrashRetentionDays, default: StorageCleanupTrashRetentionOption.defaultDays
        )
        let retention = StorageCleanupTrashRetentionOption.normalizedDays(days)
        let summary = loc("清理孤立原文件")
        try await store.withCleanupLease {
            let version = store.dataVersion
            let epoch = store.persistenceEpoch
            let input = DataHealthScanInput(store: store)
            let worker = store.dataHealthWorker
            let current = try await worker.scan(input: input, reason: .manual, includeSupplementalMetrics: false)
            try requireCurrentRevision(version, epoch: epoch)
            let live = current.fileSnapshot
            let pending = try await FileIOTaskRunner.run(priority: .userInitiated) {
                let plan = confirmed.orphanCleanupPlan(rechecking: live, selection: selection)
                guard plan.totalFileCount > 0 else {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("该文件已不存在或无法处理"))
                }
                let empty = StorageCleanupUndoSnapshot(
                    dailyLogs: [], siteTodos: [], quickNotes: [], projectDrawings: [],
                    projectDocuments: [], projectFinancialRecords: [], projectWarehouseMovements: []
                )
                return try StorageCleanupTrashStore.quarantine(
                    plan: plan, snapshot: empty.scopedForRestoration(after: empty), summary: summary, retentionDays: retention
                )
            }
            do {
                try requireCurrentRevision(version, epoch: epoch)
                _ = try await FileIOTaskRunner.run(priority: .userInitiated) {
                    try StorageCleanupTrashStore.finishCleanup(pending)
                }
            } catch {
                await Task.detached(priority: .userInitiated) {
                    StorageCleanupTrashStore.rollbackUnappliedCleanup(pending)
                }.value
                throw error
            }
        }
    }

    private func requireCurrentRevision(_ version: UUID, epoch: UInt64) throws {
        try Task.checkCancellation()
        guard version == store.dataVersion, epoch == store.persistenceEpoch, store.canEditBusinessData else {
            throw DataStore.PersistenceBlockedError(message: loc("数据已变化，请重新核对清理范围。"))
        }
    }

    func createDataHealthRepairTodo(for issue: DataHealthIssue) async {
        let projectID = issue.effectiveProjectId
        guard !isRepairing, canCreateRepairTodo(projectID: projectID) else { return }
        isRepairing = true
        defer { isRepairing = false }
        let marker = "[data-health-issue:\(issue.id)]"
        let hasDuplicate = store.siteTodos.contains { todo in
            !todo.isDone && todo.note.contains(marker)
        }
        guard !hasDuplicate else {
            AppHaptics.warning()
            operationNotice = .info(loc("该问题的专项待办已存在"))
            return
        }

        let todo = SiteTodo(
            title: String(format: loc("处理：%@"), issue.title),
            dueDate: .day(CalendarDay(date: Date())),
            priority: .high,
            issueType: .general,
            note: [
                issue.detail,
                marker
            ].filter { !$0.isEmpty }.joined(separator: "\n"),
            projectId: projectID
        )
        await saveRepairTodo(todo, success: loc("已生成专项待办"))
    }

    func canCreateRepairTodo(projectID: UUID?) -> Bool {
        do {
            try store.requireBusinessWritesAllowed()
            try store.requireMaintenanceAllowed()
            if let projectID, !projectIdSet.contains(projectID) {
                throw DataStore.PersistenceBlockedError(message: loc("项目不存在"))
            }
            return true
        } catch {
            AppHaptics.warning()
            operationNotice = .info(error.localizedDescription)
            return false
        }
    }

    func saveRepairTodo(_ todo: SiteTodo, success: String) async {
        store.insertSiteTodoAtTop(todo)
        let version = store.dataVersion
        guard await persistRepair(summary: todo.title) else {
            if version == store.dataVersion, store.canEditBusinessData {
                _ = store.removeSiteTodos(ids: [todo.id])
                store.scheduleSave()
            }
            return
        }
        AppHaptics.success()
        operationNotice = .info(success)
    }

    func persistRepair(summary: String) async -> Bool {
        do {
            let epoch = store.persistenceEpoch
            try await store.flushSaveOrThrow()
            guard epoch == store.persistenceEpoch, store.canEditBusinessData else {
                throw DataStore.PersistenceBlockedError(message: loc("数据已变化，请重新核对清理范围。"))
            }
            return true
        } catch {
            OperationAuditLog.record(action: .repair, outcome: .failed, summary: summary,
                                     detail: error.localizedDescription, source: "DataHealthView")
            AppHaptics.error()
            operationNotice = .info(error.localizedDescription)
            return false
        }
    }
}

extension DataHealthScanFileSnapshot {
    func orphanCleanupPlan(rechecking live: Self, selection: DataHealthOrphanFile?) -> DeferredProjectFileCleanupPlan {
        func names(_ kind: DataHealthOrphanFileKind, _ path: KeyPath<Self, [String]>) -> Set<String> {
            let current = Set(self[keyPath: path]).intersection(live[keyPath: path])
            guard let selection else { return current }
            return selection.kind == kind && current.contains(selection.fileName) ? [selection.fileName] : []
        }
        return DeferredProjectFileCleanupPlan(
            photoFileNames: names(.photo, \.orphanPhotoFileNames),
            quickNoteAttachmentFileNames: names(.quickNoteAttachment, \.orphanQuickNoteAttachmentFileNames),
            projectDocumentFileNames: names(.projectDocument, \.orphanDocumentFileNames),
            drawingFileNames: names(.drawing, \.orphanDrawingFileNames)
        )
    }
}
