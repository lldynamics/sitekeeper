import SwiftUI
import PhotosUI
import UIKit

extension DailyLogView {
    struct CalendarDaySlot: Identifiable {
        let id: String
        let date: Date?
    }

    var queryRequest: DailyLogQuery {
        queryModel.request(versions: store.persistenceVersions, locale: queryLocale)
    }

    var sourceLogs: [DailyLog] {
        if let projectID = queryModel.projectID { return store.projectStore.dailyLogs(for: projectID) }
        return store.dailyLogs
    }

    var queryResults: DailyLogResults {
        queryModel.display(queryRequest, logs: sourceLogs, methods: store.constructionMethods)
    }

    var calendarDays: [Date?] {
        let calendar = Calendar.current
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: calendarMonth)),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else {
            return []
        }
        let weekday = calendar.component(.weekday, from: monthStart)
        let leading = (weekday + 5) % 7
        let days = range.compactMap { day -> Date? in
            calendar.date(byAdding: .day, value: day - 1, to: monthStart)
        }
        let trailing = (7 - ((leading + days.count) % 7)) % 7
        return Array(repeating: nil, count: leading) + days + Array(repeating: nil, count: trailing)
    }

    var calendarDaySlots: [CalendarDaySlot] {
        let dateFormatter = Formatters.date
        var placeholderIndex = 0
        return calendarDays.map { day in
            if let day {
                return CalendarDaySlot(
                    id: "day-\(dateFormatter.string(from: day))",
                    date: day
                )
            }
            defer { placeholderIndex += 1 }
            return CalendarDaySlot(
                id: "placeholder-\(placeholderIndex)",
                date: nil
            )
        }
    }

    var isCalendarOnCurrentMonth: Bool {
        Calendar.current.isDate(calendarMonth, equalTo: Date(), toGranularity: .month)
    }

    var isTodaySelected: Bool {
        Calendar.current.isDateInToday(selectedCalendarDate)
    }

    var usesSplitLogLayout: Bool {
        horizontalSizeClass == .regular
    }

    var dailyLogSearchSuggestions: [RealtimeSearchSuggestion] {
        queryResults.logs.prefix(8).map { log in
            let title = log.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? log.date.storageText : log.content
            return RealtimeSearchSuggestion(
                id: "log-\(log.id.uuidString)",
                category: .log,
                entityId: log.id,
                title: title,
                subtitleParts: [
                    log.date.storageText,
                    log.projectId.flatMap { projectId in
                        store.projectStore.projectsByID[projectId]?.name
                    } ?? "",
                    log.safety,
                ],
                score: 100
            )
        }
    }
}

extension DailyLogView {
    func moveMonth(_ value: Int) {
        calendarMonth = Calendar.current.date(byAdding: .month, value: value, to: calendarMonth) ?? calendarMonth
    }

    func jumpToToday() {
        let today = Date()
        selectedCalendarDate = today
        calendarMonth = today
    }

    func monthTitle(_ date: Date) -> String {
        DailyLogDateFormatters.monthTitle.string(from: date)
    }

    func dayTitle(_ date: Date) -> String {
        DailyLogDateFormatters.dayTitle.string(from: date)
    }

    func generateTomorrowPlanFromTodos(for projectId: UUID?) -> String {
        let today = CalendarDay(date: Date())
        let items = store.siteTodos.filter { todo in
            guard !todo.isDone else { return false }
            if todo.dueDate.calendarDay() != today { return false }
            if let projectId {
                return todo.projectId == projectId
            }
            return true
        }
        if items.isEmpty { return "" }
        return items.map { "• \($0.title)" }.joined(separator: "\n")
    }

    func constructionMethodTitle(_ method: ConstructionMethod) -> String {
        let title = method.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? AppLocalization.string("未命名工艺") : title
    }

    func sortedLinkedMethodIDs(_ selectedIDs: Set<UUID>) -> [UUID] {
        store.constructionMethods
            .map(\.id)
            .filter { selectedIDs.contains($0) }
    }

    func logWatermarkPhotoNote(capturedAt: Date) -> String {
        [
            AppLocalization.string("来源: 拍照"),
            String(format: AppLocalization.string("拍摄时间: %@"), Formatters.dateTime.string(from: capturedAt)),
            String(format: AppLocalization.string("标签: %@"), composer.cameraPhotoTag.displayName)
        ].compactMap { $0 }.joined(separator: "\n")
    }
}

struct DailyLogQuery: Equatable, Sendable {
    let logsVersion: UInt64
    let methodsVersion: UInt64
    let keyword: String
    let project: UUID?
    let start: Date?
    let end: Date?
    let calendar: Calendar
    let locale: Locale

    var needsWork: Bool { !keyword.isEmpty || start != nil || end != nil }

    // The store's per-project index has already scoped the input in original order.
    func matching(_ logs: [DailyLog], titles: [UUID: String]) -> [DailyLog] {
        guard needsWork else { return logs }
        let lower = start.map { calendar.startOfDay(for: min($0, end ?? $0)) }
        let upper = end.map { date in
            let last = max(date, start ?? date)
            return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
        }
        var matches: [DailyLog] = []
        for (index, log) in logs.enumerated() {
            if index.isMultiple(of: 64), Task.isCancelled { return [] }
            if lower != nil || upper != nil {
                guard let date = log.date.date(in: calendar.timeZone) else { continue }
                if let lower, date < lower { continue }
                if let upper, date >= upper { continue }
            }
            if keyword.isEmpty || log.searchableFields.contains(where: { $0.localizedStandardContains(keyword) })
                || log.linkedConstructionMethodIDs.contains(where: { titles[$0]?.localizedStandardContains(keyword) == true }) {
                matches.append(log)
            }
        }
        return matches
    }
}

