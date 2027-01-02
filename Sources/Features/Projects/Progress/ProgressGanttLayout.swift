import Foundation
import UIKit

enum ProgressGanttGranularity: String, CaseIterable, Identifiable, Sendable {
    case day
    case week
    case month

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .day: AppLocalization.string("progress_gantt_scale_day")
        case .week: AppLocalization.string("progress_gantt_scale_week")
        case .month: AppLocalization.string("progress_gantt_scale_month")
        }
    }

    var pointsPerDay: CGFloat {
        switch self {
        case .day: 28
        case .week: 14
        case .month: 6
        }
    }
}

struct ProgressGanttTick: Identifiable, Equatable, Sendable {
    let id: String
    let date: Date
    let label: String
    let offsetX: CGFloat
    let width: CGFloat
    let isWeekend: Bool
}

struct ProgressGanttTaskItem: Identifiable, Sendable {
    let id: UUID
    let task: ProgressTask
    let startDay: CalendarDay
    let dueDay: CalendarDay
    let durationDays: Int
    let offsetX: CGFloat
    let barWidth: CGFloat
    let isOverdue: Bool
    let isCompleted: Bool
    let isCritical: Bool
}

struct ProgressGanttGroup: Identifiable, Sendable {
    let id: UUID
    let projectName: String
    let tasks: [ProgressGanttTaskItem]
    let summaryOffsetX: CGFloat
    let summaryWidth: CGFloat
    let averageCompletion: Double
    let overdueCount: Int
}

struct ProgressGanttPlan: Sendable {
    let granularity: ProgressGanttGranularity
    let startDay: CalendarDay
    let endDay: CalendarDay
    let totalDays: Int
    let pointsPerDay: CGFloat
    let totalWidth: CGFloat
    let todayOffsetX: CGFloat?
    let ticks: [ProgressGanttTick]
    let groups: [ProgressGanttGroup]
    let totalTaskCount: Int
    let completedCount: Int
    let overdueCount: Int
    let averageCompletion: Double
}

