import Foundation
import UIKit

extension ReportBuilder {
    static func makeProgressWeeklyReportPDF(
        project: Project,
        tasks: [ProgressTask],
        logs: [DailyLog],
        todos: [SiteTodo],
        asOf: CalendarDay = CalendarDay(date: Date()),
        generatedAt: String = Formatters.displayNow()
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let companyName = UserPreferencesStore.shared
            .string(UserPreferenceKeys.companyName, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let companyPhone = UserPreferencesStore.shared
            .string(UserPreferenceKeys.companyPhone, default: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            drawProgressWeeklyReport(
                project: project,
                tasks: tasks,
                logs: logs,
                todos: todos,
                asOf: asOf,
                companyName: companyName,
                companyPhone: companyPhone,
                generatedAt: generatedAt,
                context: context,
                page: page,
                margin: margin
            )
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawProgressWeeklyReport(
        project: Project,
        tasks: [ProgressTask],
        logs: [DailyLog],
        todos: [SiteTodo],
        asOf: CalendarDay,
        companyName: String,
        companyPhone: String,
        generatedAt: String,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        var y = beginWeeklyReportPage(context: context, page: page, margin: margin)
        y = drawWeeklyReportHeader(
            project: project, companyName: companyName, companyPhone: companyPhone,
            asOf: asOf, generatedAt: generatedAt, at: y, margin: margin, maxWidth: maxWidth
        )
        y = drawWeeklyReportSummary(
            tasks: tasks, todos: todos, asOf: asOf,
            context: context, page: page, margin: margin, startY: y
        )
        y = drawWeeklyReportTaskTable(
            project: project, tasks: tasks, asOf: asOf,
            context: context, page: page, margin: margin, startY: y
        )
        y = drawWeeklyReportRecentLogs(
            logs: logs, asOf: asOf,
            context: context, page: page, margin: margin, startY: y
        )
        y = drawWeeklyReportOpenTodos(
            todos: todos,
            context: context, page: page, margin: margin, startY: y
        )
        drawWeeklyReportFooter(project: project, context: context, page: page, margin: margin, startY: y)
    }

    private static func beginWeeklyReportPage(
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat
    ) -> CGFloat {
        context.beginPage()
        QuotationPDFPalette.accent.setFill()
        UIBezierPath(rect: CGRect(x: margin, y: 22, width: page.width - margin * 2, height: 3)).fill()
        drawPDFBrandingFooterIfEnabled(in: page, margin: margin, context: context)
        return margin
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawWeeklyReportHeader(
        project: Project,
        companyName: String,
        companyPhone: String,
        asOf: CalendarDay,
        generatedAt: String,
        at startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = startY
        y = drawPDFText(
            loc("progress.weeklyPDF.title"),
            at: CGPoint(x: margin, y: y), maxWidth: maxWidth,
            font: .boldSystemFont(ofSize: 19), alignment: .center
        )
        if !companyName.isEmpty || !companyPhone.isEmpty {
            let brand = [companyName, companyPhone].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            y = drawPDFText(brand, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10), alignment: .center)
        }
        y += 8
        let metaLines = [
            "\(loc("工程名称"))：\(project.name)",
            project.location.isEmpty ? nil : "\(loc("项目地址"))：\(project.location)",
            project.managerName.isEmpty ? nil : "\(loc("负责人"))：\(project.managerName)",
            "\(loc("progress.weeklyPDF.asOf"))：\(asOf.storageText)    \(loc("生成时间"))：\(generatedAt)"
        ].compactMap { $0 }
        for line in metaLines {
            y = drawPDFText(line, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10.5))
        }
        return y + 8
    }

    private static func drawWeeklyReportSummary(
        tasks: [ProgressTask],
        todos: [SiteTodo],
        asOf: CalendarDay,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        let completed = tasks.filter { $0.clampedCompletion >= 1 }.count
        let overdue = tasks.filter { task in
            task.clampedCompletion < 1 && (task.dueDate.calendarDay().map { $0 < asOf } ?? false)
        }.count
        let avgPercent: Int = tasks.isEmpty
            ? 0
            : Int((tasks.reduce(0.0) { $0 + $1.clampedCompletion } / Double(tasks.count) * 100).rounded())
        let openTodos = todos.filter { !$0.isDone }.count

        let boxRect = CGRect(x: margin, y: startY, width: maxWidth, height: 48)
        UIColor(white: 0.96, alpha: 1).setFill()
        UIBezierPath(roundedRect: boxRect, cornerRadius: 6).fill()

        let summaryText = String(
            format: loc("progress.weeklyPDF.kpiFormat"),
            Int64(avgPercent),
            Int64(completed),
            Int64(tasks.count),
            Int64(overdue),
            Int64(openTodos)
        )
        _ = drawPDFText(
            summaryText,
            at: CGPoint(x: margin + 10, y: startY + 14),
            maxWidth: maxWidth - 20,
            font: .boldSystemFont(ofSize: 11)
        )
        return boxRect.maxY + 12
    }

    private static func drawWeeklyReportTaskTable(
        project: Project,
        tasks: [ProgressTask],
        asOf: CalendarDay,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        var y = startY
        y = drawPDFText(loc("progress.weeklyPDF.tasksSection"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 12.5)) + 4
        let sorted = tasks.sorted { $0.startDate < $1.startDate }
        if sorted.isEmpty {
            return drawPDFText(loc("暂无进度任务"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10)) + 8
        }
        for task in sorted {
            if y > page.height - 80 {
                y = beginWeeklyReportPage(context: context, page: page, margin: margin)
            }
            let isOverdue = task.clampedCompletion < 1 && (task.dueDate.calendarDay().map { $0 < asOf } ?? false)
            let status = task.clampedCompletion >= 1
                ? loc("完成")
                : (isOverdue ? loc("延期") : "\(task.completionPercent)%")
            let milestoneTag = ProgressMilestonePaymentService.installmentTitle(for: task.linkedPaymentInstallmentID, in: project)
                .map { "  [\(loc("progress.weeklyPDF.milestoneTag")): \($0)]" } ?? ""
            let line = "• \(task.title)  |  \(task.startDate.storageText) → \(task.dueDate.storageText)  |  \(status)\(milestoneTag)"
            y = drawPDFText(line, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10)) + 2
            if !task.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                y = drawPDFText("  \(task.note)", at: CGPoint(x: margin + 8, y: y), maxWidth: maxWidth - 8, font: .systemFont(ofSize: 9)) + 2
            }
        }
        return y + 8
    }

