import Foundation

/// Only inputs used by the dashboard summary participate in invalidation. Collection
/// revisions are maintained at the write boundary, so cache hits never hash records.
struct DashboardSummaryRevision: Equatable {
    let projectSource: ObjectIdentifier
    let financeSource: ObjectIdentifier
    let projects: UInt64
    let logs: UInt64
    let todos: UInt64
    let progress: UInt64
    let financialRecords: UInt64
    let documents: UInt64
    let warehouse: UInt64
    let financeVersions: [UInt64]
    let dayContext: ProjectDayContext
    let priceSpikeThreshold: Double
    let ignoredPriceSpikeKeys: Set<String>

    @MainActor
    init(projectStore: ProjectStore, financeStore: FinanceStore) {
        projectSource = ObjectIdentifier(projectStore)
        financeSource = ObjectIdentifier(financeStore)
        let project = projectStore.dashboardCollectionVersions
        projects = project["projects", default: 0]
        logs = project["dailyLogs", default: 0]
        todos = project["siteTodos", default: 0]
        progress = project["progressTasks", default: 0]
        financialRecords = project["projectFinancialRecords", default: 0]
        documents = project["projectDocuments", default: 0]
        warehouse = project["projectWarehouseMovements", default: 0]
        let finance = financeStore.dashboardCollectionVersions
        financeVersions = ["materialItems", "quoteItems", "laborRecords"].map { finance[$0, default: 0] }
        dayContext = projectStore.dayContext
        priceSpikeThreshold = financeStore.materialPriceSpikeThreshold
        ignoredPriceSpikeKeys = financeStore.ignoredMaterialPriceSpikeKeys
    }
}

/// Copy-on-write input values isolate calculation from stores and make the cold path
/// directly benchmarkable. Per-project finance and warehouse indexes are reused.
struct DashboardSummaryInput {
    let dayContext: ProjectDayContext
    var projects: [Project] = []
    var dailyLogs: [DailyLog] = []
    var siteTodos: [SiteTodo] = []
    var progressTasks: [ProgressTask] = []
    var financialRecords: [ProjectFinancialRecord] = []
    var documents: [ProjectDocument] = []
    var warehouseMovements: [ProjectWarehouseMovement] = []
    var materialsByProjectID: [UUID: [MaterialItem]] = [:]
    var quotesByProjectID: [UUID: [QuoteItem]] = [:]
    var laborByProjectID: [UUID: [LaborRecord]] = [:]
    var financialRecordsByProjectID: [UUID: [ProjectFinancialRecord]] = [:]
    var warehouseMovementsByProjectID: [UUID: [ProjectWarehouseMovement]] = [:]
    var materialPriceSpikeCountByProjectID: [UUID: Int] = [:]

    init(dayContext: ProjectDayContext) {
        self.dayContext = dayContext
    }

    @MainActor
    init(projectStore: ProjectStore, financeStore: FinanceStore) {
        dayContext = projectStore.dayContext
        projects = projectStore.projects
        dailyLogs = projectStore.dailyLogs
        siteTodos = projectStore.siteTodos
        progressTasks = projectStore.progressTasks
        financialRecords = projectStore.projectFinancialRecords
        documents = projectStore.projectDocuments
        warehouseMovements = projectStore.projectWarehouseMovements
        materialsByProjectID = financeStore.materialItemsByProjectID
        quotesByProjectID = financeStore.quoteItemsByProjectID
        laborByProjectID = financeStore.laborRecordsByProjectID
        financialRecordsByProjectID = projectStore.projectFinancialRecordsByProjectID
        warehouseMovementsByProjectID = projectStore.projectWarehouseMovementsByProjectID
        materialPriceSpikeCountByProjectID = financeStore.materialPriceSpikeCountByProjectID
    }
}

enum DashboardOverdueItem: Identifiable {
    case todo(SiteTodo)
    case task(ProgressTask)

    var id: String {
        switch self {
        case .todo(let todo): return "todo-\(todo.id.uuidString)"
        case .task(let task): return "task-\(task.id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case .todo(let todo): return todo.title
        case .task(let task): return task.title
        }
    }

    var dueDate: BusinessDateValue {
        switch self {
        case .todo(let todo): return todo.dueDate
        case .task(let task): return task.dueDate
        }
    }

    var projectID: UUID? {
        switch self {
        case .todo(let todo): return todo.projectId
        case .task(let task): return task.projectId
        }
    }

