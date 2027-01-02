import SwiftUI

struct ProjectWarehouseOverviewView: View {
    @Environment(DataStore.self) private var store
    @State private var searchText = ""
    @State private var showAdd = false
    @State private var importErrorMessage = ""
    @State private var showImportError = false

    private var filteredProjects: [Project] {
        SearchMatcher.filter(
            store.projects,
            keyword: searchText,
            sort: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        )
    }

    var body: some View {
        let stockByProject = Dictionary(store.projects.map { project in
            (project.id, WarehouseStockCalculator.stockLines(for: project.id, movements: store.projectStore.projectWarehouseMovements(for: project.id)))
        }, uniquingKeysWith: { first, _ in first })
        let activeProjectCount = stockByProject.values.filter { !$0.isEmpty }.count
        let totalStockTypes = stockByProject.values.reduce(0) { $0 + $1.count }
        let totalNegativeCount = stockByProject.values.reduce(0) { $0 + $1.filter { $0.quantity.isNegative }.count }
        List {
            Section(AppLocalization.string("汇总")) {
                warehouseSummaryStrip(
                    activeProjects: activeProjectCount,
                    stockTypes: totalStockTypes,
                    negativeItems: totalNegativeCount
                )
            }

            Section(AppLocalization.string("项目仓库")) {
                if filteredProjects.isEmpty {
                    ContentUnavailableView {
                        Label(AppLocalization.string("暂无项目"), systemImage: "shippingbox")
                    } actions: {
                        if !searchText.isEmpty {
                            Button(AppLocalization.string("清空搜索")) { searchText = "" }
                                .buttonStyle(.bordered)
                        }
                    }
                } else {
                    ForEach(filteredProjects) { project in
                        let lines = stockByProject[project.id] ?? []
                        projectRow(
                            project,
                            stockCount: lines.count,
                            negativeCount: lines.filter { $0.quantity.isNegative }.count
                        )
                    }
                }
            }
        }
        .navigationTitle(AppLocalization.string("项目仓库"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: AppLocalization.string("搜索项目"))
        .toolbar {
            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("新增出入库记录"))
            .accessibilityHint(AppLocalization.string("打开出入库表单"))
        }
        .sheet(isPresented: $showAdd) {
            ProjectWarehouseMovementSheet(projects: store.projects, suggestedProjectID: store.currentEntryProjectID) { movement, attachments in
                saveMovement(movement, attachments: attachments)
            }
        }
        .alert(AppLocalization.string("附件导入失败"), isPresented: $showImportError) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(importErrorMessage)
        }
    }

    private func projectRow(_ project: Project, stockCount: Int, negativeCount: Int) -> some View {
        let movementCount = store.projectStore.projectWarehouseMovements(for: project.id).count
        return NavigationLink {
            ProjectWarehouseView(project: project)
        } label: {
            ProjectWarehouseProjectRow(
                project: project,
                stockCount: stockCount,
                movementCount: movementCount,
                negativeCount: negativeCount
            )
        }
    }

    private func warehouseSummaryStrip(activeProjects: Int, stockTypes: Int, negativeItems: Int) -> some View {
        let negativeTint: Color = negativeItems > 0 ? .appRisk : .secondary
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                warehouseMetricTile(title: AppLocalization.string("有库存项目"), value: "\(activeProjects)", tint: .appPrimaryAction)
                warehouseMetricTile(title: AppLocalization.string("库存材料种类"), value: "\(stockTypes)", tint: .appDoc)
                warehouseMetricTile(title: AppLocalization.string("负库存项"), value: "\(negativeItems)", tint: negativeTint, emphasized: negativeItems > 0)
            }

            VStack(spacing: 6) {
                warehouseMetricTile(title: AppLocalization.string("有库存项目"), value: "\(activeProjects)", tint: .appPrimaryAction)
                warehouseMetricTile(title: AppLocalization.string("库存材料种类"), value: "\(stockTypes)", tint: .appDoc)
                warehouseMetricTile(title: AppLocalization.string("负库存项"), value: "\(negativeItems)", tint: negativeTint, emphasized: negativeItems > 0)
            }
        }
        .padding(.vertical, 2)
    }

    private func warehouseMetricTile(
        title: String,
        value: String,
        tint: Color,
        emphasized: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(emphasized ? tint : .secondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(emphasized ? tint.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(emphasized ? tint.opacity(0.35) : Color.appEngineeringStroke.opacity(0.6), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private func saveMovement(_ movement: ProjectWarehouseMovement, attachments: [ProjectWarehouseAttachmentDraft]) {
        var value = movement
        let result = ProjectWarehouseAttachmentImporter.importAttachments(attachments, movement: value, store: store)
        value.linkedDocumentIds = result.documents.map(\.id)
        store.appendProjectDocuments(result.documents)
        store.insertProjectWarehouseMovementAtTop(value)
        store.addWarehouseMaterialIfMissing(value)
        store.scheduleSave()
        showAttachmentFailures(result.failures)
    }

    private func showAttachmentFailures(_ failures: [String]) {
        guard !failures.isEmpty else { return }
        importErrorMessage = String(format: AppLocalization.string("以下附件未能导入：%@"), failures.joined(separator: AppLocalization.string("、")))
        showImportError = true
    }
}

struct ProjectWarehouseView: View {
    @State private var movementPageIndex = 0
    @State private var stockPageIndex = 0
    @Environment(DataStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let project: Project
    @State private var showAdd = false
    @State private var importErrorMessage = ""
    @State private var showImportError = false
    @State private var showDeleteMovementConfirm = false
    @State private var pendingDeleteMovementIds: Set<UUID> = []
    @State private var operationNotice: OperationToastNotice?
    @State private var undoableDeletion = UndoableDeletionCoordinator()

    private var movements: [ProjectWarehouseMovement] {
        store.projectStore.projectWarehouseMovements(for: project.id)
            .sorted { $0.date > $1.date }
    }

    private var stockLines: [WarehouseStockLine] {
        WarehouseStockCalculator.stockLines(
            for: project.id,
            movements: store.projectStore.projectWarehouseMovements(for: project.id)
        )
    }

    private var usesWarehouseSplitLayout: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        Group {
            if usesWarehouseSplitLayout {
                HStack(alignment: .top, spacing: 12) {
                    List {
                        warehouseActionSection
                        stockSummarySection
                    }
                    .frame(minWidth: 300, maxWidth: 360)

                    List {
                        movementFlowSection
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                List {
                    warehouseActionSection
                    stockSummarySection
                    movementFlowSection
                }
            }
        }
        .navigationTitle(AppLocalization.string("仓库"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("新增出入库记录"))
            .accessibilityHint(AppLocalization.string("打开出入库表单"))
        }
        .sheet(isPresented: $showAdd) {
            ProjectWarehouseMovementSheet(projects: [project], fixedProjectId: project.id) { movement, attachments in
                saveMovement(movement, attachments: attachments)
            }
        }
        .alert(AppLocalization.string("附件导入失败"), isPresented: $showImportError) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(importErrorMessage)
        }
        .confirmationDialog(AppLocalization.string("删除出入库流水"), isPresented: $showDeleteMovementConfirm, titleVisibility: .visible) {
            Button(AppLocalization.string("仅删除流水"), role: .destructive) {
                deleteMovements(ids: pendingDeleteMovementIds, deleteAttachments: false)
            }
            Button(AppLocalization.string("同时删除附件"), role: .destructive) {
                deleteMovements(ids: pendingDeleteMovementIds, deleteAttachments: true)
            }
            Button(AppLocalization.string("取消"), role: .cancel) {
                pendingDeleteMovementIds.removeAll()
            }
        } message: {
            Text(
                String(
                    format: AppLocalization.string("将删除 %lld 条出入库流水。可选择保留资料原件，避免误删送货单/照片。"),
                    Int64(pendingDeleteMovementIds.count)
                )
            )
        }
        .onDisappear {
            flushPendingWarehouseDeletionIfNeeded()
        }
        .operationToast(notice: $operationNotice)
    }

    private var warehouseActionSection: some View {
        Section(AppLocalization.string("仓库操作")) {
            Button {
                showAdd = true
            } label: {
                Label(AppLocalization.string("材料出入库"), systemImage: "shippingbox.and.arrow.backward.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.appProminent())
        }
    }

    private var stockSummarySection: some View {
        let lines = stockLines
        let page = RecordPage(lines, index: stockPageIndex)
        return Section(AppLocalization.string("库存汇总")) {
            if lines.isEmpty {
                ContentUnavailableView {
                    Label(AppLocalization.string("暂无库存"), systemImage: "shippingbox")
                } description: {
                    Text(AppLocalization.string("记录材料入库、出库或退料后，这里会自动汇总库存。"))
                } actions: {
                    Button {
                        showAdd = true
                    } label: {
                        Label(AppLocalization.string("材料出入库"), systemImage: "shippingbox.and.arrow.backward.fill")
                    }
                    .buttonStyle(.appProminent())
                }
            } else {
                ForEach(page.items) { line in
                    let quantityText = WarehouseStockCalculator.quantityText(line.quantity)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(line.materialName)
                                .font(.body.weight(.medium))
                            Text([line.specification, line.unit].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(quantityText)
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(line.quantity.isNegative ? .appRisk : Color.appPrimaryAction)
                            if line.quantity.isNegative {
                                Text(AppLocalization.string("负库存"))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color.appRisk)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.appRisk.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(String(format: AppLocalization.string("%@，库存 %@"), line.materialName, quantityText))
                }
                RecordPageControls(index: page.index, count: page.count, selection: $stockPageIndex)
            }
        }
    }

    private var movementFlowSection: some View {
        let currentMovements = movements
        let page = RecordPage(currentMovements, index: movementPageIndex)
        return Section(AppLocalization.string("出入库流水")) {
            if currentMovements.isEmpty {
                ContentUnavailableView(
                    AppLocalization.string("暂无出入库记录"),
                    systemImage: "arrow.left.arrow.right.square",
                    description: Text(AppLocalization.string("添加入库或出库后可追踪库存流向。"))
                )
            } else {
                ForEach(page.items) { movement in
                    NavigationLink {
                        ProjectWarehouseMovementDetailView(
                            movement: movement,
                            documents: linkedDocuments(for: movement)
                        )
                    } label: {
                        WarehouseMovementRow(movement: movement)
                    }
                }
                .onDelete(perform: requestDeleteMovements)
                RecordPageControls(index: page.index, count: page.count, selection: $movementPageIndex)
            }
        }
    }

    private func requestDeleteMovements(_ offsets: IndexSet) {
        let items = RecordPage(movements, index: movementPageIndex).items
        pendingDeleteMovementIds = Set(offsets.compactMap { items.indices.contains($0) ? items[$0].id : nil })
        showDeleteMovementConfirm = !pendingDeleteMovementIds.isEmpty
    }

    private func deleteMovements(ids: Set<UUID>, deleteAttachments: Bool) {
        guard !ids.isEmpty else { return }
        flushPendingWarehouseDeletionIfNeeded()

        guard let deletion = ProjectWarehouseDeletionActions.execute(
            ids: ids,
            deleteAttachments: deleteAttachments,
            store: store
        ) else { return }

        pendingDeleteMovementIds.removeAll()

        let message = deleteAttachments
        ? String(format: AppLocalization.string("已删除 %lld 条出入库流水（含附件）"), Int64(deletion.movements.deletedCount))
        : String(format: AppLocalization.string("已删除 %lld 条出入库流水"), Int64(deletion.movements.deletedCount))
        undoableDeletion.queue(
            notice: $operationNotice,
            message: message,
            commit: {
                deletion.commit(in: store)
            },
            undo: {
                deletion.restore(in: store)
            },
            audit: deletion.movements.audit.map(UndoableDeletionAuditContext.init)
        )
    }

    private func linkedDocuments(for movement: ProjectWarehouseMovement) -> [ProjectDocument] {
        let ids = Set(movement.linkedDocumentIds)
        return store.projectDocuments.filter { ids.contains($0.id) }
    }

    private func saveMovement(_ movement: ProjectWarehouseMovement, attachments: [ProjectWarehouseAttachmentDraft]) {
        var value = movement
        let result = ProjectWarehouseAttachmentImporter.importAttachments(attachments, movement: value, store: store)
        value.linkedDocumentIds = result.documents.map(\.id)
        store.appendProjectDocuments(result.documents)
        store.insertProjectWarehouseMovementAtTop(value)
        store.addWarehouseMaterialIfMissing(value)
        store.scheduleSave()
        showAttachmentFailures(result.failures)
    }

    private func showAttachmentFailures(_ failures: [String]) {
        guard !failures.isEmpty else { return }
        importErrorMessage = String(format: AppLocalization.string("以下附件未能导入：%@"), failures.joined(separator: AppLocalization.string("、")))
        showImportError = true
    }

    private func flushPendingWarehouseDeletionIfNeeded() {
        undoableDeletion.flushPendingCommit()
    }
}
