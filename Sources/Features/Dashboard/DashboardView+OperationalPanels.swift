import SwiftUI

extension DashboardView {
    var dashboardTimelineColumns: [GridItem] {
        usesWideDashboardLayout
            ? [GridItem(.adaptive(minimum: 320), spacing: AppSpacing.tight)]
            : [GridItem(.flexible(), spacing: AppSpacing.tight)]
    }

    var todayTodoPanel: some View {
        DashboardPanel(title: AppLocalization.string("今日待办"), systemImage: "checklist", destination: .siteTodo()) {
            let items = todayTodos.isEmpty ? Array(openTodos.prefix(3)) : Array(todayTodos.prefix(4))
            if items.isEmpty {
                NavigationLink { SiteTodoView() } label: {
                    EmptyDashboardRow(text: AppLocalization.string("暂无现场待办"))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: AppSpacing.tight) {
                    ForEach(items) { todo in
                        TodoPreviewRow(
                            todo: todo,
                            projectName: projectName(todo.projectId),
                            onToggle: {
                                toggleTodo(todo)
                            }
                        )
                    }
                }
            }
        }
    }

    private func toggleTodo(_ todo: SiteTodo) {
        guard store.canEditBusinessData else { return }
        let conflict = AppLocalization.string("记录已变化，请重新打开核对。")
        guard let change = DashboardTodoChange(todo), change.apply(to: store) else {
            todoNotice = .info(conflict)
            return
        }
        let message = change.updated.review?.status == .awaitingReview
            ? AppLocalization.string("已提交复验") : AppLocalization.string(change.updated.isDone ? "待办已完成" : "待办已重开")
        todoNotice = OperationToastNotice(
            message: message,
            actionTitle: AppLocalization.string("撤销"),
            action: {
                todoNotice = .info(change.undo(in: store) ? AppLocalization.string("已撤销") : conflict)
            },
            autoDismissDuration: .seconds(5)
        )
    }