@MainActor
final class DailyLogResults {
    let logs: [DailyLog]
    let titles: [UUID: String]
    private(set) lazy var calendar = DailyLogCalendarIndex(logs: logs)
    private(set) lazy var photos: [PhotoWallItem] = logs.flatMap { log in
        log.photoAttachments.map { PhotoWallItem(logId: log.id, logDate: log.date, projectId: log.projectId, photo: $0) }
    }
    private(set) lazy var pairedLogs: Set<UUID> = {
        var before = Set<UUID>()
        var after = Set<UUID>()
        for item in photos {
            if item.photo.tag == .rectificationBefore { before.insert(item.logId) }
            if item.photo.tag == .rectificationAfter { after.insert(item.logId) }
        }
        return before.intersection(after)
    }()
    private var tagged: (PhotoTag, [PhotoWallItem])?

    init(_ logs: [DailyLog], titles: [UUID: String]) {
        self.logs = logs
        self.titles = titles
    }

    func photos(tag: PhotoTag?) -> [PhotoWallItem] {
        guard let tag else { return photos }
        if let tagged, tagged.0 == tag { return tagged.1 }
        let items = photos.filter { $0.photo.tag == tag }
        tagged = (tag, items)
        return items
    }
}

@MainActor
@Observable
final class DailyLogQueryModel {
    private static let pageSize = 100
    private(set) var visibleLogCount = DailyLogQueryModel.pageSize
    var searchText = "" {
        didSet {
            if keyword != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) { visibleLogCount = Self.pageSize }
        }
    }
    var projectID: UUID? {
        didSet { if projectID != oldValue { visibleLogCount = Self.pageSize } }
    }
    var isDateFilterActive = false
    var filterStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    var filterEnd = Date()
    @ObservationIgnored private var base: (DailyLogQuery, DailyLogResults)?
    private var completed: (DailyLogQuery, DailyLogResults)?
    private var generation = 0

    init(initialProjectID: UUID? = nil) {
        projectID = initialProjectID
    }

    private var keyword: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasFilters: Bool { projectID != nil || isDateFilterActive }

    func clearFilters(includingSearch: Bool = false) {
        if includingSearch { searchText = "" }
        projectID = nil
        isDateFilterActive = false
    }

    func loadMore(after count: Int) {
        guard visibleLogCount == count else { return }
        visibleLogCount += Self.pageSize
    }

    func request(versions: [String: UInt64], locale: Locale) -> DailyLogQuery {
        DailyLogQuery(
            logsVersion: versions["dailyLogs", default: 0], methodsVersion: versions["constructionMethods", default: 0],
            keyword: keyword, project: projectID,
            start: isDateFilterActive ? filterStart : nil, end: isDateFilterActive ? filterEnd : nil,
            calendar: .current, locale: locale
        )
    }

    // Display can keep the previous search on screen while filtering. Only a matching
    // completed result (or the synchronous project index) may supply batch edits.
    func editableResults(for request: DailyLogQuery) -> DailyLogResults? {
        guard let result = request.needsWork ? completed : base, result.0 == request else { return nil }
        return result.1
    }

    func selectedPhotos(for request: DailyLogQuery, tag: PhotoTag?, keys: Set<String>) -> [PhotoWallItem] {
        guard !keys.isEmpty, let result = editableResults(for: request) else { return [] }
        return result.photos(tag: tag).filter {
            (request.project == nil || request.project == $0.projectId) && keys.contains($0.selectionKey)
        }
    }

    func display(_ request: DailyLogQuery, logs: [DailyLog], methods: [ConstructionMethod]) -> DailyLogResults {
        if let completed, completed.0 == request { return completed.1 }
        if let base, base.0 == request { return base.1 }
        let titles: [UUID: String]
        if let base, base.0.methodsVersion == request.methodsVersion, base.0.locale == request.locale {
            titles = base.1.titles
        } else {
            titles = Dictionary(methods.map { method in
                let name = method.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (method.id, name.isEmpty ? AppLocalization.string("未命名工艺") : name)
            }, uniquingKeysWith: { first, _ in first })
        }
        let visible: [DailyLog]
        if !request.needsWork {
            visible = logs
        } else if let previous = completed ?? base, previous.0.project == request.project {
            if previous.0.logsVersion == request.logsVersion {
                visible = previous.1.logs
            } else {
                let ids = Set(previous.1.logs.map(\.id))
                visible = logs.filter { ids.contains($0.id) }
            }
        } else { visible = [] }
        let value = DailyLogResults(visible, titles: titles)
        base = (request, value)
        return value
    }

    func refresh(_ request: DailyLogQuery, logs: [DailyLog], titles: [UUID: String]) async {
        generation &+= 1
        let token = generation
        guard request.needsWork else {
            completed = nil
            return
        }
        if !request.keyword.isEmpty, !(await DebouncedTask.wait(for: .milliseconds(150))) { return }
        guard !Task.isCancelled, token == generation else { return }
        let task = Task.detached(priority: .userInitiated) { request.matching(logs, titles: titles) }
        let matches = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled, token == generation else { return }
        base = nil
        completed = (request, DailyLogResults(matches, titles: titles))
    }
}
