import Foundation
import Observation

@MainActor
@Observable
final class ProjectStore {
    @ObservationIgnored private var isApplyingIncrementalMutation = false
    @ObservationIgnored private var batchDepth = 0
    @ObservationIgnored private var activityRebuildPending = false
    @ObservationIgnored private var affectedActivityProjectIDs: Set<UUID> = []
    @ObservationIgnored private var needsFullActivityRebuild = true
    /// Counts actual builder input, including full refreshes after a day/time-zone change.
    @ObservationIgnored private(set) var activityIndexProcessedRecordCount = 0
    @ObservationIgnored private(set) var activityIndexRebuiltProjectCount = 0
    @ObservationIgnored private(set) var lastActivityIndexProcessedRecordCount = 0
    @ObservationIgnored private(set) var lastActivityIndexRebuiltProjectCount = 0
    @ObservationIgnored private(set) var activityIndexBuildCount = 0

    func withBatchUpdates(_ operation: () -> Void) {
        batchDepth += 1
        defer {
            batchDepth -= 1
            if batchDepth == 0, activityRebuildPending { rebuildProjectActivityIndex() }
        }
        operation()
    }
    @ObservationIgnored private let mutationSink: DomainStoreMutationSink
    private(set) var projectsByID: [UUID: Project] = [:]
    private(set) var projects: [Project] = [] {
        didSet {
            projectsByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            mutationSink.didMutate("projects")
            refreshProjectStatusIndex()
            refreshDueReminderVersion()
            refreshFileSearchVersion()
        }
    }
    private(set) var dailyLogs: [DailyLog] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("dailyLogs")
            dailyLogsByProjectID = regroupActivity(
                dailyLogs, previous: dailyLogsByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshFileSearchVersion()
        }
    }
    private(set) var historyRecords: [HistoryRecord] = [] {
        didSet { mutationSink.didMutate("historyRecords") }
    }
    private(set) var progressTasks: [ProgressTask] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("progressTasks")
            progressTasksByProjectID = regroupActivity(
                progressTasks, previous: progressTasksByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
        }
    }
    private(set) var siteTodos: [SiteTodo] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("siteTodos")
            siteTodosByProjectID = regroupActivity(
                siteTodos, previous: siteTodosByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshFileSearchVersion()
            refreshDueReminderVersion()
        }
    }
    private(set) var projectDrawings: [ProjectDrawing] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("projectDrawings")
            projectDrawingsByProjectID = regroupActivity(
                projectDrawings, previous: projectDrawingsByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshFileSearchVersion()
        }
    }
    private(set) var projectContacts: [ProjectContact] = [] {
        didSet {
            mutationSink.didMutate("projectContacts")
            projectContactsByProjectID = Self.groupedContactsByLinkedProjectID(projectContacts)
        }
    }
    private(set) var projectFinancialRecords: [ProjectFinancialRecord] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("projectFinancialRecords")
            projectFinancialRecordsByProjectID = regroupActivity(
                projectFinancialRecords, previous: projectFinancialRecordsByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshDueReminderVersion()
        }
    }
    private(set) var projectDocuments: [ProjectDocument] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("projectDocuments")
            projectDocumentsByProjectID = regroupActivity(
                projectDocuments, previous: projectDocumentsByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshFileSearchVersion()
        }
    }
    private(set) var quickNotes: [QuickNote] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("quickNotes")
            quickNotesByProjectID = regroupActivity(
                quickNotes, previous: quickNotesByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
            refreshFileSearchVersion()
        }
    }
    private(set) var projectWarehouseMovements: [ProjectWarehouseMovement] = [] {
        didSet {
            guard !isApplyingIncrementalMutation else { return }
            mutationSink.didMutate("projectWarehouseMovements")
            projectWarehouseMovementsByProjectID = regroupActivity(
                projectWarehouseMovements, previous: projectWarehouseMovementsByProjectID,
                projectID: { $0.projectId }, activityEqual: ProjectActivityIndexBuilder.hasSameActivity
            )
            rebuildProjectActivityIndex()
        }
    }

    private(set) var dailyLogsByProjectID: [UUID: [DailyLog]] = [:]
    private(set) var progressTasksByProjectID: [UUID: [ProgressTask]] = [:]
    private(set) var siteTodosByProjectID: [UUID: [SiteTodo]] = [:]
    private(set) var projectDrawingsByProjectID: [UUID: [ProjectDrawing]] = [:]
    private(set) var projectContactsByProjectID: [UUID: [ProjectContact]] = [:]
    private(set) var projectFinancialRecordsByProjectID: [UUID: [ProjectFinancialRecord]] = [:]
    private(set) var projectDocumentsByProjectID: [UUID: [ProjectDocument]] = [:]
    private(set) var quickNotesByProjectID: [UUID: [QuickNote]] = [:]
    private(set) var projectWarehouseMovementsByProjectID: [UUID: [ProjectWarehouseMovement]] = [:]
    private(set) var activeOrPausedProjectIDs: Set<UUID> = []
    private(set) var activeOrPausedProjectCount = 0
    private(set) var missingTodayLogActiveProjectCount = 0
    private(set) var fileSearchVersion = 0
    private(set) var dueReminderVersion = 0

    private(set) var projectActivityIndexByID: [UUID: ProjectActivitySummary] = [:]
    private(set) var todayLogProjectIDs: Set<UUID> = []
    private(set) var dayContext: ProjectDayContext
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: () -> Calendar

    init(
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        mutationSink: DomainStoreMutationSink? = nil
    ) {
        self.mutationSink = mutationSink ?? DomainStoreMutationSink()
        self.now = now
        self.calendar = calendar
        dayContext = ProjectDayContext(now: now(), calendar: calendar())
        rebuildProjectActivityIndex()
    }
}

