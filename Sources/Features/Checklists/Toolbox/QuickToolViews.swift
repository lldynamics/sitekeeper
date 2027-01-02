import SwiftUI

struct QuickToolCategoryListView: View {
    @State private var query = ""
    @State private var selectedSection: String?
    private let sectionOrder = ["电气", "土建", "通用"]
    @AppStorage(UserPreferenceKeys.favoriteCalculators) private var favoriteRaw = ""
    @AppStorage(UserPreferenceKeys.recentQuickTools) private var recentRaw = ""

    private var allTools: [QuickToolItem] {
        CalculatorDestination.allCases.map(QuickToolItem.init)
    }

    private var favoriteTitles: [String] {
        favoriteRaw.split(separator: ",").map(String.init)
    }

    private var recentTitles: [String] {
        recentRaw.split(separator: "\n").map(String.init)
    }

    private var favoriteTools: [QuickToolItem] {
        orderedTools(matching: favoriteTitles)
    }

    private var recentTools: [QuickToolItem] {
        orderedTools(matching: recentTitles).filter { tool in
            !favoriteTitles.contains(tool.title)
        }
    }

    private var availableSections: [String] {
        sectionOrder.filter { section in
            allTools.contains { $0.section == section }
        }
    }

    private var displayedSections: [String] {
        if let selectedSection, availableSections.contains(selectedSection) {
            return [selectedSection]
        }
        return availableSections
    }

    var body: some View {
        List {
            if !ToolSearch.normalized(query).isEmpty {
                let matches = ToolSearch.calculators(query)
                if matches.isEmpty {
                    ContentUnavailableView(AppLocalization.string("没有匹配工具"), systemImage: "magnifyingglass")
                }
                ForEach(matches) { tool in
                    QuickToolNavigationRow(tool: tool, color: quickToolColor(for: tool.section))
                }
            } else {
                defaultSections
            }
        }
        .navigationTitle(AppLocalization.string("toolbox.catalog.calculators.title"))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: AppLocalization.string("搜索计算工具、关键词或拼音"))
    }

    @ViewBuilder
    private var defaultSections: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.tight) {
                    sectionFilterChip(title: AppLocalization.string("全部"), section: nil)
                    ForEach(availableSections, id: \.self) { section in
                        sectionFilterChip(title: localizedQuickToolSectionName(section), section: section)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(AppLocalization.string("选择专业"))
        }

        if selectedSection == nil && !favoriteTools.isEmpty {
            Section(AppLocalization.string("常用工具")) {
                ForEach(favoriteTools) { tool in
                    QuickToolNavigationRow(tool: tool, color: quickToolColor(for: tool.section))
                }
            }
        }

        if selectedSection == nil && !recentTools.isEmpty {
            Section(AppLocalization.string("最近使用")) {
                ForEach(recentTools.prefix(5)) { tool in
                    QuickToolNavigationRow(tool: tool, color: quickToolColor(for: tool.section))
                }
            }
        }

        ForEach(displayedSections, id: \.self) { section in
            let tools = allTools.filter { $0.section == section }
            Section(localizedQuickToolSectionName(section)) {
                ForEach(tools) { tool in
                    QuickToolNavigationRow(tool: tool, color: quickToolColor(for: section))
                }
            }
        }
    }

    private func sectionFilterChip(title: String, section: String?) -> some View {
        let isSelected = selectedSection == section
        return Button {
            selectedSection = section
        } label: {
            HStack(spacing: 4) {
                if let section {
                    Image(systemName: quickToolIcon(for: section))
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground, in: Capsule())
            .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func orderedTools(matching titles: [String]) -> [QuickToolItem] {
        titles.compactMap { title in
            allTools.first { $0.title == title }
        }
    }
}

private struct QuickToolNavigationRow: View {
    let tool: QuickToolItem
    let color: Color
    @AppStorage(UserPreferenceKeys.favoriteCalculators) private var favoriteRaw = ""
    @AppStorage(UserPreferenceKeys.recentQuickTools) private var recentRaw = ""

    private var isFavorite: Bool {
        favoriteTitles.contains(tool.title)
    }

    private var favoriteTitles: [String] {
        favoriteRaw.split(separator: ",").map(String.init)
    }

    var body: some View {
        NavigationLink {
            tool.destination.destination
                .onAppear { rememberRecentTool() }
        } label: {
            ToolRow(
                icon: isFavorite ? "star.fill" : tool.icon,
                title: tool.localizedTitle,
                desc: tool.localizedDescription,
                color: isFavorite ? .appWarning : color
            )
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                toggleFavorite()
            } label: {
                Label(
                    isFavorite ? AppLocalization.string("取消常用") : AppLocalization.string("设为常用"),
                    systemImage: isFavorite ? "star.slash" : "star.fill"
                )
            }
            .tint(isFavorite ? .appMuted : .appWarning)
        }
    }

    private func toggleFavorite() {
        var titles = favoriteTitles
        if let index = titles.firstIndex(of: tool.title) {
            titles.remove(at: index)
        } else {
            titles.insert(tool.title, at: 0)
        }
        favoriteRaw = titles.joined(separator: ",")
    }

    private func rememberRecentTool() {
        recentRaw = ToolSearch.recent(recentRaw, adding: tool.title)
    }
}

struct QuickToolItem: Identifiable {
    let icon: String
    let title: String
    let desc: String
    let section: String
    let destination: CalculatorDestination

    var id: String { title }

    // Keep persistent identifiers independent of the current display language.
    var localizedTitle: String { calculatorLoc(title) }
    var localizedDescription: String { calculatorLoc(desc) }

    init(_ def: CalculatorDestination) {
        icon = def.icon
        title = def.title
        desc = def.desc
        section = def.section
        destination = def
    }
}

extension QuickToolItem: Searchable {
    var searchableFields: [String] {
        [title, desc, localizedTitle, localizedDescription]
    }
}

private func quickToolIcon(for section: String) -> String {
    switch section {
    case "电气":
        return "bolt.fill"
    case "土建":
        return "cube.fill"
    default:
        return "arrow.left.arrow.right"
    }
}

private func quickToolColor(for section: String) -> Color {
    switch section {
    case "电气":
        return .appCalculations
    case "土建":
        return .appInventory
    default:
        return .appDoc
    }
}

private func localizedQuickToolSectionName(_ section: String) -> String {
    switch section {
    case "电气":
        return AppLocalization.string("电气")
    case "土建":
        return AppLocalization.string("土建")
    case "通用":
        return AppLocalization.string("通用")
    default:
        return section
    }
}
