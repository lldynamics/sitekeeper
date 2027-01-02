import SwiftUI

/// Text queries run against the most recent sorted scope. A change of project,
/// activity, business data, calendar day or filter invalidates that scope.
@MainActor
final class ProjectListRowsCache {
    private struct Key: Equatable {
        let revision: DashboardSummaryRevision
        let drawings: UInt64
        let notes: UInt64
        let status: ProjectStatus?
        let overview: ProjectOverviewFilter?
        let sort: ProjectSortOption
    }

    private var key: Key?
    private var ordered: [Project] = []
    private(set) var generation: UInt64 = 0

    func rows(
        projectStore: ProjectStore, financeStore: FinanceStore, status: ProjectStatus?,
        overview: ProjectOverviewFilter?, sort: ProjectSortOption, scope: () -> [Project]
    ) -> [Project] {
        let versions = projectStore.dashboardCollectionVersions
        let next = Key(
            revision: DashboardSummaryRevision(projectStore: projectStore, financeStore: financeStore),
            drawings: versions["projectDrawings", default: 0], notes: versions["quickNotes", default: 0],
            status: status, overview: overview, sort: sort
        )
        guard key != next else { return ordered }
        let projects = scope()
        let zone = next.revision.dayContext.calendar.timeZone
        switch sort {
        case .recentUpdate:
            ordered = Self.sorted(projects, by: >) { project in
                let activity = projectStore.projectActivitySummary(for: project.id)
                return max(
                    activity.latestActivityDate ?? .distantPast,
                    project.startDate.date(in: zone) ?? .distantPast,
                    financeStore.latestLaborDate(for: project.id) ?? .distantPast
                )
            }
        case .expectedEnd:
            ordered = Self.sorted(projects, by: <) { $0.expectedEndDate.date(in: zone) ?? .distantFuture }
        case .unpaidAmount:
            ordered = Self.sorted(projects, by: Self.unpaidFirst) { project in
                ProjectFinancialMetrics.unpaidAmount(
                    project: project, records: projectStore.projectFinancialRecords(for: project.id)
                )
            }
        }
        key = next
        generation &+= 1
        return ordered
    }

    private static func sorted<Value>(
        _ projects: [Project], by precedes: (Value, Value) -> Bool, value: (Project) -> Value
    ) -> [Project] {
        guard projects.count > 1 else { return projects }
        let keys = projects.map(value)
        return projects.indices.sorted { precedes(keys[$0], keys[$1]) }.map { projects[$0] }
    }

    private static func unpaidFirst(_ lhs: MoneyValue, _ rhs: MoneyValue) -> Bool {
        if lhs.isValid != rhs.isValid { return lhs.isValid }
        return lhs.isValid && lhs > rhs
    }
}

struct ProjectListSearchResult: Sendable {
    struct Request: Equatable, Sendable {
        let keyword: String
        let generation: UInt64
        let locale: Locale
    }

    let request: Request
    let projects: [Project]
    let suggestions: [RealtimeSearchSuggestion]

    init(request: Request, source: [Project]) {
        self.request = request
        var rows: [Project] = []
        suggestions = RealtimeSearchSuggestionBuilder.projectMatches(
            query: request.keyword.lowercased(), projects: source, limit: 6
        ) { rows.append($0) }
        projects = rows
    }
}

/// Contract totals use all posted collections or the manual fallback, independently of installment plans.
struct ProjectContractBalance {
    let paid: MoneyValue
    let unpaid: MoneyValue
    private let isActiveOrPaused: Bool

    init(project: Project, records: [ProjectFinancialRecord]) {
        isActiveOrPaused = project.status.isActiveOrPaused
        paid = ProjectFinancialMetrics.paidAmount(project: project, records: records)
        unpaid = ProjectFinancialMetrics.unpaidAmount(contractAmount: project.contractAmount, paidAmount: paid)
    }

    /// Include unresolved amounts so the user can find the projects that prevent a total.
    func matchingAmount(for filter: ProjectOverviewFilter) -> MoneyValue? {
        guard isActiveOrPaused else { return nil }
        let amount: MoneyValue
        switch filter {
        case .contractPaid: amount = paid
        case .contractUnpaid: amount = unpaid
        default: return nil
        }
        return amount.isPositive || !amount.isValid ? amount : nil
    }
}

enum ProjectListQuickRoute: Identifiable, Hashable {
    case finance(UUID)
    case todos(UUID)
    case assets(UUID)
    case documentScan(UUID)
    case dailyLog(UUID)
    case financialAdd(UUID)

