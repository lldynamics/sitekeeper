import SwiftUI

extension ProjectFileBrowserView {
    var filteredProjects: [Project] {
        let result = searchMatchedProjects
        guard healthFilter != .all else { return result }
        return result.filter { projectMatchesHealthFilter($0) }
    }

    var visibleDeliveryInspections: [ProjectDocumentDeliveryInspection] {
        let projectIDs = Set(searchMatchedProjects.map(\.id))
        return (preparedFiles?.inspections ?? []).filter { projectIDs.contains($0.project.id) }
    }

    var usesThreeColumnLayout: Bool {
        horizontalSizeClass == .regular
    }

    var selectedProject: Project? {
        guard let selectedProjectId else { return nil }
        return projectStore.projects.first { $0.id == selectedProjectId }
    }

    var splitCategoryItems: [ProjectFileItem] {
        guard let selectedProjectId else { return [] }
        return preparedFiles?.items(for: selectedProjectId, category: selectedCategory, health: healthFilter) ?? []
    }

    var selectedSplitItem: ProjectFileItem? {
        guard let selectedSplitItemId else { return nil }
        return splitCategoryItems.first { $0.id == selectedSplitItemId }
    }

    @ViewBuilder
    func deliveryInspectionSection(isSplitNavigation: Bool) -> some View {
        let inspections = visibleDeliveryInspections
        ProjectFileDeliveryInspectionSection(
            inspections: inspections,
            isSplitNavigation: isSplitNavigation,
            onSelectIssue: { inspection, issue in
                selectDeliveryInspection(inspection, issue: issue)
            },
            onExport: { format in
                exportDeliveryInspections(inspections, format: format)
            },
            destination: { inspection, issue in
                deliveryDestination(for: inspection, issue: issue)
            }
        )
    }

