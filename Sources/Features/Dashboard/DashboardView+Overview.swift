import SwiftUI

extension DashboardView {
    var showsBusinessOverviewPanel: Bool {
        !activeProjects.isEmpty
    }

    var compactDashboardContent: some View {
        let summary = dashboardSummary
        let project = currentProject
        let hasRisk = hasDashboardRisk
        let largeText = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: AppSpacing.normal) {
            #if DEBUG
            if ProcessInfo.processInfo.environment["UITEST_DUO_SCROLL_FIXTURE"] == "1" {
                NavigationLink("Duo Progress Test") { TaskProgressView() }
                    .accessibilityIdentifier("duo-progress-test-entry")
            }
            #endif
            globalSearchInput
            // Six vertically stacked actions can occupy more than the whole viewport.
            if hasRisk && largeText {
                DashboardRiskStrip(
                    isExpanded: $dashboardRiskExpanded, hasDashboardRisk: hasRisk,
                    pins: visibleDashboardRiskPins, expandsInline: true
                )
            }
            currentProjectSelector
            todayQuickActions
            if let project {
                currentProjectPriorities(project)
            }
            if !summary.activeProjects.isEmpty {
                Text(AppLocalization.string("dashboard.scope")).font(.subheadline.bold()).foregroundStyle(.secondary)
                if project == nil {
                    DashboardTodayFigures(
                        metrics: summary.business.today, masked: privacyMaskAmountsEnabled
                    )
                }
                dashboardKPIStrip
            }
            if hasRisk && !largeText { dashboardRiskStrip }
            todayTodoPanel
            if hasRisk || !summary.activeProjects.isEmpty || !summary.warehouseStockLines.isEmpty || !summary.todayLogs.isEmpty {
                compactOverviewToggle
                if showMoreOverview {
                    if showsBusinessOverviewPanel { businessOverviewPanel }
                    warehousePanel
                    overduePanel
                    todayLogPanel
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.appSuccess)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppLocalization.string("全部良好"))
                            .font(.subheadline.weight(.semibold))
                        Text(AppLocalization.string("暂无新增提醒，继续保持"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background {
                    AppSurface(
                        tone: .tinted(Color.appSuccessSurfaceSubtle),
                        cornerRadius: AppCornerRadius.card,
                        shadow: .subtle,
                        stroke: Color.appSuccess.opacity(0.35),
                        strokeWidth: 1
                    ) {
                        Color.clear
                    }
                }
            }
            projectTimelinePanel
        }
        .padding()
    }

    @ViewBuilder
    func wideDashboardContent(containerWidth: CGFloat) -> some View {
        if containerWidth < 820 {
            compactDashboardContent
        } else {
            wideDashboardTwoColumnContent(containerWidth: containerWidth)
        }
    }

    private func wideDashboardTwoColumnContent(containerWidth: CGFloat) -> some View {
        let sidebarWidth = min(max(containerWidth * 0.27, 300), 336)
        return VStack(alignment: .leading, spacing: AppSpacing.normal) {
            wideDashboardTopSection

            HStack(alignment: .top, spacing: AppSpacing.normal) {
                wideDashboardSidebar
                    .frame(width: sidebarWidth, alignment: .topLeading)

                VStack(alignment: .leading, spacing: AppSpacing.normal) {
                    wideDashboardMainPanels
                    projectTimelinePanel
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, AppSpacing.relaxed)
        .padding(.vertical, AppSpacing.normal)
    }

    private var wideDashboardTopSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            globalSearchInput
            currentProjectSelector
        }
    }

    private var wideDashboardSidebar: some View {
        VStack(alignment: .leading, spacing: AppSpacing.normal) {
            todayQuickActions
            dashboardPriorities

            if hasDashboardRisk { dashboardRiskStrip }
        }
    }

