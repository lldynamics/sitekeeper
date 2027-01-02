import SwiftUI

struct DashboardTodayFigures: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let metrics: DashboardTodayMetrics
    let masked: Bool
    // Compact global dashboards already have unpaid and overdue tiles.
    var overdue: Int?
    var projectID: UUID?

    private var row: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
            : AnyLayout(HStackLayout(alignment: .top, spacing: AppSpacing.tight))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if let overdue {
                row {
                    NavigationLink {
                        LazyDashboardDestinationView(destination: financeDestination)
                    } label: {
                        figure(AppLocalization.string("business_scope_contract_unpaid"), value: money(metrics.contractUnpaid))
                    }
                    .accessibilityIdentifier("dashboard-priority-unpaid")
                    NavigationLink {
                        DashboardOverdueListView(projectID: projectID)
                    } label: {
                        figure(
                            AppLocalization.string("已逾期"),
                            value: String(format: AppLocalization.string("%lld 项"), Int64(overdue)),
                            warning: overdue > 0
                        )
                    }
                    .accessibilityIdentifier("dashboard-priority-overdue")
                }
            }
            row {
                if let projectID {
                    NavigationLink {
                        LazyDashboardDestinationView(destination: .projectDetail(projectId: projectID, initialMode: .finance))
                    } label: {
                        expenseFigure
                    }
                    .accessibilityIdentifier("dashboard-priority-expense")
                } else {
                    expenseFigure.accessibilityIdentifier("dashboard-priority-expense")
                }
                NavigationLink {
                    LazyDashboardDestinationView(destination: .labor(projectID: projectID))
                } label: {
                    figure(
                        AppLocalization.string("今日记工"),
                        value: String(format: AppLocalization.string("%lld 条"), Int64(metrics.laborCount))
                    )
                }
                .accessibilityIdentifier("dashboard-priority-labor")
            }
            if metrics.laborReviewCount > 0 {
                Label(
                    String(format: AppLocalization.string("%lld 条记工待核对"), Int64(metrics.laborReviewCount)),
                    systemImage: "exclamationmark.circle"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.appWarning)
                .fixedSize(horizontal: false, vertical: true)
            }
            Text(AppLocalization.string("今日支出仅统计正式账目，记工按记录条数统计。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.appCard)
        .multilineTextAlignment(.leading)
    }

    private var financeDestination: DashboardDestination {
        guard let projectID else { return .projectList(initialOverviewFilter: .contractUnpaid) }
        return .projectDetail(projectId: projectID, initialMode: .finance)
    }

    private var expenseFigure: some View {
        figure(AppLocalization.string("今日支出"), value: money(metrics.expense))
    }

    private func money(_ value: MoneyValue?) -> String {
        guard !masked else { return AppPrivacyMask.placeholder }
        guard let value, value.isValid else { return AppLocalization.string("金额待核对") }
        return ReportBuilder.money(value)
    }

    private func figure(_ title: String, value: String, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if warning {
                    Circle()
                        .fill(Color.appRisk)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
            }
            Text(value)
                .font(.headline.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(warning ? Color.appRisk : Color.primary)
                .minimumScaleFactor(0.8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(warning ? Color.appRiskSurface : Color.appCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(warning ? Color.appRisk.opacity(0.45) : Color.appEngineeringStroke, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

enum DashboardDestination {
    case dailyLog(initialProjectId: UUID? = nil, autoOpenComposer: Bool = false, focusedLogId: UUID? = nil)
    case siteTodo(initialProjectId: UUID? = nil, autoOpenComposer: Bool = false, focusedTodoId: UUID? = nil)
    case quickNote(focusedNoteId: UUID? = nil)
    case watermarkCamera(initialProjectId: UUID? = nil, autoOpenCameraOnAppear: Bool = false)
    case projectDetail(
        projectId: UUID,
        autoOpenFinancialAdd: Bool = false,
        autoOpenDocumentScanSetup: Bool = false,
        autoOpenDeliveryGuide: Bool = false,
        initialMode: ProjectDetailMode? = nil,
        focus: ProjectDetailFocus? = nil
    )
    case bookkeepingProjectPicker(projects: [Project])
    case projectList(initialOverviewFilter: ProjectOverviewFilter? = nil)
    case overdueItems
    case warehouseOverview
    case warehouse(project: Project)
    case dataManagement(initialRoute: DataManagementRoute? = nil)
    case projectContacts(focusedContactId: UUID? = nil)
    case supplierProfile(id: UUID)
    case materialPriceDatabase(focusedEntryId: UUID? = nil)
    case constructionMethodLibrary(focusedMethodId: UUID? = nil)
    case materialPriceSpikeDetails
    case quotation(focusedQuoteID: UUID)
    case quickQuote(projectID: UUID?)
    case labor(projectID: UUID?)
    case materials, calculators, drawings
}

struct DashboardDestinationSelection: Identifiable, Hashable {
    let id = UUID()
    let destination: DashboardDestination

    static func == (lhs: DashboardDestinationSelection, rhs: DashboardDestinationSelection) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

@MainActor @ViewBuilder
func dashboardDestinationView(_ destination: DashboardDestination) -> some View {
    LazyDashboardDestinationView(destination: destination)
}

struct LazyDashboardDestinationView: View {
    let destination: DashboardDestination

    @ViewBuilder
    var body: some View {
        switch destination {
        case .dailyLog(let initialProjectId, let autoOpenComposer, let focusedLogId):
            DailyLogView(
                initialProjectId: initialProjectId,
                autoOpenComposer: autoOpenComposer,
                focusedLogId: focusedLogId
            )
        case .siteTodo(let initialProjectId, let autoOpenComposer, let focusedTodoId):
            SiteTodoView(
                initialProjectId: initialProjectId,
                autoOpenComposer: autoOpenComposer,
                focusedTodoId: focusedTodoId
            )
        case .quickNote(let focusedNoteId):
            QuickNoteView(focusedNoteId: focusedNoteId, embedsNavigationStack: false)
        case .watermarkCamera(let initialProjectId, let autoOpenCameraOnAppear):
            WatermarkCameraToolView(
                initialProjectId: initialProjectId,
                autoOpenCameraOnAppear: autoOpenCameraOnAppear
            )
        case .projectDetail(
            let projectId,
            let autoOpenFinancialAdd,
            let autoOpenDocumentScanSetup,
            let autoOpenDeliveryGuide,
            let initialMode,
            let focus
        ):
            ProjectDetailView(
                projectId: projectId,
                initialMode: initialMode,
                focus: focus,
                autoOpenFinancialAdd: autoOpenFinancialAdd,
                autoOpenDocumentScanSetup: autoOpenDocumentScanSetup,
                autoOpenDeliveryGuide: autoOpenDeliveryGuide
            )
        case .bookkeepingProjectPicker(let projects):
            BookkeepingProjectPickerView(projects: projects)
        case .projectList(let initialOverviewFilter):
            ProjectListView(initialOverviewFilter: initialOverviewFilter)
        case .overdueItems:
            DashboardOverdueListView()
        case .warehouseOverview:
            ProjectWarehouseOverviewView()
        case .warehouse(let project):
            ProjectWarehouseView(project: project)
        case .dataManagement(let initialRoute):
            DataManagementView(initialRoute: initialRoute)
        case .supplierProfile(let id):
            DashboardSupplierProfile(id: id)
        case .projectContacts(let focusedContactId):
            ProjectContactDatabaseView(focusedContactId: focusedContactId)
        case .materialPriceDatabase(let focusedEntryId):
            MaterialPriceDatabaseView(focusedEntryId: focusedEntryId)
        case .constructionMethodLibrary(let focusedMethodId):
            ConstructionMethodLibraryView(focusedMethodId: focusedMethodId)
        case .materialPriceSpikeDetails:
            MaterialPriceSpikeDetailView()
        case .quotation(let id):
            QuotationView(focusedQuoteId: id)
        case .quickQuote(let projectID):
            QuotationView(initialProjectId: projectID)
        case .labor(let projectID):
            LaborRecordView(initialProjectId: projectID)
        case .materials:
            MaterialCenterView()
        case .calculators:
            QuickToolCategoryListView()
        case .drawings:
            DrawingLibraryToolView()
        }
    }
}

struct TodayPrimaryQuickAction: Identifiable {
    enum ID: Hashable { case currentProject, alternative }
    var id: ID = .alternative
    let title: String
    let systemImage: String
    let destination: DashboardDestination
}

struct TodayMiniAction: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let title: String
    let systemImage: String
    let color: Color
    let destination: DashboardDestination
    var quickActions: [TodayPrimaryQuickAction] = []
    var useCompactIcon = false

    private var usesPadStyle: Bool {
        horizontalSizeClass == .regular
    }

    private var horizontalPadding: CGFloat {
        if useCompactIcon { return 6 }
        return usesPadStyle ? AppSpacing.relaxed : AppSpacing.normal
    }

    private var verticalPadding: CGFloat {
        usesPadStyle ? 10 : 7
    }

    var body: some View {
        let layout = useCompactIcon
            ? AnyLayout(VStackLayout(spacing: 5))
            : AnyLayout(HStackLayout(spacing: AppSpacing.tight + 2))
        NavigationLink {
            LazyDashboardDestinationView(destination: destination)
        } label: {
            layout {
                Image(systemName: systemImage)
                    .font(useCompactIcon ? .headline : .subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                            .fill(color.opacity(0.14))
                    )
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(useCompactIcon ? .center : .leading)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 46, alignment: useCompactIcon ? .center : .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .contentShape(Rectangle())
            .background {
                AppSurface(
                    tone: .tertiary,
                    cornerRadius: AppCornerRadius.medium,
                    stroke: Color.appEngineeringStroke,
                    strokeWidth: 1
                ) {
                    Color.clear
                }
            }
        }
        .simultaneousGesture(TapGesture().onEnded {
            AppHaptics.impact(.light)
        })
        .buttonStyle(.appCard)
        .accessibilityLabel(title)
        .accessibilityHint(String(format: AppLocalization.string("打开%@功能"), title))
        .contextMenu {
            ForEach(quickActions) { action in
                NavigationLink {
                    LazyDashboardDestinationView(destination: action.destination)
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
            }
        }
    }
}

struct BookkeepingProjectPickerView: View {
    let projects: [Project]

    var body: some View {
        List {
            if projects.isEmpty {
                AppActionableEmptyState(
                    title: AppLocalization.string("暂无进行中工程"),
                    systemImage: "building.2",
                    message: AppLocalization.string("先创建或启用一个工程，再记录收支。")
                ) {
                    NavigationLink {
                        ProjectListView()
                    } label: {
                        Label(AppLocalization.string("前往工程管理"), systemImage: "arrow.right.circle")
                    }
                    .buttonStyle(.appProminent())
                    .accessibilityIdentifier("bookkeeping-empty-open-projects")
                }
            } else {
                Section(AppLocalization.string("选择工程后直接进入项目记账")) {
                    ForEach(projects) { project in
                        NavigationLink {
                            ProjectDetailView(projectId: project.id, autoOpenFinancialAdd: true)
                        } label: {
                            VStack(alignment: .leading, spacing: AppSpacing.tight * 0.5) {
                                Text(project.name)
                                    .font(.body.weight(.semibold))
                                HStack(spacing: AppSpacing.tight) {
                                    Text(project.status.displayName)
                                    if !project.location.isEmpty {
                                        Text(project.location)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(AppLocalization.string("选择记账工程"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
