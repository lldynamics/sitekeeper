import Foundation

struct StorageCleanupRecordChange<Record: Codable & Sendable>: Codable, Sendable {
    let before: Record
    let after: Record?
}

/// Only records changed by this cleanup are retained. Later edits remain owned by the live store.
struct StorageCleanupRestoreDelta: Codable, Sendable {
    // Optional for cleanup manifests written before change order support.
    let removedOrderDocuments: [UUID: [UUID: [UUID]]]?
    // Project and acceptance IDs scope each link. Old manifests omit these fields.
    let removedAcceptancePhotos: [UUID: [UUID: [String]]]?
    let removedAcceptanceDocuments: [UUID: [UUID: UUID]]?
    let dailyLogs: [StorageCleanupRecordChange<DailyLog>]
    let siteTodos: [StorageCleanupRecordChange<SiteTodo>]
    let quickNotes: [StorageCleanupRecordChange<QuickNote>]
    let projectDrawings: [StorageCleanupRecordChange<ProjectDrawing>]
    let projectDocuments: [StorageCleanupRecordChange<ProjectDocument>]
    let projectFinancialRecords: [StorageCleanupRecordChange<ProjectFinancialRecord>]
    let projectWarehouseMovements: [StorageCleanupRecordChange<ProjectWarehouseMovement>]

    init(before: StorageCleanupUndoSnapshot, after updated: StorageCleanupUndoSnapshot) throws {
        var removed: [UUID: [UUID: [UUID]]] = [:]
        let removedDocumentIDs = Set(before.projectDocuments.map(\.id)).subtracting(updated.projectDocuments.map(\.id))
        for project in before.projects ?? [] {
            for order in project.changeOrders {
                let ids = order.documentIDs.filter(removedDocumentIDs.contains)
                if !ids.isEmpty { removed[project.id, default: [:]][order.id] = ids }
            }
        }
        removedOrderDocuments = removed
        let links = Self.removedAcceptanceLinks(before: before.projects ?? [], after: updated.projects ?? [])
        removedAcceptancePhotos = links.photos
        removedAcceptanceDocuments = links.documents
        // Cleanup only removes these references. Do not serialize complete CAD
        // workspaces or unrelated project records just to decide whether they changed.
        dailyLogs = try Self.changes(before.dailyLogs, updated.dailyLogs) {
            $0.photoFileName == $1.photoFileName && $0.photos.map(\.id) == $1.photos.map(\.id)
        }
        siteTodos = try Self.changes(before.siteTodos, updated.siteTodos) {
            $0.rectificationBeforePhotoFileName == $1.rectificationBeforePhotoFileName &&
            $0.rectificationAfterPhotoFileName == $1.rectificationAfterPhotoFileName &&
            $0.cadAnchor?.drawingID == $1.cadAnchor?.drawingID
        }
        quickNotes = try Self.changes(before.quickNotes, updated.quickNotes) {
            $0.attachments.map(\.id) == $1.attachments.map(\.id)
        }
        projectDrawings = try Self.changes(before.projectDrawings, updated.projectDrawings) {
            $0.linkedDocumentIDs == $1.linkedDocumentIDs && $0.cadWorkspace?.references == $1.cadWorkspace?.references
        }
        projectDocuments = try Self.changes(before.projectDocuments, updated.projectDocuments) {
            $0.replacesDocumentId == $1.replacesDocumentId && $0.replacedByDocumentId == $1.replacedByDocumentId &&
            $0.versionState == $1.versionState
        }
        projectFinancialRecords = try Self.changes(before.projectFinancialRecords, updated.projectFinancialRecords) {
            $0.linkedDocumentIds == $1.linkedDocumentIds
        }
        projectWarehouseMovements = try Self.changes(before.projectWarehouseMovements, updated.projectWarehouseMovements) {
            $0.linkedDocumentIds == $1.linkedDocumentIds
        }
    }

    @MainActor
    func restore(into store: DataStore) {
        apply(restoring(.capture(from: store)), to: store)
    }

    @MainActor
    func apply(_ restored: StorageCleanupUndoSnapshot, to store: DataStore) {
        store.projectStore.withBatchUpdates {
            if !dailyLogs.isEmpty { store.replaceDailyLogs(restored.dailyLogs) }
            if !siteTodos.isEmpty { store.replaceSiteTodos(restored.siteTodos) }
            if !quickNotes.isEmpty { store.replaceQuickNotes(restored.quickNotes) }
            if !projectDocuments.isEmpty { store.replaceProjectDocuments(restored.projectDocuments) }
            if !projectDrawings.isEmpty { store.replaceProjectDrawings(restored.projectDrawings) }
            if !projectFinancialRecords.isEmpty { store.replaceProjectFinancialRecords(restored.projectFinancialRecords) }
            if !projectWarehouseMovements.isEmpty { store.replaceProjectWarehouseMovements(restored.projectWarehouseMovements) }
            if removedOrderDocuments?.isEmpty == false || hasAcceptanceChanges, let projects = restored.projects {
                store.replaceProjects(projects)
            }
        }
    }