extension ProjectStore {
    private func rebuildProjectActivityIndex(dayContext context: ProjectDayContext? = nil) {
        guard batchDepth == 0 else {
            activityRebuildPending = true
            return
        }
        activityRebuildPending = false
        activityIndexBuildCount &+= 1
        let nextContext = context ?? ProjectDayContext(now: now(), calendar: calendar())
        let rebuildAll = needsFullActivityRebuild || nextContext != dayContext
        var builder = ProjectActivityIndexBuilder(context: applyDayContext(nextContext))
        let affectedIDs = affectedActivityProjectIDs
        if rebuildAll {
            builder.add(dailyLogs)
            builder.add(progressTasks)
            builder.add(siteTodos)
            // Documents must precede finance: reverse receipt links belong to the project.
            builder.add(projectDocuments)
            builder.add(projectDrawings)
            builder.add(projectFinancialRecords)
            builder.add(projectWarehouseMovements)
            builder.add(quickNotes)
            lastActivityIndexRebuiltProjectCount = Set(projectActivityIndexByID.keys).union(builder.summaries.keys).count
            projectActivityIndexByID = builder.summaries
            todayLogProjectIDs = builder.todayProjectIDs
        } else {
            for id in affectedIDs {
                builder.add(dailyLogsByProjectID[id] ?? [])
                builder.add(progressTasksByProjectID[id] ?? [])
                builder.add(siteTodosByProjectID[id] ?? [])
                builder.add(projectDocumentsByProjectID[id] ?? [])
                builder.add(projectDrawingsByProjectID[id] ?? [])
                builder.add(projectFinancialRecordsByProjectID[id] ?? [])
                builder.add(projectWarehouseMovementsByProjectID[id] ?? [])
                builder.add(quickNotesByProjectID[id] ?? [])
            }
            // Assigning nil removes the summary when a project's final record is removed.
            for id in affectedIDs {
                projectActivityIndexByID[id] = builder.summaries[id]
                if builder.todayProjectIDs.contains(id) {
                    todayLogProjectIDs.insert(id)
                } else {
                    todayLogProjectIDs.remove(id)
                }
            }
            lastActivityIndexRebuiltProjectCount = affectedIDs.count
        }
        needsFullActivityRebuild = false
        affectedActivityProjectIDs.removeAll(keepingCapacity: true)
        lastActivityIndexProcessedRecordCount = builder.processedRecordCount
        activityIndexProcessedRecordCount &+= builder.processedRecordCount
        activityIndexRebuiltProjectCount &+= lastActivityIndexRebuiltProjectCount
        refreshMissingTodayLogCount()
    }

    var dashboardCollectionVersions: [String: UInt64] { mutationSink.versions }

    private func refreshProjectStatusIndex() {
        activeOrPausedProjectIDs = Set(
            projects.lazy
                .filter { $0.status == .active || $0.status == .paused }
                .map(\.id)
        )
        activeOrPausedProjectCount = activeOrPausedProjectIDs.count
        refreshMissingTodayLogCount()
    }

    private func refreshFileSearchVersion() {
        fileSearchVersion &+= 1
    }

    func setProjects(_ value: [Project]) { projects = value }
    func setDailyLogs(_ value: [DailyLog]) { dailyLogs = value }
    func setHistoryRecords(_ value: [HistoryRecord]) { historyRecords = value }
    func setProgressTasks(_ value: [ProgressTask]) { progressTasks = value }
    func setSiteTodos(_ value: [SiteTodo]) { siteTodos = value }
    func setProjectDrawings(_ value: [ProjectDrawing]) { projectDrawings = value }
    func setProjectContacts(_ value: [ProjectContact]) { projectContacts = value }
    func setProjectFinancialRecords(_ value: [ProjectFinancialRecord]) { projectFinancialRecords = value }
    func setProjectDocuments(_ value: [ProjectDocument]) { projectDocuments = value }
    func setQuickNotes(_ value: [QuickNote]) { quickNotes = value }
    func setProjectWarehouseMovements(_ value: [ProjectWarehouseMovement]) { projectWarehouseMovements = value }
}

