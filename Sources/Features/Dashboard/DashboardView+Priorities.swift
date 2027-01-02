import SwiftUI

extension DashboardView {
    @ViewBuilder
    var dashboardPriorities: some View {
        if let project = currentProject {
            currentProjectPriorities(project)
        } else if !activeProjects.isEmpty {
            DashboardPanel(title: AppLocalization.string("dashboard.scope"), systemImage: "scope") {
                DashboardTodayFigures(
                    metrics: dashboardSummary.business.today, masked: privacyMaskAmountsEnabled, overdue: overdueCount
                )
            }
        }
    }

    func currentProjectPriorities(_ project: Project) -> some View {
        let summary = dashboardSummary
        let urgent = summary.prioritiesByProject[project.id, default: DashboardPriorityTodos()]
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
            : AnyLayout(HStackLayout(spacing: AppSpacing.tight))
        return DashboardPanel(title: AppLocalization.string("dashboard.projectToday"), systemImage: "scope") {
            if let metrics = summary.business.todayByProject[project.id] {
                DashboardTodayFigures(
                    metrics: metrics, masked: privacyMaskAmountsEnabled,
                    overdue: overdueCount(for: project), projectID: project.id
                )
            }
            layout {
                Button {
                    openDashboardDestination(.siteTodo(initialProjectId: project.id))
                } label: {
                    Label(AppLocalization.string("dashboard.priority") + " · \(urgent.count)", systemImage: "checklist")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                if !stacked { Spacer(minLength: 0) }
                projectShortcuts(project)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            if let next = urgent.first {
                Button {
                    openDashboardDestination(.siteTodo(initialProjectId: project.id, focusedTodoId: next.id))
                } label: {
                    Text(next.title)
                        .lineLimit(stacked ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    private func projectShortcuts(_ project: Project) -> some View {
        Menu {
            Button(AppLocalization.string("dashboard.projectMoney")) {
                openDashboardDestination(.projectDetail(projectId: project.id, initialMode: .finance))
            }
            Button(AppLocalization.string("dashboard.projectWages")) {
                openDashboardDestination(.labor(projectID: project.id))
            }
            NavigationLink(AppLocalization.string("采购与催货清单")) { MaterialFollowUpView(project: project) }
            Button(AppLocalization.string("仓库")) { openDashboardDestination(.warehouse(project: project)) }
            NavigationLink(AppLocalization.string("工程变更与增项")) { ProjectChangeOrdersView(project: project) }
            NavigationLink(AppLocalization.string("客户收款对账")) { ProjectStatementView(project: project) }
            Button(AppLocalization.string("打开交付向导")) {
                openDashboardDestination(.projectDetail(projectId: project.id, autoOpenDeliveryGuide: true))
            }
        } label: {
            Label(AppLocalization.string("dashboard.projectShortcuts"), systemImage: "ellipsis.circle")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("dashboard-project-shortcuts")
    }
}
