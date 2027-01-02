import Foundation

struct ProjectActivityIndexBuilder {
    let context: ProjectDayContext
    let dateFormatter: DateFormatter
    var summaries: [UUID: ProjectActivitySummary] = [:]
    var todayProjectIDs: Set<UUID> = []
    private var receiptLinks = ProjectFinancialReceiptLinks()
    private var dayDateCache: [CalendarDay: Date] = [:]
    private(set) var processedRecordCount = 0

    init(context: ProjectDayContext) {
        self.context = context
        dateFormatter = Formatters.dateFormatter(timeZone: context.calendar.timeZone)
    }

    private mutating func resolvedDate(for value: BusinessDateValue) -> Date? {
        if value.isDay, let day = value.calendarDay(in: context.calendar.timeZone) {
            if let cached = dayDateCache[day] { return cached }
            guard let resolved = context.calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
                .map({ context.calendar.startOfDay(for: $0) }) else {
                return nil
            }
            dayDateCache[day] = resolved
            return resolved
        }
        return value.date(in: context.calendar.timeZone)
    }

    mutating func add(_ values: [DailyLog]) {
        processedRecordCount += values.count
        for log in values {
            guard let projectId = log.projectId else { continue }
            var summary = summaries[projectId] ?? ProjectActivitySummary()
            summary.dailyLogCount += 1
            if log.date.calendarDay(in: context.calendar.timeZone) == context.day {
                todayProjectIDs.insert(projectId)
            }
            if let logDate = resolvedDate(for: log.date) {
                summary.latestDailyLogDate = Self.maxDate(summary.latestDailyLogDate, logDate)
            }
            summaries[projectId] = summary
        }
    }

    mutating func add(_ values: [ProgressTask]) {
        processedRecordCount += values.count
        for task in values {
            var summary = summaries[task.projectId] ?? ProjectActivitySummary()
            summary.progressTaskCount += 1
            if let startDate = resolvedDate(for: task.startDate) {
                summary.latestProgressDate = Self.maxDate(summary.latestProgressDate, startDate)
            }
            if let dueDate = resolvedDate(for: task.dueDate) {
                summary.latestProgressDate = Self.maxDate(summary.latestProgressDate, dueDate)
                if task.clampedCompletion < 1, dueDate < context.dayStart {
                    summary.overdueProgressCount += 1
                }
            }
            summaries[task.projectId] = summary
        }
    }

    mutating func add(_ values: [SiteTodo]) {
        processedRecordCount += values.count
        for todo in values {
            guard let projectId = todo.projectId else { continue }
            var summary = summaries[projectId] ?? ProjectActivitySummary()
            summary.todoCount += 1
            if !todo.isDone {
                summary.openTodoCount += 1
            }
            if let dueDate = resolvedDate(for: todo.dueDate) {
                if !todo.isDone, dueDate < context.dayStart {
                    summary.overdueTodoCount += 1
                }
                summary.latestTodoDate = Self.maxDate(summary.latestTodoDate, dueDate)
            }
            summaries[projectId] = summary
        }
    }

    mutating func add(_ values: [ProjectDocument]) {
        processedRecordCount += values.count
        for document in values {
            receiptLinks.add(document)
            var summary = summaries[document.projectId] ?? ProjectActivitySummary()
            summary.documentCount += 1
            if let createdAt = resolvedDate(for: document.createdAt) {
                summary.latestDocumentDate = Self.maxDate(summary.latestDocumentDate, createdAt)
            }
            summaries[document.projectId] = summary
        }
    }

    mutating func add(_ values: [ProjectDrawing]) {
        processedRecordCount += values.count
        for drawing in values {
            var summary = summaries[drawing.projectId] ?? ProjectActivitySummary()
            if let importedAt = resolvedDate(for: drawing.importedAt) {
                summary.latestDrawingDate = Self.maxDate(summary.latestDrawingDate, importedAt)
            }
            summaries[drawing.projectId] = summary
        }
    }