    /// Merge on a worker. Only publish the touched collections if the captured
    /// version still matches the live store after the file copies finish.
    func restoring(_ input: StorageCleanupUndoSnapshot) -> StorageCleanupUndoSnapshot {
        var snapshot = input
        let projectIDs = Set((snapshot.projects ?? []).map(\.id))
        func projectExists(_ id: UUID?) -> Bool { id.map(projectIDs.contains) ?? true }
        snapshot.dailyLogs = Self.merge(dailyLogs, into: snapshot.dailyLogs, canRestore: { projectExists($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            if current.photoFileName == after.photoFileName { current.photoFileName = before.photoFileName }
            current.photos = Self.restoreRemoved(before.photos, after: after.photos, current: current.photos)
        }
        snapshot.quickNotes = Self.merge(quickNotes, into: snapshot.quickNotes, canRestore: { projectExists($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            current.attachments = Self.restoreRemoved(before.attachments, after: after.attachments, current: current.attachments)
        }
        if !siteTodos.isEmpty { restoreTodos(into: &snapshot, projectIDs: projectIDs) }
        if !projectDocuments.isEmpty || removedOrderDocuments?.isEmpty == false {
            restoreDocuments(into: &snapshot, projectIDs: projectIDs)
        }
        if hasAcceptanceChanges { restoreAcceptanceLinks(into: &snapshot) }
        if !projectDrawings.isEmpty { restoreDrawings(into: &snapshot, projectIDs: projectIDs) }
        guard !projectFinancialRecords.isEmpty || !projectWarehouseMovements.isEmpty else { return snapshot }
        let documentIDs = Set(snapshot.projectDocuments.map(\.id))
        snapshot.projectFinancialRecords = Self.merge(projectFinancialRecords, into: snapshot.projectFinancialRecords, canRestore: { projectExists($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            current.linkedDocumentIds = Self.restoreRemovedIDs(before.linkedDocumentIds, after: after.linkedDocumentIds, current: current.linkedDocumentIds, available: documentIDs)
        }
        snapshot.projectWarehouseMovements = Self.merge(projectWarehouseMovements, into: snapshot.projectWarehouseMovements, canRestore: { projectExists($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            current.linkedDocumentIds = Self.restoreRemovedIDs(before.linkedDocumentIds, after: after.linkedDocumentIds, current: current.linkedDocumentIds, available: documentIDs)
        }
        return snapshot
    }

    private func restoreTodos(into snapshot: inout StorageCleanupUndoSnapshot, projectIDs: Set<UUID>) {
        let liveDrawingIDs = Set(snapshot.projectDrawings.map(\.id))
        let restoredDrawings = Dictionary(projectDrawings.compactMap { change -> (UUID, ProjectDrawing)? in
            guard change.after == nil, projectIDs.contains(change.before.projectId),
                  !liveDrawingIDs.contains(change.before.id) else { return nil }
            return (change.before.id, change.before)
        }, uniquingKeysWith: { first, _ in first })
        func projectExists(_ id: UUID?) -> Bool { id.map(projectIDs.contains) ?? true }
        snapshot.siteTodos = Self.merge(siteTodos, into: snapshot.siteTodos, canRestore: { projectExists($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            if current.rectificationBeforePhotoFileName == after.rectificationBeforePhotoFileName {
                current.rectificationBeforePhotoFileName = before.rectificationBeforePhotoFileName
            }
            if current.rectificationAfterPhotoFileName == after.rectificationAfterPhotoFileName {
                current.rectificationAfterPhotoFileName = before.rectificationAfterPhotoFileName
            }
            if let anchor = before.cadAnchor, after.cadAnchor == nil, current.cadAnchor == nil,
               current.drawingIssueLocation == after.drawingIssueLocation,
               current.drawingIssueLayerOrPage == after.drawingIssueLayerOrPage,
               let drawing = restoredDrawings[anchor.drawingID], drawing.projectId == current.projectId {
                current.cadAnchor = anchor
            }
        }
    }

    private func restoreDocuments(into snapshot: inout StorageCleanupUndoSnapshot, projectIDs: Set<UUID>) {
        let financialIDs = Set(snapshot.projectFinancialRecords.map(\.id))
        let existingDocumentIDs = Set(snapshot.projectDocuments.map(\.id))
        let restoredDocumentIDs = Set(projectDocuments.filter { $0.after == nil && !existingDocumentIDs.contains($0.before.id) }.map { $0.before.id })
        let availableDocuments = Dictionary((snapshot.projectDocuments + projectDocuments.filter {
            $0.after == nil && projectIDs.contains($0.before.projectId)
        }.map(\.before)).map { ($0.id, $0.projectId) }, uniquingKeysWith: { current, _ in current })
        snapshot.projectDocuments = Self.merge(projectDocuments, into: snapshot.projectDocuments, canRestore: { projectIDs.contains($0.projectId) }) { before, after, current in
            guard current.projectId == before.projectId else { return }
            if let id = before.replacesDocumentId, current.replacesDocumentId == after.replacesDocumentId,
               availableDocuments[id] == current.projectId { current.replacesDocumentId = id }
            if let id = before.replacedByDocumentId, current.replacedByDocumentId == after.replacedByDocumentId,
               availableDocuments[id] == current.projectId {
                current.replacedByDocumentId = id
                if current.versionState == after.versionState { current.versionState = before.versionState }
            }
        }.map { document in
            var value = document
            if restoredDocumentIDs.contains(value.id), let id = value.linkedFinancialRecordId, !financialIDs.contains(id) { value.linkedFinancialRecordId = nil }
            return value
        }
        if let removedOrderDocuments, !removedOrderDocuments.isEmpty {
            var projects = snapshot.projects ?? []
            for i in projects.indices {
                let pid = projects[i].id
                guard let orders = removedOrderDocuments[pid] else { continue }
                for j in projects[i].changeOrders.indices {
                    let order = projects[i].changeOrders[j]
                    guard let ids = orders[order.id] else { continue }
                    projects[i].changeOrders[j].documentIDs += ids.filter {
                        availableDocuments[$0] == pid && !order.documentIDs.contains($0)
                    }
                }
            }
            snapshot.projects = projects
        }
    }

    private func restoreDrawings(into snapshot: inout StorageCleanupUndoSnapshot, projectIDs: Set<UUID>) {
        var drawings = snapshot.projectDrawings
        var existingIDs = Set(drawings.map(\.id))
        let todoProjects = Dictionary(snapshot.siteTodos.compactMap { item in item.projectId.map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        let logProjects = Dictionary(snapshot.dailyLogs.compactMap { item in item.projectId.map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        let documentProjects = Dictionary(snapshot.projectDocuments.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        let indices = Dictionary(drawings.indices.map { (drawings[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        let availableDrawings = Dictionary((drawings + projectDrawings.filter {
            $0.after == nil && projectIDs.contains($0.before.projectId)
        }.map(\.before)).map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        for change in projectDrawings {
            guard let after = change.after, let i = indices[change.before.id],
                  drawings[i].projectId == change.before.projectId else { continue }
            let current = drawings[i]
            drawings[i].linkedDocumentIDs = Self.restoreRemovedIDs(change.before.linkedDocumentIDs,
                after: after.linkedDocumentIDs, current: current.linkedDocumentIDs,
                available: Set(change.before.linkedDocumentIDs.filter { documentProjects[$0] == current.projectId }))
            if current.fileName == after.fileName, current.version == after.version,
               var links = current.cadWorkspace?.references {
                for (key, id) in change.before.cadWorkspace?.references ?? [:]
                    where after.cadWorkspace?.references?[key] == nil && links[key] == nil && availableDrawings[id] == current.projectId {
                    links[key] = id
                }
                drawings[i].cadWorkspace?.references = links
            }
        }
        for change in projectDrawings where change.after == nil {
            var drawing = change.before
            guard projectIDs.contains(drawing.projectId), existingIDs.insert(drawing.id).inserted else { continue }
            drawing.linkedTodoIDs = drawing.linkedTodoIDs.filter { todoProjects[$0] == drawing.projectId }
            drawing.linkedLogIDs = drawing.linkedLogIDs.filter { logProjects[$0] == drawing.projectId }
            drawing.linkedDocumentIDs = drawing.linkedDocumentIDs.filter { documentProjects[$0] == drawing.projectId }
            if let links = drawing.cadWorkspace?.references {
                let projectId = drawing.projectId
                drawing.cadWorkspace?.references = links.filter { availableDrawings[$0.value] == projectId }
            }
            if drawing.isCurrentVersion, drawings.contains(where: {
                $0.projectId == drawing.projectId && $0.name == drawing.name && $0.isCurrentVersion
            }) {
                drawing.isCurrentVersion = false
            }
            drawings.append(drawing)
        }
        snapshot.projectDrawings = drawings
    }

    private static func changes<Record: Identifiable & Codable & Sendable>(
        _ before: [Record], _ after: [Record], unchanged: (Record, Record) -> Bool
    ) throws -> [StorageCleanupRecordChange<Record>] {
        try Task.checkCancellation()
        let afterByID = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return before.compactMap { record in
            let current = afterByID[record.id]
            if let current, unchanged(record, current) { return nil }
            return StorageCleanupRecordChange(before: record, after: current)
        }
    }

    private static func merge<Record: Identifiable & Codable & Sendable>(
        _ changes: [StorageCleanupRecordChange<Record>], into current: [Record],
        canRestore: (Record) -> Bool, update: (Record, Record, inout Record) -> Void
    ) -> [Record] {
        guard !changes.isEmpty else { return current }
        var result = current
        var indices = Dictionary(result.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for change in changes where canRestore(change.before) {
            if let after = change.after {
                // An existing record deleted after cleanup must stay deleted.
                guard let index = indices[change.before.id] else { continue }
                update(change.before, after, &result[index])
            } else if indices[change.before.id] == nil {
                indices[change.before.id] = result.count
                result.append(change.before)
            }
        }
        return result
    }

    private static func restoreRemoved<Item: Identifiable>(_ before: [Item], after: [Item], current: [Item]) -> [Item] {
        let retainedIDs = Set(after.map(\.id)).union(current.map(\.id))
        return current + before.filter { !retainedIDs.contains($0.id) }
    }

    private static func restoreRemovedIDs(_ before: [UUID], after: [UUID], current: [UUID], available: Set<UUID>) -> [UUID] {
        let retainedIDs = Set(after).union(current)
        return current + before.filter { !retainedIDs.contains($0) && available.contains($0) }
    }
}

private extension StorageCleanupRestoreDelta {
    var hasAcceptanceChanges: Bool {
        removedAcceptancePhotos?.isEmpty == false || removedAcceptanceDocuments?.isEmpty == false
    }

    static func removedAcceptanceLinks(before: [Project], after: [Project]) -> (
        photos: [UUID: [UUID: [String]]], documents: [UUID: [UUID: UUID]]
    ) {
        let projects = Dictionary(after.map { ($0.id, $0.acceptanceRecords) }, uniquingKeysWith: { first, _ in first })
        var photos: [UUID: [UUID: [String]]] = [:]
        var documents: [UUID: [UUID: UUID]] = [:]
        for project in before where !project.acceptanceRecords.isEmpty {
            guard let records = projects[project.id] else { continue }
            let remaining = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for record in project.acceptanceRecords {
                guard let current = remaining[record.id] else { continue }
                let names = record.photoFileNames.excludingFileAliases(in: current.photoFileNames)
                if !names.isEmpty { photos[project.id, default: [:]][record.id] = names }
                if let id = record.archivedDocumentID, current.archivedDocumentID == nil {
                    documents[project.id, default: [:]][record.id] = id
                }
            }
        }
        return (photos, documents)
    }

    func restoreAcceptanceLinks(into snapshot: inout StorageCleanupUndoSnapshot) {
        guard var projects = snapshot.projects else { return }
        let owners = Dictionary(snapshot.projectDocuments.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        for index in projects.indices {
            let projectID = projects[index].id
            let photos = removedAcceptancePhotos?[projectID]
            let documents = removedAcceptanceDocuments?[projectID]
            guard photos != nil || documents != nil else { continue }
            for j in projects[index].acceptanceRecords.indices {
                var record = projects[index].acceptanceRecords[j]
                if let names = photos?[record.id] {
                    let missing = names.excludingFileAliases(in: record.photoFileNames)
                    record.photoFileNames.append(contentsOf: missing)
                }
                if record.archivedDocumentID == nil, let id = documents?[record.id], owners[id] == projectID {
                    record.archivedDocumentID = id
                }
                projects[index].acceptanceRecords[j] = record
            }
        }
        snapshot.projects = projects
    }
}

enum StorageCleanupRestoreError: LocalizedError {
    case legacySnapshot

    var errorDescription: String? {
        AppLocalization.string("此旧版清理批次缺少变更范围，无法安全恢复业务记录。为避免覆盖后续数据，本次未恢复；原文件仍保留在回收站。")
    }
}
