import Foundation

@MainActor
extension DataStore {
    func appendCalculationHistory(
        tool: String,
        input: String,
        result: String,
        date: BusinessDateValue = .now(),
        projectId: UUID? = nil
    ) {
        let record = HistoryRecord(
            tool: tool,
            input: input,
            result: result,
            date: date,
            projectId: projectId
        )
        replaceHistoryRecords([record] + historyRecords)
        scheduleSave()
    }

    func mergeHistoryRecordsByID(_ records: [HistoryRecord]) {
        guard !records.isEmpty else { return }
        replaceHistoryRecords(mergedUniqueByID(historyRecords, with: records))
    }

    func restoreHistoryRecords(from deletion: DataStoreRemovalResult<HistoryRecord>) {
        replaceHistoryRecords(deletion.restoredItems(current: historyRecords, id: \.id))
    }

    @discardableResult
    func removeCalculationHistory(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<HistoryRecord> {
        removeElements(
            from: historyRecords, ids: ids, id: \.id, replace: replaceHistoryRecords,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }

    @discardableResult
    func clearCalculationHistory(
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<HistoryRecord> {
        removeElements(
            from: historyRecords, where: { _ in true }, replace: replaceHistoryRecords,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
    }
}