    mutating func add(_ values: [ProjectFinancialRecord]) {
        processedRecordCount += values.count
        for record in values {
            var summary = summaries[record.projectId] ?? ProjectActivitySummary()
            if let financialAt = resolvedDate(for: record.date) {
                summary.latestFinancialDate = Self.maxDate(summary.latestFinancialDate, financialAt)
            }
            if record.countsInBusinessMetrics, record.isCollectionIncome {
                summary.collectedIncomeAmount += record.amount
            }
            if record.countsInBusinessMetrics, record.requiresAttachment, !receiptLinks.containsDocument(for: record) {
                summary.unattachedReceiptCount += 1
            }
            if record.isUnsettledFinancial {
                summary.unsettledFinancialCount += 1
            }
            summaries[record.projectId] = summary
        }
    }

    mutating func add(_ values: [ProjectWarehouseMovement]) {
        processedRecordCount += values.count
        for movement in values {
            var summary = summaries[movement.projectId] ?? ProjectActivitySummary()
            if let movementAt = resolvedDate(for: movement.date) {
                summary.latestWarehouseDate = Self.maxDate(summary.latestWarehouseDate, movementAt)
            }
            summaries[movement.projectId] = summary
        }
    }

    mutating func add(_ values: [QuickNote]) {
        processedRecordCount += values.count
        for note in values {
            guard let projectId = note.projectId else { continue }
            var summary = summaries[projectId] ?? ProjectActivitySummary()
            if let noteAt = resolvedDate(for: note.createdAt) {
                summary.latestQuickNoteDate = Self.maxDate(summary.latestQuickNoteDate, noteAt)
            }
            summaries[projectId] = summary
        }
    }

    private static func maxDate(_ lhs: Date?, _ rhs: Date) -> Date {
        guard let lhs else { return rhs }
        return max(lhs, rhs)
    }
}

// Keep these projections aligned with add(_:). Record identity/order and non-activity
// content do not change aggregates. Financial identity participates in reverse links.
extension ProjectActivityIndexBuilder {
    static func hasSameActivity(_ lhs: DailyLog, _ rhs: DailyLog) -> Bool {
        lhs.date == rhs.date
    }

    static func hasSameActivity(_ lhs: ProgressTask, _ rhs: ProgressTask) -> Bool {
        lhs.startDate == rhs.startDate && lhs.dueDate == rhs.dueDate
            && (lhs.clampedCompletion < 1) == (rhs.clampedCompletion < 1)
    }

    static func hasSameActivity(_ lhs: SiteTodo, _ rhs: SiteTodo) -> Bool {
        lhs.isDone == rhs.isDone && lhs.dueDate == rhs.dueDate
    }

    static func hasSameActivity(_ lhs: ProjectDocument, _ rhs: ProjectDocument) -> Bool {
        lhs.id == rhs.id && lhs.createdAt == rhs.createdAt && lhs.linkedFinancialRecordId == rhs.linkedFinancialRecordId
    }

    static func hasSameActivity(_ lhs: ProjectDrawing, _ rhs: ProjectDrawing) -> Bool {
        lhs.importedAt == rhs.importedAt
    }

    static func hasSameActivity(_ lhs: ProjectFinancialRecord, _ rhs: ProjectFinancialRecord) -> Bool {
        lhs.id == rhs.id && lhs.date == rhs.date && lhs.amount == rhs.amount
            && lhs.countsInBusinessMetrics == rhs.countsInBusinessMetrics
            && lhs.isCollectionIncome == rhs.isCollectionIncome
            && lhs.requiresAttachment == rhs.requiresAttachment
            && lhs.linkedDocumentIds == rhs.linkedDocumentIds
            && lhs.isUnsettledFinancial == rhs.isUnsettledFinancial
    }

    static func hasSameActivity(_ lhs: ProjectWarehouseMovement, _ rhs: ProjectWarehouseMovement) -> Bool {
        lhs.date == rhs.date
    }

    static func hasSameActivity(_ lhs: QuickNote, _ rhs: QuickNote) -> Bool {
        lhs.createdAt == rhs.createdAt
    }
}
