import SwiftUI

extension DashboardView {
    var todayDay: CalendarDay { projectStore.dayContext.day }

    var dashboardSummaryRevision: DashboardSummaryRevision {
        DashboardSummaryRevision(projectStore: projectStore, financeStore: financeStore)
    }

    var dashboardSummary: DashboardSummaryModel {
        dashboardSummaryCache.value(revision: dashboardSummaryRevision) {
            DashboardSummaryInput(projectStore: projectStore, financeStore: financeStore)
        }
    }

    var activeProjects: [Project] { dashboardSummary.activeProjects }
    var activeProjectIDs: Set<UUID> { dashboardSummary.activeProjectIDs }
    var projectNameByID: [UUID: String] { dashboardSummary.projectNameByID }
    var todayLogs: [DailyLog] { dashboardSummary.todayLogs }
    var openTodos: [SiteTodo] { dashboardSummary.openTodos }
    var todayTodos: [SiteTodo] { dashboardSummary.todayTodos }
    var overdueTasks: [ProgressTask] { dashboardSummary.overdueTasks }
    var overdueTodos: [SiteTodo] { dashboardSummary.overdueTodos }
    var activeFinancialRecords: [ProjectFinancialRecord] { dashboardSummary.activeFinancialRecords }
    var dashboardBusinessSummary: ProjectBusinessSummary { dashboardSummary.businessSummary }
    var warehouseMovementsForActiveProjects: [ProjectWarehouseMovement] { dashboardSummary.warehouseMovements }
    var warehouseStockLines: [WarehouseStockLine] { dashboardSummary.warehouseStockLines }
    var warehouseTodayMovementCount: Int { dashboardSummary.warehouseTodayMovementCount }
    var warehouseNegativeCount: Int { dashboardSummary.warehouseNegativeCount }
    var recentWarehouseMovements: [ProjectWarehouseMovement] { dashboardSummary.recentWarehouseMovements }

    var currentProject: Project? {
        let summary = dashboardSummary
        if summary.activeProjects.count == 1 { return summary.activeProjects.first }
        guard let id = UUID(uuidString: selectedProjectIdRaw), summary.activeProjectIDs.contains(id) else { return nil }
        return projectStore.projectsByID[id]
    }

    var rankedDashboardProjectRows: [DashboardProjectRow] {
        dashboardRowsCache.value(
            revision: dashboardSummaryRevision, activityVersions: projectStore.dashboardCollectionVersions,
            locale: dashboardSearchLocale
        ) {
            let summary = dashboardSummary
            return summary.activeProjects.map { project in
                dashboardProjectRow(for: project, todayTodo: summary.todayTodoCountsByProject[project.id, default: 0])
            }.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.activityDate != rhs.activityDate { return lhs.activityDate > rhs.activityDate }
                return lhs.project.name.localizedStandardCompare(rhs.project.name) == .orderedAscending
            }
        }
    }

    var dashboardVisibleProjectRows: [DashboardProjectRow] {
        let ranked = rankedDashboardProjectRows
        var visible = Array(ranked.prefix(dashboardProjectDisplayLimit))
        if let currentProject,
           !visible.contains(where: { $0.project.id == currentProject.id }) {
            let currentRow = dashboardProjectRow(for: currentProject, todayTodo: dashboardSummary.todayTodoCountsByProject[currentProject.id, default: 0])
            visible = [currentRow] + visible.prefix(max(dashboardProjectDisplayLimit - 1, 0))
        }
        return visible
    }

    var logEntryDestination: DashboardDestination {
        .dailyLog(initialProjectId: currentProject?.id, autoOpenComposer: true)
    }

    var todoEntryDestination: DashboardDestination {
        .siteTodo(initialProjectId: currentProject?.id, autoOpenComposer: true)
    }

    var photoEntryDestination: DashboardDestination {
        .watermarkCamera(initialProjectId: currentProject?.id, autoOpenCameraOnAppear: true)
    }

    var bookkeepingEntryDestination: DashboardDestination {
        if let project = currentProject {
            return .projectDetail(projectId: project.id, autoOpenFinancialAdd: true)
        }
        if activeProjects.count > 1 {
            return .bookkeepingProjectPicker(projects: activeProjects)
        }
        return .projectList()
    }

    var quickNoteEntryDestination: DashboardDestination {
        .quickNote()
    }

    var scanReceiptEntryDestination: DashboardDestination {
        if let project = currentProject {
            return .projectDetail(
                projectId: project.id,
                autoOpenDocumentScanSetup: true,
                initialMode: .assets
            )
        }
        return .projectList(initialOverviewFilter: .missingReceipt)
    }

    var warehouseOverviewDestination: DashboardDestination {
        .warehouseOverview
    }

    var warehouseMovementDestination: DashboardDestination {
        if let project = currentProject {
            return .warehouse(project: project)
        }
        return .warehouseOverview
    }

    var overdueCount: Int {
        overdueTasks.count + overdueTodos.count
    }

    var projectsWithoutTodayLogCount: Int { dashboardSummary.projectsWithoutTodayLogCount }
    var unattachedReceiptCount: Int { dashboardSummary.unattachedReceiptCount }
    var unsettledFinancialCount: Int { dashboardSummary.unsettledFinancialCount }
    var materialPriceSpikeCount: Int { dashboardSummary.materialPriceSpikeCount }

    var usesWideDashboardLayout: Bool {
        horizontalSizeClass == .regular
    }
}

/// Keep only the current ordering. Drawing and note dates affect ranking even
/// though the summary's monetary totals and reminders don't depend on them.
@MainActor
final class DashboardProjectRowsCache {
    private struct Key: Equatable {
        let summary: DashboardSummaryRevision
        let drawings: UInt64
        let notes: UInt64
        let locale: Locale
    }

    private var key: Key?
    private var rows: [DashboardProjectRow] = []

    func value(
        revision: DashboardSummaryRevision, activityVersions: [String: UInt64],
        locale: Locale, build: () -> [DashboardProjectRow]
    ) -> [DashboardProjectRow] {
        let next = Key(
            summary: revision, drawings: activityVersions["projectDrawings", default: 0],
            notes: activityVersions["quickNotes", default: 0], locale: locale
        )
        if next != key {
            rows = build()
            key = next
        }
        return rows
    }
}
