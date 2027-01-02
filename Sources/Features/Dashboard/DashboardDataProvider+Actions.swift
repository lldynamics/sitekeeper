import SwiftUI

extension DashboardView {
    func quickAction(_ shortcut: DashboardFocus.Shortcut) -> DashboardQuickActionItem {
        switch shortcut {
        case .log:
            .init(systemImage: "book.pages.fill", color: .appSuccess, destination: logEntryDestination, quickActions: logQuickActions)
        case .todo:
            .init(systemImage: "checklist", color: .appWarning, destination: todoEntryDestination, quickActions: todoQuickActions)
        case .photo:
            .init(systemImage: "camera.fill", color: .appDoc, destination: photoEntryDestination, quickActions: photoQuickActions)
        case .book:
            .init(systemImage: AppSymbol.receiptFilled, color: .appFinance, destination: bookkeepingEntryDestination, quickActions: bookkeepingQuickActions)
        case .note:
            .init(systemImage: "note.text.badge.plus", color: .appJournal, destination: quickNoteEntryDestination, quickActions: quickNoteQuickActions)
        case .scan:
            .init(systemImage: "doc.viewfinder.fill", color: .appPhoto, destination: scanReceiptEntryDestination, quickActions: scanReceiptQuickActions)
        case .labor:
            .init(systemImage: "person.2.fill", color: .appSuccess, destination: .labor(projectID: currentProject?.id), quickActions: [])
        case .quote:
            .init(systemImage: "doc.text.fill", color: .appQuotation, destination: .quickQuote(projectID: currentProject?.id), quickActions: [])
        case .materials, .calculators:
            .init(systemImage: shortcut == .materials ? "shippingbox.fill" : "bolt.square.fill",
                  color: .appPrimaryAction, destination: shortcut == .materials ? .materials : .calculators, quickActions: [])
        case .drawings:
            .init(systemImage: "folder.badge.gearshape", color: .appDoc, destination: .drawings, quickActions: [])
        }
    }

    var logQuickActions: [TodayPrimaryQuickAction] {
        var actions: [TodayPrimaryQuickAction] = []
        if let project = currentProject {
            actions.append(
                TodayPrimaryQuickAction(
                    id: .currentProject, title: AppLocalization.string("当前项目写日志"),
                    systemImage: "building.2.fill",
                    destination: .dailyLog(initialProjectId: project.id, autoOpenComposer: true)
                )
            )
        }
        actions.append(
            TodayPrimaryQuickAction(
                title: AppLocalization.string("直接新建日志"),
                systemImage: "square.and.pencil",
                destination: .dailyLog(autoOpenComposer: true)
            )
        )
        return actions
    }

    var todoQuickActions: [TodayPrimaryQuickAction] {
        var actions: [TodayPrimaryQuickAction] = []
        if let project = currentProject {
            actions.append(
                TodayPrimaryQuickAction(
                    id: .currentProject, title: AppLocalization.string("当前项目加待办"),
                    systemImage: "building.2.fill",
                    destination: .siteTodo(initialProjectId: project.id, autoOpenComposer: true)
                )
            )
        }
        actions.append(
            TodayPrimaryQuickAction(
                title: AppLocalization.string("直接新建待办"),
                systemImage: "plus.circle",
                destination: .siteTodo(autoOpenComposer: true)
            )
        )
        return actions
    }

    var photoQuickActions: [TodayPrimaryQuickAction] {
        var actions: [TodayPrimaryQuickAction] = []
        if let project = currentProject {
            actions.append(
                TodayPrimaryQuickAction(
                    id: .currentProject, title: AppLocalization.string("当前项目拍照片"),
                    systemImage: "camera.fill",
                    destination: .watermarkCamera(initialProjectId: project.id, autoOpenCameraOnAppear: true)
                )
            )
        }
        actions.append(
            TodayPrimaryQuickAction(
                title: AppLocalization.string("打开水印相机"),
                systemImage: "camera.badge.ellipsis",
                destination: .watermarkCamera(initialProjectId: currentProject?.id)
            )
        )
        return actions
    }

    var bookkeepingQuickActions: [TodayPrimaryQuickAction] {
        var actions: [TodayPrimaryQuickAction] = []
        if let project = currentProject {
            actions.append(
                TodayPrimaryQuickAction(
                    id: .currentProject, title: AppLocalization.string("当前项目记账"),
                    systemImage: AppSymbol.receiptFilled,
                    destination: .projectDetail(projectId: project.id, autoOpenFinancialAdd: true)
                )
            )
        } else if activeProjects.count > 1 {
            actions.append(
                TodayPrimaryQuickAction(
                    title: AppLocalization.string("选择工程记账"),
                    systemImage: "building.2.fill",
                    destination: .bookkeepingProjectPicker(projects: activeProjects)
                )
            )
        } else {
            actions.append(
                TodayPrimaryQuickAction(
                    title: AppLocalization.string("新建项目"),
                    systemImage: "plus.circle",
                    destination: .projectList()
                )
            )
        }
        return actions
    }

