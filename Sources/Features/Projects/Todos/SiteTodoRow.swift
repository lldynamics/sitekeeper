import SwiftUI

struct SiteTodoRow: View {
    let todo: SiteTodo
    let isOverdue: Bool
    let projectName: String
    let methodTitles: [String]
    var onToggle: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let onToggle {
                    Button(action: onToggle) {
                        Image(systemName: todo.isDone ? "checkmark.circle.fill" : isOverdue ? "exclamationmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(todo.isDone ? Color.appSuccess : isOverdue ? .appRisk : Color.appWarning)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.leading, -10)
                    .accessibilityLabel(todo.review?.status == .awaitingReview ? AppLocalization.string("记录复验") :
                        todo.review != nil && !todo.isDone ? AppLocalization.string("提交复验") :
                        todo.isDone ? AppLocalization.string("标记未完成") : AppLocalization.string("标记完成"))
                } else {
                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : isOverdue ? "exclamationmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(todo.isDone ? Color.appSuccess : isOverdue ? .appRisk : Color.appWarning)
                        .frame(minWidth: 28, minHeight: 28)
                }
                Text(todo.title.isEmpty ? AppLocalization.string("未命名事项") : todo.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(todo.isDone ? .secondary : .primary)
                    .strikethrough(todo.isDone)
                Spacer()
                if isOverdue && !todo.isDone {
                    Text(AppLocalization.string("已逾期"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.appRisk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(Color.appRisk.opacity(0.12))
                        )
                }
                priorityBadge(todo.priority)
            }
            todoMetadataLine
            if let review = todo.review {
                reviewStatusBadge(review)
            }
            if !todo.readableNote.isEmpty {
                Text(todo.visibleNote(masked: AppPrivacyMask.isEnabledForDisplay))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !drawingIssueTags.isEmpty {
                FlowTagLine(tags: drawingIssueTags)
            }
            if !todo.drawingIssueCloseEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(String(format: AppLocalization.string("关闭证据: %@"), todo.drawingIssueCloseEvidence))
                    .font(.caption2)
                    .foregroundStyle(Color.appSuccess)
                    .lineLimit(2)
            }
            if !methodTitles.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .foregroundStyle(Color.appWarning)
                    Text(methodTitles.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if todo.rectificationBeforePhotoFileName != nil || todo.rectificationAfterPhotoFileName != nil {
                HStack(spacing: 8) {
                    thumbnail(title: AppLocalization.string("前"), fileName: todo.rectificationBeforePhotoFileName)
                    thumbnail(title: AppLocalization.string("后"), fileName: todo.rectificationAfterPhotoFileName)
                }
            }
            if let completedAt = todo.completedAt, todo.isDone {
                Text(String(format: AppLocalization.string("完成时间: %@"), Formatters.displayDateText(completedAt)))
                    .font(.caption2)
                    .foregroundStyle(Color.appSuccess)
            }
        }
        .padding(.vertical, 4)
    }

    private var todoMetadataLine: some View {
        let overdueDate = isOverdue && !todo.isDone
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                dueDateTag(isOverdue: overdueDate)
                issueTypeTag
                if !todo.owner.isEmpty {
                    ownerTag
                }
                if !projectName.isEmpty {
                    projectTag
                }
            }
            .lineLimit(1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    dueDateTag(isOverdue: overdueDate)
                    issueTypeTag
                    if !todo.owner.isEmpty {
                        ownerTag
                    }
                }
                if !projectName.isEmpty {
                    projectTag
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func dueDateTag(isOverdue: Bool) -> some View {
        Label(Formatters.displayRelativeOrShortDate(todo.dueDate), systemImage: "calendar")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(isOverdue ? Color.appRisk : .secondary)
            .fontWeight(isOverdue ? .semibold : .regular)
    }

    private var issueTypeTag: some View {
        Text(todo.issueType.displayName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
    }

    private var ownerTag: some View {
        Label(todo.owner, systemImage: "person")
            .foregroundStyle(.secondary)
    }

    private var projectTag: some View {
        Label(projectName, systemImage: "folder")
            .foregroundStyle(Color.appDoc)
    }

    private func reviewStatusBadge(_ review: SiteTodoReview) -> some View {
        let tint: Color = review.status == .closed ? Color.appSuccess : Color.appWarning
        let icon = review.status == .closed ? "checkmark.seal.fill" : "clock.badge.exclamationmark"
        return Label(review.status.displayName, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
            .accessibilityIdentifier("todo.review.status")
    }

    private var drawingIssueTags: [String] {
        [
            todo.drawingIssueLocation.isEmpty ? "" : String(format: AppLocalization.string("位置: %@"), todo.drawingIssueLocation),
            todo.drawingIssueLayerOrPage.isEmpty ? "" : String(format: AppLocalization.string("图层/页码: %@"), todo.drawingIssueLayerOrPage),
            todo.drawingIssueMeasurement.isEmpty ? "" : String(format: AppLocalization.string("测量: %@"), todo.drawingIssueMeasurement)
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func priorityBadge(_ priority: TodoPriority) -> some View {
        let color: Color
        switch priority {
        case .high:
            color = .appRisk
        case .medium:
            color = .appWarning
        case .low:
            color = .appMuted
        }
        return Text(priority.displayName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    @ViewBuilder
    private func thumbnail(title: String, fileName: String?) -> some View {
        if fileName != nil {
            ZStack(alignment: .topLeading) {
                AsyncPhotoThumbnailImageView(fileName: fileName) { image in
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 48)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } placeholder: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(uiColor: .secondarySystemFill))
                        .frame(width: 64, height: 48)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                }
                Text(title)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.55))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .padding(4)
            }
        }
    }
}

enum TodoFilter: CaseIterable {
    case open
    case overdue
    case done
    case all

    var displayName: String {
        switch self {
        case .open:
            return AppLocalization.string("未完成")
        case .overdue:
            return AppLocalization.string("延期")
        case .done:
            return AppLocalization.string("已完成")
        case .all:
            return AppLocalization.string("全部")
        }
    }

    func matches(_ todo: SiteTodo, dayContext: ProjectDayContext) -> Bool {
        switch self {
        case .open: return !todo.isDone
        case .overdue: return !todo.isDone && dayContext.isOverdue(date: todo.dueDate)
        case .done: return todo.isDone
        case .all: return true
        }
    }
}