    private static func weeklyReportLogs(_ logs: [DailyLog], asOf: CalendarDay) -> ArraySlice<DailyLog> {
        let calendar = Calendar(identifier: .gregorian)
        guard let end = asOf.date(in: calendar.timeZone),
              let start = calendar.date(byAdding: .day, value: -6, to: end) else { return [] }
        let period = ProjectReportPeriod(start: start, end: end, timeZone: calendar.timeZone)
        return logs.filter { period.contains($0.date) }
            .sorted { $0.date > $1.date }
            .prefix(8)
    }

    private static func drawWeeklyReportRecentLogs(
        logs: [DailyLog],
        asOf: CalendarDay,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        var y = startY
        if y > page.height - 100 {
            y = beginWeeklyReportPage(context: context, page: page, margin: margin)
        }
        y = drawPDFText(loc("progress.weeklyPDF.logsSection"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 12.5)) + 4
        let recent = weeklyReportLogs(logs, asOf: asOf)
        if recent.isEmpty {
            return drawPDFText(loc("progress.weeklyPDF.noRecentLogs"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10)) + 8
        }
        for log in recent {
            if y > page.height - 70 {
                y = beginWeeklyReportPage(context: context, page: page, margin: margin)
            }
            let summary = String(log.content.replacingOccurrences(of: "\n", with: " ").prefix(90))
            let line = "• [\(log.date.storageText) · \(log.weather)] \(summary)"
            y = drawPDFText(line, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 9.8)) + 2
        }
        return y + 8
    }

    private static func drawWeeklyReportOpenTodos(
        todos: [SiteTodo],
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) -> CGFloat {
        let maxWidth = page.width - margin * 2
        var y = startY
        if y > page.height - 100 {
            y = beginWeeklyReportPage(context: context, page: page, margin: margin)
        }
        let open = todos.filter { !$0.isDone }.prefix(8)
        y = drawPDFText(loc("progress.weeklyPDF.todosSection"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .boldSystemFont(ofSize: 12.5)) + 4
        if open.isEmpty {
            return drawPDFText(loc("progress.weeklyPDF.noOpenTodos"), at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10)) + 8
        }
        for todo in open {
            if y > page.height - 70 {
                y = beginWeeklyReportPage(context: context, page: page, margin: margin)
            }
            let owner = todo.owner.isEmpty ? "" : " · \(todo.owner)"
            let line = "• [\(todo.priority.displayName)] \(todo.title)\(owner)（\(loc("截止"))：\(todo.dueDate.storageText)）"
            y = drawPDFText(line, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 9.8)) + 2
        }
        return y + 8
    }

    private static func drawWeeklyReportFooter(
        project: Project,
        context: UIGraphicsPDFRendererContext,
        page: CGRect,
        margin: CGFloat,
        startY: CGFloat
    ) {
        let maxWidth = page.width - margin * 2
        var y = startY + 12
        if y > page.height - 70 {
            y = beginWeeklyReportPage(context: context, page: page, margin: margin)
        }
        let reporter = project.managerName.isEmpty ? "____________" : project.managerName
        let sigLine = String(format: loc("progress.weeklyPDF.signatureLineFormat"), reporter)
        _ = drawPDFText(sigLine, at: CGPoint(x: margin, y: y), maxWidth: maxWidth, font: .systemFont(ofSize: 10))
    }
}
