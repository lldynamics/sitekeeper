import SwiftUI

struct ProgressGanttChartView: View {
    let projects: [Project]
    let tasks: [ProgressTask]
    let today: CalendarDay
    let onUpdateCompletion: (ProgressTask, Double) -> Void
    let onExportPDF: (ProgressGanttPlan) -> Void

    @State private var granularity: ProgressGanttGranularity = .week
    @State private var selectedItem: ProgressGanttTaskItem?
    @State private var editingCompletion: Double = 0
    @State private var jumpToTodayToken = 0

    @ScaledMetric(relativeTo: .caption) private var leftColumnWidth: CGFloat = 136
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var groupRowHeight: CGFloat = 32

    private var plan: ProgressGanttPlan? {
        ProgressGanttLayoutEngine.build(
            projects: projects,
            tasks: tasks,
            granularity: granularity,
            today: today
        )
    }

    var body: some View {
        if let plan {
            VStack(alignment: .leading, spacing: 10) {
                headerControls(plan: plan)
                summaryStrip(plan: plan)
                ganttGrid(plan: plan)
                legendBar
            }
            .padding(.vertical, 6)
            .sheet(item: $selectedItem) { item in
                taskQuickEditSheet(item)
                    .presentationDetents([.medium])
            }
        }
    }

    private func headerControls(plan: ProgressGanttPlan) -> some View {
        HStack(spacing: 8) {
            Picker(AppLocalization.string("progress_gantt_scale_label"), selection: $granularity) {
                ForEach(ProgressGanttGranularity.allCases) { scale in
                    Text(scale.displayName).tag(scale)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 200)

            Spacer(minLength: 4)

            if plan.todayOffsetX != nil {
                Button {
                    jumpToTodayToken &+= 1
                } label: {
                    Label(AppLocalization.string("progress_gantt_jump_today"), systemImage: "scope")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(Color.appPrimaryAction)
                .accessibilityIdentifier("progress-gantt-jump-today")
            }

            Button {
                onExportPDF(plan)
            } label: {
                Label(AppLocalization.string("progress_gantt_export_pdf"), systemImage: "doc.richtext")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("progress-gantt-export-pdf")
        }
    }

    private func summaryStrip(plan: ProgressGanttPlan) -> some View {
        HStack(spacing: 12) {
            metricPill(
                title: AppLocalization.string("progress_gantt_metric_tasks"),
                value: "\(plan.completedCount)/\(plan.totalTaskCount)",
                tint: .appPrimaryAction
            )
            metricPill(
                title: AppLocalization.string("progress_gantt_metric_avg"),
                value: "\(Int((plan.averageCompletion * 100).rounded()))%",
                tint: .appSuccess
            )
            metricPill(
                title: AppLocalization.string("progress_gantt_metric_overdue"),
                value: "\(plan.overdueCount)",
                tint: plan.overdueCount > 0 ? .appRisk : .secondary
            )
        }
    }

    private func metricPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.appMutedSurface))
    }
}

