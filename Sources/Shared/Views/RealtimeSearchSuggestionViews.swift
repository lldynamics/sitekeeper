import SwiftUI

struct InlineSearchField<TrailingContent: View>: View {
    @Binding var text: String
    let prompt: String
    var shortPrompt: String?
    @ViewBuilder var trailingContent: TrailingContent

    var body: some View {
        HStack(spacing: AppSpacing.tight) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: shortPrompt.map { Text(verbatim: $0) })
                .accessibilityLabel(Text(verbatim: prompt))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .frame(minHeight: 44)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalization.string("清空搜索"))
            }
            trailingContent
        }
        .padding(.leading, AppSpacing.normal)
        .padding(.trailing, AppSpacing.tight)
        .padding(.vertical, 2)
    }
}

struct InlineSearchPanel<TrailingContent: View>: View {
    @Binding var text: String
    let prompt: String
    let shortPrompt: String?
    var suggestions: [RealtimeSearchSuggestion] = []
    let isSearching: Bool
    var emptyStateText: String = AppLocalization.string("未找到匹配内容")
    var materialTone: AppSurfaceTone = .grouped
    var shadow: AppSurfaceShadow = .card
    var trailingContent: TrailingContent
    let onSelectSuggestion: (RealtimeSearchSuggestion) -> Void

    init(
        text: Binding<String>,
        prompt: String,
        shortPrompt: String? = nil,
        suggestions: [RealtimeSearchSuggestion] = [],
        isSearching: Bool = false,
        emptyStateText: String = AppLocalization.string("未找到匹配内容"),
        materialTone: AppSurfaceTone = .grouped,
        shadow: AppSurfaceShadow = .card,
        @ViewBuilder trailingContent: () -> TrailingContent,
        onSelectSuggestion: @escaping (RealtimeSearchSuggestion) -> Void
    ) {
        self._text = text
        self.prompt = prompt
        self.shortPrompt = shortPrompt
        self.suggestions = suggestions
        self.isSearching = isSearching
        self.emptyStateText = emptyStateText
        self.materialTone = materialTone
        self.shadow = shadow
        self.trailingContent = trailingContent()
        self.onSelectSuggestion = onSelectSuggestion
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasSearchKeyword: Bool {
        !trimmedText.isEmpty
    }

    var body: some View {
        AppPanel(
            tone: materialTone,
            cornerRadius: 14,
            padding: 0,
            shadow: shadow,
            stroke: AppSurfaceDefaults.stroke
        ) {
            VStack(alignment: .leading, spacing: 0) {
                InlineSearchField(text: $text, prompt: prompt, shortPrompt: shortPrompt) {
                    trailingContent
                }

                if hasSearchKeyword {
                    Divider()
                        .padding(.horizontal, AppSpacing.normal)
                    if isSearching {
                        InlineSearchProgress()
                    } else if suggestions.isEmpty {
                        Label(emptyStateText, systemImage: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, AppSpacing.normal)
                            .padding(.vertical, AppSpacing.tight)
                            .accessibilityIdentifier("inline-search-empty")
                    } else {
                        RealtimeSearchSuggestionInlineList(
                            suggestions: suggestions,
                            onSelect: onSelectSuggestion,
                            useEmbeddedBackground: false
                        )
                    }
                }
            }
        }
    }
}

extension InlineSearchPanel where TrailingContent == EmptyView {
    init(
        text: Binding<String>,
        prompt: String,
        suggestions: [RealtimeSearchSuggestion] = [],
        emptyStateText: String = AppLocalization.string("未找到匹配内容"),
        materialTone: AppSurfaceTone = .grouped,
        onSelectSuggestion: @escaping (RealtimeSearchSuggestion) -> Void
    ) {
        self.init(
            text: text,
            prompt: prompt,
            suggestions: suggestions,
            emptyStateText: emptyStateText,
            materialTone: materialTone,
            trailingContent: { EmptyView() },
            onSelectSuggestion: onSelectSuggestion
        )
    }
}

struct InlineSearchProgress: View {
    var body: some View {
        HStack(spacing: AppSpacing.tight) {
            ProgressView().controlSize(.small)
            Text(AppLocalization.string("search.inProgress"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, AppSpacing.normal)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inline-search-progress")
    }
}

struct RealtimeSearchSuggestionRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let suggestion: RealtimeSearchSuggestion
    var showsChevron = true
    var rowPadding = EdgeInsets(top: AppSpacing.tight, leading: AppSpacing.normal, bottom: AppSpacing.tight, trailing: AppSpacing.normal)

    var body: some View {
        HStack(spacing: AppSpacing.tight) {
            Image(systemName: suggestion.category.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(suggestion.category.tintColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if !suggestion.subtitle.isEmpty {
                    Text(suggestion.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(rowPadding)
        .frame(minHeight: 44)
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct RealtimeSearchSuggestionInlineList: View {
    let suggestions: [RealtimeSearchSuggestion]
    let onSelect: (RealtimeSearchSuggestion) -> Void
    var useEmbeddedBackground = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                Button {
                    onSelect(suggestion)
                } label: {
                    RealtimeSearchSuggestionRow(
                        suggestion: suggestion,
                        showsChevron: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-suggestion-\(suggestion.id)")

                if index < suggestions.count - 1 {
                    Divider()
                        .padding(.leading, AppSpacing.normal + 20 + AppSpacing.tight)
                }
            }
        }
        .background(backgroundView)
    }

    @ViewBuilder
    private var backgroundView: some View {
        if useEmbeddedBackground {
            RoundedRectangle(cornerRadius: AppSpacing.normal - 2, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        }
    }
}
