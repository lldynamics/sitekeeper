import Foundation

struct ProjectActivitySummary: Equatable {
    var dailyLogCount = 0
    var progressTaskCount = 0
    var todoCount = 0
    var openTodoCount = 0
    var overdueProgressCount = 0
    var overdueTodoCount = 0
    var documentCount = 0
    var latestDailyLogDate: Date?
    var latestProgressDate: Date?
    var latestTodoDate: Date?
    var latestDocumentDate: Date?
    var latestDrawingDate: Date?
    var latestFinancialDate: Date?
    var latestWarehouseDate: Date?
    var latestQuickNoteDate: Date?
    var collectedIncomeAmount = MoneyValue.zero
    var unattachedReceiptCount = 0
    var unsettledFinancialCount = 0

    var latestActivityDate: Date? {
        [
            latestDailyLogDate,
            latestProgressDate,
            latestTodoDate,
            latestDocumentDate,
            latestDrawingDate,
            latestFinancialDate,
            latestWarehouseDate,
            latestQuickNoteDate
        ]
            .compactMap { $0 }
            .max()
    }

    var overdueItemCount: Int {
        overdueProgressCount + overdueTodoCount
    }

    var hasUnsettledFinancial: Bool {
        unsettledFinancialCount > 0
    }
}

extension ProjectStore {
    static func groupedContactsByLinkedProjectID(_ contacts: [ProjectContact]) -> [UUID: [ProjectContact]] {
        var grouped: [UUID: [ProjectContact]] = [:]
        for contact in contacts {
            for projectID in contact.allProjectIDs {
                grouped[projectID, default: []].append(contact)
            }
        }
        return grouped
    }

    var totalOverdueItemCount: Int {
        projectActivityIndexByID.values.reduce(0) { $0 + $1.overdueItemCount }
    }

    func projectActivitySummary(for projectId: UUID) -> ProjectActivitySummary {
        projectActivityIndexByID[projectId] ?? ProjectActivitySummary()
    }

    func dailyLogs(for projectId: UUID) -> [DailyLog] {
        dailyLogsByProjectID[projectId] ?? []
    }

    func progressTasks(for projectId: UUID) -> [ProgressTask] {
        progressTasksByProjectID[projectId] ?? []
    }

    func siteTodos(for projectId: UUID) -> [SiteTodo] {
        siteTodosByProjectID[projectId] ?? []
    }

    func projectDrawings(for projectId: UUID) -> [ProjectDrawing] {
        projectDrawingsByProjectID[projectId] ?? []
    }

    func projectContacts(for projectId: UUID) -> [ProjectContact] {
        projectContactsByProjectID[projectId] ?? []
    }

    func projectFinancialRecords(for projectId: UUID) -> [ProjectFinancialRecord] {
        projectFinancialRecordsByProjectID[projectId] ?? []
    }

    func projectDocuments(for projectId: UUID) -> [ProjectDocument] {
        projectDocumentsByProjectID[projectId] ?? []
    }

    func quickNotes(for projectId: UUID) -> [QuickNote] {
        quickNotesByProjectID[projectId] ?? []
    }

    func projectWarehouseMovements(for projectId: UUID) -> [ProjectWarehouseMovement] {
        projectWarehouseMovementsByProjectID[projectId] ?? []
    }

    /// Only the assigned collection is grouped. Compare the exact inputs consumed by the
    /// activity builder; unrelated edits still update full record queries and persistence.
    func regroupActivity<Value>(
        _ values: [Value], previous: [UUID: [Value]],
        projectID: (Value) -> UUID?, activityEqual: (Value, Value) -> Bool
    ) -> [UUID: [Value]] {
        let grouped = Self.groupedByProjectID(values, projectID: projectID)
        for id in Set(previous.keys).union(grouped.keys) {
            if !(previous[id] ?? []).elementsEqual(grouped[id] ?? [], by: activityEqual) {
                markActivityForRebuild(id)
            }
        }
        return grouped
    }

    private static func groupedByProjectID<Value>(
        _ values: [Value],
        projectID: (Value) -> UUID?
    ) -> [UUID: [Value]] {
        var grouped: [UUID: [Value]] = [:]
        grouped.reserveCapacity(32)
        for value in values {
            guard let id = projectID(value) else { continue }
            grouped[id, default: []].append(value)
        }
        return grouped
    }

    func hasTodayLog(for projectId: UUID) -> Bool {
        refreshDateSensitiveStateIfNeeded()
        return todayLogProjectIDs.contains(projectId)
    }

    func hasTodayLogCached(for projectId: UUID) -> Bool {
        todayLogProjectIDs.contains(projectId)
    }
}
