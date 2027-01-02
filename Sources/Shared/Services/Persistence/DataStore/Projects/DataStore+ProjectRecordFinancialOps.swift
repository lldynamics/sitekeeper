import Foundation

@MainActor
extension DataStore {
    func appendProjectFinancialRecord(_ record: ProjectFinancialRecord) {
        projectStore.appendFinancialRecordIncremental(record)
    }

    @discardableResult
    func updateProjectFinancialRecord(_ record: ProjectFinancialRecord) -> Bool {
        projectStore.updateFinancialRecordIncremental(record)
    }

    @discardableResult
    func mutateProjectFinancialRecord(
        id: UUID,
        _ mutation: (inout ProjectFinancialRecord) -> Void
    ) -> Bool {
        var current = projectFinancialRecords
        guard let index = current.firstIndex(where: { $0.id == id }) else { return false }
        mutation(&current[index])
        replaceProjectFinancialRecords(current)
        return true
    }

    func mergeProjectFinancialRecordsByID(_ records: [ProjectFinancialRecord]) {
        replaceProjectFinancialRecords(mergedUniqueByID(projectFinancialRecords, with: records))
    }

    @discardableResult
    func removeProjectFinancialRecords(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<ProjectFinancialRecord> {
        var result = removeElements(
            from: projectFinancialRecords,
            ids: ids,
            id: \.id,
            replace: replaceProjectFinancialRecords,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
        if !result.isEmpty {
            let removedIDs = Set(result.removed.map(\.id))
            var labor = laborRecords
            for index in labor.indices {
                guard let id = labor[index].linkedFinancialRecordID, removedIDs.contains(id) else { continue }
                result.laborFinancialLinks[labor[index].id] = id
                labor[index].linkedFinancialRecordID = nil
            }
            if !result.laborFinancialLinks.isEmpty { replaceLaborRecords(labor) }
            var documents = projectDocuments
            for index in documents.indices {
                guard let id = documents[index].linkedFinancialRecordId, removedIDs.contains(id) else { continue }
                result.documentFinancialLinks[documents[index].id] = id
                documents[index].linkedFinancialRecordId = nil
            }
            if !result.documentFinancialLinks.isEmpty { replaceProjectDocuments(documents) }
        }
        return result
    }

    func restoreProjectFinancialRecords(from deletion: DataStoreRemovalResult<ProjectFinancialRecord>) {
        replaceProjectFinancialRecords(deletion.restoredItems(current: projectFinancialRecords, id: \.id))
        restoreFinancialLaborLinks(deletion.laborFinancialLinks)
        guard !deletion.documentFinancialLinks.isEmpty else { return }
        let lookup = Dictionary(projectFinancialRecords.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        var documents = projectDocuments
        for index in documents.indices where documents[index].linkedFinancialRecordId == nil {
            guard let id = deletion.documentFinancialLinks[documents[index].id], lookup[id] == documents[index].projectId else { continue }
            documents[index].linkedFinancialRecordId = id
        }
        replaceProjectDocuments(documents)
    }

    func restoreFinancialLaborLinks(_ links: [UUID: UUID]) {
        guard !links.isEmpty else { return }
        let lookup = Dictionary(projectFinancialRecords.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        var labor = laborRecords
        for index in labor.indices where labor[index].linkedFinancialRecordID == nil {
            guard let id = links[labor[index].id], let projectID = lookup[id], projectID == labor[index].projectId else { continue }
            labor[index].linkedFinancialRecordID = id
        }
        replaceLaborRecords(labor)
    }
}