enum ProgressGanttLayoutEngine {
    private static let gregorian: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return cal
    }()

    static func build(
        projects: [Project],
        tasks: [ProgressTask],
        granularity: ProgressGanttGranularity,
        today: CalendarDay = CalendarDay(date: Date())
    ) -> ProgressGanttPlan? {
        guard !tasks.isEmpty else { return nil }
        let resolved: [(task: ProgressTask, start: CalendarDay, due: CalendarDay)] = tasks.map { task in
            let start = task.startDate.calendarDay() ?? task.dueDate.calendarDay() ?? today
            let rawDue = task.dueDate.calendarDay() ?? start
            let due = rawDue >= start ? rawDue : start
            return (task, start, due)
        }
        guard let minDay = resolved.map(\.start).min(),
              let maxDay = resolved.map(\.due).max() else { return nil }

        let padDays = granularity == .day ? 2 : (granularity == .week ? 4 : 7)
        let startDay = shiftDay(minDay, by: -padDays)
        let endDay = shiftDay(maxDay, by: padDays)
        let totalDays = max(daysBetween(startDay, endDay) + 1, 7)
        let ppd = granularity.pointsPerDay
        let totalWidth = max(CGFloat(totalDays) * ppd, 320)

        let todayOffsetX: CGFloat? = {
            let offset = daysBetween(startDay, today)
            guard offset >= 0, offset <= totalDays else { return nil }
            return (CGFloat(offset) + 0.5) * ppd
        }()

        let criticalIDs = identifyCriticalTaskIDs(resolved: resolved, today: today)
        let ticks = buildTicks(startDay: startDay, totalDays: totalDays, granularity: granularity, ppd: ppd)
        let groups = buildGroups(
            projects: projects,
            resolved: resolved,
            startDay: startDay,
            today: today,
            ppd: ppd,
            criticalIDs: criticalIDs
        )
        let completedCount = resolved.filter { $0.task.clampedCompletion >= 1 }.count
        let overdueCount = resolved.filter { $0.task.clampedCompletion < 1 && $0.due < today }.count
        let avg = resolved.reduce(0.0) { $0 + $1.task.clampedCompletion } / Double(resolved.count)

        return ProgressGanttPlan(
            granularity: granularity,
            startDay: startDay,
            endDay: endDay,
            totalDays: totalDays,
            pointsPerDay: ppd,
            totalWidth: totalWidth,
            todayOffsetX: todayOffsetX,
            ticks: ticks,
            groups: groups,
            totalTaskCount: resolved.count,
            completedCount: completedCount,
            overdueCount: overdueCount,
            averageCompletion: avg
        )
    }

    /// Highlights the active/uncompleted tasks that push the project's latest deadline
    /// or are overdue (representing the critical delivery path on site).
    private static func identifyCriticalTaskIDs(
        resolved: [(task: ProgressTask, start: CalendarDay, due: CalendarDay)],
        today: CalendarDay
    ) -> Set<UUID> {
        var result = Set<UUID>()
        let byProject = Dictionary(grouping: resolved, by: { $0.task.projectId })
        for (_, items) in byProject {
            let openItems = items.filter { $0.task.clampedCompletion < 1 }
            guard let latestDue = openItems.map(\.due).max() else { continue }
            for item in openItems {
                if item.due == latestDue || item.due < today {
                    result.insert(item.task.id)
                }
            }
        }
        return result
    }

    private static func buildGroups(
        projects: [Project],
        resolved: [(task: ProgressTask, start: CalendarDay, due: CalendarDay)],
        startDay: CalendarDay,
        today: CalendarDay,
        ppd: CGFloat,
        criticalIDs: Set<UUID>
    ) -> [ProgressGanttGroup] {
        let byProject = Dictionary(grouping: resolved, by: { $0.task.projectId })
        return projects.compactMap { project in
            guard let entries = byProject[project.id], !entries.isEmpty else { return nil }
            let sorted = entries.sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                if lhs.due != rhs.due { return lhs.due < rhs.due }
                return lhs.task.title < rhs.task.title
            }
            let items: [ProgressGanttTaskItem] = sorted.map { entry in
                let offsetDays = max(0, daysBetween(startDay, entry.start))
                let spanDays = max(1, daysBetween(entry.start, entry.due) + 1)
                let x = CGFloat(offsetDays) * ppd
                let width = max(CGFloat(spanDays) * ppd, 22)
                let done = entry.task.clampedCompletion >= 1
                let overdue = !done && entry.due < today
                return ProgressGanttTaskItem(
                    id: entry.task.id,
                    task: entry.task,
                    startDay: entry.start,
                    dueDay: entry.due,
                    durationDays: spanDays,
                    offsetX: x,
                    barWidth: width,
                    isOverdue: overdue,
                    isCompleted: done,
                    isCritical: criticalIDs.contains(entry.task.id)
                )
            }
            let minX = items.map(\.offsetX).min() ?? 0
            let maxX = items.map { $0.offsetX + $0.barWidth }.max() ?? (minX + 22)
            let avg = items.reduce(0.0) { $0 + $1.task.clampedCompletion } / Double(items.count)
            let overdueCount = items.filter(\.isOverdue).count
            return ProgressGanttGroup(
                id: project.id,
                projectName: project.name,
                tasks: items,
                summaryOffsetX: minX,
                summaryWidth: max(maxX - minX, 22),
                averageCompletion: avg,
                overdueCount: overdueCount
            )
        }
    }

    private static func buildTicks(
        startDay: CalendarDay,
        totalDays: Int,
        granularity: ProgressGanttGranularity,
        ppd: CGFloat
    ) -> [ProgressGanttTick] {
        var ticks: [ProgressGanttTick] = []
        let stepDays: Int = switch granularity {
        case .day: 1
        case .week: 7
        case .month: 15
        }
        var dayOffset = 0
        while dayOffset < totalDays {
            let current = shiftDay(startDay, by: dayOffset)
            let date = dateFromDay(current)
            let span = min(stepDays, totalDays - dayOffset)
            let weekday = gregorian.component(.weekday, from: date)
            let isWeekend = granularity == .day && (weekday == 1 || weekday == 7)
            let label = tickLabel(for: current, granularity: granularity)
            ticks.append(ProgressGanttTick(
                id: "\(current.storageText)-\(dayOffset)",
                date: date,
                label: label,
                offsetX: CGFloat(dayOffset) * ppd,
                width: CGFloat(span) * ppd,
                isWeekend: isWeekend
            ))
            dayOffset += stepDays
        }
        return ticks
    }

    private static func tickLabel(for day: CalendarDay, granularity: ProgressGanttGranularity) -> String {
        switch granularity {
        case .day: return "\(day.month)/\(day.day)"
        case .week: return "\(day.month)/\(day.day)"
        case .month: return String(format: "%02d-%02d", day.month, day.day)
        }
    }

    static func dateFromDay(_ day: CalendarDay) -> Date {
        gregorian.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? Date()
    }

    static func shiftDay(_ day: CalendarDay, by delta: Int) -> CalendarDay {
        let base = dateFromDay(day)
        let shifted = gregorian.date(byAdding: .day, value: delta, to: base) ?? base
        return CalendarDay(date: shifted, timeZone: gregorian.timeZone)
    }

    static func daysBetween(_ start: CalendarDay, _ end: CalendarDay) -> Int {
        let d1 = dateFromDay(start)
        let d2 = dateFromDay(end)
        return gregorian.dateComponents([.day], from: d1, to: d2).day ?? 0
    }
}

