import SwiftUI
import UIKit

@MainActor @Observable
final class ToolboxBrowsingState {
    var query = ""
    var destination: ToolboxDestination?
}

// MARK: - 工具箱主页

struct ChecklistTabView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.expandedPhoneWorkspaceWidth) private var expandedPhoneWorkspaceWidth
    let embedsNavigationStack: Bool
    @AppStorage(UserPreferenceKeys.checklistQuickToolOrder) private var quickToolOrderRaw = ""
    @AppStorage(UserPreferenceKeys.checklistQuickToolCustomized) private var quickToolCustomized = false
    @State var showQuickToolEditor = false
    @State private var browsing: ToolboxBrowsingState
    @AppStorage(UserPreferenceKeys.recentQuickTools) private var recentRaw = ""
    @State private var phoneSelectedItem: ToolboxItem?
    @State private var phoneToolPath = NavigationPath()
    @State private var phoneShowsDetail = false
    @State private var phoneDetailExpanded = false
    @ScaledMetric(relativeTo: .body) private var expandedPhoneMinimumWidth: CGFloat = 820

    init(embedsNavigationStack: Bool = true, browsing: ToolboxBrowsingState? = nil) {
        self.embedsNavigationStack = embedsNavigationStack
        _browsing = State(initialValue: browsing ?? ToolboxBrowsingState())
    }

    private var practicalTools: [QuickToolEntry] {
        ToolboxCatalog.practicalTools
    }

    private var storedQuickToolIDs: [String] {
        quickToolOrderRaw
            .split(separator: ",")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private var quickSelectedToolIDs: [String] {
        var deduplicatedIDs: [String] = []
        var seen = Set<String>()
        for id in storedQuickToolIDs where seen.insert(id).inserted {
            deduplicatedIDs.append(id)
        }

        let validRawIDs = deduplicatedIDs.filter { id in
            practicalTools.contains(where: { $0.id == id })
        }
        if !quickToolCustomized && validRawIDs.isEmpty {
            return ToolboxCatalog.defaultQuickToolIDs.filter { id in practicalTools.contains(where: { $0.id == id }) }
        }
        return validRawIDs
    }

    private var selectedQuickToolIDSet: Set<String> {
        Set(quickSelectedToolIDs)
    }

    private var orderedVisibleTools: [QuickToolEntry] {
        quickSelectedToolIDs.compactMap { id in
            practicalTools.first(where: { $0.id == id })
        }
    }

    var quickToolItems: [ToolboxItem] {
        orderedVisibleTools.map(toolboxItem(from:))
    }

    var practicalUnselectedTools: [QuickToolEntry] {
        practicalTools.filter { !selectedQuickToolIDSet.contains($0.id) }
    }

    var toolboxSections: [ToolboxSection] {
        var sections: [ToolboxSection] = []
        if !practicalUnselectedTools.isEmpty {
            sections.append(
                ToolboxSection(
                    title: AppLocalization.string("实用工具"),
                    items: practicalUnselectedTools.map(toolboxItem(from:))
                )
            )
        }
        return sections
    }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone, embedsNavigationStack {
            phoneToolboxWorkspace
                .sheet(isPresented: $showQuickToolEditor) {
                    quickToolEditor
                }
                .onAppear(perform: sanitizeStoredQuickToolOrder)
        } else if embedsNavigationStack {
            NavigationStack {
                checklistSurface
                    .navigationDestination(item: $browsing.destination, destination: destinationView(for:))
            }
        } else {
            checklistSurface
                .navigationDestination(for: ToolboxDestination.self, destination: destinationView(for:))
        }
    }

    private var checklistSurface: some View {
        Group {
            if !ToolSearch.normalized(browsing.query).isEmpty {
                searchResults { browsing.destination = $0.destination }
            } else if horizontalSizeClass == .regular {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(AppLocalization.string("快捷工具"))
                                    .font(.headline)
                                Spacer()
                                Button {
                                    showQuickToolEditor = true
                                } label: {
                                    Label(AppLocalization.string("自定义"), systemImage: "slider.horizontal.3")
                                        .font(.subheadline.weight(.medium))
                                }
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                                ForEach(orderedVisibleTools) { tool in
                                    Button { browsing.destination = tool.destination } label: {
                                        ToolboxIconCard(
                                            icon: tool.icon,
                                            title: tool.title,
                                            desc: tool.desc,
                                            color: tool.color
                                        )
                                    }
                                    .buttonStyle(.appCard)
                                }
                            }
                        }

                        if practicalUnselectedTools.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.appSuccess)
                                Text(AppLocalization.string("toolbox.all_added_customize_hint"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                        }

                        ForEach(toolboxSections) { section in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(section.title)
                                    .font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                                    ForEach(section.items) { item in
                                        Button { browsing.destination = item.destination } label: {
                                            ToolboxIconCard(
                                                icon: item.icon,
                                                title: item.title,
                                                desc: item.desc,
                                                color: item.color
                                            )
                                        }
                                        .buttonStyle(.appCard)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .background(Color.appCanvasBackground)
            } else {
                mobileToolList { browsing.destination = $0.destination }
            }
        }
        .navigationTitle(AppLocalization.string("工程工具箱"))
        .searchable(text: $browsing.query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: AppLocalization.string("搜索工具、关键词或拼音"))
        .sheet(isPresented: $showQuickToolEditor) {
            quickToolEditor
        }
        .onAppear(perform: sanitizeStoredQuickToolOrder)
    }

    private var quickToolEditor: some View {
        QuickToolEditorView(
            currentOrderIDs: quickSelectedToolIDs,
            defaultOrderIDs: ToolboxCatalog.defaultQuickToolIDs,
            allTools: practicalTools,
            onSave: { newIDs in
                quickToolCustomized = true
                quickToolOrderRaw = newIDs.joined(separator: ",")
            }
        )
    }
}

