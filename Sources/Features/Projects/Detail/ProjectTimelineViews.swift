import SwiftUI

struct ProjectTimelineView: View {
    let items: [ProjectTimelineItem]
    var onSelect: ((ProjectTimelineItem) -> Void)?

    var body: some View {
        ForEach(items) { item in
            if let onSelect {
                Button {
                    onSelect(item)
                } label: {
                    row(item, showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(format: AppLocalization.string("打开%@"), item.targetMode.displayName))
            } else {
                row(item, showsChevron: false)
            }
        }
    }

    private func row(_ item: ProjectTimelineItem, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.systemImage)
                .foregroundStyle(item.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.type)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.tint)
                    Text(item.date.isEmpty ? AppLocalization.string("未填写日期") : Formatters.displayDateText(item.date))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if !item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .padding(.vertical, 4)
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
        }
        .contentShape(Rectangle())
    }
}

struct ProjectTimelineSectionView: View {
    let items: [ProjectTimelineItem]
    let showsFilters: Bool
    let previewLimit: Int?
    var onSelect: ((ProjectTimelineItem) -> Void)?
    @State private var typeFilter = ProjectTimelineTypeFilter.all
    @State private var rangeFilter: ProjectTimelineRangeFilter = .all
    @State private var showsAllItems = false

    init(
        items: [ProjectTimelineItem],
        showsFilters: Bool = true,
        previewLimit: Int? = nil,
        onSelect: ((ProjectTimelineItem) -> Void)? = nil
    ) {
        self.items = items
        self.showsFilters = showsFilters
        self.previewLimit = previewLimit
        self.onSelect = onSelect
    }

    private var typeOptions: [String] {
        [ProjectTimelineTypeFilter.all] + Array(Set(items.map(\.type))).sorted()
    }

    private var filteredItems: [ProjectTimelineItem] {
        items.filter { item in
            let typeMatches = typeFilter == ProjectTimelineTypeFilter.all || item.type == typeFilter
            return typeMatches && rangeFilter.matches(item)
        }
    }

    private var visibleItems: [ProjectTimelineItem] {
        guard let previewLimit, previewLimit > 0, !showsAllItems else {
            return filteredItems
        }
        return Array(filteredItems.prefix(previewLimit))
    }

    private var canToggleExpand: Bool {
        guard let previewLimit, previewLimit > 0 else { return false }
        return filteredItems.count > previewLimit
    }

    var body: some View {
        Group {
            if showsFilters {
                ProjectDetailAnchoredSection(AppLocalization.string("时间线筛选"), anchor: .timeline) {
                    Picker(AppLocalization.string("类型"), selection: $typeFilter) {
                        ForEach(typeOptions, id: \.self) { type in
                            Text(type).tag(type)
                        }
                    }

                    Picker(AppLocalization.string("时间"), selection: $rangeFilter) {
                        ForEach(ProjectTimelineRangeFilter.allCases, id: \.self) { range in
                            Text(range.displayName).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section(String(format: AppLocalization.string("项目时间线 (%lld)"), Int64(filteredItems.count))) {
                if items.isEmpty {
                    ContentUnavailableView(
                        AppLocalization.string("还没有项目动态"),
                        systemImage: "timeline.selection",
                        description: Text(AppLocalization.string("写日志、导入资料、记账或更新进度后，会自动汇总到这里。"))
                    )
                } else if filteredItems.isEmpty {
                    ContentUnavailableView(
                        AppLocalization.string("没有匹配动态"),
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text(AppLocalization.string("调整类型或时间筛选后再查看。"))
                    )
                } else {
                    ProjectTimelineView(items: visibleItems, onSelect: onSelect)
                    if canToggleExpand {
                        Button {
                            showsAllItems.toggle()
                        } label: {
                            Label(
                                showsAllItems ? AppLocalization.string("收起时间线") : AppLocalization.string("查看全部时间线"),
                                systemImage: showsAllItems ? "chevron.up.circle" : "chevron.down.circle"
                            )
                            .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.appPrimaryAction)
                    }
                }
            }
        }
        .onChange(of: typeFilter) { _, _ in
            showsAllItems = false
        }
        .onChange(of: rangeFilter) { _, _ in
            showsAllItems = false
        }
    }
}

private enum ProjectTimelineTypeFilter {
    static var all: String { AppLocalization.string("全部") }
}

private enum ProjectTimelineRangeFilter: String, CaseIterable {
    case all
    case sevenDays
    case thirtyDays

    var displayName: String {
        switch self {
        case .all: AppLocalization.string("全部")
        case .sevenDays: AppLocalization.string("7天")
        case .thirtyDays: AppLocalization.string("30天")
        }
    }

    func matches(_ item: ProjectTimelineItem) -> Bool {
        guard self != .all else { return true }
        guard let date = Formatters.parseDateOrDateTime(item.date) else { return false }
        let days: Int = self == .sevenDays ? 7 : 30
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        return date >= Calendar.current.startOfDay(for: start)
    }
}
