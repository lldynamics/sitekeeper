import SwiftUI
import UIKit

struct SiteTodoView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let initialProjectId: UUID?
    let autoOpenComposer: Bool
    let focusedTodoId: UUID?
    let initialBeforePhotoData: Data?
    let initialAfterPhotoData: Data?

    @State private var searchText = ""
    @State private var projectFilter: UUID?
    @State private var statusFilter: TodoFilter = .open
    @State private var showAdd = false
    @State private var editingTodo: SiteTodo?
    @State private var didAutoOpenComposer = false
    @State private var didOpenFocusedTodo = false
    @State private var hasConsumedInitialPhotos = false
    @State private var operationNotice: OperationToastNotice?
    @State private var undoableDeletion = UndoableDeletionCoordinator()
    @State private var preferredColumn: NavigationSplitViewColumn = .detail

    init(
        initialProjectId: UUID? = nil,
        autoOpenComposer: Bool = false,
        focusedTodoId: UUID? = nil,
        initialBeforePhotoData: Data? = nil,
        initialAfterPhotoData: Data? = nil
    ) {
        self.initialProjectId = initialProjectId
        self.autoOpenComposer = autoOpenComposer
        self.focusedTodoId = focusedTodoId
        self.initialBeforePhotoData = initialBeforePhotoData
        self.initialAfterPhotoData = initialAfterPhotoData
        _projectFilter = State(initialValue: initialProjectId)
    }

    private var filteredTodos: [SiteTodo] {
        let dayContext = store.projectStore.dayContext
        let scopedTodos = store.siteTodos.filter { todo in
            if let projectFilter, todo.projectId != projectFilter { return false }
            if !statusFilter.matches(todo, dayContext: dayContext) { return false }
            return true
        }
        return SearchMatcher.filter(
            scopedTodos,
            keyword: searchText,
            extraFields: { todo in
                [todo.priority.displayName, todo.issueType.displayName, projectName(todo.projectId)] + methodTitles(for: todo.linkedConstructionMethodIDs)
            }
        )
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone && rhs.isDone }
                let lhsOverdue = !lhs.isDone && dayContext.isOverdue(date: lhs.dueDate)
                let rhsOverdue = !rhs.isDone && dayContext.isOverdue(date: rhs.dueDate)
                if lhsOverdue != rhsOverdue { return lhsOverdue && !rhsOverdue }
                return lhs.dueDate < rhs.dueDate
            }
    }

    private var usesSidebarLayout: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredColumn) {
            filterSidebar
        } detail: {
            todoListContent
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle(AppLocalization.string("现场待办"))
        .searchable(text: $searchText, prompt: AppLocalization.string("搜索事项、负责人、备注"))
        .toolbar {
            // A regular-width split view can still hide its filter column.
            Button { showAdd = true } label: { Image(systemName: "plus").visibleIconStyle() }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("新建待办"))
                .accessibilityIdentifier("todo-add")
        }
        .sheet(isPresented: $showAdd, onDismiss: {
            // The sheet either saved a draft or explicitly discarded the seed.
            hasConsumedInitialPhotos = true
        }) {
            SiteTodoEditSheet(
                todo: nil,
                projects: store.projects,
                constructionMethods: store.constructionMethods,
                initialProjectId: projectFilter ?? initialProjectId ?? (hasConsumedInitialPhotos || initialBeforePhotoData == nil ? store.currentEntryProjectID : nil),
                initialBeforePhotoData: hasConsumedInitialPhotos ? nil : initialBeforePhotoData,
                initialAfterPhotoData: hasConsumedInitialPhotos ? nil : initialAfterPhotoData
            ) { _ in
                hasConsumedInitialPhotos = true
                showAdd = false
            }
        }
        .sheet(item: $editingTodo) { todo in
            SiteTodoEditSheet(
                todo: todo,
                projects: store.projects,
                constructionMethods: store.constructionMethods,
                initialProjectId: todo.projectId
            ) { _ in
                editingTodo = nil
            } onDelete: { target in
                deleteTodo(target)
            }
        }
        .onAppear {
            autoOpenComposerIfNeeded()
            openFocusedTodoIfNeeded()
        }
        .onDisappear {
            undoableDeletion.flushPendingCommit()
        }
        .operationToast(notice: $operationNotice)
    }

    private var filterSidebar: some View {
        List {
            filterSection
            Section(AppLocalization.string("快捷操作")) {
                Button {
                    showAdd = true
                } label: {
                    Label(AppLocalization.string("新建待办"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.appProminent())
            }
        }
        .navigationTitle(AppLocalization.string("筛选"))
    }

    private var todoListContent: some View {
        let todos = filteredTodos
        return List {
            if !usesSidebarLayout { filterSection }
            todoListSection(todos)
        }
        .modifier(AppPreserveListPosition(split: usesSidebarLayout, rowIDs: todos.map(\.id)))
    }

    private var filterSection: some View {
        Section(AppLocalization.string("筛选")) {
            Picker(AppLocalization.string("项目"), selection: $projectFilter) {
                Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                ForEach(store.projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
            .accessibilityIdentifier("todo-project-filter")
            if !projectScopedTodos.isEmpty {
                todoSummaryStrip
            }
            if dynamicTypeSize.isAccessibilitySize {
                statusPicker.pickerStyle(.menu)
            } else {
                statusPicker.pickerStyle(.segmented)
            }
        }
    }

    private var statusPicker: some View {
        Picker(AppLocalization.string("状态"), selection: $statusFilter) {
            ForEach(TodoFilter.allCases, id: \.self) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
        .accessibilityIdentifier("todo-status-filter")
    }

    private func todoListSection(_ todos: [SiteTodo]) -> some View {
        Section(String(format: AppLocalization.string("现场待办 (%lld)"), Int64(todos.count))) {
            if todos.isEmpty {
                todoEmptyState
            } else {
                ForEach(todos) { todo in
                    Button { editingTodo = todo } label: {
                        SiteTodoRow(
                            todo: todo,
                            isOverdue: !todo.isDone && store.projectStore.dayContext.isOverdue(date: todo.dueDate),
                            projectName: projectName(todo.projectId),
                            methodTitles: methodTitles(for: todo.linkedConstructionMethodIDs),
                            onToggle: {
                                AppHaptics.impact(.light)
                                toggleDone(todo)
                            }
                        )
                    }
                    .buttonStyle(.plain)
                    .background { AppListRowAnchor(id: todo.id) }
                    .id(todo.id)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            toggleDone(todo)
                        } label: {
                            Label(
                                todo.review?.status == .awaitingReview ? AppLocalization.string("记录复验") :
                                    todo.review != nil && !todo.isDone ? AppLocalization.string("提交复验") :
                                    todo.isDone ? AppLocalization.string("重开") : AppLocalization.string("完成"),
                                systemImage: todo.isDone ? "arrow.uturn.backward" : "checkmark.circle.fill"
                            )
                        }
                        .tint(todo.isDone ? Color.appWarning : Color.appSuccess)
                    }
                }
                .onDelete(perform: deleteTodos)
            }
        }
    }
}

private extension SiteTodoView {
    var projectScopedTodos: [SiteTodo] {
        guard let projectFilter else { return store.siteTodos }
        return store.siteTodos.filter { $0.projectId == projectFilter }
    }

    var todoEmptyState: some View {
        let hasFilter = !searchText.isEmpty || projectFilter != nil || statusFilter != .all
        return ContentUnavailableView {
            Label(AppLocalization.string("暂无现场待办"), systemImage: "checklist")
        } description: {
            Text(AppLocalization.string("添加事项后可按项目、负责人、优先级和问题类型跟踪。"))
        } actions: {
            if hasFilter, !store.siteTodos.isEmpty {
                Button(AppLocalization.string("清除筛选")) {
                    searchText = ""
                    projectFilter = nil
                    statusFilter = .all
                }
                .buttonStyle(.bordered)
            }
            Button { showAdd = true } label: {
                Label(AppLocalization.string("新建待办"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(.appProminent())
        }
    }

    var todoSummaryStrip: some View {
        let dayContext = store.projectStore.dayContext
        let scoped = projectScopedTodos
        let openCount = scoped.filter { !$0.isDone }.count
        let overdueCount = scoped.filter { !$0.isDone && dayContext.isOverdue(date: $0.dueDate) }.count
        let awaitingReviewCount = scoped.filter { !$0.isDone && $0.review?.status == .awaitingReview }.count

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { todoSummaryChips(open: openCount, overdue: overdueCount, review: awaitingReviewCount) }
            VStack(alignment: .leading, spacing: 6) { todoSummaryChips(open: openCount, overdue: overdueCount, review: awaitingReviewCount) }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    func todoSummaryChips(open: Int, overdue: Int, review: Int) -> some View {
        todoSummaryMetricChip(title: AppLocalization.string("待处理"), count: open, tint: .appPrimaryAction, isActive: statusFilter == .open) {
            statusFilter = .open
        }
        todoSummaryMetricChip(title: AppLocalization.string("已逾期"), count: overdue, tint: overdue > 0 ? .appRisk : .secondary, isActive: statusFilter == .overdue) {
            statusFilter = .overdue
        }
        if review > 0 {
            todoSummaryMetricChip(title: AppLocalization.string("待复验"), count: review, tint: .appWarning, isActive: false) {
                statusFilter = .open
            }
        }
    }

    func todoSummaryMetricChip(
        title: String,
        count: Int,
        tint: Color,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            AppHaptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.medium))
                Text("\(count)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            .foregroundStyle(isActive ? Color.appOnPrimaryAction : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? tint : tint.opacity(0.11))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: AppLocalization.string("todo.summary.chipAccessibility"), title, Int64(count)))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    func autoOpenComposerIfNeeded() {
        guard autoOpenComposer, !didAutoOpenComposer else { return }
        didAutoOpenComposer = true
        Task { @MainActor in showAdd = true }
    }

    func openFocusedTodoIfNeeded() {
        guard let focusedTodoId, !didOpenFocusedTodo,
              let todo = store.siteTodos.first(where: { $0.id == focusedTodoId }) else { return }
        didOpenFocusedTodo = true
        projectFilter = todo.projectId
        Task { @MainActor in editingTodo = todo }
    }

    func save(_ updated: SiteTodo) {
        if store.updateSiteTodo(updated) {
            store.scheduleSave()
        }
    }

    func toggleDone(_ todo: SiteTodo) {
        guard var value = store.siteTodos.first(where: { $0.id == todo.id }) else { return }
        if value.review?.status == .awaitingReview {
            editingTodo = value
            return
        }
        value.toggleCompletionForWorkflow()
        save(value)
    }

    func deleteTodos(_ offsets: IndexSet) {
        let ids = Set(offsets.compactMap { filteredTodos.indices.contains($0) ? filteredTodos[$0].id : nil })
        deleteTodoIds(ids)
    }

    func deleteTodo(_ todo: SiteTodo) {
        deleteTodoIds(Set([todo.id]))
        editingTodo = nil
    }

    func deleteTodoIds(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }

        let targets = store.siteTodos.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        let photoFileNames = targets.flatMap(todoPhotoFileNames(_:))
        let deletion = store.removeSiteTodos(
            ids: ids,
            audit: DataStoreDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除现场待办 %lld 条"), Int64(targets.count)),
                detail: String(format: AppLocalization.string("关联照片文件 %lld 个"), Int64(photoFileNames.count)),
                source: "SiteTodoView"
            )
        )
        guard !deletion.isEmpty else { return }

        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已删除 %lld 条现场待办"), Int64(deletion.deletedCount)),
            commit: {
                let removable = store.unreferencedPhotos(photoFileNames)
                DataStoreDeferredFileCleanup.photoFiles(removable, summary: "siteTodo.photoFiles")?.perform()
                BusinessDraftStore.scoped(to: store.storeURL).discardEditDrafts(siteTodoIDs: Array(ids))
                store.scheduleSave()
            },
            undo: {
                store.restoreSiteTodos(from: deletion)
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }

    func todoPhotoFileNames(_ todo: SiteTodo) -> [String] {
        [todo.rectificationBeforePhotoFileName, todo.rectificationAfterPhotoFileName].compactMap { $0 }
    }

    func projectName(_ id: UUID?) -> String {
        guard let id else { return "" }
        return store.projectStore.projectsByID[id]?.name ?? ""
    }

    func methodTitles(for ids: [UUID]) -> [String] {
        guard !ids.isEmpty else { return [] }
        let lookup = store.materialLibraryStore.constructionMethodByID
        return ids.compactMap { id in
            guard let method = lookup[id] else { return nil }
            let title = method.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? AppLocalization.string("未命名工艺") : title
        }
    }
}
