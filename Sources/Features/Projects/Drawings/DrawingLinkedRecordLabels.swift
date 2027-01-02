import SwiftUI

struct DrawingLinkedTodoLabel: View {
    let todo: SiteTodo

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(todo.title.isEmpty ? AppLocalization.string("未命名待办") : todo.title)
            Text(todoSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var todoSummary: String {
        [
            todo.isDone ? AppLocalization.string("已完成") : AppLocalization.string("未完成"),
            todo.priority.displayName,
            todo.issueType.displayName,
            todo.dueDate.storageText
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: " · ")
    }
}

struct DrawingLinkedLogLabel: View {
    let log: DailyLog

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(log.date)
            Text(log.content.isEmpty ? AppLocalization.string("未填写日志内容") : log.content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

struct DrawingLinkedDocumentLabel: View {
    let document: ProjectDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(document.title.isEmpty ? document.fileName : document.title)
            Text(documentSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var documentSummary: String {
        [
            document.category.displayName,
            document.versionLabel,
            document.submissionStatus.displayName,
            document.formedAt.storageText
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: " · ")
    }
}

struct DrawingIssueTodoLabel: View {
    let todo: SiteTodo
    var onLocateInCAD: ((CADIssuePin) -> Void)?

    private var cadPin: CADIssuePin? {
        CADIssuePinCodec.makePins(from: [todo]).first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : todo.isOverdue ? "exclamationmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isDone ? Color.appSuccess : todo.isOverdue ? Color.appRisk : Color.appWarning)
                Text(todo.title.isEmpty ? AppLocalization.string("未命名待办") : todo.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(todo.isDone ? .secondary : .primary)
                Spacer()
                Text(todo.priority.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.appWarning)
            }
            FlowTagLine(tags: issueTags)
            if !todo.drawingIssueCloseEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(String(format: AppLocalization.string("关闭证据: %@"), todo.drawingIssueCloseEvidence))
                    .font(.caption2)
                    .foregroundStyle(Color.appSuccess)
                    .lineLimit(2)
            }
            if !todo.readableNote.isEmpty {
                Text(todo.visibleNote(masked: AppPrivacyMask.isEnabledForDisplay))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if todo.rectificationBeforePhotoFileName != nil || todo.rectificationAfterPhotoFileName != nil {
                HStack(spacing: 8) {
                    Image(systemName: "photo")
                    Text(AppLocalization.string("已附照片/截图"))
                }
                .font(.caption2)
                .foregroundStyle(Color.appDoc)
            }
            if let cadPin, let onLocateInCAD {
                Button {
                    onLocateInCAD(cadPin)
                } label: {
                    Label(AppLocalization.string("cad_locate_on_drawing"), systemImage: "scope")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.vertical, 2)
    }

    private var issueTags: [String] {
        [
            todo.isDone ? AppLocalization.string("已完成") : AppLocalization.string("未完成"),
            todo.owner.isEmpty ? "" : String(format: AppLocalization.string("责任人 %@"), todo.owner),
            todo.dueDate.isEmpty ? "" : String(format: AppLocalization.string("截止 %@"), todo.dueDate.storageText),
            todo.drawingIssueLocation.isEmpty ? "" : String(format: AppLocalization.string("位置: %@"), todo.drawingIssueLocation),
            todo.drawingIssueLayerOrPage.isEmpty ? "" : String(format: AppLocalization.string("图层/页码: %@"), todo.drawingIssueLayerOrPage),
            todo.drawingIssueMeasurement.isEmpty ? "" : String(format: AppLocalization.string("测量: %@"), todo.drawingIssueMeasurement),
            todo.issueType.displayName
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
