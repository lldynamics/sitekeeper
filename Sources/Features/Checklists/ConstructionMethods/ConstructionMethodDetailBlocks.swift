import SwiftUI
import UIKit

struct ConstructionMethodMetadataTags: View {
    let method: ConstructionMethod

    var body: some View {
        let trade = method.trade.isEmpty ? AppLocalization.string("未分类") : method.trade
        let version = method.versionName.isEmpty ? "V1" : method.versionName
        let statusTint: Color = method.publishStatus == .published ? .appSuccess : .appWarning
        let updatedText = String(format: AppLocalization.string("更新于 %@"), Formatters.displayDateText(method.updatedAt))
        let pills = HStack(spacing: 8) {
            tagPill(trade, systemImage: "tag", tint: .appDoc)
            tagPill(version, systemImage: "number", tint: .secondary)
            tagPill(
                method.publishStatus.displayName,
                systemImage: method.publishStatus == .published ? "checkmark.seal.fill" : "doc.badge.clock",
                tint: statusTint
            )
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                pills
                Label(updatedText, systemImage: "clock").font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                pills
                Label(updatedText, systemImage: "clock").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func tagPill(_ text: String, systemImage: String, tint: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

@MainActor
@ViewBuilder
func methodActionToolbar(
    method: ConstructionMethod,
    onEdit: @escaping () -> Void,
    onDelete: @escaping () -> Void
) -> some View {
    Button(AppLocalization.string("编辑"), action: onEdit)
    Menu {
        ShareLink(item: constructionMethodShareText(method)) {
            Label(AppLocalization.string("分享"), systemImage: "square.and.arrow.up")
        }
        Button(role: .destructive, action: onDelete) {
            Label(AppLocalization.string("删除"), systemImage: "trash")
        }
    } label: {
        Image(systemName: "ellipsis.circle").visibleIconStyle()
    }
    .buttonStyle(.appIcon())
    .accessibilityLabel(AppLocalization.string("更多操作"))
}

enum ConstructionMethodLinks {
    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              allows(url) else { return nil }
        return url
    }

    private static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    static func rendered(_ text: String) -> AttributedString {
        guard var markdown = try? AttributedString(markdown: text) else { return AttributedString(text) }
        let runs = markdown.runs.map { ($0[AttributeScopes.FoundationAttributes.LinkAttribute.self], $0.range) }
        for (url, range) in runs {
            guard let url, !allows(url) else { continue }
            markdown[range][AttributeScopes.FoundationAttributes.LinkAttribute.self] = nil
        }
        return markdown
    }
}

struct ConstructionMethodTutorialBlock: View {
    let tutorialBody: String
    let attachments: [QuickNoteAttachment]
    var onPreviewAttachment: ((QuickNoteAttachment) -> Void)? = nil

    private var normalizedBody: String {
        tutorialBody.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var renderedBody: AttributedString {
        ConstructionMethodLinks.rendered(normalizedBody)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(AppLocalization.string("完整教程"), systemImage: "doc.text")
                .font(.headline)
            if normalizedBody.isEmpty {
                Text(AppLocalization.string("未填写完整教程。可在编辑页补充从准备到验收的全流程说明。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(renderedBody)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            if !attachments.isEmpty {
                ConstructionMethodAttachmentCarousel(
                    attachments: attachments,
                    onPreview: { attachment in
                        onPreviewAttachment?(attachment)
                    }
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ConstructionMethodAttachmentCarousel: View {
    let attachments: [QuickNoteAttachment]
    let onPreview: (QuickNoteAttachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(attachments) { attachment in
                    Button {
                        onPreview(attachment)
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(.secondarySystemBackground))
                            QuickNoteAttachmentThumbnail(attachment: attachment, maxPointSize: 220) {
                                Image(systemName: attachment.attachmentKind.systemImage)
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            if attachment.attachmentKind == .video {
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.45))
                                    .padding(8)
                            }
                        }
                        .frame(width: 220, height: 144)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ConstructionMethodDetailBlock: View {
    private struct NumberedLine: Identifiable {
        let id: String
        let number: Int
        let text: String
    }

    let title: String
    let systemImage: String
    let lines: [String]
    var isCheckable = false
    var showOnlyPendingItems = false

    @State private var checkedIndexes: Set<Int> = []
    @State private var showCompletedItems = false

    private var sanitizedLines: [String] {
        lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var completedCount: Int {
        checkedIndexes.intersection(Set(sanitizedLines.indices)).count
    }

    private var pendingLines: [NumberedLine] {
        numberedLines.filter { !checkedIndexes.contains($0.number - 1) }
    }

    private var completedLines: [NumberedLine] {
        numberedLines.filter { checkedIndexes.contains($0.number - 1) }
    }

    private var numberedLines: [NumberedLine] {
        var occurrenceByLine: [String: Int] = [:]
        return sanitizedLines.enumerated().map { index, line in
            let nextOccurrence = occurrenceByLine[line, default: 0] + 1
            occurrenceByLine[line] = nextOccurrence
            return NumberedLine(
                id: "\(line)#\(nextOccurrence)",
                number: index + 1,
                text: line
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                Spacer()
                if isCheckable, !sanitizedLines.isEmpty {
                    let isAllDone = completedCount == sanitizedLines.count
                    Text("\(completedCount)/\(sanitizedLines.count)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isAllDone ? Color.appSuccess : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(isAllDone ? Color.appSuccess.opacity(0.14) : Color(uiColor: .tertiarySystemFill))
                        )
                    if completedCount > 0 {
                        Button {
                            AppHaptics.impact(.light)
                            checkedIndexes.removeAll()
                        } label: {
                            Text(AppLocalization.string("重置"))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.appPrimaryAction)
                    }
                }
            }
            if isCheckable, !sanitizedLines.isEmpty {
                ProgressView(value: Double(completedCount), total: Double(sanitizedLines.count))
                    .tint(completedCount == sanitizedLines.count ? Color.appSuccess : Color.appPrimaryAction)
            }
            if sanitizedLines.isEmpty {
                Text(AppLocalization.string("未填写"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if isCheckable {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(pendingLines) { line in
                            checkableLineRow(index: line.number - 1, line: line.text, isChecked: false)
                        }
                        if showOnlyPendingItems {
                            if !completedLines.isEmpty {
                                Text(String(format: AppLocalization.string("已隐藏 %lld 项已完成内容"), Int64(completedLines.count)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            if !completedLines.isEmpty {
                                DisclosureGroup(String(format: AppLocalization.string("已完成 %lld 项"), Int64(completedLines.count)), isExpanded: $showCompletedItems) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(completedLines) { line in
                                            checkableLineRow(index: line.number - 1, line: line.text, isChecked: true)
                                        }
                                    }
                                    .padding(.top, 6)
                                }
                                .font(.caption)
                                .tint(.secondary)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(numberedLines) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(line.number).")
                                    .foregroundStyle(.secondary)
                                Text(line.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        }
        .onChange(of: sanitizedLines) { _, _ in
            checkedIndexes.removeAll()
            showCompletedItems = false
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func toggleChecked(_ index: Int) {
        if checkedIndexes.contains(index) {
            checkedIndexes.remove(index)
        } else {
            checkedIndexes.insert(index)
        }
    }

    @ViewBuilder
    private func checkableLineRow(index: Int, line: String, isChecked: Bool) -> some View {
        Button {
            AppHaptics.impact(.light)
            toggleChecked(index)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChecked ? Color.appSuccess : .secondary)
                Text(line)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .strikethrough(isChecked, color: .secondary)
                    .foregroundStyle(isChecked ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ConstructionMethodAttachmentMiniStrip: View {
    let attachments: [QuickNoteAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments.prefix(3)) { attachment in
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.secondarySystemBackground))
                        QuickNoteAttachmentThumbnail(attachment: attachment, maxPointSize: 52) {
                            Image(systemName: attachment.attachmentKind.systemImage)
                                .foregroundStyle(.secondary)
                        }
                        if attachment.attachmentKind == .video {
                            Image(systemName: "play.circle.fill")
                                .font(.caption)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.45))
                        }
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if attachments.count > 3 {
                    Text("+\(attachments.count - 3)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
            .padding(.top, 2)
        }
    }
}
