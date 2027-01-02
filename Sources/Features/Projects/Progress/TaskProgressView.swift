import SwiftUI
import UniformTypeIdentifiers

struct TaskProgressView: View {
    @Environment(DataStore.self) var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let initialProjectId: UUID?
    @State var showAdd = false
    @State var newProjectId: UUID?
    @State var newTitle = ""
    @State var newStartDate = Date()
    @State var newDueDate = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State var newCompletion = 0.0
    @State var newNote = ""
    @State var newLinkedInstallmentID: UUID?
    @State private var mode: ProgressDisplayMode = .timeline
    @State var projectFilter: UUID?
    @State private var statusFilter: ProgressStatusFilter = .all
    @State var operationNotice: OperationToastNotice?
    @State private var undoableDeletion = UndoableDeletionCoordinator()
    @State private var preferredColumn: NavigationSplitViewColumn = .detail
    @State private var ganttExportPayload: ExportPayload?
    @State private var showGanttExporter = false
    @State var weeklyReportPreview: ShareablePDF?
    @State var milestonePaymentPrompt: ProgressMilestonePaymentMatch?
    @State private var paymentPlanSheetProjectID: UUID?

    init(initialProjectId: UUID? = nil) {
        self.initialProjectId = initialProjectId
        _newProjectId = State(initialValue: initialProjectId)
        _projectFilter = State(initialValue: initialProjectId)
    }

    private var visibleProjects: [Project] {
        if let projectFilter {
            return store.projects.filter { $0.id == projectFilter }
        }
        return store.projects
    }

    private var visibleTasks: [ProgressTask] {
        var result = store.progressTasks
        if let projectFilter {
            result = result.filter { $0.projectId == projectFilter }
        }
        switch statusFilter {
        case .all:
            return result
        case .thisWeek:
            let context = store.projectStore.dayContext
            return result.filter {
                context.overlapsCurrentWeek(start: $0.startDate, due: $0.dueDate)
            }
        case .overdue:
            return result.filter(isOverdue)
        case .done:
            return result.filter { $0.clampedCompletion >= 1 }
        }
    }

    private func openNewTask() {
        if newTitle.isEmpty {
            let projectID = projectFilter ?? initialProjectId ?? store.currentEntryProjectID
            if newProjectId != projectID { newLinkedInstallmentID = nil }
            newProjectId = projectID
        }
        showAdd = true
    }

