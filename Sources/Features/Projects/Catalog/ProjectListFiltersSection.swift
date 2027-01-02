import SwiftUI

@MainActor @Observable
final class ProjectListFilters {
    var searchText = ""
    var status: ProjectStatus?
    var sort: ProjectSortOption = .recentUpdate
    var overview: ProjectOverviewFilter?

    init(overview: ProjectOverviewFilter? = nil) {
        self.overview = overview
    }
}

struct ProjectListFiltersSection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var singleRowChipWidth: CGFloat = 80
    @FocusState private var searchFocused: Bool
    @Binding var searchText: String
    @Binding var statusFilter: ProjectStatus?
    @Binding var sortOption: ProjectSortOption
    @Binding var overviewFilter: ProjectOverviewFilter?
    let allowedStatuses: [ProjectStatus]
    let searchSuggestions: [RealtimeSearchSuggestion]
    let resultCount: Int?
    let hasAnyFilterApplied: Bool
    let onSelectSuggestion: (RealtimeSearchSuggestion) -> Void
    let onClearAll: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                InlineSearchField(
                    text: $searchText, prompt: AppLocalization.string("project.search.prompt"),
                    shortPrompt: AppLocalization.string("project.search.shortPrompt")
                ) {
                    if searchFocused { showFiltersButton }
                }
                .focused($searchFocused)
                .onSubmit { searchFocused = false }
                .background(Color.appSubCardBackground, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium))

                if searchFocused && !searchSuggestions.isEmpty {
                    completions
                }
                if let overviewFilter {
                    overviewChip(overviewFilter)
                }
                if !searchFocused { compactToolbar }
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(
                top: AppSpacing.tight, leading: AppSpacing.relaxed,
                bottom: AppSpacing.tight, trailing: AppSpacing.relaxed
            ))
        } header: {
            if searchFocused || !dynamicTypeSize.isAccessibilitySize {
                HStack {
                    if searchFocused, statusFilter != nil {
                        Text(selectedStatusTitle)
                    } else if !dynamicTypeSize.isAccessibilitySize {
                        Text(AppLocalization.string("搜索与筛选"))
                    }
                    Spacer(minLength: 0)
                    countLabel
                }
            }
        }
    }

    @ViewBuilder private var countLabel: some View {
        if let resultCount {
            Text(String(format: AppLocalization.string("共 %lld 个"), Int64(resultCount)))
                .monospacedDigit()
                .accessibilityIdentifier("project-list-result-count")
        }
    }

    private var showFiltersButton: some View {
        let filtered = statusFilter != nil || overviewFilter != nil
        return Button { searchFocused = false } label: {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.title3)
                .foregroundStyle(Color.appPrimaryAction)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("筛选"))
        .accessibilityValue(selectedStatusTitle)
        .accessibilityIdentifier("project-show-filters")
    }

    private var completions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.tight) {
                ForEach(searchSuggestions) { suggestion in
                    Button {
                        searchFocused = false
                        onSelectSuggestion(suggestion)
                    } label: {
                        Label(suggestion.title, systemImage: "arrow.up.left")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.appPrimaryAction)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: 240, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityValue(suggestion.subtitle)
                    .accessibilityIdentifier("search-suggestion-\(suggestion.id)")
                }
            }
        }
    }

    private func overviewChip(_ filter: ProjectOverviewFilter) -> some View {
        HStack(spacing: AppSpacing.tight) {
            Label(String(format: AppLocalization.string("概况：%@"), filter.displayName), systemImage: "scope")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("project-list-overview-filter-\(filter.rawValue)")
            Button { overviewFilter = nil } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLocalization.string("清除筛选"))
            .accessibilityValue(filter.displayName)
            .accessibilityIdentifier("project-list-overview-filter-clear")
        }
        .padding(.leading, AppSpacing.normal)
        .foregroundStyle(Color.appPrimaryAction)
        .background(Color.appPrimaryAction.opacity(0.10), in: RoundedRectangle(cornerRadius: AppCornerRadius.medium))
    }

    private var statusChips: some View {
        let options: [ProjectStatus?] = [nil] + allowedStatuses.map(Optional.some)
        let split = (options.count + 1) / 2
        return ViewThatFits(in: .horizontal) {
            // Reserve space for the checkmark and a full status before choosing one row.
            HStack(spacing: 6) { chips(options[...], minimumWidth: singleRowChipWidth) }
            Grid(horizontalSpacing: 6, verticalSpacing: 0) {
                GridRow { chips(options.prefix(split)) }
                GridRow { chips(options.dropFirst(split)) }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 0) {
                chips(options[...])
            }
        }
    }

    private func chips(_ options: ArraySlice<ProjectStatus?>, minimumWidth: CGFloat? = nil) -> some View {
        ForEach(options, id: \.self) { status in
            FilterChip(title: status?.displayName ?? AppLocalization.string("全部"), isSelected: statusFilter == status) {
                statusFilter = status
            }
            .frame(minWidth: minimumWidth)
            .accessibilityIdentifier("project-status-\(status?.rawValue ?? "all")")
        }
    }

    private var compactToolbar: some View {
        VStack(alignment: .leading, spacing: 2) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: AppSpacing.tight) {
                    countLabel
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Menu {
                        Button(AppLocalization.string("全部")) {
                            statusFilter = nil
                        }
                        ForEach(allowedStatuses, id: \.rawValue) { status in
                            Button(status.displayName) {
                                statusFilter = status
                            }
                        }
                    } label: {
                        accessibilityMenuLabel(
                            title: AppLocalization.string("状态"),
                            value: selectedStatusTitle
                        )
                    }
                    .buttonStyle(ProjectFilterAccessibilityMenuStyle())
                    .accessibilityLabel(AppLocalization.string("状态筛选"))
                    .accessibilityValue(selectedStatusTitle)
                    .accessibilityIdentifier("project-status-filter-menu")
                }
            } else {
                statusChips
            }

            if dynamicTypeSize.isAccessibilitySize {
                Divider()

                Menu {
                    ForEach(ProjectSortOption.allCases, id: \.self) { option in
                        Button(option.displayName) {
                            sortOption = option
                        }
                    }
                } label: {
                    accessibilityMenuLabel(
                        title: AppLocalization.string("排序"),
                        value: sortOption.displayName,
                        systemImage: "arrow.up.arrow.down"
                    )
                }
                .buttonStyle(ProjectFilterAccessibilityMenuStyle())
                .accessibilityLabel(AppLocalization.string("排序"))
                .accessibilityValue(sortOption.displayName)
                .accessibilityIdentifier("project-sort-menu")

                if hasAnyFilterApplied {
                    Button(AppLocalization.string("清除筛选"), action: onClearAll)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, AppSpacing.tight)
                        .accessibilityIdentifier("project-list-clear-all")
                }
            } else {
                HStack(spacing: AppSpacing.tight) {
                    Picker(AppLocalization.string("排序"), selection: $sortOption) {
                        ForEach(ProjectSortOption.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("project-sort-menu")

                    Spacer(minLength: 0)

                    if hasAnyFilterApplied {
                        Button(action: onClearAll) {
                            Text(AppLocalization.string("清除筛选"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.appPrimaryAction)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("project-list-clear-all")
                    }
                }
            }
        }
    }

    private func accessibilityMenuLabel(
        title: String,
        value: String,
        systemImage: String = "chevron.up.chevron.down"
    ) -> some View {
        let name = Text(title).font(.caption).foregroundStyle(.secondary)
        let selection = Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
        return HStack(spacing: AppSpacing.tight) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.compact) {
                    name.fixedSize()
                    Spacer(minLength: 0)
                    selection.fixedSize()
                }
                // The icon and selected value also identify the menu on narrow screens.
                selection
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .lineLimit(nil)
            .frame(maxWidth: .infinity, alignment: .trailing)

            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .imageScale(.small)
                .foregroundStyle(Color.appPrimaryAction)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var selectedStatusTitle: String {
        statusFilter?.displayName ?? AppLocalization.string("全部")
    }
}

private struct ProjectFilterAccessibilityMenuStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, AppSpacing.compact)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

extension ProjectListView {
    // MARK: - 内联搜索与筛选

    func searchFilterSection(_ result: ProjectListSearchResult?, count: Int?) -> some View {
        ProjectListFiltersSection(
            searchText: $filters.searchText,
            statusFilter: $filters.status,
            sortOption: $filters.sort,
            overviewFilter: $filters.overview,
            allowedStatuses: allowedStatuses,
            searchSuggestions: result?.suggestions ?? [],
            resultCount: count,
            hasAnyFilterApplied: hasAnyFilterApplied,
            onSelectSuggestion: applyProjectSuggestion,
            onClearAll: clearAllFilters
        )
    }
}
