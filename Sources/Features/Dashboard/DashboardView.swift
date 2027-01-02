import SwiftUI
import UIKit

struct DashboardView: View {
    @Environment(\.locale) var dashboardSearchLocale
    @State var timelineCache = RecentTimelineCache()
    @State var dashboardSummaryCache = DashboardSummaryCache()
    @State var dashboardRowsCache = DashboardProjectRowsCache()
    @Environment(DataStore.self) var store
    @Environment(ProjectStore.self) var projectStore
    @Environment(FinanceStore.self) var financeStore
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) var accessibilityReduceMotion
    @Environment(\.expandedPhoneWorkspaceWidth) private var rootWorkspaceWidth
    @State var dashboardSearch: DashboardSearchSelection
    @State private var selectedDashboardDestination: DashboardDestinationSelection?
    @State var todayReportProjectID: UUID?
    @State var showDashboardProjectPicker = false
    @State var quickActionToastMessage: String?
    @State var todoNotice: OperationToastNotice?
    @State private var containerWidth: CGFloat = 0
    @State private var padHeaderMeasuredHeight: CGFloat = 240
    @ScaledMetric(relativeTo: .body) private var independentPadMinimumWidth: CGFloat = 820
    @ScaledMetric(relativeTo: .body) private var phoneMinimumPaneHeight: CGFloat = 240
    @AppStorage(UserPreferenceKeys.dashboardFocus) var dashboardFocus = DashboardFocus.standard
    @AppStorage(UserPreferenceKeys.dashboardCurrentProjectId) var selectedProjectIdRaw = ""
    @AppStorage(UserPreferenceKeys.dashboardIgnoredBackupRiskDay) var ignoredBackupRiskDay = ""
    @State var dashboardRiskExpanded = false
    @State var savingRiskTodos = false
    @AppStorage(UserPreferenceKeys.dashboardIgnoredMissingReceiptRiskDay) var ignoredMissingReceiptRiskDay = ""
    @AppStorage(UserPreferenceKeys.dashboardIgnoredPriceSpikeRiskDay) var ignoredPriceSpikeRiskDay = ""
    @AppStorage(UserPreferenceKeys.dashboardIgnoredNegativeStockRiskDay) var ignoredNegativeStockRiskDay = ""
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) var privacyMaskAmountsEnabled = false
    let dashboardProjectDisplayLimit = 5

    @State var showMoreOverview = false

    init(dashboardSearch: DashboardSearchSelection? = nil) {
        _dashboardSearch = State(initialValue: dashboardSearch ?? DashboardSearchSelection())
    }

    var body: some View {
        NavigationStack {
            dashboardBodyContent
            .phoneTabRoot(.dashboard)
            .background(Color.appCanvasBackground.ignoresSafeArea())
            .background(DashboardWidthReader(width: $containerWidth))
            .overlay(alignment: .top) {
                if let quickActionToastMessage {
                    DashboardToastView(message: quickActionToastMessage)
                        .padding(.top, AppSpacing.normal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(accessibilityReduceMotion ? nil : .snappy(duration: 0.22), value: quickActionToastMessage)
            .operationToast(notice: $todoNotice, edge: .bottom)
            .navigationTitle(AppLocalization.string("今日工作台"))
            .navigationBarTitleDisplayMode(usesExpandedPhoneDashboard ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    DashboardCADShortcut()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        privacyMaskAmountsEnabled.toggle()
                        AppHaptics.impact(.light)
                    } label: {
                        Image(systemName: privacyMaskAmountsEnabled ? "eye.slash" : "eye")
                    }
                    .accessibilityLabel(AppLocalization.string(privacyMaskAmountsEnabled ? "dashboard.privacy.showAmounts" : "dashboard.privacy.hideAmounts"))
                    .accessibilityIdentifier("dashboard-privacy-mask-toggle")
                }
            }
            .task {
                store.scheduleDataHealthScanIfStale()
            }
            .sheet(isPresented: $showDashboardProjectPicker) {
                DashboardProjectPickerSheet(
                    rows: rankedDashboardProjectRows,
                    selectedProjectId: currentProject?.id,
                    onSelect: { projectId in
                        selectedProjectIdRaw = projectId?.uuidString ?? ""
                        showDashboardProjectPicker = false
                    }
                )
            }
            .navigationDestination(item: $selectedDashboardDestination) { selection in
                dashboardDestinationView(selection.destination)
            }
            .todayFieldReportDestination($todayReportProjectID, projects: activeProjects)
            .onAppear(perform: cleanupSelectedProject)
            .onChange(of: dashboardSummaryRevision.projects) { _, _ in
                cleanupSelectedProject()
                dashboardSearch.reconcileProject { projectStore.projectsByID[$0] != nil }
            }
            .task(id: quickActionToastMessage) {
                await dismissQuickActionToastAfterDelay()
            }
        }
    }

    private var dashboardBodyContent: some View {
        GeometryReader { geometry in
            if ExpandedPhoneWorkspaceLayout.isAvailable(
                width: geometry.size.width,
                minimumWidth: independentPadMinimumWidth
            ) {
                independentPhoneDashboardContainer(size: geometry.size)
            } else if UIDevice.current.userInterfaceIdiom == .pad,
                      usesWideDashboardLayout,
                      geometry.size.width >= max(820, independentPadMinimumWidth) {
                independentPadDashboardContainer(size: geometry.size)
            } else {
                dashboardScrollContent
            }
        }
    }

    private var usesExpandedPhoneDashboard: Bool {
        ExpandedPhoneWorkspaceLayout.isAvailable(width: containerWidth, minimumWidth: independentPadMinimumWidth)
    }
}