// Calendar transitions only invalidate derived indexes and notification snapshots.
extension ProjectStore {
    /// Refresh derived UI state only. Advancing the day never edits or saves business records.
    @discardableResult
    func refreshDateSensitiveStateIfNeeded() -> Bool {
        let nextContext = ProjectDayContext(now: now(), calendar: calendar())
        guard nextContext != dayContext else { return false }
        rebuildProjectActivityIndex(dayContext: nextContext)
        return true
    }

    var secondsUntilNextDay: TimeInterval {
        let instant = now()
        let context = ProjectDayContext(now: instant, calendar: calendar())
        return max(context.nextDayStart.timeIntervalSince(instant), 1)
    }

    private func refreshDueReminderVersion() {
        dueReminderVersion &+= 1
    }

    private func refreshMissingTodayLogCount() {
        missingTodayLogActiveProjectCount = activeOrPausedProjectIDs.subtracting(todayLogProjectIDs).count
    }

    private func applyDayContext(_ suppliedContext: ProjectDayContext?) -> ProjectDayContext {
        let context = suppliedContext ?? ProjectDayContext(now: now(), calendar: calendar())
        if dayContext != context {
            dayContext = context
            refreshDueReminderVersion()
        }
        return context
    }
}

@MainActor
extension ProjectStore {
    func performIncrementalActivityUpdate(_ update: () -> Void) {
        isApplyingIncrementalMutation = true
        defer { isApplyingIncrementalMutation = false }
        update()
    }

    func markActivityForRebuild(_ id: UUID) {
        affectedActivityProjectIDs.insert(id)
    }

    func finishIncrementalActivityUpdate(
        _ collection: String, replacedAt index: Int? = nil, fileSearch: Bool, dueReminder: Bool
    ) {
        if let index {
            mutationSink.didMutate(collection, replacedAt: index)
        } else {
            mutationSink.didMutate(collection)
        }
        rebuildProjectActivityIndex()
        if fileSearch { refreshFileSearchVersion() }
        if dueReminder { refreshDueReminderVersion() }
    }

    func editedIndex(for collection: String) -> Int? {
        mutationSink.edits[collection]?.index
    }
    func appendDailyLogIncremental(_ log: DailyLog) {
        appendActivityElement(
            log,
            collectionName: "dailyLogs",
            to: \.dailyLogs,
            groupedKeyPath: \.dailyLogsByProjectID,
            projectID: { $0.projectId },
            refreshesFileSearch: true
        )
    }

    func insertDailyLogAtTopIncremental(_ log: DailyLog) {
        appendActivityElement(
            log,
            collectionName: "dailyLogs",
            to: \.dailyLogs,
            groupedKeyPath: \.dailyLogsByProjectID,
            projectID: { $0.projectId },
            atTop: true,
            refreshesFileSearch: true
        )
    }

    @discardableResult
    func updateDailyLogIncremental(_ log: DailyLog) -> Bool {
        updateActivityElement(
            log,
            collectionName: "dailyLogs",
            in: \.dailyLogs,
            groupedKeyPath: \.dailyLogsByProjectID,
            projectID: { $0.projectId },
            activityEqual: ProjectActivityIndexBuilder.hasSameActivity,
            refreshesFileSearch: true
        )
    }

    func appendSiteTodoIncremental(_ todo: SiteTodo) {
        appendActivityElement(
            todo,
            collectionName: "siteTodos",
            to: \.siteTodos,
            groupedKeyPath: \.siteTodosByProjectID,
            projectID: { $0.projectId },
            refreshesFileSearch: true,
            refreshesDueReminder: true
        )
    }

    func insertSiteTodoAtTopIncremental(_ todo: SiteTodo) {
        appendActivityElement(
            todo,
            collectionName: "siteTodos",
            to: \.siteTodos,
            groupedKeyPath: \.siteTodosByProjectID,
            projectID: { $0.projectId },
            atTop: true,
            refreshesFileSearch: true,
            refreshesDueReminder: true
        )
    }

    @discardableResult
    func updateSiteTodoIncremental(_ todo: SiteTodo) -> Bool {
        updateActivityElement(
            todo,
            collectionName: "siteTodos",
            in: \.siteTodos,
            groupedKeyPath: \.siteTodosByProjectID,
            projectID: { $0.projectId },
            activityEqual: ProjectActivityIndexBuilder.hasSameActivity,
            refreshesFileSearch: true,
            refreshesDueReminder: true
        )
    }

    func appendFinancialRecordIncremental(_ record: ProjectFinancialRecord) {
        appendActivityElement(
            record,
            collectionName: "projectFinancialRecords",
            to: \.projectFinancialRecords,
            groupedKeyPath: \.projectFinancialRecordsByProjectID,
            projectID: { $0.projectId },
            refreshesDueReminder: true
        )
    }

    @discardableResult
    func updateFinancialRecordIncremental(_ record: ProjectFinancialRecord) -> Bool {
        updateActivityElement(
            record,
            collectionName: "projectFinancialRecords",
            in: \.projectFinancialRecords,
            groupedKeyPath: \.projectFinancialRecordsByProjectID,
            projectID: { $0.projectId },
            activityEqual: ProjectActivityIndexBuilder.hasSameActivity,
            refreshesDueReminder: true
        )
    }
}