extension ProgressGanttChartView {
    private func ganttGrid(plan: ProgressGanttPlan) -> some View {
        HStack(alignment: .top, spacing: 0) {
            taskColumn(plan: plan)

            Divider()

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    ganttTimelineContent(plan: plan)
                }
                .onAppear {
                    if plan.todayOffsetX != nil { proxy.scrollTo("gantt-today-anchor", anchor: .center) }
                }
                .onChange(of: granularity) { _, _ in
                    guard plan.todayOffsetX != nil else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("gantt-today-anchor", anchor: .center) }
                }
                .onChange(of: jumpToTodayToken) { _, _ in
                    guard plan.todayOffsetX != nil else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("gantt-today-anchor", anchor: .center) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.appStrokeNeutral, lineWidth: 1)
        )
    }

    private func ganttTimelineContent(plan: ProgressGanttPlan) -> some View {
        ZStack(alignment: .topLeading) {
            if let todayX = plan.todayOffsetX {
                HStack(spacing: 0) {
                    Color.clear.frame(width: max(0, todayX), height: 1)
                    Color.clear.frame(width: 2, height: 1).id("gantt-today-anchor")
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                headerTickRow(plan: plan)
                Divider()
                ForEach(plan.groups) { group in
                    groupBarRow(group: group, totalWidth: plan.totalWidth)
                    ForEach(group.tasks) { item in
                        taskBarRow(item: item, totalWidth: plan.totalWidth)
                        Divider()
                    }
                }
            }
            if let todayX = plan.todayOffsetX {
                Rectangle()
                    .fill(Color.appRisk.opacity(0.75))
                    .frame(width: 1.5)
                    .offset(x: todayX)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: plan.totalWidth, alignment: .leading)
    }

    private func taskColumn(plan: ProgressGanttPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AppLocalization.string("progress_gantt_col_task"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: leftColumnWidth, height: 28, alignment: .leading)
                .padding(.horizontal, 6)
                .background(Color.appMutedSurface)
            Divider()
            ForEach(plan.groups) { group in
                Text(group.projectName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(width: leftColumnWidth, height: groupRowHeight, alignment: .leading)
                    .padding(.horizontal, 6)
                    .background(Color.appMutedSurface.opacity(0.55))
                ForEach(group.tasks) { item in
                    Button {
                        editingCompletion = item.task.clampedCompletion
                        selectedItem = item
                    } label: {
                        HStack(spacing: 4) {
                            if item.isCritical {
                                Circle()
                                    .fill(item.isOverdue ? Color.appRisk : Color.appWarning)
                                    .frame(width: 6, height: 6)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.task.title)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("\(item.startDay.month)/\(item.startDay.day)–\(item.dueDay.month)/\(item.dueDay.day)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: leftColumnWidth, height: rowHeight, alignment: .leading)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .frame(width: leftColumnWidth)
    }

    private func headerTickRow(plan: ProgressGanttPlan) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.appMutedSurface)
            ForEach(plan.ticks) { tick in
                Text(tick.label)
                    .font(.caption2)
                    .foregroundStyle(tick.isWeekend ? .tertiary : .secondary)
                    .lineLimit(1)
                    .frame(width: tick.width, height: 28, alignment: .leading)
                    .padding(.leading, 3)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.appStrokeNeutral.opacity(0.5)).frame(width: 0.5)
                    }
                    .offset(x: tick.offsetX)
            }
        }
        .frame(width: plan.totalWidth, height: 28, alignment: .leading)
    }

    private func groupBarRow(group: ProgressGanttGroup, totalWidth: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.appMutedSurface.opacity(0.55))
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: group.summaryWidth, height: 8)
                .offset(x: group.summaryOffsetX)
            Capsule()
                .fill(Color.appPrimaryAction)
                .frame(width: group.summaryWidth * group.averageCompletion, height: 8)
                .offset(x: group.summaryOffsetX)
        }
        .frame(width: totalWidth, height: groupRowHeight, alignment: .leading)
    }

    private func taskBarRow(item: ProgressGanttTaskItem, totalWidth: CGFloat) -> some View {
        let tone: StatusChipTone = item.isCompleted ? .success : (item.isOverdue ? .risk : .warning)
        let color = tone.tint
        let completedWidth = item.barWidth * item.task.clampedCompletion
        return ZStack(alignment: .leading) {
            Color.clear
            Button {
                editingCompletion = item.task.clampedCompletion
                selectedItem = item
            } label: {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color.opacity(0.24))
                        .frame(width: item.barWidth, height: 22)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color)
                        .frame(width: completedWidth, height: 22)
                    if item.isCritical {
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(color, lineWidth: 1.5)
                            .frame(width: item.barWidth, height: 22)
                    }
                    let percentage = Text("\(item.task.completionPercent)%")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                    // The label can straddle the filled and unfilled portions of any bar.
                    percentage.foregroundStyle(.primary)
                        .overlay {
                            percentage.foregroundStyle(tone.onProminentForeground)
                                .mask(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 5).frame(width: completedWidth, height: 22)
                                }
                                .accessibilityHidden(true)
                        }
                }
            }
            .buttonStyle(.plain)
            .offset(x: item.offsetX)
        }
        .frame(width: totalWidth, height: rowHeight, alignment: .leading)
    }

    private var legendBar: some View {
        HStack(spacing: 12) {
            legendItem(color: .appSuccess, text: AppLocalization.string("完成"))
            legendItem(color: .appWarning, text: AppLocalization.string("progress_gantt_legend_active"))
            legendItem(color: .appRisk, text: AppLocalization.string("延期"))
            legendItem(color: .appRisk, text: AppLocalization.string("progress_gantt_legend_today"), isLine: true)
            Spacer()
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func legendItem(color: Color, text: String, isLine: Bool = false) -> some View {
        HStack(spacing: 4) {
            if isLine {
                Rectangle().fill(color).frame(width: 2, height: 10)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(text)
        }
    }

    private func taskQuickEditSheet(_ item: ProgressGanttTaskItem) -> some View {
        NavigationStack {
            Form {
                Section(item.task.title) {
                    LabeledContent(AppLocalization.string("日期"), value: "\(item.startDay.storageText) → \(item.dueDay.storageText)")
                    LabeledContent(
                        AppLocalization.string("progress_gantt_duration_label"),
                        value: String(format: AppLocalization.string("progress_gantt_days_fmt"), Int64(item.durationDays))
                    )
                    if !item.task.note.isEmpty {
                        Text(item.task.note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section(AppLocalization.string("完成率")) {
                    Slider(value: $editingCompletion, in: 0...1, step: 0.05)
                    HStack {
                        ForEach([0, 25, 50, 75, 100], id: \.self) { pct in
                            Button("\(pct)%") {
                                editingCompletion = Double(pct) / 100.0
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                    }
                }
            }
            .navigationTitle(AppLocalization.string("progress_gantt_quick_update"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { selectedItem = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) {
                        onUpdateCompletion(item.task, editingCompletion)
                        selectedItem = nil
                    }
                }
            }
        }
    }
}
