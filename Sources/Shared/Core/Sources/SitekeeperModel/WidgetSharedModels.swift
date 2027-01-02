import Foundation

public enum WidgetSharedDefaults {
    public static let suiteName = "group.com.chengjinfang.sitekeeper"
    public static let widgetKind = "SitekeeperWidget"
    public static let privacyKey = "widget_requires_unlock"
    public static let redactedAtKey = "widget_redacted_at"
    public static let dataKey = "widget_data"
    public static let updatedAtKey = "widget_data_updated_at"
    public static let languageCodeKey = "languageCode"
    public static let appleLanguagesKey = "AppleLanguages"
    public static let storageIssueLogKey = "storageIssueLogEntries"
}

public struct WidgetProjectSummary: Codable, Sendable {
    public let id: UUID
    public let name: String
    public let status: String
    public let progress: Double
    public let todoCount: Int

    public init(id: UUID, name: String, status: String, progress: Double, todoCount: Int) {
        self.id = id
        self.name = name
        self.status = status
        self.progress = progress
        self.todoCount = todoCount
    }
}

public struct WidgetExportData: Codable, Sendable {
    public let projects: [WidgetProjectSummary]
    public let activeProjectCount: Int
    public let pendingTodos: Int
    public let materialStockCount: Int
    public let lowStockCount: Int
    public let missingReceiptCount: Int
    public let priceSpikeCount: Int
    public let backupOverdueCount: Int
    public let backupLastSuccessAt: TimeInterval
    public let backupReminderDays: Int
    public let missingTodayLogCount: Int
    public let lastUpdatedAt: TimeInterval

    public init(
        projects: [WidgetProjectSummary],
        activeProjectCount: Int? = nil,
        pendingTodos: Int,
        materialStockCount: Int,
        lowStockCount: Int,
        missingReceiptCount: Int = 0,
        priceSpikeCount: Int = 0,
        backupOverdueCount: Int = 0,
        backupLastSuccessAt: TimeInterval = 0,
        backupReminderDays: Int = 0,
        missingTodayLogCount: Int = 0,
        lastUpdatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.projects = projects
        self.activeProjectCount = max(activeProjectCount ?? projects.count, projects.count)
        self.pendingTodos = pendingTodos
        self.materialStockCount = materialStockCount
        self.lowStockCount = lowStockCount
        self.missingReceiptCount = missingReceiptCount
        self.priceSpikeCount = priceSpikeCount
        self.backupOverdueCount = backupOverdueCount
        self.backupLastSuccessAt = backupLastSuccessAt
        self.backupReminderDays = backupReminderDays
        self.missingTodayLogCount = max(missingTodayLogCount, 0)
        self.lastUpdatedAt = lastUpdatedAt
    }

    enum CodingKeys: String, CodingKey {
        case projects
        case activeProjectCount
        case pendingTodos
        case materialStockCount
        case lowStockCount
        case missingReceiptCount
        case priceSpikeCount
        case backupOverdueCount
        case backupLastSuccessAt
        case backupReminderDays
        case missingTodayLogCount
        case lastUpdatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProjects = try container.decodeIfPresent([WidgetProjectSummary].self, forKey: .projects) ?? []
        projects = decodedProjects
        activeProjectCount = max(
            try container.decodeIfPresent(Int.self, forKey: .activeProjectCount) ?? decodedProjects.count,
            decodedProjects.count
        )
        pendingTodos = try container.decodeIfPresent(Int.self, forKey: .pendingTodos) ?? 0
        materialStockCount = try container.decodeIfPresent(Int.self, forKey: .materialStockCount) ?? 0
        lowStockCount = try container.decodeIfPresent(Int.self, forKey: .lowStockCount) ?? 0
        missingReceiptCount = try container.decodeIfPresent(Int.self, forKey: .missingReceiptCount) ?? 0
        priceSpikeCount = try container.decodeIfPresent(Int.self, forKey: .priceSpikeCount) ?? 0
        backupOverdueCount = try container.decodeIfPresent(Int.self, forKey: .backupOverdueCount) ?? 0
        backupLastSuccessAt = try container.decodeIfPresent(TimeInterval.self, forKey: .backupLastSuccessAt) ?? 0
        backupReminderDays = try container.decodeIfPresent(Int.self, forKey: .backupReminderDays) ?? 0
        missingTodayLogCount = try container.decodeIfPresent(Int.self, forKey: .missingTodayLogCount) ?? 0
        lastUpdatedAt = try container.decodeIfPresent(TimeInterval.self, forKey: .lastUpdatedAt) ?? 0
    }