enum ProgressGanttPDFBuilder {
    static func makePDF(plan: ProgressGanttPlan, title: String, generatedAt: String = Formatters.displayNow()) -> Data {
        let pageBounds = CGRect(x: 0, y: 0, width: 842, height: 595) // Landscape A4
        let margin: CGFloat = 32
        let leftColWidth: CGFloat = 190
        let chartWidth = pageBounds.width - margin * 2 - leftColWidth
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { ctx in
            var y: CGFloat = margin
            func beginNewPage() {
                ctx.beginPage()
                y = drawPageHeader(plan: plan, title: title, generatedAt: generatedAt, margin: margin, leftColWidth: leftColWidth, chartWidth: chartWidth)
            }
            beginNewPage()
            for group in plan.groups {
                if y + 26 > pageBounds.height - margin { beginNewPage() }
                drawGroupBand(group, at: y, margin: margin, leftColWidth: leftColWidth, chartWidth: chartWidth, plan: plan)
                y += 24
                for item in group.tasks {
                    if y + 24 > pageBounds.height - margin { beginNewPage() }
                    drawTaskBand(item, at: y, margin: margin, leftColWidth: leftColWidth, chartWidth: chartWidth, plan: plan)
                    y += 22
                }
                y += 6
            }
        }
    }