    var id: Self { self }
}

extension ProjectListView {
    @ViewBuilder
    func projectRowsSection(_ sortedProjects: [Project]) -> some View {
        if dailyDraftProjectIDs.isEmpty {
            // Keep one row per element so List can determine the count without building every label.
            ForEach(sortedProjects) { project in
                projectLink(project)
            }
        } else {
            ForEach(sortedProjects) { project in
                projectLink(project)
                if dailyDraftProjectIDs.contains(project.id) {
                    Button { resumingDailyLogProject = project } label: {
                        Label(AppLocalization.string("施工日志") + " · " + AppLocalization.string("恢复草稿"),
                              systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint(Text(verbatim: project.name))
                    .accessibilityIdentifier("project-resume-daily-draft")
                }
            }
        }
    }

    private func projectLink(_ project: Project) -> some View {
        projectNavigationRow(project)
            .accessibilityIdentifier("project-list-row")
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button { quickRoute = .dailyLog(project.id) } label: {
                    Label(AppLocalization.string("写日志"), systemImage: "book.pages.fill")
                }
                .tint(Color.appSuccess)
                Button { quickRoute = .financialAdd(project.id) } label: {
                    Label(AppLocalization.string("记账"), systemImage: AppSymbol.receiptFilled)
                }
                .tint(Color.appFinance)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { quickRoute = .todos(project.id) } label: {
                    Label(AppLocalization.string("待办"), systemImage: "checkmark.circle.fill")
                }
                .tint(Color.appSuccess)
                Button { quickRoute = .documentScan(project.id) } label: {
                    Label(AppLocalization.string("加资料"), systemImage: "doc.badge.plus")
                }
                .tint(Color.appDoc)
            }
            .contextMenu {
                projectRowMenu(project)
            }
    }

    @ViewBuilder
    private func projectRowMenu(_ project: Project) -> some View {
        Button { quickRoute = .finance(project.id) } label: {
            Label(AppLocalization.string("财务"), systemImage: "wallet.pass.fill")
        }
        Button { quickRoute = .assets(project.id) } label: {
            Label(AppLocalization.string("图纸"), systemImage: "square.on.square.squareshape.controlhandles")
        }
        if let url = customerPhoneURL(for: project) {
            Button {
                pendingCustomerCall = url
                showCustomerCallConfirm = true
            } label: {
                Label(AppLocalization.string("联系客户"), systemImage: "phone.fill")
            }
        }
        Divider()
        Button(role: .destructive) {
            projectToDelete = project
            showDeleteConfirm = true
        } label: {
            Label(AppLocalization.string("删除"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private func projectNavigationRow(_ project: Project) -> some View {
        if usesProjectSelection {
            NavigationLink(value: project.id) {
                projectRowLabel(project)
            }
            .tag(project.id)
        } else {
            NavigationLink {
                ProjectDetailView(projectId: project.id)
            } label: {
                projectRowLabel(project)
            }
        }
    }

    func contractBalance(for project: Project) -> ProjectContractBalance {
        ProjectContractBalance(project: project, records: projectStore.projectFinancialRecords(for: project.id))
    }

    private func projectRowLabel(_ project: Project) -> some View {
        let balance = contractBalance(for: project)
        let unpaid = balance.unpaid
        let collectionProgress: Double? = {
            guard project.contractAmount.isValid, project.contractAmount > 0, unpaid.isValid else { return nil }
            let paid = project.contractAmount - unpaid
            guard paid.isValid else { return nil }
            let ratio = NSDecimalNumber(decimal: paid / project.contractAmount).doubleValue
            return ratio.isFinite ? min(max(ratio, 0), 1) : nil
        }()
        return ProjectRowContent(
            project: project,
            isSelected: selectedProjectID == project.id,
            unpaidAmount: unpaid,
            badges: projectRiskBadges(for: project, unpaid: unpaid),
            collectionProgress: collectionProgress,
            contractDetail: filters.overview.flatMap { filter in
                balance.matchingAmount(for: filter).map { (filter, $0) }
            }
        )
    }
}

/// The split stays in the hierarchy across size changes, so its detail and sheets keep identity.
struct ProjectWorkspaceView: View {
    @Environment(ProjectStore.self) private var projectStore
    @Environment(\.expandedPhoneWorkspaceWidth) private var rootWorkspaceWidth
    @State private var selectedProjectID: UUID?
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @ScaledMetric(relativeTo: .body) private var expandedPhoneMinimumWidth: CGFloat = 820
    let autoOpenComposerToken: Int
    let onAutoOpenComposerConsumed: (Int) -> Void

    private var usesExpandedPhoneSidebar: Bool {
        ExpandedPhoneWorkspaceLayout.isAvailable(width: rootWorkspaceWidth, minimumWidth: expandedPhoneMinimumWidth)
    }

    private var expandedPhoneSidebarWidth: CGFloat {
        ExpandedPhoneWorkspaceLayout.sidebarWidth(
            containerWidth: rootWorkspaceWidth,
            minimumWorkspaceWidth: expandedPhoneMinimumWidth
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
            ProjectListView(
                selection: $selectedProjectID,
                autoOpenComposerToken: autoOpenComposerToken,
                onAutoOpenComposerConsumed: onAutoOpenComposerConsumed
            )
            .phoneTabRoot(.records) { [selection = $selectedProjectID, column = $compactColumn] in
                guard selection.wrappedValue != nil || column.wrappedValue != .sidebar else { return false }
                selection.wrappedValue = nil
                column.wrappedValue = .sidebar
                return true
            }
            .modifier(ExpandedPhoneSidebarScrollModifier(isExpanded: usesExpandedPhoneSidebar))
            .background {
                if usesExpandedPhoneSidebar {
                    Color(.secondarySystemGroupedBackground)
                        .ignoresSafeArea(.container, edges: [.top, .bottom])
                }
            }
            .toolbarBackground(usesExpandedPhoneSidebar ? .hidden : .automatic, for: .navigationBar)
            .overlay(alignment: .top) {
                if usesExpandedPhoneSidebar {
                    // Keep scrolling rows out of both the transparent toolbar and
                    // the home indicator area without changing the list's insets.
                    GeometryReader { proxy in
                        Color(.secondarySystemGroupedBackground)
                            .frame(height: proxy.safeAreaInsets.top)
                            .offset(y: -proxy.safeAreaInsets.top)
                        Color(.secondarySystemGroupedBackground)
                            .frame(height: proxy.safeAreaInsets.bottom)
                            .offset(y: proxy.size.height)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                if usesExpandedPhoneSidebar {
                    ExpandedPhoneColumnDivider()
                        .frame(width: 1)
                        .offset(x: 0.5)
                }
            }
            .navigationSplitViewColumnWidth(
                min: usesExpandedPhoneSidebar ? expandedPhoneSidebarWidth : 280,
                ideal: usesExpandedPhoneSidebar ? expandedPhoneSidebarWidth : 320,
                max: usesExpandedPhoneSidebar ? expandedPhoneSidebarWidth : 400
            )
        } detail: {
            ProjectWorkspaceDetail(selectedProjectID: selectedProjectID)
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            if selectedProjectID == nil, usesExpandedPhoneSidebar {
                selectedProjectID = projectStore.projects.first(where: { $0.status == .active })?.id
                    ?? projectStore.projects.first?.id
            }
        }
        .onChange(of: usesExpandedPhoneSidebar) { _, isExpanded in
            if isExpanded, selectedProjectID == nil {
                selectedProjectID = projectStore.projects.first(where: { $0.status == .active })?.id
                    ?? projectStore.projects.first?.id
            }
        }
        .onChange(of: projectStore.dashboardCollectionVersions["projects"]) { _, _ in
            if let selectedProjectID, projectStore.projectsByID[selectedProjectID] == nil {
                self.selectedProjectID = nil
            }
        }
    }
}

struct ProjectWorkspaceDetail: View {
    let selectedProjectID: UUID?
    var padWorkspace: PadWorkspaceState?

    var body: some View {
        NavigationStack {
            if let selectedProjectID {
                ProjectDetailContainer(projectId: selectedProjectID, padWorkspace: padWorkspace)
                    .environment(\.projectDetailListIdentifier, "project-workspace-detail")
            } else {
                ContentUnavailableView(
                    AppLocalization.string("选择项目"),
                    systemImage: "building.2",
                    description: Text(AppLocalization.string("在左侧选择工程后，右侧常驻展示项目详情。"))
                )
                .accessibilityIdentifier("project-workspace-empty")
            }
        }
        // Project changes reset detail navigation; rotation and preferences do not.
        .id(selectedProjectID)
    }
}
