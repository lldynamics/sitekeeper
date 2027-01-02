import Foundation
import SwiftUI

struct ProjectListView: View {
    @Environment(DataStore.self) var store
    @Environment(ProjectStore.self) var projectStore
    @Environment(FinanceStore.self) var financeStore
    @Environment(\.openURL) var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Binding var selectedProjectID: UUID?
    let usesProjectSelection: Bool
    @State var filters: ProjectListFilters
    @Environment(\.locale) private var searchLocale
    @State private var rowsCache = ProjectListRowsCache()
    @State private var searchResult: ProjectListSearchResult?
    @State var showAdd = false
    @State var createdProjectID: UUID?
    @State var showBackupTip = false
    @State private var showCloudSetup = false
    @AppStorage(UserPreferenceKeys.didShowProjectBackupTip) var didShowBackupTip = false
    @AppStorage(UserPreferenceKeys.cloudBackupAutoInterval) var autoBackupRaw = CloudBackupAutoInterval.disabled.rawValue
    @State var newName = ""
    @State var newLocation = ""
    @State var newCustomerName = ""
    @State var newCustomerPhone = ""
    @State var newManagerName = ""
    @State var blueprint = ProjectBlueprintForm()
    @State var newContractAmount = ""
    @State var newPaidAmount = ""
    @State var newMaterialCost = ""
    @State var newLaborCost = ""
    @State var newPaymentStatus: PaymentStatus = .unpaid
    @State var projectToDelete: Project?
    @State var showDeleteConfirm = false
    @State var showCustomerCallConfirm = false
    @State var pendingCustomerCall: URL?
    @State var quickRoute: ProjectListQuickRoute?
    @State var dailyDraftProjectIDs: Set<UUID> = []
    @State var resumingDailyLogProject: Project?
    @State var operationNotice: OperationToastNotice?
    @State var projectDeletion: ProjectDeletionRequest?
    @State var lastHandledAutoOpenComposerToken = 0
    let autoOpenComposerToken: Int
    let onAutoOpenComposerConsumed: (Int) -> Void

    init(
        initialOverviewFilter: ProjectOverviewFilter? = nil,
        selection: Binding<UUID?>? = nil,
        filters: ProjectListFilters? = nil,
        autoOpenComposerToken: Int = 0,
        onAutoOpenComposerConsumed: @escaping (Int) -> Void = { _ in }
    ) {
        _selectedProjectID = selection ?? .constant(nil)
        usesProjectSelection = selection != nil
        _filters = State(initialValue: filters ?? ProjectListFilters(overview: initialOverviewFilter))
        self.autoOpenComposerToken = autoOpenComposerToken
        self.onAutoOpenComposerConsumed = onAutoOpenComposerConsumed
    }

    var allowedStatuses: [ProjectStatus] {
        ProjectStatus.allCases
    }

    func scopedProjects(_ projects: [Project]) -> [Project] {
        var result = projects
        if let sf = filters.status {
            result = result.filter { $0.status == sf }
        }
        guard let overviewFilter = filters.overview else { return result }
        return result.filter { matchesOverview($0, filter: overviewFilter) }
    }

    private func matchesOverview(_ project: Project, filter: ProjectOverviewFilter) -> Bool {
        switch filter {
        case .active, .receivableAging:
            project.status.isActiveOrPaused && (filter == .active || hasReceivableAging(for: project))
        case .recentCollection, .contractPaid, .contractUnpaid:
            filter == .recentCollection
                ? hasRecentCollection(for: project)
                : contractBalance(for: project).matchingAmount(for: filter) != nil
        case .overdue: hasOverdueItem(for: project)
        case .todo: openTodoCount(for: project) > 0
        case .missingReceipt: unattachedReceiptCount(for: project) > 0
        case .financialDue: hasUnsettledFinancial(for: project)
        case .missingTodayLog: missingTodayLog(for: project)
        case .priceSpike: materialPriceSpikeCount(for: project) > 0
        case .costAnomaly: hasCostAnomaly(for: project)
        case .lowMarginRisk: hasLowMarginRisk(for: project)
        }
    }

    private var sortedProjects: [Project] {
        rowsCache.rows(projectStore: projectStore, financeStore: financeStore, status: filters.status,
                       overview: filters.overview, sort: filters.sort) {
            scopedProjects(projectStore.projects)
        }
    }