    var compactBrowserLayout: some View {
        List {
            searchPanelSection(collapseOnSelection: false)
            deliveryInspectionSection(isSplitNavigation: false)

            ProjectFileHealthFilterSection(selection: $healthFilter)

            if !normalizedQuery.isEmpty {
                Section(AppLocalization.string("文件搜索结果")) {
                    if isSearchingFiles || isBuildingFileIndex || normalizedQuery != normalizedDebouncedQuery {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(AppLocalization.string("正在搜索文件…"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if displayedFileSearchResults.isEmpty {
                        Text(AppLocalization.string("未找到匹配文件，请尝试不同关键词。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        let results = displayedFileSearchResults
                        ForEach(results.prefix(searchPage.limit)) { result in
                            VStack(alignment: .leading, spacing: 6) {
                                ProjectFileItemRow(item: result.item) {
                                    previewIdentity = result.item.drawingIdentity
                                    previewURL = result.item.url
                                }
                                HStack(spacing: 6) {
                                    Image(systemName: "building.2")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(result.project.name)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    if !result.project.location.isEmpty {
                                        Text("· \(result.project.location)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        loadMoreResults(total: results.count)
                    }
                }

                if !displayedFileSearchResults.isEmpty {
                    Section(AppLocalization.string("建议下一步")) {
                        ProjectFileMicroGuideRow(
                            icon: "sparkle.magnifyingglass",
                            color: .appDoc,
                            title: AppLocalization.string("已命中文件，可直接预览"),
                            detail: AppLocalization.string("点条目可查看，点右侧菜单可分享或打开。")
                        )

                        if missingResultCount > 0 {
                            ProjectFileMicroGuideRow(
                                icon: "exclamationmark.triangle.fill",
                                color: .appRisk,
                                title: String(
                                    format: AppLocalization.string("发现 %lld 个缺失文件"),
                                    Int64(missingResultCount)
                                ),
                                detail: AppLocalization.string("建议回到项目详情重新导入图纸或资料，避免交付时缺件。")
                            )
                            NavigationLink {
                                ProjectListView(initialOverviewFilter: .active)
                            } label: {
                                Label(AppLocalization.string("去项目列表排查"), systemImage: "arrow.right.circle.fill")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            if filteredProjects.isEmpty {
                if normalizedQuery.isEmpty {
                    Section(AppLocalization.string("建议下一步")) {
                        ContentUnavailableView(
                            AppLocalization.string("暂无项目资料"),
                            systemImage: "folder",
                            description: Text(AppLocalization.string("先新建项目并补充日志、图纸、票据或随手记附件，这里会自动聚合显示。"))
                        )
                        NavigationLink {
                            ProjectListView(autoOpenComposerToken: 1)
                        } label: {
                            Label(AppLocalization.string("去新建项目"), systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.appProminent())
                    }
                } else {
                    Section(AppLocalization.string("建议下一步")) {
                        ContentUnavailableView(
                            AppLocalization.string("未找到匹配项目"),
                            systemImage: "magnifyingglass",
                            description: Text(
                                displayedFileSearchResults.isEmpty
                                    ? AppLocalization.string("请尝试其他关键词。")
                                    : AppLocalization.string("未匹配到项目名，可直接使用上方文件结果。")
                            )
                        )
                        Button {
                            searchText = ""
                        } label: {
                            Label(AppLocalization.string("清除关键词"), systemImage: "arrow.uturn.backward.circle")
                        }
                    }
                }
            } else {
                Section(AppLocalization.string("项目")) {
                    ForEach(filteredProjects) { project in
                        let summary = ProjectFileSummary(projectId: project.id, projectStore: projectStore)
                        NavigationLink {
                            ProjectFileCategoryView(project: project, initialHealthFilter: healthFilter)
                        } label: {
                            ProjectFileProjectRow(project: project, summary: summary, isSelected: false)
                        }
                    }
                }
            }
        }
        .navigationTitle(AppLocalization.string("项目资料"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func selectFile(_ item: ProjectFileItem, collapseColumns: Bool) {
        selectedSplitItemId = item.id
        // The browser can occupy only the detail pane of the project workspace.
        // Close overlaid columns when they would obscure the selected file.
        if collapseColumns {
            AppKeyboard.dismiss()
            browserColumns = .detailOnly
        }
    }

    func splitBrowserLayout(collapseOnSelection: Bool) -> some View {
        NavigationSplitView(columnVisibility: $browserColumns) {
            projectsColumn(collapseOnSelection: collapseOnSelection)
        } content: {
            filesColumn(collapseOnSelection: collapseOnSelection)
        } detail: {
            ProjectFileBrowserDetailPanel(item: selectedSplitItem) { url in
                previewIdentity = selectedSplitItem?.drawingIdentity
                previewURL = url
            }
            .navigationTitle(AppLocalization.string("文件预览"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func projectsColumn(collapseOnSelection: Bool) -> some View {
        List {
            searchPanelSection(collapseOnSelection: collapseOnSelection)
            deliveryInspectionSection(isSplitNavigation: true)

            ProjectFileHealthFilterSection(selection: $healthFilter)

            splitSearchResults(collapseOnSelection: collapseOnSelection)

            Section(AppLocalization.string("全部项目")) {
                if filteredProjects.isEmpty {
                    Text(normalizedQuery.isEmpty ? AppLocalization.string("暂无项目") : AppLocalization.string("未找到匹配项目"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredProjects) { project in
                        let summary = ProjectFileSummary(projectId: project.id, projectStore: projectStore)
                        let isSelected = selectedProjectId == project.id
                        Button {
                            selectedProjectId = project.id
                            syncSplitSelectionIfNeeded()
                        } label: {
                            ProjectFileProjectRow(project: project, summary: summary, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .navigationTitle(AppLocalization.string("项目资料"))
    }

    private func filesColumn(collapseOnSelection: Bool) -> some View {
        List {
            if let selectedProject {
                Section {
                    VStack(alignment: .leading, spacing: AppSpacing.tight) {
                        Text(selectedProject.name)
                            .font(.headline)
                        if !selectedProject.location.isEmpty {
                            Text(selectedProject.location)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                splitCategorySection(for: selectedProject)

                Section(selectedCategory.title) {
                    if splitCategoryItems.isEmpty {
                        Text(preparedFiles == nil ? AppLocalization.string("正在搜索文件…") : AppLocalization.string("当前分类暂无文件"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(splitCategoryItems) { item in
                            Button {
                                selectFile(item, collapseColumns: collapseOnSelection)
                            } label: {
                                ProjectFileSplitItemRow(item: item, isSelected: selectedSplitItemId == item.id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    AppLocalization.string("请选择项目"),
                    systemImage: "building.2.crop.circle",
                    description: Text(AppLocalization.string("左侧是项目列表；选择后查看该项目资料。"))
                )
            }
        }
        .navigationTitle(selectedProject?.name ?? AppLocalization.string("文件分类"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func loadMoreResults(total: Int) -> some View {
        if total > searchPage.limit {
            Button(AppLocalization.string("加载更多文件")) { searchPage.showMore(total: total) }
                .accessibilityIdentifier("project-file-results-more")
        }
    }

    @ViewBuilder
    private func splitSearchResults(collapseOnSelection: Bool) -> some View {
        if !normalizedQuery.isEmpty {
            Section(AppLocalization.string("文件搜索结果")) {
                if isSearchingFiles || isBuildingFileIndex || normalizedQuery != normalizedDebouncedQuery {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(AppLocalization.string("正在搜索文件…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if displayedFileSearchResults.isEmpty {
                    Text(AppLocalization.string("未找到匹配文件，请尝试不同关键词。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    let results = displayedFileSearchResults
                    ForEach(results.prefix(searchPage.limit)) { result in
                        Button {
                            selectedProjectId = result.project.id
                            selectedCategory = result.item.category
                            selectFile(result.item, collapseColumns: collapseOnSelection)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.item.title)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(result.project.name)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .appListSecondaryTextLayout(lines: 1)
                                Text(result.item.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .appListSecondaryTextLayout()
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("project-file-result-\(result.item.id)")
                    }
                    loadMoreResults(total: results.count)
                }
            }
        }
    }

    private func splitCategorySection(for selectedProject: Project) -> some View {
        Section(AppLocalization.string("文件分类")) {
            ForEach(ProjectFileCategory.allCases, id: \.self) { category in
                let count = ProjectFileSummary(projectId: selectedProject.id, projectStore: projectStore).count(for: category)
                Button {
                    selectedCategory = category
                    syncSplitSelectionIfNeeded()
                } label: {
                    HStack(spacing: AppSpacing.normal) {
                        Image(systemName: category.systemImage)
                            .foregroundStyle(category.tint)
                            .frame(width: categoryIconWidth)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.title)
                            Text(category.description)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .appListSecondaryTextLayout()
                        }
                        Spacer()
                        Text("\(count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(count > 0 ? category.tint : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(selectedCategory == category ? category.tint.opacity(0.12) : Color.clear)
            }
        }
    }

    private func searchPanelSection(collapseOnSelection: Bool) -> some View {
        Section(AppLocalization.string("快速查找")) {
            InlineSearchPanel(
                text: $searchText,
                prompt: AppLocalization.string("搜索项目或资料文件"),
                suggestions: fileBrowserSearchSuggestions,
                emptyStateText: AppLocalization.string("未找到匹配项目或资料文件")
            ) { suggestion in
                if suggestion.id.hasPrefix("file-"),
                   let result = displayedFileSearchResults.first(where: { "file-\($0.id)" == suggestion.id }) {
                    selectedProjectId = result.project.id
                    selectedCategory = result.item.category
                    selectFile(result.item, collapseColumns: collapseOnSelection)
                    previewIdentity = result.item.drawingIdentity
                    previewURL = result.item.exists && (result.item.category != .drawings || !ProjectDetailDrawingHelper.requiresExternalViewer(result.item.fileType))
                        ? result.item.url
                        : nil
                    syncSplitSelectionIfNeeded()
                    return
                }

                selectedProjectId = suggestion.entityId
                selectedSplitItemId = nil
                syncSplitSelectionIfNeeded()
            }
        }
    }
}