    private var wideDashboardMainPanels: some View {
        LazyVGrid(columns: wideDashboardPanelColumns, alignment: .leading, spacing: AppSpacing.normal) {
            if showsBusinessOverviewPanel {
                businessOverviewPanel
            }
            warehousePanel
            overduePanel
            todayTodoPanel
            todayLogPanel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var wideDashboardPanelColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 310), spacing: AppSpacing.normal)]
    }

    var currentProjectSelector: some View {
        let rows = dashboardVisibleProjectRows
        let projects = activeProjects
        let selectedID = currentProject?.id
        return VStack(alignment: .leading, spacing: AppSpacing.tight) {
            DashboardProjectSelector(
                activeProjectCount: projects.count,
                rows: rows,
                hiddenProjectCount: max(projects.count - rows.count, 0),
                selectedProjectID: selectedID,
                selectedProjectIdRaw: $selectedProjectIdRaw,
                onShowPicker: { showDashboardProjectPicker = true }
            )
            TodayFieldReportEntry(
                projects: projects, selectedProjectID: selectedID,
                identifier: "dashboard-today-report", destination: $todayReportProjectID
            ) { selectedProjectIdRaw = $0.uuidString }
            .padding(.horizontal, AppSpacing.normal)
            .background(Color.appPrimarySurfaceSubtle, in: RoundedRectangle(cornerRadius: AppCornerRadius.card))
        }
    }

    var todayQuickActions: some View {
        DashboardQuickActions(focus: dashboardFocus, item: quickAction)
    }

    var dashboardRiskStrip: some View {
        DashboardRiskStrip(isExpanded: $dashboardRiskExpanded, hasDashboardRisk: hasDashboardRisk, pins: visibleDashboardRiskPins)
    }

    var dashboardKPIStrip: some View {
        let summary = dashboardSummary
        return DashboardCompactKPIStrip(
            activeProjectCount: summary.activeProjects.count,
            collectedText: privacyMaskAmountsEnabled
                ? AppPrivacyMask.placeholder : summary.businessSummary.collectedAmountText,
            unpaidText: privacyMaskAmountsEnabled ? AppPrivacyMask.placeholder
                : summary.businessSummary.scope?.contractUnpaid.map(ReportBuilder.money) ?? AppLocalization.string("cost_basis_unknown"),
            hasUnpaid: !privacyMaskAmountsEnabled && summary.businessSummary.unpaidAmount > 0,
            overdueCount: summary.overdueItems.count
        )
    }

    var businessOverviewPanel: some View {
        DashboardBusinessOverviewPanel(
            summary: dashboardBusinessSummary,
            projectCount: activeProjects.count,
            onOpen: { openDashboardDestination(.projectList(initialOverviewFilter: $0)) }
        )
    }

    // Keep the toggle outside the panels so its hit area and identifier stop at the header.
    private var compactOverviewToggle: some View {
        Button {
            withAnimation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.2)) {
                showMoreOverview.toggle()
            }
        } label: {
            let largeText = dynamicTypeSize.isAccessibilitySize
            let layout = largeText
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
                : AnyLayout(HStackLayout(spacing: AppSpacing.tight))
            HStack(spacing: AppSpacing.tight) {
                layout {
                    Label(AppLocalization.string("更多概况"), systemImage: "rectangle.grid.2x2")
                        .font(.subheadline.weight(.semibold))
                    if !showMoreOverview {
                        if !largeText { Spacer() }
                        PanelSummaryLabel(
                            warehouse: warehouseStockLines.count,
                            overdue: overdueCount,
                            todos: todayTodos.count,
                            logs: todayLogs.count
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: showMoreOverview ? "chevron.down" : "chevron.forward")
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, AppSpacing.normal)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .background {
                AppSurface(
                    tone: .grouped,
                    cornerRadius: AppCornerRadius.medium,
                    shadow: .subtle,
                    stroke: AppSurfaceDefaults.stroke,
                    strokeWidth: AppSurfaceDefaults.strokeWidth
                ) {
                    Color.clear
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.appCard)
        .foregroundStyle(Color.appPrimaryAction)
        .accessibilityValue(AppLocalization.string(showMoreOverview ? "已展开" : "已收起"))
        .accessibilityIdentifier("dashboard-more-overview")
    }
}

private struct DashboardCompactKPIStrip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let activeProjectCount: Int
    let collectedText: String
    let unpaidText: String
    let hasUnpaid: Bool
    let overdueCount: Int

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                stackedTiles
            } else {
                ViewThatFits(in: .horizontal) {
                    Grid(horizontalSpacing: AppSpacing.tight, verticalSpacing: AppSpacing.tight) {
                        GridRow {
                            activeTile
                            collectedTile
                        }
                        GridRow {
                            unpaidTile
                            overdueTile
                        }
                    }
                    stackedTiles
                }
            }
        }
        .accessibilityIdentifier("dashboard-compact-kpi-strip")
    }

    private var stackedTiles: some View {
        VStack(spacing: AppSpacing.tight) {
            activeTile
            collectedTile
            unpaidTile
            overdueTile
        }
    }

    private var activeTile: some View {
        kpiTile(
            title: AppLocalization.string("dashboard.kpi.activeProjects"),
            value: "\(activeProjectCount)",
            color: .appPrimaryAction,
            emphasizeBorder: false,
            destination: .projectList()
        )
    }

    private var collectedTile: some View {
        kpiTile(
            title: AppLocalization.string("dashboard.kpi.collected"),
            value: collectedText,
            color: .appSuccess,
            emphasizeBorder: false,
            destination: .projectList(initialOverviewFilter: .contractPaid)
        )
    }

    private var unpaidTile: some View {
        kpiTile(
            title: AppLocalization.string("dashboard.kpi.unpaid"),
            value: unpaidText,
            color: hasUnpaid ? .appWarning : .secondary,
            emphasizeBorder: false,
            destination: .projectList(initialOverviewFilter: .contractUnpaid)
        )
    }

    private var overdueTile: some View {
        kpiTile(
            title: AppLocalization.string("dashboard.kpi.overdue"),
            value: "\(overdueCount)",
            color: overdueCount > 0 ? .appRisk : .appSuccess,
            emphasizeBorder: overdueCount > 0,
            destination: .overdueItems
        )
    }

    private func kpiTile(
        title: String,
        value: String,
        color: Color,
        emphasizeBorder: Bool,
        destination: DashboardDestination
    ) -> some View {
        NavigationLink {
            LazyDashboardDestinationView(destination: destination)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .padding(.horizontal, AppSpacing.normal)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .fill(emphasizeBorder ? Color.appRiskSurface : Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(
                        emphasizeBorder ? Color.appRisk.opacity(0.45) : Color.appEngineeringStroke,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.appCard)
    }
}