    var normalizedSearchText: String {
        filters.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasAnyFilterApplied: Bool {
        !normalizedSearchText.isEmpty || filters.status != nil || filters.overview != nil
    }

    var body: some View {
        compactProjectLayout
        .safeAreaInset(edge: .bottom) {
            if shouldShowBackupTip && !inlineBackupTip {
                backupTip
                    .padding(.horizontal, 16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal)
            }
        }
        .sheet(isPresented: $showCloudSetup) {
            NavigationStack {
                BackupView(initialSection: .cloud)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(AppLocalization.string("关闭")) { showCloudSetup = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showAdd) {
            ProjectCreateSheet(
                name: $newName,
                location: $newLocation,
                customerName: $newCustomerName,
                customerPhone: $newCustomerPhone,
                managerName: $newManagerName,
                blueprint: $blueprint,
                contractAmount: $newContractAmount,
                paidAmount: $newPaidAmount,
                materialCost: $newMaterialCost,
                laborCost: $newLaborCost,
                paymentStatus: $newPaymentStatus,
                canCreate: canCreateProject,
                onCancel: {
                    clearProject()
                    showAdd = false
                },
                onCreate: completeProjectCreation
            )
        }
        .confirmationDialog(AppLocalization.string("删除项目"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(AppLocalization.string("归档项目，保留全部数据")) { archiveProject() }
            Button(AppLocalization.string("删除项目及全部关联数据"), role: .destructive) { deleteProject(keepData: false) }
            Button(AppLocalization.string("取消"), role: .cancel) {}
        } message: {
            Text(
                String(
                    format: AppLocalization.string("project_delete_dialog_message"),
                    projectToDelete?.name ?? "",
                    Int64(relatedCount)
                )
            )
        }
        .alert(
            AppLocalization.string("确认拨打客户号码"), isPresented: $showCustomerCallConfirm,
            presenting: pendingCustomerCall
        ) { url in
            Button(AppLocalization.string("拨打")) { openURL(url) }
            Button(AppLocalization.string("取消"), role: .cancel) {}
        } message: { url in
            Text(String(url.absoluteString.dropFirst("tel:".count)))
        }
        .onAppear {
            handleAutoOpenComposer()
        }
        .onChange(of: autoOpenComposerToken) { _, _ in
            handleAutoOpenComposer()
        }
        .onDisappear {
            projectDeletion?.flushPendingCommit()
        }
        .operationToast(notice: $operationNotice)
    }
}

extension ProjectListView {
    var compactProjectLayout: some View {
        projectList
            .sheet(item: $resumingDailyLogProject) { project in
                DailyLogView(initialProjectId: project.id, standaloneComposer: true)
            }
            .task(id: resumingDailyLogProject == nil ? store.storeURL : nil) {
                guard UIDevice.current.userInterfaceIdiom == .phone, resumingDailyLogProject == nil else { return }
                dailyDraftProjectIDs = []
                let source = store.storeURL
                let lookup = Task.detached(priority: .userInitiated) {
                    try BusinessDraftStore.scoped(to: source).dailyComposerProjectIDs()
                }
                let ids = await withTaskCancellationHandler {
                    try? await lookup.value
                } onCancel: {
                    lookup.cancel()
                }
                guard !Task.isCancelled, store.storeURL == source, let ids else { return }
                dailyDraftProjectIDs = ids
            }
            .navigationTitle(AppLocalization.string("项目"))
            .toolbar {
                projectToolbar
            }
            .navigationDestination(item: $quickRoute) { route in
                quickRouteDestination(route)
            }
    }

    @ViewBuilder
    private func quickRouteDestination(_ route: ProjectListQuickRoute) -> some View {
        switch route {
        case .finance(let projectId):
            ProjectDetailView(projectId: projectId, initialMode: .finance)
        case .todos(let projectId):
            SiteTodoView(initialProjectId: projectId)
        case .assets(let projectId):
            ProjectDetailView(projectId: projectId, initialMode: .assets)
        case .documentScan(let projectId):
            ProjectDetailView(projectId: projectId, autoOpenDocumentScanSetup: true)
        case .dailyLog(let projectId):
            DailyLogView(initialProjectId: projectId, autoOpenComposer: true)
        case .financialAdd(let projectId):
            ProjectDetailView(projectId: projectId, autoOpenFinancialAdd: true)
        }
    }

    @ToolbarContentBuilder
    var projectToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            NavigationLink {
                ProjectProfitabilityDashboardView()
            } label: {
                Image(systemName: "chart.bar.xaxis").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("profit_dashboard_title"))
            .accessibilityIdentifier("project-profitability-dashboard-entry")
            NavigationLink {
                ProjectFileBrowserView()
            } label: {
                Image(systemName: "folder").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("项目资料"))
            .accessibilityIdentifier("project-file-browser-entry")
            if shouldUseProminentProjectCreateAction {
                Button {
                    showAdd = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(AppLocalization.string("新建项目"), systemImage: "plus.circle.fill")
                            .fixedSize()
                        Image(systemName: "plus.circle.fill")
                    }
                }
                .buttonStyle(AppProminentButtonStyle(minimumHeight: 44))
                .accessibilityLabel(AppLocalization.string("新建项目"))
                .accessibilityIdentifier("project-create-open")
            } else {
                Button {
                    showAdd = true
                } label: {
                    Image(systemName: "plus").visibleIconStyle()
                }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("新建项目"))
                .accessibilityIdentifier("project-create-open")
            }
        }
    }

