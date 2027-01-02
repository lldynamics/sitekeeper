import SwiftUI
import Charts

struct MaterialPriceSpikeRow: View {
    let detail: MaterialPriceSpikeDetail
    let projectName: String
    let onSetIgnored: (Bool) -> Void
    let onAdjustThreshold: () -> Void
    let onCreateReminder: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            NavigationLink {
                ProjectDetailView(projectId: detail.projectId)
            } label: {
                VStack(alignment: .leading, spacing: AppSpacing.tight * 0.625) {
                    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.tight) {
                        Text(spikeMaterialTitle(detail))
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Text("+\(spikeRatioText(detail))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(detail.isIgnored ? Color.secondary : Color.appOnFinance)
                            .padding(.horizontal, AppSpacing.tight)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(detail.isIgnored ? Color.appMutedSurface : Color.appFinance)
                            )
                    }

                    HStack(spacing: AppSpacing.tight) {
                        Label(projectName, systemImage: "building.2")
                        if detail.isIgnored {
                            Text(AppLocalization.string("已忽略"))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: AppSpacing.tight * 0.375) {
                        Text(String(
                            format: AppLocalization.string("上次 %@/%@（%@）"),
                            AppPrivacyMask.displayMoney(detail.previousPrice),
                            detail.unit,
                            spikeDisplayDate(detail.previousDate)
                        ))
                        Text(String(
                            format: AppLocalization.string("本次 %@/%@（%@）"),
                            AppPrivacyMask.displayMoney(detail.latestPrice),
                            detail.unit,
                            spikeDisplayDate(detail.latestDate)
                        ))
                        .foregroundStyle(.primary)
                    }
                    .font(.caption)
                    .monospacedDigit()

                    if !AppPrivacyMask.isEnabledForDisplay {
                        MaterialPriceSpikeMiniChart(detail: detail)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "eye.slash")
                                .font(.caption2)
                            Text(AppLocalization.string("dashboard.privacy.amountsHiddenNote"))
                                .font(.caption2)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: AppSpacing.tight) {
                Button {
                    onSetIgnored(!detail.isIgnored)
                } label: {
                    Label(detail.isIgnored ? AppLocalization.string("取消忽略") : AppLocalization.string("忽略本次"), systemImage: detail.isIgnored ? "arrow.uturn.backward.circle" : "eye.slash")
                }
                .tint(detail.isIgnored ? Color.appWarning : Color.secondary)

                Button {
                    onAdjustThreshold()
                } label: {
                    Label(AppLocalization.string("调整阈值"), systemImage: "slider.horizontal.3")
                }
                .tint(Color.appFinance)

                Button {
                    onCreateReminder()
                } label: {
                    Label(AppLocalization.string("生成采购提醒"), systemImage: "bell.badge")
                }
                .tint(Color.appWarning)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
        .contextMenu {
            Button(detail.isIgnored ? AppLocalization.string("取消忽略") : AppLocalization.string("忽略本次")) {
                onSetIgnored(!detail.isIgnored)
            }
            Button(AppLocalization.string("调整阈值")) {
                onAdjustThreshold()
            }
            Button(AppLocalization.string("生成采购提醒")) {
                onCreateReminder()
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(AppLocalization.string("提醒")) {
                onCreateReminder()
            }
            .tint(Color.appWarning)
            Button(AppLocalization.string("阈值")) {
                onAdjustThreshold()
            }
            .tint(Color.appFinance)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(detail.isIgnored ? AppLocalization.string("取消忽略") : AppLocalization.string("忽略")) {
                onSetIgnored(!detail.isIgnored)
            }
            .tint(detail.isIgnored ? Color.appWarning : Color.appMuted)
        }
    }
}

private struct MaterialPriceSpikePoint: Identifiable {
    let id: String
    let label: String
    let price: Double
}

private struct MaterialPriceSpikeMiniChart: View {
    let detail: MaterialPriceSpikeDetail

    private var points: [MaterialPriceSpikePoint] {
        let source: [MaterialPriceSpikePoint]
        if detail.priceHistory.count >= 2 {
            source = detail.priceHistory.map { entry in
                MaterialPriceSpikePoint(
                    id: entry.id,
                    label: spikeDisplayDate(entry.date),
                    price: NSDecimalNumber(decimal: entry.price.calculationValue).doubleValue
                )
            }
        } else {
            source = [
                .init(id: "previous", label: spikeDisplayDate(detail.previousDate), price: NSDecimalNumber(decimal: detail.previousPrice.calculationValue).doubleValue),
                .init(id: "latest", label: spikeDisplayDate(detail.latestDate), price: NSDecimalNumber(decimal: detail.latestPrice.calculationValue).doubleValue)
            ]
        }
        return source.filter { $0.price.isFinite && $0.price > 0 }
    }

    var body: some View {
        let chartPoints = points
        let minValue = chartPoints.map(\.price).min() ?? 0
        let maxValue = chartPoints.map(\.price).max() ?? 1
        let lowerBound = max(0, minValue * 0.9)
        let upperBound = max(maxValue * 1.08, lowerBound + 1)
        VStack(alignment: .leading, spacing: 2) {
            Chart(chartPoints) { point in
                LineMark(
                    x: .value("Point", point.id),
                    y: .value("Price", point.price)
                )
                .foregroundStyle(detail.isIgnored ? Color.secondary : Color.appFinance)
                .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(
                    x: .value("Point", point.id),
                    y: .value("Price", point.price)
                )
                .foregroundStyle(detail.isIgnored ? Color.secondary : Color.appFinance)
            }
            .chartYScale(domain: lowerBound ... upperBound)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 40)
            .padding(.vertical, 2)
            .accessibilityHidden(true)

            if chartPoints.count > 2 {
                Text(String(format: AppLocalization.string("price_spike.historyCountFormat"), Int64(chartPoints.count)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private func spikeRatioText(_ detail: MaterialPriceSpikeDetail) -> String {
    detail.ratio.formatted(.percent.precision(.fractionLength(1)))
}

func spikeMaterialTitle(_ detail: MaterialPriceSpikeDetail) -> String {
    let spec = detail.specification.trimmingCharacters(in: .whitespacesAndNewlines)
    if spec.isEmpty { return detail.materialName }
    return DashboardSubtitleBuilder.joined([detail.materialName, spec])
}

private func spikeDisplayDate(_ value: BusinessDateValue) -> String {
    return value.isEmpty ? AppLocalization.string("未记录日期") : Formatters.displayDateText(value)
}