    var quickNoteQuickActions: [TodayPrimaryQuickAction] {
        [
            TodayPrimaryQuickAction(
                title: AppLocalization.string("随手记"),
                systemImage: "note.text.badge.plus",
                destination: .quickNote()
            )
        ]
    }

    var scanReceiptQuickActions: [TodayPrimaryQuickAction] {
        var actions: [TodayPrimaryQuickAction] = []
        if let project = currentProject {
            actions.append(
                TodayPrimaryQuickAction(
                    id: .currentProject, title: AppLocalization.string("dashboard.quickAction.scanCurrentProject"),
                    systemImage: "doc.viewfinder.fill",
                    destination: .projectDetail(
                        projectId: project.id,
                        autoOpenDocumentScanSetup: true,
                        initialMode: .assets
                    )
                )
            )
        }
        actions.append(
            TodayPrimaryQuickAction(
                title: AppLocalization.string("dashboard.quickAction.missingReceipts"),
                systemImage: AppSymbol.receipt,
                destination: .projectList(initialOverviewFilter: .missingReceipt)
            )
        )
        return actions
    }

    @MainActor
    func showDashboardActionFeedback(_ message: String) {
        quickActionToastMessage = message
    }

    @MainActor
    func dismissQuickActionToastAfterDelay() async {
        guard quickActionToastMessage != nil else { return }
        guard await DebouncedTask.wait(for: .milliseconds(900)) else { return }
        withAnimation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.2)) {
            quickActionToastMessage = nil
        }
    }

    func cleanupSelectedProject() {
        guard !selectedProjectIdRaw.isEmpty else { return }
        if UUID(uuidString: selectedProjectIdRaw).map(activeProjectIDs.contains) != true {
            selectedProjectIdRaw = ""
        }
    }

    func dashboardProjectRow(for project: Project, todayTodo: Int) -> DashboardProjectRow {
        let signal = dashboardProjectSignal(for: project, todayTodo: todayTodo)
        return DashboardProjectRow(
            project: project,
            subtitle: signal.subtitle,
            color: signal.color,
            score: signal.score,
            activityDate: recentActivityDate(for: project)
        )
    }

    func dashboardProjectSignal(for project: Project, todayTodo: Int) -> DashboardProjectSignal {
        let overdue = overdueCount(for: project)
        let missingReceipt = unattachedReceiptCount(for: project)
        let priceSpike = materialPriceSpikeCount(for: project)
        let missingLog = !hasTodayLog(for: project)
        let openTodos = openTodoCount(for: project)
        let score = overdue * 1000
            + todayTodo * 420
            + missingReceipt * 240
            + priceSpike * 200
            + (missingLog ? 120 : 0)
            + openTodos * 20

        if overdue > 0 {
            return DashboardProjectSignal(
                subtitle: DashboardSubtitleBuilder.overdue(overdue),
                color: .appRisk,
                score: score
            )
        }
        if todayTodo > 0 {
            return DashboardProjectSignal(
                subtitle: DashboardSubtitleBuilder.today(todayTodo),
                color: .appPrimaryAction,
                score: score
            )
        }
        if missingReceipt > 0 {
            return DashboardProjectSignal(
                subtitle: DashboardSubtitleBuilder.missingReceipt(missingReceipt),
                color: .appPrimaryAction,
                score: score
            )
        }
        if priceSpike > 0 {
            return DashboardProjectSignal(
                subtitle: DashboardSubtitleBuilder.priceSpike(priceSpike),
                color: .appPrimaryAction,
                score: score
            )
        }
        if missingLog {
            return DashboardProjectSignal(subtitle: AppLocalization.string("未写日志"), color: .appDoc, score: score)
        }
        if openTodos > 0 {
            return DashboardProjectSignal(
                subtitle: DashboardSubtitleBuilder.openTodo(openTodos),
                color: .appPrimaryAction,
                score: score
            )
        }
        return DashboardProjectSignal(subtitle: AppLocalization.string("最近使用"), color: .appSuccess, score: score)
    }

    func overdueCount(for project: Project) -> Int {
        projectStore.projectActivitySummary(for: project.id).overdueItemCount
    }

    func openTodoCount(for project: Project) -> Int {
        projectStore.projectActivitySummary(for: project.id).openTodoCount
    }

    func unattachedReceiptCount(for project: Project) -> Int {
        projectStore.projectActivitySummary(for: project.id).unattachedReceiptCount
    }

    func materialPriceSpikeCount(for project: Project) -> Int {
        financeStore.materialPriceSpikeCount(for: project.id)
    }

    func hasTodayLog(for project: Project) -> Bool {
        projectStore.hasTodayLogCached(for: project.id)
    }

    func recentActivityDate(for project: Project) -> Date {
        let projectId = project.id
        var latest = projectStore.projectActivitySummary(for: projectId).latestActivityDate ?? .distantPast
        if let startDate = Formatters.parseDateOrDateTime(project.startDate) {
            latest = max(latest, startDate)
        }
        if let latestLabor = financeStore.latestLaborDate(for: projectId) {
            latest = max(latest, latestLabor)
        }
        return latest
    }
}
