import SwiftUI

struct LogPreviewRow: View {
    let log: DailyLog
    let projectName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight * 0.5) {
            HStack {
                Text(log.weather)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.appSuccess)
                if !log.workers.isEmpty {
                    Text(log.workers)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let projectName {
                    Text(projectName)
                        .font(.caption2)
                        .foregroundStyle(Color.appDoc)
                        .appListSecondaryTextLayout(lines: 1)
                }
            }
            Text(log.content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .appListSecondaryTextLayout()
        }
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight + 2)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

struct TodoPreviewRow: View {
    let todo: SiteTodo
    let projectName: String?
    var onToggle: (() -> Void)? = nil

    private var accentBarColor: Color {
        if todo.isDone { return .appSuccess }
        if todo.isOverdue { return .appRisk }
        return .appPrimaryAction
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(accentBarColor)
                .frame(width: 3.5)
                .accessibilityHidden(true)

            HStack(spacing: AppSpacing.tight + 2) {
            if let onToggle, todo.review?.status == .rectifying {
                Button(action: onToggle) {
                    Label(AppLocalization.string("提交复验"), systemImage: "paperplane")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("dashboard-todo-submit")
            } else if let onToggle, todo.review?.status != .awaitingReview {
                Button(action: onToggle) {
                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : (todo.isOverdue ? "exclamationmark.circle.fill" : "circle"))
                        .font(.body)
                        .foregroundStyle(todo.isDone ? Color.appSuccess : (todo.isOverdue ? Color.appRisk : Color.appPrimaryAction))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(todo.isDone ? AppLocalization.string("标记未完成") : AppLocalization.string("标记完成"))
                .accessibilityIdentifier("dashboard-todo-toggle-" + todo.id.uuidString)
            } else if todo.review?.status == .awaitingReview {
                NavigationLink {
                    SiteTodoView(initialProjectId: todo.projectId, focusedTodoId: todo.id)
                } label: {
                    Label(AppLocalization.string("记录复验"), systemImage: "checkmark.seal")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("dashboard-todo-review")
            } else {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : (todo.isOverdue ? "exclamationmark.circle.fill" : "circle"))
                    .font(.body)
                    .foregroundStyle(todo.isDone ? Color.appSuccess : (todo.isOverdue ? Color.appRisk : Color.appPrimaryAction))
                    .frame(minWidth: 44, minHeight: 44)
            }

            NavigationLink {
                SiteTodoView(initialProjectId: todo.projectId, focusedTodoId: todo.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: AppSpacing.tight * 0.375) {
                        Text(todo.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(todo.isDone ? .secondary : .primary)
                            .strikethrough(todo.isDone)
                            .appListPrimaryTextLayout()
                        ViewThatFits(in: .horizontal) {
                            todoMetadataRow
                            todoMetadataColumn
                        }
                        if let review = todo.review {
                            Text(review.status.displayName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(review.status == .closed ? Color.appSuccess : Color.appWarning)
                        }
                        if let completedAt = todo.completedAt, todo.isDone {
                            Text(String(format: AppLocalization.string("完成 %@"), Formatters.displayDateText(completedAt)))
                                .font(.caption2)
                                .foregroundStyle(Color.appSuccess)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("dashboard-todo-open-" + todo.id.uuidString)
        }
        .padding(.horizontal, AppSpacing.normal - 2)
        .padding(.vertical, AppSpacing.tight)
        }
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var todoMetadataContent: some View {
        Text(Formatters.displayRelativeOrShortDate(todo.dueDate))
        Text(todo.priority.displayName)
        Text(todo.issueType.displayName)
        if !todo.owner.isEmpty { Text(todo.owner) }
        if let projectName { Text(projectName).foregroundStyle(Color.appDoc) }
    }

    private var todoMetadataRow: some View {
        HStack(spacing: AppSpacing.tight) {
            todoMetadataContent
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var todoMetadataColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            todoMetadataContent
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

struct IssueRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let value: String
    let color: Color

    var body: some View {
        let largeText = dynamicTypeSize.isAccessibilitySize
        let layout = largeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
            : AnyLayout(HStackLayout())
        HStack {
            layout {
                Text(title)
                    .font(.callout)
                if !largeText { Spacer() }
                Text(value)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight + 1)
        .frame(minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

struct EmptyDashboardRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemGroupedBackground).opacity(0.6))
            )
            .accessibilityLabel(text)
    }
}
