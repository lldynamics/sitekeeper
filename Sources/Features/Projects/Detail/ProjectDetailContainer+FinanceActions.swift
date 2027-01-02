import SwiftUI

@MainActor
struct ProjectDeletionUndoSnapshot {
    let projectDocuments: [ProjectDocument]
    let projectFinancialRecords: [ProjectFinancialRecord]
    let laborRecords: [LaborRecord]
    let projectWarehouseMovements: [ProjectWarehouseMovement]
    let drawings: [ProjectDrawing]
    let projects: [Project]

    init(_ store: DataStore) {
        projectDocuments = store.projectDocuments
        projectFinancialRecords = store.projectFinancialRecords
        laborRecords = store.laborRecords
        projectWarehouseMovements = store.projectWarehouseMovements
        drawings = store.projectDrawings
        projects = store.projects
    }

    func restore(in store: DataStore, deletedDocuments: Set<UUID>, deletedRecords: Set<UUID>) {
        let records = restoreRows(projectFinancialRecords, store.projectFinancialRecords, deletedRecords)
        store.replaceProjectFinancialRecords(mergeLinks(projectFinancialRecords, records, \.linkedDocumentIds, deletedDocuments: deletedDocuments))
        store.restoreFinancialLaborLinks(removedLaborLinks(deletedRecords))
        let old = Dictionary(projectDocuments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var docs = restoreRows(projectDocuments, store.projectDocuments, deletedDocuments)
        let indices = Dictionary(docs.indices.map { (docs[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        for i in docs.indices {
            guard let previous = old[docs[i].id] else { continue }
            if let id = previous.linkedFinancialRecordId, deletedRecords.contains(id), docs[i].linkedFinancialRecordId == nil {
                docs[i].linkedFinancialRecordId = id
            }
            if let parent = previous.replacesDocumentId, let j = indices[parent],
               deletedDocuments.contains(parent) || deletedDocuments.contains(docs[i].id) {
                let child = docs[i].id
                if (docs[i].replacesDocumentId == nil || docs[i].replacesDocumentId == parent) &&
                    (docs[j].replacedByDocumentId == nil || docs[j].replacedByDocumentId == child) {
                    docs[i].replacesDocumentId = parent
                    docs[j].replacedByDocumentId = child
                    if docs[j].versionState == .current, old[parent]?.versionState == .superseded { docs[j].versionState = .superseded }
                } else if deletedDocuments.contains(child) {
                    docs[i].replacesDocumentId = nil
                } else {
                    docs[j].replacedByDocumentId = nil
                }
            }
        }
        store.replaceProjectDocuments(docs)
        guard !deletedDocuments.isEmpty else { return }
        store.replaceProjectWarehouseMovements(mergeLinks(projectWarehouseMovements, store.projectWarehouseMovements, \.linkedDocumentIds, deletedDocuments: deletedDocuments))
        store.replaceProjectDrawings(mergeLinks(drawings, store.projectDrawings, \.linkedDocumentIDs, deletedDocuments: deletedDocuments))
        let oldProjects = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        store.replaceProjects(store.projects.map { project in
            guard let previous = oldProjects[project.id] else { return project }
            var value = project
            value.changeOrders = mergeLinks(previous.changeOrders, project.changeOrders, \.documentIDs, deletedDocuments: deletedDocuments)
            value.acceptanceRecords = restoredArchives(
                in: project, previous: previous, deleted: deletedDocuments,
                documentProject: { id in indices[id].map { docs[$0].projectId } }
            )
            return value
        })
    }

    private func removedLaborLinks(_ deletedRecords: Set<UUID>) -> [UUID: UUID] {
        guard !deletedRecords.isEmpty else { return [:] }
        return laborRecords.reduce(into: [:]) { links, record in
            if let id = record.linkedFinancialRecordID, deletedRecords.contains(id) { links[record.id] = id }
        }
    }

    private func mergeLinks<T: Identifiable>(_ old: [T], _ current: [T], _ key: WritableKeyPath<T, [UUID]>, deletedDocuments: Set<UUID>) -> [T] {
        let before = Dictionary(old.map { ($0.id, $0[keyPath: key]) }, uniquingKeysWith: { first, _ in first })
        return current.map { item in
            var value = item
            for (index, id) in (before[item.id] ?? []).enumerated()
            where deletedDocuments.contains(id) && !value[keyPath: key].contains(id) {
                value[keyPath: key].insert(id, at: min(index, value[keyPath: key].count))
            }
            return value
        }
    }

    private func restoredArchives(
        in project: Project, previous: Project, deleted: Set<UUID>, documentProject: (UUID) -> UUID?
    ) -> [ProjectAcceptanceRecord] {
        let links = previous.acceptanceRecords.reduce(into: [UUID: UUID]()) { result, record in
            result[record.id] = record.archivedDocumentID
        }
        return project.acceptanceRecords.map { record in
            guard record.archivedDocumentID == nil, let id = links[record.id],
                  deleted.contains(id), documentProject(id) == project.id else { return record }
            var restored = record
            restored.archivedDocumentID = id
            return restored
        }
    }

    private func restoreRows<T: Identifiable>(_ old: [T], _ current: [T], _ ids: Set<UUID>) -> [T] where T.ID == UUID {
        let missing = ids.subtracting(current.map(\.id))
        var result = current
        for (index, row) in old.enumerated() where missing.contains(row.id) {
            result.insert(row, at: min(index, result.count))
        }
        return result
    }
}

extension ProjectDetailContainer {
    func saveMaterial(_ updated: MaterialItem) {
        if store.updateMaterialItem(updated) {
            store.scheduleSave()
        }
    }

    func deleteMaterial(id: UUID) {
        flushPendingProjectDeletionIfNeeded()
        let snapshot = store.materialItems
        guard let target = snapshot.first(where: { $0.id == id }) else { return }

        store.removeMaterialItems(ids: Set([id]))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除材料"),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.replaceMaterialItems(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.materialItems,
                    deletedIDs: Set([id])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除项目材料 1 条"),
                detail: projectDetailAuditDetail([target.name]),
                source: "ProjectDetailView"
            )
        )
    }

    func saveQuote(_ updated: QuoteItem) {
        if store.updateQuoteItem(updated) {
            store.scheduleSave()
        }
    }

    func deleteQuote(id: UUID) {
        flushPendingProjectDeletionIfNeeded()
        let snapshot = store.quoteItems
        guard let target = snapshot.first(where: { $0.id == id }) else { return }

        store.removeQuoteItems(ids: Set([id]))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除报价"),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.replaceQuoteItems(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.quoteItems,
                    deletedIDs: Set([id])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除项目报价 1 条"),
                detail: projectDetailAuditDetail([target.name, target.versionName]),
                source: "ProjectDetailView"
            )
        )
    }

    func saveLabor(_ updated: LaborRecord) {
        if store.updateLaborRecord(updated) {
            store.scheduleSave()
        }
    }

    func deleteLabor(_ target: LaborRecord) {
        flushPendingProjectDeletionIfNeeded()
        let snapshot = store.laborRecords
        guard snapshot.contains(where: { $0.id == target.id }) else { return }

        store.removeLaborRecords(ids: Set([target.id]))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除人工记录"),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.replaceLaborRecords(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.laborRecords,
                    deletedIDs: Set([target.id])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除项目人工记录 1 条"),
                detail: projectDetailAuditDetail([target.date.storageText, target.teamName, target.workType]),
                source: "ProjectDetailView"
            )
        )
    }

    func saveProgress(_ updated: ProgressTask) {
        if projectStore.progressTasks.contains(where: { $0.id == updated.id }) {
            store.updateProgressTask(updated)
            store.scheduleSave()
        }
    }

    func deleteProgress(id: UUID) {
        flushPendingProjectDeletionIfNeeded()
        let snapshot = store.progressTasks
        guard let target = snapshot.first(where: { $0.id == id }) else { return }

        store.removeProgressTasks(ids: Set([id]))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除进度任务"),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.replaceProgressTasks(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.progressTasks,
                    deletedIDs: Set([id])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除项目进度任务 1 条"),
                detail: projectDetailAuditDetail([target.title, target.dueDate.storageText]),
                source: "ProjectDetailView"
            )
        )
    }

    func saveFinancialRecord(_ updated: ProjectFinancialRecord) {
        if projectStore.projectFinancialRecords.contains(where: { $0.id == updated.id }) {
            store.updateProjectFinancialRecord(updated)
            store.scheduleSave()
        }
    }

    func requestDeleteFinancialRecord(_ record: ProjectFinancialRecord) {
        requestDeleteFinancialRecords(ids: Set([record.id]))
    }

    func deleteFinancialRecords(ids: Set<UUID>) {
        requestDeleteFinancialRecords(ids: ids)
    }

    func requestDeleteFinancialRecords(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        financeState.pendingDeleteFinancialRecordIDs = ids
        financeState.showFinancialDeleteConfirm = true
    }

    func performDeleteFinancialRecords(deleteLinkedDocuments: Bool) {
        let ids = financeState.pendingDeleteFinancialRecordIDs
        financeState.pendingDeleteFinancialRecordIDs.removeAll()
        guard !ids.isEmpty else { return }

        flushPendingProjectDeletionIfNeeded()

        let undoSnapshot = ProjectDeletionUndoSnapshot(store)
        guard let deletion = ProjectDetailFinanceDocumentActions.executeFinancialRecordDeletion(
            ids: ids,
            deleteLinkedDocuments: deleteLinkedDocuments,
            store: store,
            documentCleanupMode: .deferred
        ) else { return }

        let message = deleteLinkedDocuments
            ? String(format: AppLocalization.string("已删除 %lld 条账目（含票据）"), Int64(deletion.financialDeletion.deletedCount))
            : String(format: AppLocalization.string("已删除 %lld 条账目"), Int64(deletion.financialDeletion.deletedCount))
        queueUndoableProjectDeletion(
            message: message,
            snapshot: undoSnapshot,
            removableDocumentFileNames: deletion.removableDocumentFileNames
        )
    }

    func linkedDocuments(for record: ProjectFinancialRecord) -> [ProjectDocument] {
        ProjectDetailFinanceDocumentActions.linkedDocuments(for: record, documents: projectStore.projectDocuments(for: record.projectId))
    }

    func linkDocument(_ documentID: UUID, to recordID: UUID) {
        guard let document = projectStore.projectDocuments.first(where: { $0.id == documentID }),
              projectStore.projectFinancialRecords.contains(where: { $0.id == recordID && $0.projectId == document.projectId }) else {
            return
        }

        let previousRecordID = document.linkedFinancialRecordId
        if let previousRecordID,
           previousRecordID != recordID {
            _ = store.mutateProjectFinancialRecord(id: previousRecordID) { record in
                record.linkedDocumentIds.removeAll { $0 == documentID }
            }
        }

        _ = store.mutateProjectDocument(id: documentID) { value in
            value.linkedFinancialRecordId = recordID
        }
        _ = store.mutateProjectFinancialRecord(id: recordID) { record in
            if !record.linkedDocumentIds.contains(documentID) {
                record.linkedDocumentIds.append(documentID)
            }
        }
        store.scheduleSave()
    }

    func deleteProjectDocumentWithUndo(_ document: ProjectDocument) {
        flushPendingProjectDeletionIfNeeded()

        let undoSnapshot = ProjectDeletionUndoSnapshot(store)
        guard let deletion = ProjectDetailFinanceDocumentActions.executeDocumentDeletion(
            ids: Set([document.id]),
            store: store,
            documentCleanupMode: .deferred
        ) else { return }

        queueUndoableProjectDeletion(
            message: AppLocalization.string("已删除票据资料"),
            snapshot: undoSnapshot,
            removableDocumentFileNames: deletion.removableDocumentFileNames
        )
    }

    func flushPendingProjectDeletionIfNeeded() {
        undoableDeletion.flushPendingCommit()
    }

    func projectDetailAuditDetail(_ parts: [String]) -> String {
        ([projectDetailAuditProjectName] + parts)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var projectDetailAuditProjectName: String {
        let projectName = projectStore.projects.first(where: { $0.id == projectId })?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return projectName.isEmpty ? AppLocalization.string("未命名项目") : projectName
    }

    private func queueUndoableProjectDeletion(
        message: String,
        snapshot: ProjectDeletionUndoSnapshot,
        removableDocumentFileNames: [String]
    ) {
        let removedDocuments = Set(snapshot.projectDocuments.map(\.id)).subtracting(store.projectDocuments.map(\.id))
        let removedRecords = Set(snapshot.projectFinancialRecords.map(\.id)).subtracting(store.projectFinancialRecords.map(\.id))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: message,
            commit: {
                let drafts = BusinessDraftStore.scoped(to: store.storeURL)
                for id in removedRecords.subtracting(store.projectFinancialRecords.map(\.id)) {
                    try? drafts.discard(key: .financeEdit(id))
                }
                DataStoreDeferredFileCleanup.projectDocumentFiles(
                    removableDocumentFileNames.excludingFileAliases(in: store.projectDocuments.map(\.fileName)),
                    summary: "projectDetail.undoDocumentFiles"
                )?.perform()
                store.scheduleSave()
            },
            undo: {
                snapshot.restore(in: store, deletedDocuments: removedDocuments, deletedRecords: removedRecords)
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: message,
                detail: String(format: AppLocalization.string("关联票据文件 %lld 个"), Int64(removableDocumentFileNames.count)),
                source: "ProjectDetailView"
            )
        )
    }

    @ViewBuilder
    func attachmentSheet(record: ProjectFinancialRecord, documents: [ProjectDocument]) -> some View {
        ProjectFinancialAttachmentSheet(
            initialRecord: record,
            onDetach: { document in
                guard let live = store.projectFinancialRecords.first(where: { $0.id == record.id }) else { return }
                ProjectDetailFinanceDocumentActions.detachDocument(document, from: live, store: store)
            },
            onAttach: { document in
                guard let live = store.projectFinancialRecords.first(where: { $0.id == record.id }) else { return }
                ProjectDetailFinanceDocumentActions.attachDocument(document, to: live, store: store)
            },
            onBulkSetCategory: { documents, category in
                let ids = Set(documents.map(\.id))
                var projectDocuments = store.projectDocuments
                for index in projectDocuments.indices where ids.contains(projectDocuments[index].id) {
                    projectDocuments[index].category = category
                }
                store.replaceProjectDocuments(projectDocuments)
                store.scheduleSave()
            },
            onScan: { data, pages in
                guard let live = store.projectFinancialRecords.first(where: { $0.id == record.id }) else { return }
                saveScannedDocument(target: scanTarget(for: live), data: data, pageCount: pages)
            },
            onImportFiles: { urls, settings in
                importProjectDocuments(urls, linkedFinancialRecordId: record.id, ledgerSettings: settings)
            },
            onImportImage: { image, note in
                importCapturedImage(image, note: note, linkedFinancialRecordId: record.id)
            }
        )
    }
}
