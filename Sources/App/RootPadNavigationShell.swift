import SwiftUI

/// Keep only browsing state in this window. Editors, pending actions, documents
/// and background work stay with the one visible module.
@MainActor @Observable
final class PadWorkspaceState {
    let projectFilters = ProjectListFilters()
    let dashboardSearch = DashboardSearchSelection()
    let toolbox = ToolboxBrowsingState()
    var selectedProjectID: UUID? {
        didSet {
            if oldValue != selectedProjectID { projectLocation = ProjectLocation() }
        }
    }

    struct ProjectLocation: Equatable {
        var mode: ProjectDetailMode = .overview
        var drawingFilter: DrawingListFilter = .all
        var financeFilter: ProjectFinanceJumpFilter = .none
    }

    // Read only when a new detail view initializes. Updating the current
    // selection must not replace its active editor or repeat an anchor scroll.
    @ObservationIgnored private(set) var projectLocation = ProjectLocation()

    func record(_ location: ProjectLocation, for projectID: UUID) {
        guard selectedProjectID == projectID else { return }
        projectLocation = location
    }

    func reconcileProjects(contains: (UUID) -> Bool) {
        if let id = selectedProjectID, !contains(id) { selectedProjectID = nil }
        dashboardSearch.reconcileProject(contains: contains)
    }
}

struct RootPadNavigationShell: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(DataStore.self) private var store
    @Environment(ProjectStore.self) private var projectStore
    @Binding var selectedTab: Tab
    @State private var workspace = PadWorkspaceState()
    @State private var loadedEpoch: UInt64?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .detail
    let projectComposerOpenToken: Int
    let onComposerConsumed: (Int) -> Void

    var body: some View {
        // Both layouts keep the same global sidebar. Only Projects needs a
        // content column; other modules use the full detail width.
        Group {
            if selectedTab == .records {
                NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
                    moduleSidebar
                } content: {
                    ProjectListView(
                        selection: projectSelection,
                        filters: workspace.projectFilters,
                        autoOpenComposerToken: projectComposerOpenToken,
                        onAutoOpenComposerConsumed: onComposerConsumed
                    )
                    .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
                } detail: {
                    ProjectWorkspaceDetail(selectedProjectID: workspace.selectedProjectID, padWorkspace: workspace)
                }
                .id(ObjectIdentifier(workspace))
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
                    moduleSidebar
                } detail: {
                    moduleDetail
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: selectedTab) { _, tab in
            columnVisibility = .all
            compactColumn = preferredColumn(for: tab)
        }
        .onChange(of: projectStore.dashboardCollectionVersions["projects"]) { _, _ in
            guard store.canEditBusinessData else { return }
            workspace.reconcileProjects { projectStore.projectsByID[$0] != nil }
        }
        .onChange(of: store.canEditBusinessData ? store.persistenceEpoch : nil, initial: true) { _, epoch in
            guard let epoch else { return }
            if let loadedEpoch, loadedEpoch != epoch {
                // The replacement library can contain the same project IDs.
                workspace = PadWorkspaceState()
                if selectedTab == .records { compactColumn = .content }
            }
            loadedEpoch = epoch
        }
    }

    private var projectSelection: Binding<UUID?> {
        Binding(
            get: { workspace.selectedProjectID },
            set: { id in
                guard selectedTab == .records, store.canEditBusinessData else { return }
                if let id, projectStore.projectsByID[id] == nil { return }
                workspace.selectedProjectID = id
            }
        )
    }

    private var toolboxPath: Binding<[ToolboxDestination]> {
        let owner = workspace
        return Binding(
            get: { owner.toolbox.destination.map { [$0] } ?? [] },
            set: { path in
                // A dismantled stack can report a final pop after the user
                // has left this module. Only the active stack owns the route.
                guard selectedTab == .checklist, workspace === owner else { return }
                owner.toolbox.destination = path.first
            }
        )
    }

    private func preferredColumn(for tab: Tab) -> NavigationSplitViewColumn {
        if tab == .records, workspace.selectedProjectID == nil || projectComposerOpenToken > 0 { return .content }
        return .detail
    }

    private var moduleSidebar: some View {
        List(selection: moduleSelection) {
            ForEach(Tab.allCases) { tab in
                NavigationLink(value: tab) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: AppSpacing.tight * 0.5) {
                            Image(systemName: tab.systemImage)
                                .accessibilityHidden(true)
                            Text(tab.title)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                }
                .tag(tab)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier("primary-module-\(tab.id)")
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(AppBrand.displayName)
        .navigationSplitViewColumnWidth(
            min: dynamicTypeSize.isAccessibilitySize ? 280 : 180,
            ideal: dynamicTypeSize.isAccessibilitySize ? 300 : 210,
            max: dynamicTypeSize.isAccessibilitySize ? 360 : 260
        )
        .accessibilityIdentifier("primary-module-sidebar")
    }

    private var moduleSelection: Binding<Tab?> {
        Binding(
            get: { selectedTab },
            set: {
                if let tab = $0 {
                    selectedTab = tab
                    compactColumn = preferredColumn(for: tab)
                }
            }
        )
    }

    @ViewBuilder
    private var moduleDetail: some View {
        switch selectedTab {
        case .dashboard:
            DashboardView(dashboardSearch: workspace.dashboardSearch)
                .id(ObjectIdentifier(workspace))
        case .records:
            ProjectWorkspaceDetail(selectedProjectID: workspace.selectedProjectID, padWorkspace: workspace)
        case .checklist:
            NavigationStack(path: toolboxPath) {
                ChecklistTabView(embedsNavigationStack: false, browsing: workspace.toolbox)
            }
            .id(ObjectIdentifier(workspace))
        case .quickNote:
            NavigationStack { QuickNoteView(embedsNavigationStack: false) }
        case .profile:
            NavigationStack { ProfileTabView(embedsNavigationStack: false) }
        }
    }
}