    public var lastUpdatedDate: Date? {
        guard lastUpdatedAt.isFinite, lastUpdatedAt > 0 else { return nil }
        return Date(timeIntervalSince1970: lastUpdatedAt)
    }

    public func isCurrentDay(at date: Date, calendar: Calendar = .current) -> Bool {
        guard let lastUpdatedDate, lastUpdatedDate <= date.addingTimeInterval(60) else { return false }
        return calendar.isDate(date, inSameDayAs: lastUpdatedDate)
    }

    public func refreshingTimeSensitiveRisks(at date: Date) -> Self {
        guard backupReminderDays > 0 else { return self }
        let overdue: Int
        if backupLastSuccessAt <= 0 {
            overdue = 1
        } else {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: Date(timeIntervalSince1970: backupLastSuccessAt))
            let today = calendar.startOfDay(for: date)
            let days = max(calendar.dateComponents([.day], from: start, to: today).day ?? 0, 0)
            overdue = days >= backupReminderDays ? 1 : 0
        }
        return Self(
            projects: projects,
            activeProjectCount: activeProjectCount,
            pendingTodos: pendingTodos,
            materialStockCount: materialStockCount,
            lowStockCount: lowStockCount,
            missingReceiptCount: missingReceiptCount,
            priceSpikeCount: priceSpikeCount,
            backupOverdueCount: overdue,
            backupLastSuccessAt: backupLastSuccessAt,
            backupReminderDays: backupReminderDays,
            missingTodayLogCount: missingTodayLogCount,
            lastUpdatedAt: lastUpdatedAt
        )
    }
}

public struct WidgetDataHealthSnapshot: Codable, Equatable, Sendable {
    public let appGroupReadable: Bool
    public let lastUpdatedAt: Date?
    public let projectCount: Int
    public let pendingTodos: Int

    public init(appGroupReadable: Bool, lastUpdatedAt: Date?, projectCount: Int, pendingTodos: Int) {
        self.appGroupReadable = appGroupReadable
        self.lastUpdatedAt = lastUpdatedAt
        self.projectCount = projectCount
        self.pendingTodos = pendingTodos
    }
}

public struct WidgetBuilderProjectInput: Sendable {
    public let id: UUID
    public let name: String
    public let status: String
    public let isActive: Bool

    public init(id: UUID, name: String, status: String, isActive: Bool) {
        self.id = id
        self.name = name
        self.status = status
        self.isActive = isActive
    }
}

public struct WidgetBuilderTodoInput: Sendable {
    public let projectId: UUID?
    public let isDone: Bool
    public let dueDate: String

    public init(projectId: UUID?, isDone: Bool, dueDate: String) {
        self.projectId = projectId
        self.isDone = isDone
        self.dueDate = dueDate
    }
}

public struct WidgetBuilderTaskInput: Sendable {
    public let projectId: UUID
    public let completion: Double

    public init(projectId: UUID, completion: Double) {
        self.projectId = projectId
        self.completion = completion
    }
}

public struct WidgetBuilderStockInput: Sendable {
    public let quantity: Decimal

    public init(quantity: Decimal) {
        self.quantity = quantity
    }
}

public enum WidgetProjectStatus: String, Sendable {
    case active
    case paused
    case completed
    case settled
    case archived
    case unknown

    public static func parse(_ raw: String) -> WidgetProjectStatus {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch text {
        case "进行中", "active", "in progress":
            return .active
        case "暂停", "paused":
            return .paused
        case "已完成", "completed", "done":
            return .completed
        case "已结算", "settled":
            return .settled
        case "已归档", "archived":
            return .archived
        default:
            return .unknown
        }
    }
}