extension DashboardView {
    private func independentPhoneDashboardContainer(size: CGSize) -> some View {
        // One outer scroller owns navigation/keyboard insets. Short viewports can reach
        // the complete header and panes without moving any content outside that viewport.
        ScrollView(.vertical) {
            independentPhoneDashboard(size: size)
                .frame(width: size.width, alignment: .topLeading)
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .modifier(ExpandedPhoneScrollEdgeModifier(isExpanded: true))
    }

    private func independentPhoneDashboard(size: CGSize) -> some View {
        let contentWidth = max(0, size.width - AppSpacing.relaxed * 2 - AppSpacing.normal)
        let workspaceWidth = rootWorkspaceWidth.isFinite && rootWorkspaceWidth > 0 ? rootWorkspaceWidth : size.width
        let sidebarTrackWidth = ExpandedPhoneWorkspaceLayout.sidebarWidth(
            containerWidth: workspaceWidth,
            minimumWorkspaceWidth: independentPadMinimumWidth
        )
        // The card begins after the workspace's leading padding; its trailing edge
        // aligns with the same sidebar track used by Projects, Toolbox and Quick Notes.
        let overviewWidth = max(0, min(contentWidth, sidebarTrackWidth - AppSpacing.relaxed))

        return DashboardIndependentWorkspaceLayout(
            viewportSize: CGSize(width: max(0, size.width - AppSpacing.relaxed * 2),
                                 height: max(0, size.height - AppSpacing.tight * 2)),
            minimumPaneHeight: phoneMinimumPaneHeight,
            spacing: AppSpacing.normal
        ) {
            // Measure the complete intrinsic header directly, not a nested scroll viewport.
            globalSearchInput
                .fixedSize(horizontal: false, vertical: true)
                .accessibilitySortPriority(2)

            HStack(alignment: .top, spacing: AppSpacing.normal) {
                independentPhoneOverview
                .frame(width: overviewWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)

                DashboardPanel(title: AppLocalization.string("时间轴"), systemImage: "calendar.badge.clock") {
                    ScrollView(.vertical) {
                        dashboardTimelineContent(prefersSingleColumn: true)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .scrollIndicators(.visible)
                    .accessibilityIdentifier("dashboard-expanded-phone-timeline-scroll")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)

            dashboardRiskStrip
                .fixedSize(horizontal: false, vertical: true)
                .accessibilitySortPriority(1)
        }
        .padding(.horizontal, AppSpacing.relaxed)
        .padding(.vertical, AppSpacing.tight)
        // The two independently clipped panes use the grouped canvas and outlines
        // for separation, so card shadows cannot end abruptly at a scroll edge.
        .environment(\.dashboardFlatSurfaces, true)
    }

    private var independentPhoneOverview: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: AppSpacing.normal) {
                currentProjectSelector
                todayTodoPanel
                todayQuickActions
                dashboardPriorities
                if showsBusinessOverviewPanel {
                    dashboardKPIStrip
                    businessOverviewPanel
                }
                warehousePanel
                todayLogPanel
                overduePanel
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, 1)
        }
        .scrollIndicators(.visible)
        .scrollClipDisabled(false)
        .accessibilityIdentifier("dashboard-expanded-phone-overview-scroll")
    }