    // MARK: - 空状态

    @ViewBuilder
    var emptyProjectSection: some View {
        Section(AppLocalization.string("建议下一步")) {
            if hasAnyFilterApplied {
                ContentUnavailableView(
                    AppLocalization.string("没有匹配项目"),
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text(AppLocalization.string("当前筛选条件下没有匹配项，建议先清除筛选再查看全部工程。"))
                )
                Button {
                    clearAllFilters()
                } label: {
                    Label(AppLocalization.string("清除筛选条件"), systemImage: "arrow.uturn.backward.circle")
                }
            } else {
                ContentUnavailableView(
                    AppLocalization.string("还没有项目"),
                    systemImage: "building.2",
                    description: Text(AppLocalization.string("先新建一个工程，再补充日志、资料、报价和回款。"))
                )
                Button {
                    showAdd = true
                } label: {
                    Label(AppLocalization.string("新建第一个项目"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.appProminent())
            }
        }
    }
}

private extension ProjectListView {
    var shouldShowBackupTip: Bool {
        showBackupTip && !showAdd && autoBackupRaw == CloudBackupAutoInterval.disabled.rawValue
    }

    // A fixed card can occupy the whole sidebar when the text grows or the window is short.
    var inlineBackupTip: Bool {
        dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact
    }

    var projectList: some View {
        let source = sortedProjects
        let request = ProjectListSearchResult.Request(
            keyword: normalizedSearchText, generation: rowsCache.generation, locale: searchLocale
        )
        let result = searchResult?.request == request ? searchResult : nil
        let searching = !request.keyword.isEmpty && result == nil
        let rows = request.keyword.isEmpty ? source : result?.projects ?? []
        let visibleCreatedID = createdProjectID.flatMap { id in rows.contains { $0.id == id } ? id : nil }
        return ScrollViewReader { proxy in
            List(selection: $selectedProjectID) {
                searchFilterSection(result, count: searching ? nil : rows.count)
                if searching {
                    InlineSearchProgress()
                } else if rows.isEmpty {
                    emptyProjectSection
                }
                projectRowsSection(rows)
                if shouldShowBackupTip && inlineBackupTip {
                    Section {
                        backupTip.buttonStyle(.borderless)
                    }
                }
            }
            .listSectionSpacing(AppSpacing.tight)
            .scrollDismissesKeyboard(.interactively)
            .task(id: request) {
                if request.keyword.isEmpty {
                    searchResult = nil
                    return
                }
                guard await DebouncedTask.wait(for: .milliseconds(120)) else { return }
                let work = Task.detached(priority: .userInitiated) {
                    ProjectListSearchResult(request: request, source: source)
                }
                let matches = await work.cancellationLinkedValue
                guard !Task.isCancelled else { return }
                searchResult = matches
            }
            .onChange(of: visibleCreatedID) { _, id in
                guard let id else { return }
                // The new row may be below the first screen with accessibility sizes.
                proxy.scrollTo(id, anchor: .center)
                createdProjectID = nil
            }
        }
    }

    var backupTip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Group {
                    if inlineBackupTip {
                        Text(AppLocalization.string("iCloud 自动备份"))
                    } else {
                        Label(AppLocalization.string("iCloud 自动备份"), systemImage: "icloud.and.arrow.up")
                    }
                }
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { showBackupTip = false } label: {
                    Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(AppLocalization.string("关闭"))
            }
            Text(AppLocalization.string("自动备份尚未开启。可在设置中选择备份范围、频率和网络条件。"))
                .font(.subheadline).foregroundStyle(.secondary)
            Button {
                showBackupTip = false
                showCloudSetup = true
            } label: {
                Text(AppLocalization.string("设置自动备份"))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("project-backup-setup")
        }
        .onAppear { didShowBackupTip = true }
    }
}