    private static func drawPageHeader(
        plan: ProgressGanttPlan,
        title: String,
        generatedAt: String,
        margin: CGFloat,
        leftColWidth: CGFloat,
        chartWidth: CGFloat
    ) -> CGFloat {
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 15), .foregroundColor: UIColor.black]
        let metaAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9.5), .foregroundColor: UIColor.darkGray]
        (title as NSString).draw(in: CGRect(x: margin, y: margin, width: 520, height: 22), withAttributes: titleAttrs)
        let summary = String(
            format: AppLocalization.string("progress_gantt_pdf_meta_fmt"),
            plan.startDay.storageText,
            plan.endDay.storageText,
            Int64(plan.totalTaskCount),
            Int64((plan.averageCompletion * 100).rounded()),
            Int64(plan.overdueCount),
            generatedAt
        )
        (summary as NSString).draw(in: CGRect(x: margin, y: margin + 22, width: leftColWidth + chartWidth, height: 15), withAttributes: metaAttrs)

        let headerY = margin + 44
        UIColor(white: 0.94, alpha: 1).setFill()
        UIRectFill(CGRect(x: margin, y: headerY, width: leftColWidth + chartWidth, height: 20))
        let colAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 9), .foregroundColor: UIColor.black]
        (AppLocalization.string("progress_gantt_col_task") as NSString).draw(in: CGRect(x: margin + 6, y: headerY + 4, width: leftColWidth - 10, height: 14), withAttributes: colAttrs)
        let scale = chartWidth / max(plan.totalWidth, 1)
        let strideStep = max(1, plan.ticks.count / 10)
        for (idx, tick) in plan.ticks.enumerated() where idx.isMultiple(of: strideStep) {
            let x = margin + leftColWidth + tick.offsetX * scale
            (tick.label as NSString).draw(in: CGRect(x: x + 2, y: headerY + 4, width: 48, height: 14), withAttributes: metaAttrs)
        }
        if let todayX = plan.todayOffsetX {
            let x = margin + leftColWidth + todayX * scale
            UIColor.systemRed.withAlphaComponent(0.75).setFill()
            UIRectFill(CGRect(x: x, y: headerY, width: 1.2, height: 520))
        }
        return headerY + 24
    }

    private static func drawGroupBand(
        _ group: ProgressGanttGroup,
        at y: CGFloat,
        margin: CGFloat,
        leftColWidth: CGFloat,
        chartWidth: CGFloat,
        plan: ProgressGanttPlan
    ) {
        UIColor(white: 0.97, alpha: 1).setFill()
        UIRectFill(CGRect(x: margin, y: y, width: leftColWidth + chartWidth, height: 22))
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 9.5), .foregroundColor: UIColor.black]
        let label = "\(group.projectName) (\(Int((group.averageCompletion * 100).rounded()))%)"
        (label as NSString).draw(in: CGRect(x: margin + 6, y: y + 4, width: leftColWidth - 10, height: 15), withAttributes: attrs)
        let scale = chartWidth / max(plan.totalWidth, 1)
        let bx = margin + leftColWidth + group.summaryOffsetX * scale
        let bw = max(group.summaryWidth * scale, 6)
        UIColor.systemGray2.setFill()
        UIRectFill(CGRect(x: bx, y: y + 8, width: bw, height: 6))
    }

    private static func drawTaskBand(
        _ item: ProgressGanttTaskItem,
        at y: CGFloat,
        margin: CGFloat,
        leftColWidth: CGFloat,
        chartWidth: CGFloat,
        plan: ProgressGanttPlan
    ) {
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkText]
        (item.task.title as NSString).draw(in: CGRect(x: margin + 10, y: y + 3, width: leftColWidth - 16, height: 15), withAttributes: nameAttrs)
        let scale = chartWidth / max(plan.totalWidth, 1)
        let bx = margin + leftColWidth + item.offsetX * scale
        let bw = max(item.barWidth * scale, 8)
        let baseColor: UIColor = item.isCompleted ? .systemGreen : (item.isOverdue ? .systemRed : .systemOrange)
        baseColor.withAlphaComponent(0.24).setFill()
        UIBezierPath(roundedRect: CGRect(x: bx, y: y + 4, width: bw, height: 12), cornerRadius: 3).fill()
        baseColor.setFill()
        UIBezierPath(roundedRect: CGRect(x: bx, y: y + 4, width: bw * item.task.clampedCompletion, height: 12), cornerRadius: 3).fill()
        let pctAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.darkGray]
        ("\(item.task.completionPercent)%" as NSString).draw(in: CGRect(x: min(bx + bw + 4, margin + leftColWidth + chartWidth - 28), y: y + 5, width: 32, height: 12), withAttributes: pctAttrs)
        UIColor(white: 0.90, alpha: 1).setFill()
        UIRectFill(CGRect(x: margin, y: y + 20, width: leftColWidth + chartWidth, height: 0.5))
    }
}