    static func sorted(todos: [SiteTodo], tasks: [ProgressTask], timeZone: TimeZone) -> [Self] {
        let items = todos.map(Self.todo) + tasks.map(Self.task)
        guard items.count > 1 else { return items }
        // Civil-day conversion and UUID formatting are expensive in a sort comparator.
        // Sort small keys only, keeping one copy of each full task or todo.
        var days: [CalendarDay: Date] = [:]
        let keys = items.indices.map { index in
            let value = items[index].dueDate
            let date: Date
            if value.isDay, let day = value.calendarDay(in: timeZone) {
                if let cached = days[day] {
                    date = cached
                } else {
                    date = day.date(in: timeZone) ?? .distantFuture
                    if days.count < 512 { days[day] = date }
                }
            } else {
                date = value.date(in: timeZone) ?? .distantFuture
            }
            return (index: index, date: date, id: items[index].id)
        }
        return keys.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }.map { items[$0.index] }
    }
}

struct DashboardTodayMetrics {
    var contractUnpaid: MoneyValue? = .zero
    var expense: MoneyValue? = .zero
    var laborCount = 0
    var laborReviewCount = 0
}

struct DashboardBusinessSnapshot {
    let summary: ProjectBusinessSummary
    let today: DashboardTodayMetrics
    let todayByProject: [UUID: DashboardTodayMetrics]
}

struct DashboardPriorityTodos {
    var count = 0
    var first: SiteTodo?

    mutating func append(_ todo: SiteTodo) {
        if first == nil { first = todo }
        count += 1
    }
}

struct DashboardSummaryModel {
    let activeProjects: [Project]
    let activeProjectIDs: Set<UUID>
    let projectNameByID: [UUID: String]
    let todayLogs: [DailyLog]
    let openTodos: [SiteTodo]
    let todayTodos: [SiteTodo]
    let todayTodoCountsByProject: [UUID: Int]
    let prioritiesByProject: [UUID: DashboardPriorityTodos]
    let overdueTasks: [ProgressTask]
    let overdueTodos: [SiteTodo]
    let overdueItems: [DashboardOverdueItem]
    let activeFinancialRecords: [ProjectFinancialRecord]
    let business: DashboardBusinessSnapshot
    var businessSummary: ProjectBusinessSummary { business.summary }
    let warehouseMovements: [ProjectWarehouseMovement]
    let warehouseStockLines: [WarehouseStockLine]
    let warehouseTodayMovementCount: Int
    let warehouseNegativeCount: Int
    let recentWarehouseMovements: [ProjectWarehouseMovement]
    let projectsWithoutTodayLogCount: Int
    let unattachedReceiptCount: Int
    let unsettledFinancialCount: Int
    let materialPriceSpikeCount: Int
}

/// Sections only share results while both stores, the project scope and the business day match.
struct DashboardSummaryReuse {
    let source: DashboardSummaryModel
    let logs: Bool
    let work: Bool
    let warehouse: Bool
    let records: Bool
    let business: Bool

    init?(source: DashboardSummaryModel?, previous: DashboardSummaryRevision?, current: DashboardSummaryRevision) {
        guard let source, let previous,
              previous.projectSource == current.projectSource, previous.financeSource == current.financeSource,
              previous.projects == current.projects, previous.dayContext == current.dayContext else { return nil }
        self.source = source
        logs = previous.logs == current.logs
        work = previous.todos == current.todos && previous.progress == current.progress
        warehouse = previous.warehouse == current.warehouse
        let financialUnchanged = previous.financialRecords == current.financialRecords
        records = financialUnchanged && previous.documents == current.documents
        business = financialUnchanged && previous.financeVersions == current.financeVersions
    }
}

/// View-owned, bounded to one revision. The synchronous main-actor refresh has no
/// suspended work that could publish an old result after a newer revision.
@MainActor
final class DashboardSummaryCache {
    private var revision: DashboardSummaryRevision?
    private var summary: DashboardSummaryModel?
    private(set) var buildCount = 0
    private(set) var businessBuildCount = 0
    private(set) var workBuildCount = 0

    func value(
        revision: DashboardSummaryRevision,
        input: () -> DashboardSummaryInput
    ) -> DashboardSummaryModel {
        if self.revision == revision, let summary { return summary }
        let reuse = DashboardSummaryReuse(source: summary, previous: self.revision, current: revision)
        if reuse?.business != true { businessBuildCount += 1 }
        if reuse?.work != true { workBuildCount += 1 }
        let next = DashboardSummaryBuilder.build(input(), reuse: reuse)
        self.revision = revision
        summary = next
        buildCount += 1
        return next
    }
}