    private func independentPadDashboardContainer(size: CGSize) -> some View {
        // The outer scroller only moves when the header, reminders and minimum pane
        // height exceed the viewport; the two content panes still scroll independently.
        ScrollView(.vertical) {
            independentPadDashboard(size: size)
                .frame(width: size.width, alignment: .topLeading)
        }
        .contentMargins(.top, 0, for: .scrollContent)
    }

    private var dashboardScrollContent: some View {
        ScrollView {
            if usesWideDashboardLayout && !dynamicTypeSize.isAccessibilitySize {
                wideDashboardContent(containerWidth: containerWidth)
            } else {
                compactDashboardContent
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func independentPadDashboard(size: CGSize) -> some View {
        let contentWidth = max(0, size.width - AppSpacing.relaxed * 2 - AppSpacing.normal)
        let overviewWidth = min(max(contentWidth * 0.42, 340), 520)

        return DashboardIndependentWorkspaceLayout(
            viewportSize: CGSize(width: max(0, size.width - AppSpacing.relaxed * 2),
                                 height: max(0, size.height - AppSpacing.tight * 2)),
            minimumPaneHeight: phoneMinimumPaneHeight,
            spacing: AppSpacing.normal
        ) {
            // Keep every quick action visible when idle. Search results can grow the
            // header substantially, so only constrain it while a query is active.
            independentPadHeader(maximumHeight: dashboardSearch.keyword.isEmpty
                                 ? .infinity : max(0, size.height * 0.4))

            HStack(alignment: .top, spacing: AppSpacing.normal) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: AppSpacing.normal) {
                        todayTodoPanel
                        dashboardPriorities
                        if showsBusinessOverviewPanel {
                            dashboardKPIStrip
                            businessOverviewPanel
                        }
                        warehousePanel
                        todayLogPanel
                        overduePanel
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 1)
                }
                .scrollIndicators(.visible)
                .scrollClipDisabled()
                .accessibilityIdentifier("dashboard-ipad-overview-scroll")
                .frame(width: overviewWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)

                DashboardPanel(title: AppLocalization.string("时间轴"), systemImage: "calendar.badge.clock") {
                    ScrollView(.vertical) {
                        dashboardTimelineContent(prefersSingleColumn: true)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .scrollIndicators(.visible)
                    .accessibilityIdentifier("dashboard-ipad-timeline-scroll")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)

            dashboardRiskStrip
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppSpacing.relaxed)
        .padding(.vertical, AppSpacing.tight)
    }

    private func independentPadHeader(maximumHeight: CGFloat) -> some View {
        // Search suggestions and large text stay reachable without consuming the two panes' viewport.
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                globalSearchInput
                currentProjectSelector
                todayQuickActions
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 2)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: DashboardPadHeaderHeightKey.self, value: geometry.size.height)
                }
            }
        }
        .frame(height: min(padHeaderMeasuredHeight, maximumHeight))
        .onPreferenceChange(DashboardPadHeaderHeightKey.self) { height in
            guard abs(padHeaderMeasuredHeight - height) > 1 else { return }
            padHeaderMeasuredHeight = max(0, height)
        }
        .accessibilityIdentifier("dashboard-ipad-header-scroll")
    }
}

extension DashboardView {
    func openDashboardDestination(_ destination: DashboardDestination) {
        AppHaptics.impact(.light)
        selectedDashboardDestination = DashboardDestinationSelection(destination: destination)
    }
}