public enum WidgetDataBuilder {
    public static func build(
        projects: [WidgetBuilderProjectInput],
        todos: [WidgetBuilderTodoInput],
        tasks: [WidgetBuilderTaskInput],
        stockLines: [WidgetBuilderStockInput],
        missingReceiptCount: Int = 0,
        priceSpikeCount: Int = 0,
        backupOverdueCount: Int = 0,
        backupLastSuccessAt: TimeInterval = 0,
        backupReminderDays: Int = 0,
        missingTodayLogCount: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WidgetExportData {
        var seen = Set<UUID>()
        let activeProjects = projects.filter { $0.isActive && seen.insert($0.id).inserted }
        let pendingTodosCount = todos.filter { !$0.isDone }.count
        let availableStockLineCount = stockLines.filter { $0.quantity > 0 }.count
        let negativeStockLineCount = stockLines.filter { $0.quantity < 0 }.count
        let sortedProjects = prioritizedProjects(activeProjects, todos: todos, tasks: tasks, now: now, calendar: calendar)

        return WidgetExportData(
            projects: Array(sortedProjects.prefix(5).map { $0.summary }),
            activeProjectCount: activeProjects.count,
            pendingTodos: pendingTodosCount,
            materialStockCount: availableStockLineCount,
            lowStockCount: negativeStockLineCount,
            missingReceiptCount: max(missingReceiptCount, 0),
            priceSpikeCount: max(priceSpikeCount, 0),
            backupOverdueCount: max(backupOverdueCount, 0),
            backupLastSuccessAt: backupLastSuccessAt,
            backupReminderDays: max(backupReminderDays, 0),
            missingTodayLogCount: max(missingTodayLogCount, 0),
            lastUpdatedAt: now.timeIntervalSince1970
        )
    }

    private static func prioritizedProjects(
        _ activeProjects: [WidgetBuilderProjectInput], todos: [WidgetBuilderTodoInput],
        tasks: [WidgetBuilderTaskInput], now: Date, calendar: Calendar
    ) -> [(summary: WidgetProjectSummary, overdueTodos: Int)] {
        let today = calendar.startOfDay(for: now)
        let dateParser = WidgetDateParser(timeZone: calendar.timeZone)
        let tasksByProjectID = Dictionary(grouping: tasks, by: \.projectId)
        var pendingTodosByProjectID: [UUID: [WidgetBuilderTodoInput]] = [:]
        for todo in todos where !todo.isDone {
            guard let projectId = todo.projectId else { continue }
            pendingTodosByProjectID[projectId, default: []].append(todo)
        }
        return activeProjects
            .map { project -> (summary: WidgetProjectSummary, overdueTodos: Int) in
                let projectTasks = tasksByProjectID[project.id] ?? []
                let avgProgress: Double
                if projectTasks.isEmpty {
                    avgProgress = 0
                } else {
                    let clampedSum = projectTasks.reduce(0.0) { partial, task in
                        guard task.completion.isFinite else { return partial }
                        return partial + min(max(task.completion, 0), 1)
                    }
                    avgProgress = clampedSum / Double(projectTasks.count)
                }
                let pendingProjectTodos = pendingTodosByProjectID[project.id] ?? []
                let overdueTodos = pendingProjectTodos.filter { todo in
                    guard let dueDate = dateParser.date(from: todo.dueDate) else {
                        return false
                    }
                    return calendar.startOfDay(for: dueDate) < today
                }.count
                let summary = WidgetProjectSummary(
                    id: project.id,
                    name: project.name,
                    status: project.status,
                    progress: avgProgress,
                    todoCount: pendingProjectTodos.count
                )
                return (summary, overdueTodos)
            }
            .sorted { lhs, rhs in
                if lhs.overdueTodos != rhs.overdueTodos {
                    return lhs.overdueTodos > rhs.overdueTodos
                }
                if lhs.summary.todoCount != rhs.summary.todoCount {
                    return lhs.summary.todoCount > rhs.summary.todoCount
                }
                if lhs.summary.progress != rhs.summary.progress {
                    return lhs.summary.progress < rhs.summary.progress
                }
                return lhs.summary.name.localizedStandardCompare(rhs.summary.name) == .orderedAscending
            }
    }
}

// Keep a parser local to each build so every date in the risk calculation uses
// one time zone without mutating shared DateFormatter instances.
private struct WidgetDateParser {
    private let dateTimeFormatter: DateFormatter
    private let dateFormatter: DateFormatter

    init(timeZone: TimeZone) {
        dateTimeFormatter = Self.makeFormatter("yyyy-MM-dd HH:mm", timeZone: TimeZone(secondsFromGMT: 0)!)
        dateFormatter = Self.makeFormatter("yyyy-MM-dd", timeZone: timeZone)
    }

    func date(from text: String) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // ISO8601DateFormatter can normalize impossible dates such as February
        // 30. Validate the Gregorian day before applying timestamp offsets.
        guard value.count >= 10, dateFormatter.date(from: String(value.prefix(10))) != nil else { return nil }
        if value.hasSuffix("Z"),
           let date = Self.makeFormatter("yyyy-MM-dd HH:mm:ss'Z'", timeZone: TimeZone(secondsFromGMT: 0)!).date(from: value) {
            return date
        }
        if let date = dateTimeFormatter.date(from: value) { return date }
        if let date = dateFormatter.date(from: value) { return date }
        let iso8601 = ISO8601DateFormatter()
        iso8601.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso8601.date(from: value) { return date }
        iso8601.formatOptions = [.withInternetDateTime]
        return iso8601.date(from: value)
    }

    private static func makeFormatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }
}
