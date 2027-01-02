import SwiftUI
import UIKit

struct RootPhoneTabShell: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var selectedTab: Tab
    @State private var returnTokens: [Tab: Int] = [:]
    @State private var containerWidth: CGFloat = 0
    @State private var compactNavigationHeight: CGFloat = 48
    @State private var isKeyboardVisible = false
    let projectComposerOpenToken: Int
    let onComposerConsumed: (Int) -> Void

    private var usesCompactNavigation: Bool {
        containerWidth > 0 && !ExpandedPhoneWorkspaceLayout.isAvailable(width: containerWidth)
    }

    private var showsCompactNavigation: Bool {
        usesCompactNavigation && !isKeyboardVisible
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                tabs.tabViewStyle(.sidebarAdaptable)
            } else {
                tabs
            }
        }
        .environment(\.expandedPhoneWorkspaceWidth, containerWidth)
        // Keep one hit target across transitions. A bar attached to each tab
        // can be replaced between touch-down and touch-up on a rapid return.
        .overlay(alignment: .bottom) {
            if showsCompactNavigation {
                compactNavigation
            }
        }
        .onPreferenceChange(CompactPhoneNavigationHeightKey.self) { height in
            if height > 0, abs(height - compactNavigationHeight) > 0.5 {
                compactNavigationHeight = height
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { containerWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in containerWidth = width }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
    }

    private var compactNavigation: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                AccessiblePhoneModulePicker(selectedTab: selectedTab, select: select)
            } else {
                regularCompactNavigation
            }
        }
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.appEngineeringStroke.opacity(0.85))
                .frame(height: 0.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: CompactPhoneNavigationHeightKey.self, value: geometry.size.height)
            }
        }
    }

    private var regularCompactNavigation: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    select(tab)
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(Color.appPrimarySurface)
                                    .frame(width: 44, height: 26)
                            }
                            Image(systemName: tab.tabSymbol(selected: isSelected))
                                .font(.body.weight(isSelected ? .bold : .medium))
                                .overlay(alignment: .topTrailing) {
                                    CompactTabAttentionDot(tab: tab)
                                }
                        }
                        .frame(height: 26)
                        Text(tab.title)
                            .font(.caption.weight(isSelected ? .bold : .medium))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.top, 4)
                    .padding(.bottom, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? Color.appPrimaryAction : Color.secondary)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("primary-module-\(tab.id)")
            }
        }
        .padding(.horizontal, AppSpacing.tight)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func select(_ tab: Tab) {
        if selectedTab == tab {
            returnTokens[tab, default: 0] &+= 1
        } else {
            selectedTab = tab
        }
    }

    private func phoneTabChrome<Content: View>(_ tab: Tab, _ content: Content) -> some View {
        content
            .modifier(PhoneTabReturnScope(tab: tab, token: returnTokens[tab, default: 0]))
            .padding(.bottom, showsCompactNavigation ? compactNavigationHeight : 0)
            .toolbar(usesCompactNavigation ? .hidden : .automatic, for: .tabBar)
    }

    // Keep one tab/content identity while the system adapts its navigation chrome.
    private var tabs: some View {
        TabView(selection: $selectedTab) {
            phoneTabChrome(.dashboard, DashboardView())
                .tabItem { Label(Tab.dashboard.title, systemImage: Tab.dashboard.systemImage) }
                .tag(Tab.dashboard)

            phoneTabChrome(.records, ProjectWorkspaceView(
                autoOpenComposerToken: projectComposerOpenToken,
                onAutoOpenComposerConsumed: onComposerConsumed
            ))
            .tabItem { Label(Tab.records.title, systemImage: Tab.records.systemImage) }
            .tag(Tab.records)

            phoneTabChrome(.checklist, ChecklistTabView())
                .tabItem { Label(Tab.checklist.title, systemImage: Tab.checklist.systemImage) }
                .tag(Tab.checklist)

            phoneTabChrome(.quickNote, QuickNoteView())
                .tabItem { Label(Tab.quickNote.title, systemImage: Tab.quickNote.systemImage) }
                .tag(Tab.quickNote)

            phoneTabChrome(.profile, ProfileTabView())
                .tabItem { Label(Tab.profile.title, systemImage: Tab.profile.systemImage) }
                .tag(Tab.profile)
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}

/// An anchored Menu can scroll the first or last module out of sight at large
/// accessibility sizes. Give all five rows the height of the sheet instead.
private struct AccessiblePhoneModulePicker: View {
    let selectedTab: Tab
    let select: (Tab) -> Void
    @State private var showingModules = false

    var body: some View {
        Button {
            showingModules = true
        } label: {
            HStack(spacing: AppSpacing.tight) {
                ViewThatFits(in: .horizontal) {
                    Label(selectedTab.title, systemImage: selectedTab.systemImage).fixedSize()
                    Text(selectedTab.title).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AppSpacing.tight)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .padding(.horizontal, AppSpacing.relaxed)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.appPrimaryAction)
        .accessibilityLabel(AppLocalization.string("导航"))
        .accessibilityValue(selectedTab.title)
        .accessibilityIdentifier("primary-module-menu")
        .sheet(isPresented: $showingModules) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: AppSpacing.tight) {
                        ForEach(Tab.allCases) { moduleRow($0) }
                    }
                    .padding(AppSpacing.normal)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Color.appCanvasBackground)
                .navigationTitle(AppLocalization.string("导航"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            showingModules = false
                        } label: {
                            Label(AppLocalization.string("关闭"), systemImage: "xmark")
                                .labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("primary-module-close")
                    }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func moduleRow(_ tab: Tab) -> some View {
        let selected = selectedTab == tab
        return Button {
            showingModules = false
            select(tab)
        } label: {
            HStack(spacing: AppSpacing.normal) {
                Image(systemName: tab.systemImage)
                    .imageScale(.small)
                    .foregroundStyle(Color.appPrimaryAction)
                Text(tab.title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").imageScale(.small) }
            }
            .font(.body.weight(selected ? .semibold : .regular))
            .padding(.horizontal, AppSpacing.normal)
            .padding(.vertical, AppSpacing.tight)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? Color.appPrimaryAction.opacity(0.14) : Color.appCardBackground,
                        in: RoundedRectangle(cornerRadius: AppCornerRadius.medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("primary-module-option-\(tab.id)")
    }
}

private struct CompactPhoneNavigationHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Isolated observer for subtle tab attention dots so mutations do not re-render RootPhoneTabShell.
private struct CompactTabAttentionDot: View {
    @Environment(DataStore.self) private var store
    @Environment(ProjectStore.self) private var projectStore
    let tab: Tab

    private var showsDot: Bool {
        switch tab {
        case .dashboard:
            let dayContext = projectStore.dayContext
            let hasOverdueTodo = projectStore.siteTodos.contains { !$0.isDone && dayContext.isOverdue(date: $0.dueDate) }
            let hasHealthIssue = (store.latestDataHealthScan?.totalIssues ?? 0) > 0
            return hasOverdueTodo || hasHealthIssue
        case .records:
            let today = projectStore.dayContext.dayStart
            return projectStore.progressTasks.contains { task in
                guard task.clampedCompletion < 1,
                      let due = Formatters.parseDateOrDateTime(task.dueDate) else { return false }
                return due < today
            }
        default:
            return false
        }
    }

    var body: some View {
        if showsDot {
            Circle()
                .fill(Color.appRisk)
                .frame(width: 6, height: 6)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1))
                .offset(x: 4, y: -2)
                .accessibilityHidden(true)
        }
    }
}