extension ChecklistTabView {
    // Keep both navigation owners mounted while the available width changes.
    // Expanding the selected tool changes frames, never its view identity or navigation path.
    private var phoneToolboxWorkspace: some View {
        GeometryReader { geometry in
            let workspaceWidth = expandedPhoneWorkspaceWidth > 0 ? expandedPhoneWorkspaceWidth : geometry.size.width
            let isWide = ExpandedPhoneWorkspaceLayout.isAvailable(
                width: workspaceWidth,
                minimumWidth: expandedPhoneMinimumWidth
            )
            let showsCatalog = isWide ? !phoneDetailExpanded : !phoneShowsDetail
            let sidebarWidth = isWide ? min(
                geometry.size.width,
                ExpandedPhoneWorkspaceLayout.sidebarWidth(containerWidth: workspaceWidth,
                                                         minimumWorkspaceWidth: expandedPhoneMinimumWidth)
            ) : geometry.size.width
            let catalogWidth = showsCatalog ? sidebarWidth : 0
            let spacing: CGFloat = isWide && showsCatalog ? AppSpacing.normal : 0
            let detailWidth = max(0, geometry.size.width - catalogWidth - spacing)

            HStack(spacing: spacing) {
                NavigationStack {
                    Group {
                        if ToolSearch.normalized(browsing.query).isEmpty {
                            mobileToolList(highlightedItemID: phoneSelectedItem?.id,
                                           fillsExpandedPane: isWide, onSelect: selectPhoneTool)
                        } else {
                            searchResults(onSelect: selectPhoneTool)
                        }
                    }
                        .phoneTabRoot(.checklist) { [detail = $phoneShowsDetail, path = $phoneToolPath,
                                                    expanded = $phoneDetailExpanded] in
                            guard detail.wrappedValue else { return false }
                            detail.wrappedValue = false
                            expanded.wrappedValue = false
                            path.wrappedValue = NavigationPath()
                            return true
                        }
                        .searchable(text: $browsing.query, placement: .navigationBarDrawer(displayMode: .always),
                                    prompt: AppLocalization.string("搜索工具、关键词或拼音"))
                        .navigationTitle(AppLocalization.string("工程工具箱"))
                        .navigationBarTitleDisplayMode(isWide ? .inline : .automatic)
                        .toolbarBackground(
                            isWide ? AnyShapeStyle(Color(.secondarySystemGroupedBackground)) : AnyShapeStyle(.bar),
                            for: .navigationBar
                        )
                        .toolbarBackground(isWide ? .visible : .automatic, for: .navigationBar)
                }
                .frame(width: showsCatalog ? sidebarWidth : max(320, sidebarWidth))
                .frame(width: catalogWidth, alignment: .leading)
                .clipped()
                .opacity(showsCatalog ? 1 : 0)
                .allowsHitTesting(showsCatalog)
                .accessibilityHidden(!showsCatalog)
                .accessibilityIdentifier("toolbox-phone-catalog")

                VStack(spacing: 0) {
                    phoneDetailControls(isWide: isWide)
                    NavigationStack(path: $phoneToolPath) {
                        if let item = phoneSelectedItem {
                            destinationView(for: item.destination)
                                .id(item.id)
                        } else {
                            ContentUnavailableView(
                                AppLocalization.string("工程工具箱"),
                                systemImage: "wrench.and.screwdriver",
                                description: Text(AppLocalization.string("toolbox_select_tool_hint"))
                            )
                        }
                    }
                }
                .frame(width: detailWidth > 0 ? detailWidth : 320)
                .frame(width: detailWidth, alignment: .leading)
                .clipped()
                .opacity(detailWidth > 0 ? 1 : 0)
                .allowsHitTesting(detailWidth > 0)
                .accessibilityHidden(detailWidth <= 0)
                .accessibilityIdentifier("toolbox-phone-detail")
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .background(alignment: .leading) {
                if isWide && showsCatalog {
                    HStack(spacing: 0) {
                        Color(.secondarySystemGroupedBackground)
                            .frame(width: catalogWidth)
                        Color(.systemBackground)
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .overlay(alignment: .leading) {
                if isWide && showsCatalog {
                    ExpandedPhoneColumnDivider()
                        .frame(width: 1)
                        .offset(x: catalogWidth - 0.5)
                }
            }
        }
    }

    private func phoneDetailControls(isWide: Bool) -> some View {
        HStack(spacing: AppSpacing.normal) {
            if !isWide {
                Button {
                    // Returning to the catalog is a visibility change, so reopening this tool keeps its inputs.
                    phoneShowsDetail = false
                } label: {
                    Label(AppLocalization.string("toolbox_show_catalog"), systemImage: "chevron.left")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("toolbox-show-catalog")
            }
            Spacer(minLength: 0)
            if isWide {
                Button {
                    phoneDetailExpanded.toggle()
                } label: {
                    Label(
                        AppLocalization.string(phoneDetailExpanded ? "toolbox_restore_columns" : "toolbox_expand_detail"),
                        systemImage: phoneDetailExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    )
                    .frame(minHeight: 44)
                }
                .disabled(phoneSelectedItem == nil)
                .accessibilityIdentifier("toolbox-toggle-detail-expanded")
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight)
        .background(
            isWide ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.bar),
            ignoresSafeAreaEdges: isWide ? [] : .all
        )
    }

    private func searchResults(onSelect: @escaping (ToolboxItem) -> Void) -> some View {
        let calculators = ToolSearch.calculators(browsing.query).map { tool in
            ToolboxItem(id: "calc-" + tool.id, icon: tool.icon, title: tool.localizedTitle,
                        desc: tool.localizedDescription, color: .appPrimaryAction, destination: .calculator(tool.destination))
        }
        let entries = practicalTools.filter { ToolSearch.matches($0, query: browsing.query) }.map(toolboxItem(from:))
        return List {
            if calculators.isEmpty && entries.isEmpty {
                ContentUnavailableView(AppLocalization.string("没有匹配工具"), systemImage: "magnifyingglass")
            }
            ForEach(calculators + entries) { item in
                Button {
                    AppKeyboard.dismiss()
                    if case .calculator(let tool) = item.destination {
                        recentRaw = ToolSearch.recent(recentRaw, adding: tool.title)
                    }
                    onSelect(item)
                } label: {
                    ToolRow(icon: item.icon, title: item.title, desc: item.desc, color: item.color, showsChevron: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tool-search-" + item.id)
            }
        }
    }

    private func selectPhoneTool(_ item: ToolboxItem) {
        if phoneSelectedItem?.id != item.id {
            phoneToolPath = NavigationPath()
        }
        phoneSelectedItem = item
        phoneShowsDetail = true
    }
}

extension ChecklistTabView {
    private func sanitizeStoredQuickToolOrder() {
        guard !quickToolOrderRaw.isEmpty else { return }

        var seen = Set<String>()
        let validIDs = storedQuickToolIDs.filter { id in
            guard practicalTools.contains(where: { $0.id == id }) else { return false }
            return seen.insert(id).inserted
        }

        let sanitizedRaw = validIDs.joined(separator: ",")
        guard sanitizedRaw != quickToolOrderRaw else { return }

        quickToolOrderRaw = sanitizedRaw
        if validIDs.isEmpty {
            quickToolCustomized = false
        }
    }

    private func toolboxItem(from quickTool: QuickToolEntry) -> ToolboxItem {
        ToolboxItem(
            id: quickTool.id,
            icon: quickTool.icon,
            title: quickTool.title,
            desc: quickTool.desc,
            color: quickTool.color,
            destination: quickTool.destination
        )
    }

    @ViewBuilder
    private func destinationView(for destination: ToolboxDestination) -> some View {
        switch destination {
        case .watermark:
            WatermarkCameraToolView()
        case .materialCenter:
            MaterialCenterView()
        case .files:
            ProjectFileBrowserView()
        case .calculators:
            QuickToolCategoryListView()
        case .calculator(let tool):
            tool.destination
        case .quotation:
            QuotationView()
        case .labor:
            LaborRecordView()
        case .contacts:
            ProjectContactDatabaseView()
        case .methods:
            ConstructionMethodLibraryView()
        case .drawingLibrary:
            DrawingLibraryToolView()
        }
    }
}