    var todayLogPanel: some View {
        DashboardPanel(title: AppLocalization.string("今日现场"), systemImage: "book.pages.fill", destination: .dailyLog()) {
            if todayLogs.isEmpty {
                NavigationLink { DailyLogView() } label: {
                    EmptyDashboardRow(text: AppLocalization.string("今天还没有施工日志"))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: AppSpacing.tight) {
                    ForEach(todayLogs.prefix(3)) { log in
                        NavigationLink {
                            DailyLogView(initialProjectId: log.projectId, focusedLogId: log.id)
                        } label: {
                            LogPreviewRow(log: log, projectName: projectName(log.projectId))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    var projectTimelinePanel: some View {
        DashboardPanel(title: AppLocalization.string("总项目时间轴"), systemImage: "calendar.badge.clock") {
            dashboardTimelineContent(prefersSingleColumn: false)
        }
    }

    @ViewBuilder
    func dashboardTimelineContent(prefersSingleColumn: Bool) -> some View {
        let activities = collectRecentActivities(limit: 20)
        if activities.isEmpty {
            HStack {
                Image(systemName: "tray")
                    .foregroundStyle(.secondary)
                Text(AppLocalization.string("暂无项目活动，完成一次操作后会显示在这里"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, AppSpacing.tight)
        } else {
            if usesWideDashboardLayout && !prefersSingleColumn {
                LazyVGrid(
                    columns: dashboardTimelineColumns,
                    alignment: .leading,
                    spacing: AppSpacing.tight * 0.75
                ) {
                    ForEach(activities, id: \.id) { activity in
                        dashboardTimelineRow(activity)
                    }
                }
            } else {
                LazyVStack(spacing: AppSpacing.tight * 0.75) {
                    ForEach(activities, id: \.id) { activity in
                        dashboardTimelineRow(activity)
                    }
                }
            }
        }
    }

    func dashboardTimelineRow(_ activity: TimelineActivity) -> some View {
        NavigationLink {
            LazyDashboardDestinationView(destination: dashboardTimelineDestination(for: activity))
        } label: {
            TimelineActivityRow(
                activity: activity,
                projectName: projectName(activity.projectId),
                showsChevron: true
            )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded {
            if let projectId = activity.projectId,
               projectStore.projectsByID[projectId]?.status == .active {
                selectedProjectIdRaw = projectId.uuidString
            }
        })
    }

    func dashboardTimelineDestination(for activity: TimelineActivity) -> DashboardDestination {
        guard let projectId = activity.projectId else {
            switch activity.type {
            case .log:
                return .dailyLog(initialProjectId: nil, focusedLogId: activityRecordID(activity, prefix: "log"))
            case .todo:
                return .siteTodo(initialProjectId: nil, focusedTodoId: activityRecordID(activity, prefix: "todo"))
            case .note:
                return .quickNote(focusedNoteId: activityRecordID(activity, prefix: "note"))
            default:
                return .projectList()
            }
        }
        switch activity.type {
        case .log:
            return .dailyLog(initialProjectId: projectId, focusedLogId: activityRecordID(activity, prefix: "log"))
        case .todo:
            return .siteTodo(initialProjectId: projectId, focusedTodoId: activityRecordID(activity, prefix: "todo"))
        case .note:
            return .quickNote(focusedNoteId: activityRecordID(activity, prefix: "note"))
        default:
            return .projectDetail(projectId: projectId, initialMode: activity.type.projectDetailMode)
        }
    }

    func activityRecordID(_ activity: TimelineActivity, prefix: String) -> UUID? {
        let marker = "\(prefix)-"
        guard activity.id.hasPrefix(marker) else { return nil }
        return UUID(uuidString: String(activity.id.dropFirst(marker.count)))
    }

    var overduePanel: some View {
        let items = dashboardSummary.overdueItems
        return DashboardPanel(title: AppLocalization.string("延期提醒"), systemImage: "calendar.badge.exclamationmark", destination: .overdueItems) {
            HStack {
                Text(String(format: AppLocalization.string("共 %lld 项"), Int64(items.count)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("dashboard-overdue-count")
                Spacer(minLength: AppSpacing.tight)
                NavigationLink {
                    LazyDashboardDestinationView(destination: .overdueItems)
                } label: {
                    HStack(spacing: 4) {
                        Text(AppLocalization.string("查看全部"))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.appPrimaryAction)
                .accessibilityIdentifier("dashboard-overdue-view-all")
            }
            if items.isEmpty {
                EmptyDashboardRow(text: AppLocalization.string("暂无延期事项"))
            } else {
                VStack(spacing: AppSpacing.tight) {
                    ForEach(items.prefix(6)) { item in
                        DashboardOverdueItemLink(item: item)
                    }
                }
            }
        }
    }

    var warehousePanel: some View {
        DashboardPanel(title: AppLocalization.string("库存情况"), systemImage: "shippingbox.fill", destination: warehouseOverviewDestination) {
            let lines = warehouseStockLines
            HStack(spacing: AppSpacing.tight) {
                DashboardInventoryPill(title: AppLocalization.string("材料种类"), value: "\(lines.count)", color: .appPrimaryAction, destination: warehouseOverviewDestination)
                DashboardInventoryPill(title: AppLocalization.string("今日出入库"), value: "\(warehouseTodayMovementCount)", color: warehouseTodayMovementCount > 0 ? .appDoc : Color.secondary, destination: warehouseMovementDestination)
                DashboardInventoryPill(title: AppLocalization.string("负库存"), value: "\(warehouseNegativeCount)", color: warehouseNegativeCount > 0 ? .appRisk : .appSuccess, destination: warehouseOverviewDestination)
            }
            if recentWarehouseMovements.isEmpty {
                EmptyDashboardRow(text: AppLocalization.string("暂无仓库出入库记录"))
            } else {
                VStack(spacing: AppSpacing.tight) {
                    ForEach(recentWarehouseMovements) { movement in
                        NavigationLink {
                            ProjectWarehouseMovementDetailView(
                                movement: movement,
                                documents: warehouseLinkedDocuments(for: movement)
                            )
                        } label: {
                            WarehouseMovementRow(movement: movement)
                                .padding(.horizontal, AppSpacing.normal - 2)
                                .padding(.vertical, AppSpacing.tight)
                                .background(
                                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                                        .fill(Color.appSubCardBackground)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                                        .stroke(
                                            Color.appEngineeringStroke.opacity(AppTheme.current == .highContrast ? 1 : 0.65),
                                            lineWidth: AppTheme.current == .highContrast ? 1 : 0.5
                                        )
                                )
                        }
                        .buttonStyle(.appCard)
                    }
                }
            }
        }
    }
}

private struct DashboardOverdueItemLink: View {
    let item: DashboardOverdueItem
    var projectName: String? = nil
    var showsDetails = false

    var body: some View {
        NavigationLink {
            switch item {
            case .todo(let todo):
                SiteTodoView(initialProjectId: todo.projectId, focusedTodoId: todo.id)
            case .task(let task):
                TaskProgressView(initialProjectId: task.projectId)
            }
        } label: {
            if showsDetails {
                HStack(alignment: .top, spacing: AppSpacing.normal) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.body)
                        HStack {
                            Text(typeName)
                            if let projectName {
                                Text(projectName)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: AppSpacing.tight)
                    Text(Formatters.displayDateText(item.dueDate))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.appRisk)
                }
            } else {
                IssueRow(title: item.title, value: Formatters.displayDateText(item.dueDate), color: .appRisk)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard-overdue-item-\(item.id)")
    }

    private var typeName: String {
        switch item {
        case .todo: return AppLocalization.string("现场待办")
        case .task: return AppLocalization.string("施工进度")
        }
    }
}

struct DashboardOverdueListView: View {
    var projectID: UUID?
    @Environment(ProjectStore.self) private var projectStore
    @Environment(FinanceStore.self) private var financeStore
    @State private var summaryCache = DashboardSummaryCache()

    private var summary: DashboardSummaryModel {
        summaryCache.value(revision: DashboardSummaryRevision(projectStore: projectStore, financeStore: financeStore)) {
            DashboardSummaryInput(projectStore: projectStore, financeStore: financeStore)
        }
    }

    var body: some View {
        let currentSummary = summary
        let items = projectID.map { id in currentSummary.overdueItems.filter { $0.projectID == id } } ?? currentSummary.overdueItems
        List {
            Section {
                if items.isEmpty {
                    ContentUnavailableView(AppLocalization.string("暂无延期事项"), systemImage: "checkmark.circle")
                } else {
                    ForEach(items) { item in
                        DashboardOverdueItemLink(
                            item: item,
                            projectName: item.projectID.flatMap { currentSummary.projectNameByID[$0] },
                            showsDetails: true
                        )
                    }
                }
            } header: {
                Text(String(format: AppLocalization.string("共 %lld 项"), Int64(items.count)))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(AppLocalization.string("延期提醒"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("dashboard-overdue-list")
    }
}

/// Take the same precautions when completing and when undoing a todo.
/// The review form is the only place that can resolve an outstanding review.
@MainActor
struct DashboardTodoChange {
    private let original: SiteTodo
    let updated: SiteTodo

    init?(_ todo: SiteTodo) {
        guard todo.review?.status != .awaitingReview else { return nil }
        original = todo
        var changed = todo
        changed.toggleCompletionForWorkflow()
        updated = changed
    }

    func apply(to store: DataStore) -> Bool {
        replace(original, with: updated, in: store)
    }

    func undo(in store: DataStore) -> Bool {
        replace(updated, with: original, in: store)
    }

    private func replace(_ expected: SiteTodo, with replacement: SiteTodo, in store: DataStore) -> Bool {
        guard store.canEditBusinessData,
              let live = store.siteTodos.first(where: { $0.id == expected.id }),
              let snapshot = BusinessDraftStore.fingerprint(expected),
              BusinessDraftStore.fingerprint(live) == snapshot,
              store.updateSiteTodo(replacement) else { return false }
        store.scheduleSave()
        return true
    }
}
