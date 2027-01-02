import Foundation

struct DueReminderSnapshot: Sendable {
    let projects: [Project]
    let todos: [SiteTodo]
    let financialRecords: [ProjectFinancialRecord]
}

extension DueReminderSnapshot {
    @MainActor
    init(store: DataStore) {
        self.init(
            projects: store.projects,
            todos: store.siteTodos,
            financialRecords: store.projectFinancialRecords
        )
    }
}

struct DueReminderPlan: Equatable, Sendable {
    enum Kind: String, Sendable {
        case todo
        case financial
        case overdueSummary
    }

    let identifier: String
    let kind: Kind
    let title: String
    let body: String
    let fireDate: Date
}

enum DueReminderPlanBuilder {
    static let notificationPrefix = "sitekeeper.due."

    static func makePlans(
        snapshot: DueReminderSnapshot,
        now: Date = Date(),
        calendar: Calendar = .current,
        limit: Int = 60,
        hideOverdueCounts: Bool = false
    ) -> [DueReminderPlan] {
        let plans = individualPlans(snapshot: snapshot, calendar: calendar)
        // Future reminders get the available slots first. Old tasks consume at most
        // one slot, regardless of how many unfinished records have accumulated.
        let futurePlans = plans.filter { $0.fireDate > now }
            .sorted { lhs, rhs in
                if lhs.fireDate != rhs.fireDate { return lhs.fireDate < rhs.fireDate }
                return lhs.identifier < rhs.identifier
            }
        let overdue = plans.filter { $0.fireDate <= now }
        var selected = Array(futurePlans.prefix(max(limit, 0)))
        if !overdue.isEmpty, selected.count < limit {
            selected.append(summary(for: overdue, now: now, calendar: calendar, hideCounts: hideOverdueCounts))
        }
        return selected
    }

    private static var privateReminderBody: String {
        AppLocalization.string("打开应用查看到期事项。")
    }

    static func individualPlans(snapshot: DueReminderSnapshot, calendar: Calendar) -> [DueReminderPlan] {
        // Stored business dates are Gregorian even when the system uses another
        // calendar. Preserve the user's time zone for the local 09:00 trigger.
        var storageCalendar = Calendar(identifier: .gregorian)
        storageCalendar.timeZone = calendar.timeZone
        let inactiveProjectIDs = Set(
            snapshot.projects
                .filter { $0.status != .active && $0.status != .paused }
                .map(\.id)
        )
        var plans: [DueReminderPlan] = []

        for todo in snapshot.todos where !todo.isDone {
            if let projectId = todo.projectId, inactiveProjectIDs.contains(projectId) { continue }
            guard let dueDate = parsedDay(todo.dueDate.storageText, calendar: storageCalendar) else { continue }
            plans.append(
                DueReminderPlan(
                    identifier: "\(notificationPrefix)todo.\(todo.id.uuidString)",
                    kind: .todo,
                    title: AppLocalization.string("现场待办到期提醒"),
                    body: privateReminderBody,
                    fireDate: fireDate(for: dueDate, calendar: storageCalendar)
                )
            )
        }

        for record in snapshot.financialRecords where record.isDueReminderOpen && record.normalizedStatus == .active {
            guard !inactiveProjectIDs.contains(record.projectId) else { continue }
            guard let dueDate = parsedDay(record.dueDate.storageText, calendar: storageCalendar) else { continue }
            plans.append(
                DueReminderPlan(
                    identifier: "\(notificationPrefix)financial.\(record.id.uuidString)",
                    kind: .financial,
                    title: AppLocalization.string("应收/应付到期提醒"),
                    body: privateReminderBody,
                    fireDate: fireDate(for: dueDate, calendar: storageCalendar)
                )
            )
        }

        plans += installmentPlans(snapshot: snapshot, calendar: storageCalendar)

        return plans
    }

    private static func installmentPlans(snapshot: DueReminderSnapshot, calendar: Calendar) -> [DueReminderPlan] {
        var plans: [DueReminderPlan] = []
        let recordsByProject = Dictionary(grouping: snapshot.financialRecords, by: \.projectId)
        for project in snapshot.projects where (project.status == .active || project.status == .paused) && !project.paymentPlans.isEmpty {
            let summaries = ProjectPaymentMetrics.summaries(project: project, records: recordsByProject[project.id] ?? [])
            for summary in summaries where summary.isValid && !summary.plan.isArchived && summary.plan.remindersEnabled {
                for item in summary.installments where item.remaining.isPositive {
                    guard let dueDate = parsedDay(item.installment.dueDate.storageText, calendar: calendar) else { continue }
                    plans.append(DueReminderPlan(
                        identifier: "\(notificationPrefix)installment.\(project.id.uuidString).\(item.id.uuidString)",
                        kind: .financial,
                        title: AppLocalization.string("分期收付到期提醒"),
                        body: privateReminderBody,
                        fireDate: fireDate(for: dueDate, calendar: calendar)
                    ))
                }
            }
        }

        return plans
    }

    private static func summary(for overdue: [DueReminderPlan], now: Date, calendar: Calendar, hideCounts: Bool) -> DueReminderPlan {
        DueReminderPlan(
            identifier: overdueSummaryIdentifier(now: now, calendar: calendar),
            kind: .overdueSummary,
            title: AppLocalization.string("到期事项汇总"),
            body: hideCounts ? privateReminderBody : String(
                format: AppLocalization.string("有 %lld 项待办及 %lld 项应收/应付已到期，请打开应用查看。"),
                Int64(overdue.filter { $0.kind == .todo }.count),
                Int64(overdue.filter { $0.kind == .financial }.count)
            ),
            fireDate: now.addingTimeInterval(60)
        )
    }

    static func overdueSummaryIdentifier(now: Date, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.era, .year, .month, .day], from: now)
        return "\(notificationPrefix)overdue.\(day.era ?? 0).\(day.year ?? 0).\(day.month ?? 0).\(day.day ?? 0)"
    }

    private static func parsedDay(_ text: String, calendar: Calendar) -> Date? {
        if let day = CalendarDay(text) {
            return day.date(in: calendar.timeZone).map { calendar.startOfDay(for: $0) }
        }
        if let day = BusinessDateValue(legacyText: text).calendarDay(in: calendar.timeZone) {
            return day.date(in: calendar.timeZone).map { calendar.startOfDay(for: $0) }
        }
        return nil
    }

    private static func fireDate(for dueDate: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dueDate) ?? dueDate
    }
}