    private var usesSplitLayout: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredColumn) {
            progressSidebar
        } detail: {
            progressDetail
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle(AppLocalization.string("施工进度"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAdd) {
            addTaskForm
        }
        .sheet(item: $weeklyReportPreview) { pdf in
            AppPDFPreviewSheet(
                url: pdf.url,
                title: AppLocalization.string("progress.weeklyPDF.title"),
                shareablePDF: pdf,
                onClose: { weeklyReportPreview = nil }
            )
            .onDisappear { ExportFileURLPreparer.cleanup(fileURL: pdf.url) }
        }
        .sheet(isPresented: Binding(
            get: { paymentPlanSheetProjectID != nil },
            set: { if !$0 { paymentPlanSheetProjectID = nil } }
        )) {
            if let pid = paymentPlanSheetProjectID {
                NavigationStack {
                    ProjectPaymentPlanView(projectID: pid)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(AppLocalization.string("关闭")) { paymentPlanSheetProjectID = nil }
                            }
                        }
                }
            }
        }
        .alert(
            AppLocalization.string("progress.milestone.promptTitle"),
            isPresented: Binding(
                get: { milestonePaymentPrompt != nil },
                set: { if !$0 { milestonePaymentPrompt = nil } }
            ),
            presenting: milestonePaymentPrompt
        ) { match in
            Button(AppLocalization.string("取消"), role: .cancel) {
                milestonePaymentPrompt = nil
            }
            Button(AppLocalization.string("progress.milestone.openPaymentPlan")) {
                paymentPlanSheetProjectID = match.projectID
                milestonePaymentPrompt = nil
            }
        } message: { match in
            Text(String(
                format: AppLocalization.string("progress.milestone.promptMessageFormat"),
                match.installment.title,
                match.direction.displayName,
                AppPrivacyMask.displayMoney(match.remainingAmount)
            ))
        }
        .fileExporter(
            isPresented: $showGanttExporter,
            document: ExportDocument(data: ganttExportPayload?.data ?? Data()),
            contentType: ganttExportPayload?.contentType ?? .pdf,
            defaultFilename: ganttExportPayload?.defaultFilename ?? AppLocalization.string("progress_gantt_pdf_filename")
        ) { result in
            if case .success = result {
                operationNotice = .info(AppLocalization.string("progress_gantt_pdf_exported"))
            }
        }
        .operationToast(notice: $operationNotice)
        .onDisappear {
            undoableDeletion.flushPendingCommit()
        }
    }

    private var compactProgressFilters: some View {
        Section {
            ProjectContextStrip(
                title: AppLocalization.string("当前工程"),
                projects: store.projects,
                selectedProjectId: $projectFilter,
                emptyText: AppLocalization.string("全部项目")
            )
            progressModePicker

            Picker(AppLocalization.string("项目"), selection: $projectFilter) {
                Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                ForEach(store.projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
            FilterChipBar(
                options: ProgressStatusFilter.allCases,
                selection: $statusFilter,
                title: { $0.displayName }
            )
        }
    }

    private var progressSidebar: some View {
        List {
            Section(AppLocalization.string("筛选")) {
                ProjectContextStrip(
                    title: AppLocalization.string("当前工程"),
                    projects: store.projects,
                    selectedProjectId: $projectFilter,
                    emptyText: AppLocalization.string("全部项目")
                )
                progressModePicker
                FilterChipBar(
                    options: ProgressStatusFilter.allCases,
                    selection: $statusFilter,
                    title: { $0.displayName }
                )
            }
            Section(AppLocalization.string("快捷操作")) {
                Button {
                    openNewTask()
                } label: {
                    Label(AppLocalization.string("新建进度任务"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.appProminent())
                if let project = selectedSingleProject {
                    Button {
                        exportWeeklyProgressReport(for: project)
                    } label: {
                        Label(AppLocalization.string("progress.weeklyPDF.exportButton"), systemImage: "doc.richtext")
                    }
                    .accessibilityIdentifier("progress-weekly-pdf-sidebar")
                }
            }
        }
        .navigationTitle(AppLocalization.string("进度筛选"))
    }

    private var modePicker: some View {
        Picker(AppLocalization.string("视图"), selection: $mode) {
            ForEach(ProgressDisplayMode.allCases, id: \.self) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .accessibilityIdentifier("progress-mode-picker")
    }

    @ViewBuilder private var progressModePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            modePicker.pickerStyle(.menu)
        } else {
            modePicker.pickerStyle(.segmented)
        }
    }
}

extension TaskProgressView {
    private var progressDetail: some View {
        List {
            if !usesSplitLayout { compactProgressFilters }
            if visibleTasks.isEmpty {
                ContentUnavailableView(
                    AppLocalization.string("暂无进度任务"),
                    systemImage: "calendar.badge.plus",
                    description: Text(AppLocalization.string("添加任务后可按项目跟踪节点、完成率和延期情况"))
                )
                if !usesSplitLayout {
                    Button { openNewTask() } label: {
                        Label(AppLocalization.string("新建进度任务"), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.appProminent())
                }
            } else if mode == .gantt {
                Section {
                    ProgressGanttChartView(
                        projects: visibleProjects,
                        tasks: visibleTasks,
                        today: store.projectStore.dayContext.day,
                        onUpdateCompletion: { task, value in
                            applyCompletionUpdate(task: task, newValue: value)
                        },
                        onExportPDF: { plan in
                            let title = projectFilter.flatMap { id in
                                store.projects.first(where: { $0.id == id })?.name
                            } ?? AppLocalization.string("施工进度")
                            let pdfData = ProgressGanttPDFBuilder.makePDF(plan: plan, title: title)
                            ganttExportPayload = ExportPayload(
                                data: pdfData,
                                contentType: .pdf,
                                defaultFilename: AppLocalization.string("progress_gantt_pdf_filename")
                            )
                            showGanttExporter = true
                        }
                    )
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
            } else if mode == .timeline {
                timelineContent
            } else {
                listContent
            }
        }
        .modifier(AppPreserveListPosition(
            split: usesSplitLayout,
            rowIDs: visibleProjects.flatMap { tasks(for: $0.id).map(\.id) }
        ))
        .toolbar {
            if !usesSplitLayout {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let project = selectedSingleProject {
                        Button {
                            exportWeeklyProgressReport(for: project)
                        } label: {
                            Image(systemName: "doc.richtext").visibleIconStyle()
                        }
                        .buttonStyle(.appIcon())
                        .accessibilityLabel(AppLocalization.string("progress.weeklyPDF.exportButton"))
                        .accessibilityIdentifier("progress-weekly-pdf-button")
                    }
                    Button { openNewTask() } label: {
                        Image(systemName: "plus").visibleIconStyle()
                    }
                    .buttonStyle(.appIcon())
                    .accessibilityLabel(AppLocalization.string("新建进度任务"))
                }
            }
        }
    }

    private var timelineContent: some View {
        Group {
            if let range = timelineRange(for: visibleTasks) {
                Section {
                    TimelineScale(start: range.start, end: range.end)
                }
                ForEach(visibleProjects) { project in
                    let tasks = tasks(for: project.id)
                    if !tasks.isEmpty {
                        Section(project.name) {
                            ForEach(tasks) { task in
                                timelineRow(task, range: range)
                                    .background { AppListRowAnchor(id: task.id) }
                                    .id(task.id)
                            }
                            .onDelete { offsets in
                                delete(tasks: tasks, offsets: offsets)
                            }
                        }
                    }
                }
            } else {
                listContent
            }
        }
    }

    private var listContent: some View {
        Group {
            ForEach(visibleProjects) { project in
                let tasks = tasks(for: project.id)
                if !tasks.isEmpty {
                    Section(project.name) {
                        ForEach(tasks) { task in
                            taskRow(task)
                                .background { AppListRowAnchor(id: task.id) }
                                .id(task.id)
                        }
                        .onDelete { offsets in
                            delete(tasks: tasks, offsets: offsets)
                        }
                    }
                }
            }
        }
    }
}

extension TaskProgressView {
    private func tasks(for projectId: UUID) -> [ProgressTask] {
        visibleTasks
            .filter { $0.projectId == projectId }
            .sorted { $0.startDate < $1.startDate }
    }

    func completionBinding(for task: ProgressTask) -> Binding<Double> {
        Binding(
            get: {
                store.progressTasks.first(where: { $0.id == task.id })?.clampedCompletion ?? task.clampedCompletion
            },
            set: { value in
                applyCompletionUpdate(task: task, newValue: value)
            }
        )
    }

    private func delete(tasks: [ProgressTask], offsets: IndexSet) {
        let ids = Set(offsets.compactMap { tasks.indices.contains($0) ? tasks[$0].id : nil })
        guard !ids.isEmpty, store.canEditBusinessData else { return }

        undoableDeletion.flushPendingCommit()
        let snapshot = store.progressTasks
        let targets = snapshot.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        store.removeProgressTasks(ids: ids)
        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已删除 %lld 条任务"), Int64(targets.count)),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.replaceProgressTasks(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.progressTasks,
                    deletedIDs: ids
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除施工进度任务 %lld 条"), Int64(targets.count)),
                detail: targets.map(progressAuditDetail(_:)).joined(separator: "、"),
                source: "TaskProgressView"
            )
        )
    }

    private func progressAuditDetail(_ task: ProgressTask) -> String {
        let projectName = store.projects.first(where: { $0.id == task.projectId })?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return [projectName, task.title, task.dueDate.storageText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    func isOverdue(_ task: ProgressTask) -> Bool {
        task.clampedCompletion < 1 && store.projectStore.dayContext.isOverdue(date: task.dueDate)
    }

    private func timelineRange(for tasks: [ProgressTask]) -> DateInterval? {
        let dates = tasks.flatMap { task -> [Date] in
            [Formatters.date.date(from: task.startDate), Formatters.date.date(from: task.dueDate)].compactMap { $0 }
        }
        guard let minDate = dates.min(), let maxDate = dates.max() else { return nil }
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -1, to: minDate) ?? minDate
        let end = calendar.date(byAdding: .day, value: 1, to: maxDate) ?? maxDate
        return DateInterval(start: start, end: max(end, start.addingTimeInterval(24 * 60 * 60)))
    }
}
