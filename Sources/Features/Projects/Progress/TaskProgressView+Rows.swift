import SwiftUI

extension TaskProgressView {
    func taskRow(_ task: ProgressTask) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.title).font(.body.weight(.medium))
                Spacer()
                statusLabel(task)
            }
            SwiftUI.ProgressView(value: task.clampedCompletion)
                .tint(taskColor(task))
            HStack {
                Text("\(task.startDate) → \(task.dueDate)")
                Spacer()
                Text("\(task.completionPercent)%")
                    .foregroundStyle(taskColor(task))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let milestone = milestoneBadgeTitle(for: task) {
                Label(
                    String(format: AppLocalization.string("progress.milestone.badgeFormat"), milestone),
                    systemImage: "banknote"
                )
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.appPrimaryAction)
            }
            if !task.note.isEmpty {
                Text(task.note).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: completionBinding(for: task), in: 0...1, step: 0.05)
        }
        .padding(.vertical, 4)
    }

    func timelineRow(_ task: ProgressTask, range: DateInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                    Text("\(task.startDate) → \(task.dueDate)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let milestone = milestoneBadgeTitle(for: task) {
                        Label(
                            String(format: AppLocalization.string("progress.milestone.badgeFormat"), milestone),
                            systemImage: "banknote"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                    }
                }
                Spacer()
                statusLabel(task)
            }
            GeometryReader { proxy in
                let span = timelineSpan(task, range: range, width: proxy.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.appMutedSurface)
                        .frame(height: 12)
                    Capsule()
                        .fill(taskColor(task).opacity(0.28))
                        .frame(width: span.width, height: 12)
                        .offset(x: span.offset)
                    Capsule()
                        .fill(taskColor(task))
                        .frame(width: span.width * task.clampedCompletion, height: 12)
                        .offset(x: span.offset)
                }
            }
            .frame(height: 16)
            Slider(value: completionBinding(for: task), in: 0...1, step: 0.05)
        }
        .padding(.vertical, 6)
    }

    private func statusLabel(_ task: ProgressTask) -> some View {
        let text = task.clampedCompletion >= 1 ? AppLocalization.string("完成") : isOverdue(task) ? AppLocalization.string("延期") : "\(task.completionPercent)%"
        return Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(taskColor(task))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(taskColor(task).opacity(0.14)))
    }

    private func taskColor(_ task: ProgressTask) -> Color {
        if task.clampedCompletion >= 1 { return .appSuccess }
        if isOverdue(task) { return .appRisk }
        return .appWarning
    }

    private func timelineSpan(_ task: ProgressTask, range: DateInterval, width: CGFloat) -> (offset: CGFloat, width: CGFloat) {
        guard let start = Formatters.date.date(from: task.startDate),
              let due = Formatters.date.date(from: task.dueDate) else {
            return (0, max(width * 0.1, 18))
        }
        let total = max(range.duration, 1)
        let offset = max(0, start.timeIntervalSince(range.start) / total) * width
        let taskWidth = max(18, due.timeIntervalSince(start) / total * width)
        return (offset, min(taskWidth, max(width - offset, 18)))
    }
}

enum ProgressDisplayMode: String, CaseIterable {
    case gantt
    case timeline
    case list

    var displayName: String {
        switch self {
        case .gantt: AppLocalization.string("progress_mode_gantt")
        case .timeline: AppLocalization.string("时间轴")
        case .list: AppLocalization.string("列表")
        }
    }
}

enum ProgressStatusFilter: String, CaseIterable {
    case all
    case thisWeek
    case overdue
    case done

    var displayName: String {
        switch self {
        case .all: AppLocalization.string("全部")
        case .thisWeek: AppLocalization.string("本周")
        case .overdue: AppLocalization.string("逾期")
        case .done: AppLocalization.string("已完成")
        }
    }
}

struct TimelineScale: View {
    let start: Date
    let end: Date

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(Formatters.date.string(from: start))
                Spacer()
                Text(Formatters.date.string(from: end))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            GeometryReader { proxy in
                Path { path in
                    let width = proxy.size.width
                    path.move(to: CGPoint(x: 0, y: 6))
                    path.addLine(to: CGPoint(x: width, y: 6))
                    for index in 0...4 {
                        let x = width * CGFloat(index) / 4
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: 12))
                    }
                }
                .stroke(Color.appStrokeNeutral, lineWidth: 1)
            }
            .frame(height: 12)
        }
        .padding(.vertical, 4)
    }
}
