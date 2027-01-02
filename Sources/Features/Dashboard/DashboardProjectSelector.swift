import SwiftUI

struct DashboardProjectSelector: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dashboardFlatSurfaces) private var flatSurfaces
    let activeProjectCount: Int
    let rows: [DashboardProjectRow]
    let hiddenProjectCount: Int
    let selectedProjectID: UUID?
    @Binding var selectedProjectIdRaw: String
    let onShowPicker: () -> Void

    @ViewBuilder
    var body: some View {
        if activeProjectCount == 0 {
            emptyCurrentProjectSelector
        } else {
            focusedProjectScrollerShell
        }
    }

    private var emptyCurrentProjectSelector: some View {
        NavigationLink { ProjectListView() } label: {
            emptyCurrentProjectSelectorLabel
        }
        .buttonStyle(.plain)
        .padding(activeProjectCount == 1 ? AppSpacing.tight : AppSpacing.normal)
        .background {
            AppSurface(
                tone: .grouped,
                cornerRadius: AppCornerRadius.card,
                shadow: flatSurfaces ? .none : .card,
                stroke: AppSurfaceDefaults.stroke,
                strokeWidth: AppSurfaceDefaults.strokeWidth
            ) {
                Color.clear
            }
        }
        .accessibilityIdentifier("dashboard-empty-active-projects")
    }

    @ViewBuilder
    private var emptyCurrentProjectSelectorLabel: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                Label(AppLocalization.string("暂无进行中工程"), systemImage: "building.2")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(AppLocalization.string("去添加"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
            }
        } else {
            HStack(spacing: AppSpacing.tight) {
                Label(AppLocalization.string("暂无进行中工程"), systemImage: "building.2")
                Spacer()
                Text(AppLocalization.string("去添加"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
            }
        }
    }

    private var focusedProjectScrollerShell: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if activeProjectCount == 1, let row = rows.first {
                dashboardProjectButton(row)
            } else {
                projectPickerButton
                if showsPair {
                    HStack(spacing: AppSpacing.tight) {
                        ForEach(rows) { row in
                            dashboardProjectButton(row)
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    projectChips
                }
            }
        }
        .padding(activeProjectCount == 1 ? AppSpacing.tight : AppSpacing.normal)
        .background {
            AppSurface(
                tone: .grouped,
                cornerRadius: AppCornerRadius.card,
                shadow: flatSurfaces ? .none : .card,
                stroke: AppSurfaceDefaults.stroke,
                strokeWidth: AppSurfaceDefaults.strokeWidth
            ) {
                Color.clear
            }
        }
    }

    private var showsPair: Bool {
        activeProjectCount == 2 && !dynamicTypeSize.isAccessibilitySize
    }

    private var projectPickerButton: some View {
        let count = String(format: AppLocalization.string("共 %lld 个"), Int64(activeProjectCount))
        let selected = rows.first { $0.id == selectedProjectID }?.project.name
        let title = selected.map { String(format: AppLocalization.string("dashboard.selected"), $0) }
            ?? AppLocalization.string("进行中的工程")
        return Button(action: onShowPicker) {
            HStack(spacing: AppSpacing.tight) {
                Label(title, systemImage: "scope")
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(count)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalization.string("选择当前工程"))
        .accessibilityValue([title, count].joined(separator: " · "))
        .accessibilityIdentifier("dashboard-project-picker")
    }

    private var projectChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.tight) {
                    ForEach(rows) { row in
                        dashboardProjectButton(row)
                            .containerRelativeFrame(dynamicTypeSize.isAccessibilitySize ? .horizontal : [])
                            .id(row.id)
                    }
                    if hiddenProjectCount > 0 {
                        Button(action: onShowPicker) {
                            DashboardProjectChip(
                                title: String(format: AppLocalization.string("更多 %lld"), Int64(hiddenProjectCount)),
                                subtitle: AppLocalization.string("查看全部"),
                                isSelected: false,
                                color: .appDoc,
                                fillsRow: dynamicTypeSize.isAccessibilitySize
                            )
                        }
                        .buttonStyle(.plain)
                        .containerRelativeFrame(dynamicTypeSize.isAccessibilitySize ? .horizontal : [])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .onChange(of: selectedProjectID, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: .leading) }
            }
        }
    }

    private func dashboardProjectButton(_ row: DashboardProjectRow) -> some View {
        let project = row.project
        let isSelected = selectedProjectID == project.id
        return HStack(spacing: 0) {
            Button {
                selectedProjectIdRaw = project.id.uuidString
                AppHaptics.impact()
            } label: {
                DashboardProjectChip(
                    title: project.name,
                    subtitle: row.subtitle,
                    isSelected: isSelected,
                    color: row.color,
                    embeddedInUnifiedCard: true,
                    fillsRow: activeProjectCount == 1 || showsPair || dynamicTypeSize.isAccessibilitySize,
                    isPaired: showsPair
                )
            }
            .accessibilityHint(AppLocalization.string("设为当前工程"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("dashboard-select-\(project.id.uuidString)")

            Rectangle()
                .fill(isSelected ? Color.appOnPrimaryAction.opacity(0.28) : Color.appEngineeringStroke)
                .frame(width: 1)
                .padding(.vertical, 10)
                .accessibilityHidden(true)

            NavigationLink {
                ProjectDetailView(projectId: project.id)
            } label: {
                Image(systemName: "chevron.forward")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.appPrimaryAction)
                    .frame(minWidth: 44, minHeight: 44, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(AppLocalization.string("项目详情")) · \(project.name)")
            .accessibilityIdentifier("dashboard-detail-\(project.id.uuidString)")
        }
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
        )
        .buttonStyle(.plain)
        .contextMenu {
            dashboardProjectMenu(project)
        }
    }

    @ViewBuilder
    private func dashboardProjectMenu(_ project: Project) -> some View {
        Button {
            selectedProjectIdRaw = project.id.uuidString
        } label: {
            Label(AppLocalization.string("设为当前工程"), systemImage: "pin.fill")
        }
        NavigationLink {
            DailyLogView(initialProjectId: project.id, autoOpenComposer: true)
        } label: {
            Label(AppLocalization.string("写日志"), systemImage: "book.pages.fill")
        }
        NavigationLink {
            SiteTodoView(initialProjectId: project.id, autoOpenComposer: true)
        } label: {
            Label(AppLocalization.string("加待办"), systemImage: "checklist")
        }
        NavigationLink {
            ProjectDetailView(projectId: project.id, autoOpenFinancialAdd: true)
        } label: {
            Label(AppLocalization.string("记账"), systemImage: AppSymbol.receiptFilled)
        }
        NavigationLink {
            ProjectDetailView(projectId: project.id, autoOpenDocumentScanSetup: true)
        } label: {
            Label(AppLocalization.string("加资料"), systemImage: "doc.badge.plus")
        }
        NavigationLink {
            ProjectDetailView(projectId: project.id, initialMode: .assets)
        } label: {
            Label(AppLocalization.string("联系人/资料"), systemImage: "person.crop.rectangle.stack")
        }
    }
}

struct DashboardProjectPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let rows: [DashboardProjectRow]
    let selectedProjectId: UUID?
    let onSelect: (UUID?) -> Void
    @State private var searchText = ""

    private var filteredRows: [DashboardProjectRow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter {
            $0.project.name.localizedStandardContains(query)
            || $0.project.location.localizedStandardContains(query)
            || $0.subtitle.localizedStandardContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            let results = filteredRows
            List {
                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { onSelect(nil) } label: {
                        Label(AppLocalization.string("全部项目"),
                              systemImage: selectedProjectId == nil ? "checkmark.circle.fill" : "square.grid.2x2")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selectedProjectId == nil ? .isSelected : [])
                    .accessibilityIdentifier("dashboard-project-picker-all")
                }
                Section(AppLocalization.string("今日关注工程")) {
                    if results.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    }
                    ForEach(results) { row in
                        Button {
                            onSelect(row.project.id)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selectedProjectId == row.project.id ? "checkmark.circle.fill" : "building.2")
                                    .foregroundStyle(selectedProjectId == row.project.id ? row.color : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.project.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    HStack(spacing: 8) {
                                        Text(row.subtitle)
                                            .foregroundStyle(row.color)
                                        if !row.project.location.isEmpty {
                                            Text(row.project.location)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selectedProjectId == row.id ? .isSelected : [])
                        .accessibilityIdentifier("dashboard-project-picker-\(row.id.uuidString)")
                    }
                }
            }
            .searchable(text: $searchText, prompt: AppLocalization.string("搜索工程"))
            .navigationTitle(AppLocalization.string("选择当前工程"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
