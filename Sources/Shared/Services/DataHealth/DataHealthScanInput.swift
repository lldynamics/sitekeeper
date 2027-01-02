import Foundation

struct DataHealthScanInput: Sendable {
    var projects: [Project] = []
    var dailyLogs: [DailyLog] = []
    var siteTodos: [SiteTodo] = []
    var projectDocuments: [ProjectDocument] = []
    var quickNotes: [QuickNote] = []
    var constructionMethods: [ConstructionMethod] = []
    var projectFinancialRecords: [ProjectFinancialRecord] = []
    var projectWarehouseMovements: [ProjectWarehouseMovement] = []
    var materialSheetDrafts: [MaterialSheetDraft] = []
    var materialItems: [MaterialItem] = []
    var quoteItems: [QuoteItem] = []
    var laborRecords: [LaborRecord] = []
    var progressTasks: [ProgressTask] = []
    var projectDrawings: [ProjectDrawing] = []
    var projectContacts: [ProjectContact] = []
    var historyRecords: [HistoryRecord] = []
    var storageIssues: [String] = []
    var draftStoreURL: URL?
}

extension DataHealthScanInput {
    @MainActor
    init(store: DataStore) {
        self.init(
            projects: store.projects,
            dailyLogs: store.dailyLogs,
            siteTodos: store.siteTodos,
            projectDocuments: store.projectDocuments,
            quickNotes: store.quickNotes,
            constructionMethods: store.constructionMethods,
            projectFinancialRecords: store.projectFinancialRecords,
            projectWarehouseMovements: store.projectWarehouseMovements,
            materialSheetDrafts: store.materialSheetDrafts,
            materialItems: store.materialItems,
            quoteItems: store.quoteItems,
            laborRecords: store.laborRecords,
            progressTasks: store.progressTasks,
            projectDrawings: store.projectDrawings,
            projectContacts: store.projectContacts,
            historyRecords: store.historyRecords,
            storageIssues: StorageIssueLog.entries(),
            draftStoreURL: store.storeURL
        )
    }
}

/// Serializes scans on its own executor. Inputs are value snapshots; the worker
/// never reads a live observable store or mutates UI state.
actor DataHealthScanWorker {
    typealias Scan = @Sendable (DataHealthScanInput, DataHealthScanReason, Bool) -> DataHealthScanSummary
    private let scanImplementation: Scan?

    init(scan: Scan? = nil) {
        scanImplementation = scan
    }

    func scan(
        input: DataHealthScanInput,
        reason: DataHealthScanReason,
        includeSupplementalMetrics: Bool
    ) async throws -> DataHealthScanSummary {
        try Task.checkCancellation()
        let result: DataHealthScanSummary
        if let scanImplementation {
            result = scanImplementation(input, reason, includeSupplementalMetrics)
        } else {
            // iCloud coordination may block. Keep the actor available for local-only scans.
            let bytes: Int = if includeSupplementalMetrics {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        continuation.resume(returning: DataHealthScanStorage().cloudBackupBytes())
                    }
                }
            } else { 0 }
            try Task.checkCancellation()
            var storage = DataHealthScanStorage()
            storage.cloudBackupBytes = { bytes }
            result = DataHealthScanner.scan(input: input, reason: reason, includeSupplementalMetrics: includeSupplementalMetrics, storage: storage)
        }
        try Task.checkCancellation()
        return result
    }
}
