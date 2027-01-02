import SwiftUI

struct ProjectDetailEntryShortcut: Identifiable {
    var id: String { title }
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let statusColor: Color
    let action: () -> Void
}

struct ProjectDetailEntryShortcutsView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .callout) private var scaledIconSize: CGFloat = 24
    let entries: [ProjectDetailEntryShortcut]

    private var usesWideLayout: Bool {
        horizontalSizeClass == .regular
    }

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        if usesWideLayout {
            return [GridItem(.adaptive(minimum: 176), spacing: AppSpacing.tight)]
        }
        return [
            GridItem(.flexible(), spacing: AppSpacing.tight),
            GridItem(.flexible(), spacing: AppSpacing.tight)
        ]
    }

    private var iconSize: CGFloat {
        max(scaledIconSize, usesWideLayout ? 30 : 28)
    }

    private var minHeight: CGFloat {
        usesWideLayout ? 72 : 56
    }

    private var horizontalPadding: CGFloat {
        usesWideLayout ? AppSpacing.normal : AppSpacing.tight
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: AppSpacing.tight) {
            ForEach(entries) { entry in
                Button(action: entry.action) {
                    HStack(spacing: AppSpacing.tight + 2) {
                        Image(systemName: entry.systemImage)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(entry.tint)
                            .frame(width: iconSize, height: iconSize)
                            .background(
                                RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                                    .fill(entry.tint.opacity(0.14))
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .font(usesWideLayout ? .subheadline.weight(.bold) : .caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(entry.subtitle)
                                .font((usesWideLayout ? Font.caption : Font.caption2).weight(.medium))
                                .foregroundStyle(entry.statusColor)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 8)
                    .background(Color.appSubCardBackground, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .stroke(Color.appEngineeringStroke, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(entry.title)，\(entry.subtitle)")
            }
        }
    }
}

struct ProjectNextStepSuggestion: Identifiable {
    enum Action {
        case addLog
        case records
        case finance
        case assets
    }

    let id = UUID()
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let action: Action
}

struct ProjectNextStepSuggestionsView: View {
    let suggestions: [ProjectNextStepSuggestion]
    let onAddLog: () -> Void
    let onOpenRecords: () -> Void
    let onOpenFinance: () -> Void
    let onOpenAssets: () -> Void

    var body: some View {
        if suggestions.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                Label(AppLocalization.string("当前项目状态良好"), systemImage: "checkmark.seal.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.appSuccess)
                Text(AppLocalization.string("暂无需要优先处理的日志、延期、回款或票据问题。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } else {
            ForEach(suggestions) { suggestion in
                Button {
                    perform(suggestion.action)
                } label: {
                    HStack(spacing: AppSpacing.normal) {
                        Image(systemName: suggestion.systemImage)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(suggestion.tint)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(suggestion.title)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(suggestion.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func perform(_ action: ProjectNextStepSuggestion.Action) {
        switch action {
        case .addLog:
            onAddLog()
        case .records:
            onOpenRecords()
        case .finance:
            onOpenFinance()
        case .assets:
            onOpenAssets()
        }
    }
}
