import Foundation

extension ProjectDetailFinanceDocumentActions {
    @MainActor
    static func executeDocumentDeletion(
        ids: Set<UUID>,
        store: DataStore,
        documentCleanupMode: LinkedDocumentCleanupMode,
        audit: DataStoreDeletionAuditContext? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DocumentDeletionExecution? {
        guard !ids.isEmpty else { return nil }
        let targets = store.projectDocuments.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return nil }

        let survivingFileNames = Set(
            store.projectDocuments
                .filter { !ids.contains($0.id) }
                .map(\.fileName)
        )
        let removableFileNames = Array(
            Set(targets.map(\.fileName)).sorted().excludingFileAliases(in: survivingFileNames)
        ).sorted()
        let deferredFileCleanup: DataStoreDeferredFileCleanup?
        switch documentCleanupMode {
        case .deferred:
            deferredFileCleanup = nil
        case .immediate:
            deferredFileCleanup = DataStoreDeferredFileCleanup.projectDocumentFiles(
                removableFileNames,
                summary: "projectDetail.documentFile"
            )
        }

        let documentDeletion = store.removeProjectDocuments(
            ids: ids,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
        guard !documentDeletion.isEmpty else { return nil }

        var financialRecords = store.projectFinancialRecords
        for index in financialRecords.indices {
            financialRecords[index].linkedDocumentIds.removeAll { ids.contains($0) }
        }
        store.replaceProjectFinancialRecords(financialRecords)

        var warehouseMovements = store.projectWarehouseMovements
        for index in warehouseMovements.indices {
            warehouseMovements[index].linkedDocumentIds.removeAll { ids.contains($0) }
        }
        store.replaceProjectWarehouseMovements(warehouseMovements)
        return DocumentDeletionExecution(
            documentDeletion: documentDeletion,
            removableDocumentFileNames: removableFileNames
        )
    }

    @MainActor
    static func executeFinancialRecordDeletion(
        ids: Set<UUID>,
        deleteLinkedDocuments: Bool,
        store: DataStore,
        documentCleanupMode: LinkedDocumentCleanupMode,
        financialAudit: DataStoreDeletionAuditContext? = nil,
        recordsAuditImmediately: Bool = false
    ) -> FinancialRecordDeletionExecution? {
        guard !ids.isEmpty else { return nil }

        let recordsToDelete = store.projectFinancialRecords.filter { ids.contains($0.id) }
        guard !recordsToDelete.isEmpty else { return nil }
        let targetDocumentIds = exclusivelyLinkedDocumentIDs(ids: ids, recordsToDelete: recordsToDelete, store: store)

        let removableFileNames = removeOrUnlinkFinancialDocuments(
            targetDocumentIds: targetDocumentIds, deleteLinkedDocuments: deleteLinkedDocuments,
            store: store, documentCleanupMode: documentCleanupMode,
            recordsAuditImmediately: recordsAuditImmediately
        )

        let financialDeletion = store.removeProjectFinancialRecords(
            ids: ids,
            audit: financialAudit,
            recordsAuditImmediately: recordsAuditImmediately
        )
        guard !financialDeletion.isEmpty else { return nil }
        if case .immediate = documentCleanupMode {
            let drafts = BusinessDraftStore.scoped(to: store.storeURL)
            for row in financialDeletion.removed { try? drafts.discard(key: .financeEdit(row.id)) }
        }
        var retained = store.projectDocuments
        var changed = false
        for i in retained.indices where retained[i].linkedFinancialRecordId.map(ids.contains) == true {
            retained[i].linkedFinancialRecordId = nil
            changed = true
        }
        if changed { store.replaceProjectDocuments(retained) }
        return FinancialRecordDeletionExecution(
            financialDeletion: financialDeletion,
            removableDocumentFileNames: removableFileNames,
            linkedDocumentCount: targetDocumentIds.count
        )
    }

    @MainActor
    private static func removeOrUnlinkFinancialDocuments(
        targetDocumentIds: Set<UUID>,
        deleteLinkedDocuments: Bool,
        store: DataStore,
        documentCleanupMode: LinkedDocumentCleanupMode,
        recordsAuditImmediately: Bool
    ) -> [String] {
        var removableFileNames: [String] = []
        if deleteLinkedDocuments {
            if !targetDocumentIds.isEmpty {
                let survivingFileNames = Set(
                    store.projectDocuments
                        .filter { !targetDocumentIds.contains($0.id) }
                        .map(\.fileName)
                )
                removableFileNames = Array(
                    Set(
                        store.projectDocuments
                            .filter { targetDocumentIds.contains($0.id) }
                            .map(\.fileName)
                    ).sorted().excludingFileAliases(in: survivingFileNames)
                ).sorted()

                let deferredFileCleanup: DataStoreDeferredFileCleanup?
                switch documentCleanupMode {
                case .deferred:
                    deferredFileCleanup = nil
                case .immediate:
                    deferredFileCleanup = DataStoreDeferredFileCleanup.projectDocumentFiles(
                        removableFileNames,
                        summary: "projectDetail.financialLinkedDocumentFiles"
                    )
                }
                store.removeProjectDocuments(
                    ids: targetDocumentIds,
                    deferredFileCleanup: deferredFileCleanup,
                    recordsAuditImmediately: recordsAuditImmediately
                )
                var financialRecords = store.projectFinancialRecords
                for index in financialRecords.indices {
                    financialRecords[index].linkedDocumentIds.removeAll { targetDocumentIds.contains($0) }
                }
                store.replaceProjectFinancialRecords(financialRecords)

                var warehouseMovements = store.projectWarehouseMovements
                for index in warehouseMovements.indices {
                    warehouseMovements[index].linkedDocumentIds.removeAll { targetDocumentIds.contains($0) }
                }
                store.replaceProjectWarehouseMovements(warehouseMovements)
            }
        } else if !targetDocumentIds.isEmpty {
            var projectDocuments = store.projectDocuments
            for index in projectDocuments.indices {
                guard targetDocumentIds.contains(projectDocuments[index].id) else { continue }
                projectDocuments[index].linkedFinancialRecordId = nil
            }
            store.replaceProjectDocuments(projectDocuments)
        }

        return removableFileNames
    }

    static func linkedDocuments(for record: ProjectFinancialRecord, documents: [ProjectDocument]) -> [ProjectDocument] {
        let idSet = Set(record.linkedDocumentIds)
        return documents.filter { $0.projectId == record.projectId && ($0.linkedFinancialRecordId == record.id || idSet.contains($0.id)) }
    }

    @MainActor
    private static func exclusivelyLinkedDocumentIDs(
        ids: Set<UUID>, recordsToDelete: [ProjectFinancialRecord], store: DataStore
    ) -> Set<UUID> {
        let documentProjectIDs = Dictionary(uniqueKeysWithValues: store.projectDocuments.map { ($0.id, $0.projectId) })
        let recordProjectIDs = Dictionary(uniqueKeysWithValues: recordsToDelete.map { ($0.id, $0.projectId) })
        let linkedDocumentIds = Set(recordsToDelete.flatMap { record in
            record.linkedDocumentIds.filter { documentProjectIDs[$0] == record.projectId }
        })
        let linkedByRecordFieldIds: Set<UUID> = Set(
            store.projectDocuments.compactMap { document in
                guard let linkedId = document.linkedFinancialRecordId,
                      recordProjectIDs[linkedId] == document.projectId else { return nil }
                return document.id
            }
        )
        let survivingFinancialLinks = Set(
            store.projectFinancialRecords
                .filter { !ids.contains($0.id) }
                .flatMap(\.linkedDocumentIds)
        )
        let warehouseLinks = Set(store.projectWarehouseMovements.flatMap(\.linkedDocumentIds))
        let changeOrderLinks = Set(store.projects.flatMap(\.changeOrders).flatMap(\.documentIDs))
        return linkedDocumentIds
            .union(linkedByRecordFieldIds)
            .subtracting(survivingFinancialLinks)
            .subtracting(warehouseLinks)
            .subtracting(store.projectDrawings.flatMap(\.linkedDocumentIDs))
            .subtracting(changeOrderLinks)
            .subtracting(store.projects.flatMap(\.acceptanceRecords).compactMap(\.archivedDocumentID))
    }
}
