import SwiftUI

extension TaskProgressView {
    var selectedSingleProject: Project? {
        guard let projectFilter else { return nil }
        return store.projects.first { $0.id == projectFilter }
    }

    func availableMilestoneInstallments(for projectID: UUID?) -> [ProgressMilestonePaymentMatch] {
        guard let projectID,
              let project = store.projects.first(where: { $0.id == projectID }) else {
            return []
        }
        return ProgressMilestonePaymentService.availableInstallments(
            project: project,
            records: store.projectFinancialRecords
        )
    }

    func milestoneBadgeTitle(for task: ProgressTask) -> String? {
        let project = store.projects.first { $0.id == task.projectId }
        return ProgressMilestonePaymentService.installmentTitle(
            for: task.linkedPaymentInstallmentID,
            in: project
        )
    }

    func applyCompletionUpdate(task: ProgressTask, newValue: Double) {
        guard store.canEditBusinessData, let index = store.progressTasks.firstIndex(where: {
            $0.id == task.id && $0.projectId == task.projectId
        }) else { return }
        let previous = store.progressTasks[index].clampedCompletion
        var updated = store.progressTasks[index]
        updated.completion = newValue
        store.updateProgressTask(updated)
        store.scheduleSave()

        if let project = store.projects.first(where: { $0.id == updated.projectId }),
           let match = ProgressMilestonePaymentService.triggeredCollectionPrompt(
               for: updated,
               previousCompletion: previous,
               project: project,
               records: store.projectFinancialRecords
           ) {
            milestonePaymentPrompt = match
        }
    }

    func exportWeeklyProgressReport(for project: Project) {
        let projectTasks = store.progressTasks.filter { $0.projectId == project.id }
        let projectLogs = store.dailyLogs.filter { $0.projectId == project.id }
        let projectTodos = store.siteTodos.filter { $0.projectId == project.id }
        let today = store.projectStore.dayContext.day
        let pdfData = ReportBuilder.makeProgressWeeklyReportPDF(
            project: project,
            tasks: projectTasks,
            logs: projectLogs,
            todos: projectTodos,
            asOf: today
        )
        guard !pdfData.isEmpty,
              let previewURL = try? ProjectReportPreviewFile.write(pdfData, name: "ProgressWeeklyReport") else {
            operationNotice = .info(AppLocalization.string("报表文件写入失败，请重试。"))
            return
        }
        weeklyReportPreview = ShareablePDF(url: previewURL, data: pdfData)
    }
}

extension TaskProgressView {
    var addTaskForm: some View {
        NavigationStack {
            Form {
                Section(AppLocalization.string("任务")) {
                    TextField(AppLocalization.string("任务名称"), text: $newTitle)
                    Picker(AppLocalization.string("所属项目"), selection: $newProjectId) {
                        Text(AppLocalization.string("选择项目")).tag(nil as UUID?)
                        ForEach(store.projects) { project in
                            Text(project.name).tag(project.id as UUID?)
                        }
                    }
                    .onChange(of: newProjectId) { _, _ in newLinkedInstallmentID = nil }
                }
                Section(AppLocalization.string("日期")) {
                    DatePicker(AppLocalization.string("开始"), selection: $newStartDate, displayedComponents: .date)
                    DatePicker(AppLocalization.string("截止"), selection: $newDueDate, in: Calendar.current.startOfDay(for: newStartDate)..., displayedComponents: .date)
                        .onChange(of: newStartDate) { _, start in
                            if !validNewDates { newDueDate = start }
                        }
                }
                Section(AppLocalization.string("完成率")) {
                    Slider(value: $newCompletion, in: 0...1, step: 0.05)
                    LabeledContent(AppLocalization.string("当前"), value: "\(Int(newCompletion * 100))%")
                }
                let installments = availableMilestoneInstallments(for: newProjectId)
                if !installments.isEmpty || newLinkedInstallmentID != nil {
                    Section(AppLocalization.string("progress.milestone.sectionTitle")) {
                        Picker(AppLocalization.string("progress.milestone.pickerLabel"), selection: $newLinkedInstallmentID) {
                            Text(AppLocalization.string("progress.milestone.none")).tag(nil as UUID?)
                            ForEach(installments) { match in
                                Text("\(match.installment.title) (\(AppPrivacyMask.displayMoney(match.remainingAmount)))")
                                    .tag(match.installment.id as UUID?)
                            }
                        }
                        Text(AppLocalization.string("progress.milestone.pickerHint"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section(AppLocalization.string("备注")) {
                    TextField(AppLocalization.string("备注"), text: $newNote, prompt: Text(verbatim: ""), axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle(AppLocalization.string("添加进度任务"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { showAdd = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { addTask() }
                        .disabled(!canSaveNewTask)
                }
            }
        }
    }

    private var validNewDates: Bool {
        Calendar.current.startOfDay(for: newStartDate) <= Calendar.current.startOfDay(for: newDueDate)
    }

    private var canSaveNewTask: Bool {
        guard store.canEditBusinessData, validNewDates,
              !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let newProjectId, store.projects.contains(where: { $0.id == newProjectId }) else { return false }
        guard let newLinkedInstallmentID else { return true }
        return availableMilestoneInstallments(for: newProjectId).contains { $0.installment.id == newLinkedInstallmentID }
    }

    private func addTask() {
        guard canSaveNewTask, let projectId = newProjectId else { return }
        store.appendProgressTask(ProgressTask(
            projectId: projectId,
            title: newTitle,
            startDate: .day(CalendarDay(date: newStartDate)),
            dueDate: .day(CalendarDay(date: newDueDate)),
            completion: newCompletion,
            note: newNote,
            linkedPaymentInstallmentID: newLinkedInstallmentID
        ))
        store.scheduleSave()
        operationNotice = .info(AppLocalization.string("已新增进度任务"))
        showAdd = false
        newTitle = ""
        newProjectId = nil
        newCompletion = 0
        newNote = ""
        newLinkedInstallmentID = nil
        newStartDate = Date()
        newDueDate = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    }
}
