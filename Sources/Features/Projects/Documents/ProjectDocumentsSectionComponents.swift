import SwiftUI

struct ProjectDocumentMatchSuggestionsView: View {
    let matches: [DocumentFinancialMatch]
    let onLink: (UUID, UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            Label(AppLocalization.string("缺票自动匹配建议"), systemImage: "wand.and.stars")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appWarning)
            ForEach(matches) { match in
                if match.id != matches.first?.id {
                    Divider()
                }
                HStack(alignment: .center, spacing: AppSpacing.tight) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(match.document.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("\(Formatters.displayDateText(match.record.date)) · \(match.record.counterparty.isEmpty ? AppLocalization.string("未填写单位") : match.record.counterparty)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(String(format: AppLocalization.string("建议关联 %@"), AppPrivacyMask.displayMoney(match.record.amount)))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        AppHaptics.impact(.light)
                        onLink(match.document.id, match.record.id)
                    } label: {
                        Text(AppLocalization.string("关联"))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                    }
                    .buttonStyle(.appProminent())
                }
            }
        }
        .padding(AppSpacing.tight)
        .background(
            RoundedRectangle(cornerRadius: AppSpacing.tight, style: .continuous)
                .fill(Color.appPeachSurfaceSubtle)
        )
    }
}

struct ProjectDocumentChecklistRowView: View {
    let item: DocumentArchiveChecklistItem

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.normal) {
            Image(systemName: item.systemImage)
                .font(.callout)
                .foregroundStyle(item.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.category.displayName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Text(item.detailText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(item.statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(item.tint)
        }
    }
}

struct ProjectDocumentStageRecommendationCard: View {
    let stageDisplayName: String
    let missingCategories: [ProjectDocumentCategory]
    let onApply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            Label(
                String(format: AppLocalization.string("%@建议补开 %lld 类"), stageDisplayName, Int64(missingCategories.count)),
                systemImage: "wand.and.stars"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.appPrimaryAction)

            Text(missingCategories.map(\.displayName).joined(separator: AppLocalization.string("、")))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button {
                onApply()
            } label: {
                Label(AppLocalization.string("启用阶段推荐"), systemImage: "checklist.checked")
            }
            .buttonStyle(.bordered)
            .font(.caption.weight(.semibold))
        }
        .padding(AppSpacing.tight)
        .background(
            RoundedRectangle(cornerRadius: AppSpacing.tight, style: .continuous)
                .fill(Color.appPeachSurfaceSubtle)
        )
    }
}
