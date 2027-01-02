import SwiftUI

struct DashboardGlobalSearch: View {
    @Environment(\.dashboardFlatSurfaces) private var flatSurfaces
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var text: String
    @Binding var projectID: UUID?
    @Binding var category: RealtimeSearchSuggestion.Category?
    let projects: [Project]
    let selectedProjectName: String?
    let suggestions: [RealtimeSearchSuggestion]
    let isSearching: Bool
    let onSelect: (RealtimeSearchSuggestion) -> Void

    private var currentProjectName: String {
        selectedProjectName ?? AppLocalization.string("全部项目")
    }

    private var currentCategoryName: String {
        category?.displayName ?? AppLocalization.string("全部类型")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            InlineSearchPanel(
                text: $text,
                prompt: AppLocalization.string("搜索项目、票号、报价、图纸或资料"),
                shortPrompt: AppLocalization.string("dashboard.search.shortPrompt"),
                suggestions: suggestions,
                isSearching: isSearching,
                emptyStateText: AppLocalization.string("未找到匹配的业务记录或命令"),
                materialTone: .grouped,
                shadow: flatSurfaces ? .none : .card,
                trailingContent: {
                    searchFilterControls
                },
                onSelectSuggestion: onSelect
            )
            if (sizeClass == .compact || dynamicTypeSize.isAccessibilitySize) && (projectID != nil || category != nil) {
                compactActiveFilterStrip
            }
        }
    }

    @ViewBuilder
    private var searchFilterControls: some View {
        if sizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
            combinedCompactFilterMenu
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.tight * 0.75) {
                    projectFilterMenu
                    categoryFilterMenu
                }
                combinedCompactFilterMenu
            }
        }
    }

    private var projectFilterMenu: some View {
        Menu {
            Button {
                projectID = nil
            } label: {
                HStack {
                    Text(AppLocalization.string("全部项目"))
                    if projectID == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }
            ForEach(projects) { project in
                Button {
                    projectID = project.id
                } label: {
                    HStack {
                        Text(project.name)
                        if projectID == project.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .accessibilityIdentifier("dashboard-search-project-option-\(project.id.uuidString)")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "building.2")
                    .font(.caption2)
                Text(currentProjectName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(projectID != nil ? Color.appPrimarySurface : Color.appSubCardBackground)
            )
            .overlay(
                Capsule()
                    .stroke(projectID != nil ? Color.appPrimaryAction.opacity(0.45) : Color.appEngineeringStroke, lineWidth: 0.75)
            )
            .foregroundStyle(projectID != nil ? Color.appPrimaryAction : Color.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("dashboard-search-project-filter")
    }

    private var categoryFilterMenu: some View {
        Menu {
            Button {
                category = nil
            } label: {
                HStack {
                    Text(AppLocalization.string("全部类型"))
                    if category == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }
            ForEach(RealtimeSearchSuggestion.Category.allCases, id: \.self) { cat in
                Button {
                    category = cat
                } label: {
                    HStack {
                        Text(cat.displayName)
                        if category == cat {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .accessibilityIdentifier("dashboard-search-category-option-\(cat.rawValue)")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "tag")
                    .font(.caption2)
                Text(currentCategoryName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(category != nil ? Color.appPrimarySurface : Color.appSubCardBackground)
            )
            .overlay(
                Capsule()
                    .stroke(category != nil ? Color.appPrimaryAction.opacity(0.45) : Color.appEngineeringStroke, lineWidth: 0.75)
            )
            .foregroundStyle(category != nil ? Color.appPrimaryAction : Color.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("dashboard-search-category-filter")
    }

    private var combinedCompactFilterMenu: some View {
        Menu {
            Menu(String(format: AppLocalization.string("项目: %@"), currentProjectName)) {
                Button(AppLocalization.string("全部项目")) { projectID = nil }
                ForEach(projects) { project in
                    Button(project.name) { projectID = project.id }
                        .accessibilityIdentifier("dashboard-search-project-option-\(project.id.uuidString)")
                }
            }
            .accessibilityIdentifier("dashboard-search-project-submenu")
            Menu(String(format: AppLocalization.string("类型: %@"), currentCategoryName)) {
                Button(AppLocalization.string("全部类型")) { category = nil }
                ForEach(RealtimeSearchSuggestion.Category.allCases, id: \.self) { cat in
                    Button(cat.displayName) { category = cat }
                        .accessibilityIdentifier("dashboard-search-category-option-\(cat.rawValue)")
                }
            }
            .accessibilityIdentifier("dashboard-search-category-submenu")
            if projectID != nil || category != nil {
                Divider()
                Button {
                    projectID = nil
                    category = nil
                } label: {
                    Label(AppLocalization.string("重置筛选"), systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: (projectID != nil || category != nil) ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.body)
                if projectID != nil || category != nil {
                    Circle()
                        .fill(Color.appPrimaryAction)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle((projectID != nil || category != nil) ? Color.appPrimaryAction : Color.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("筛选"))
        .accessibilityValue([currentProjectName, currentCategoryName].joined(separator: " · "))
        .accessibilityIdentifier("dashboard-search-combined-filter")
    }
}

private extension DashboardGlobalSearch {
    var compactActiveFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if projectID != nil {
                    Button {
                        AppHaptics.impact(.light)
                        projectID = nil
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "building.2")
                            Text(currentProjectName).lineLimit(1)
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.appPrimarySurfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if category != nil {
                    Button {
                        AppHaptics.impact(.light)
                        category = nil
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tag")
                            Text(currentCategoryName).lineLimit(1)
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appDoc)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.appDocSurfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    AppHaptics.impact(.light)
                    projectID = nil
                    category = nil
                } label: {
                    Text(AppLocalization.string("重置筛选"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
    }
}
