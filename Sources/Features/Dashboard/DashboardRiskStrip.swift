import SwiftUI

struct DashboardRiskStrip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var isExpanded: Bool
    @ScaledMetric(relativeTo: .caption) private var expandedContentHeight: CGFloat = 220

    let hasDashboardRisk: Bool
    let pins: [DashboardRiskPin]
    var expandsInline = false

    private var previewPins: [DashboardRiskPin] {
        let priority: Set<String> = ["overdue", "todayTodos", "dataHealth", "backupOverdue", "negativeStock"]
        let prioritized = Array(pins.lazy.filter { priority.contains($0.id) }.prefix(2))
        return prioritized.isEmpty ? Array(pins.prefix(2)) : prioritized
    }

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: AppSpacing.tight, alignment: .top)]
        }
        return [GridItem(.adaptive(minimum: 150), spacing: AppSpacing.tight, alignment: .top)]
    }

    var body: some View {
        Group {
            if hasDashboardRisk {
                VStack(alignment: .leading, spacing: AppSpacing.tight * 0.5) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AppSpacing.tight) {
                            reminderSummary
                                .fixedSize(horizontal: true, vertical: true)
                            Spacer(minLength: AppSpacing.tight)
                            expansionButton
                                .fixedSize(horizontal: true, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            reminderSummary
                            expansionButton
                        }
                    }

                    if isExpanded && pins.count > previewPins.count {
                        expandedGrid
                    } else if !previewPins.isEmpty {
                        riskGrid(previewPins)
                    }
                }
            } else {
                HStack(spacing: AppSpacing.tight) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appSuccess)
                    Text(AppLocalization.string("今日无风险"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appSuccess)
                    Spacer()
                    Text(AppLocalization.string("继续保持"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, AppSpacing.normal)
                .padding(.vertical, AppSpacing.tight + 2)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .fill(Color.appSuccessSurfaceSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .stroke(Color.appSuccess.opacity(0.35), lineWidth: 1)
                )
            }
        }
        .onChange(of: hasDashboardRisk) { _, hasRisk in
            if !hasRisk { isExpanded = false }
        }
    }

    private var reminderSummary: some View {
        Text(String(format: AppLocalization.string("%lld 类提醒"), Int64(pins.count)))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var expansionButton: some View {
        if pins.count > previewPins.count {
            let hiddenCount = pins.count - previewPins.count
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: AppSpacing.tight * 0.5) {
                    Text(
                        isExpanded
                            ? AppLocalization.string("收起")
                            : String(format: AppLocalization.string("dashboard.risk.expandRemaining"), Int64(hiddenCount))
                    )
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                }
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.appPrimaryAction)
            .accessibilityLabel(AppLocalization.string(isExpanded ? "收起提醒" : "查看全部提醒"))
            .accessibilityValue(AppLocalization.string(isExpanded ? "已展开" : "已收起"))
            .accessibilityIdentifier("dashboard-risk-expansion-toggle")
        }
    }

    @ViewBuilder
    private var expandedGrid: some View {
        if expandsInline {
            // Use the page's existing scroller so large reminder text isn't clipped in a second viewport.
            riskGrid(pins)
        } else {
            ViewThatFits(in: .vertical) {
                riskGrid(pins).fixedSize(horizontal: false, vertical: true)
                ScrollView(.vertical) {
                    riskGrid(pins)
                }
                .scrollIndicators(.visible)
            }
            .frame(maxHeight: min(expandedContentHeight, 300), alignment: .top)
        }
    }

    private func riskGrid(_ displayedPins: [DashboardRiskPin]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.tight) {
            ForEach(displayedPins) { pin in
                DashboardRiskPill(
                    title: pin.title,
                    value: pin.value,
                    color: pin.color,
                    hasRisk: pin.hasRisk,
                    destination: pin.destination,
                    quickActions: pin.quickActions
                )
                .accessibilityIdentifier("dashboard-risk-\(pin.id)")
            }
        }
        .padding(.vertical, AppSpacing.tight * 0.25)
    }
}
