import SwiftUI

struct ProjectDetailCockpitTrack: Identifiable {
    let id: String
    let title: String
    let percentText: String
    let summaryText: String
    let progress: Double
    let tint: Color
}

struct ProjectDetailHeaderSection: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let project: Project
    @Binding var status: ProjectStatus
    let todayValue: String
    let todayColor: Color
    let riskValue: String
    let riskColor: Color
    let pendingValue: String
    let pendingColor: Color
    let deliveryValue: String
    let deliveryColor: Color
    var cockpitTracks: [ProjectDetailCockpitTrack] = []
    let showsStatus: Bool
    let onOpenToday: () -> Void
    let onOpenRisk: () -> Void
    let onOpenPending: () -> Void
    let onOpenDelivery: () -> Void
    var onOpenFinance: (() -> Void)? = nil
    var onOpenSchedule: (() -> Void)? = nil

    private var usesPadOverviewCards: Bool {
        horizontalSizeClass == .regular
    }

    private var projectTitleLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
            : AnyLayout(HStackLayout(alignment: .top, spacing: AppSpacing.tight))
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.normal) {
                projectTitleLayout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(project.name)
                            .font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(project.location.isEmpty ? AppLocalization.string("未填写地址") : project.location)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.tight) }
                    if showsStatus {
                        Picker(AppLocalization.string("状态"), selection: $status) {
                            ForEach(ProjectStatus.allCases, id: \.self) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Color.appPrimaryAction)
                    }
                }

                if !cockpitTracks.isEmpty {
                    cockpitProgressSection
                }

                overviewMetrics
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var cockpitProgressSection: some View {
        let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: usesPadOverviewCards ? 180 : 140), spacing: AppSpacing.tight)]
        LazyVGrid(columns: columns, spacing: AppSpacing.tight) {
            ForEach(cockpitTracks) { track in
                Button {
                    if track.id == "schedule" {
                        onOpenSchedule?()
                    } else {
                        onOpenFinance?()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(track.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            Spacer(minLength: 4)
                            Text(track.percentText)
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(track.tint)
                        }
                        ProgressView(value: track.progress, total: 1)
                            .tint(track.tint)
                            .accessibilityHidden(true)
                        Text(track.summaryText)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .fill(Color.appSubCardBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .stroke(Color.appEngineeringStroke, lineWidth: 1)
                    )
                }
                .buttonStyle(.appCard)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private var overviewMetrics: some View {
        if usesPadOverviewCards {
            let columns: [GridItem] = [
                GridItem(.flexible(), spacing: AppSpacing.normal),
                GridItem(.flexible(), spacing: AppSpacing.normal)
            ]
            LazyVGrid(columns: columns, spacing: AppSpacing.normal) {
                metricCard(
                    title: AppLocalization.string("今日"),
                    value: todayValue,
                    color: todayColor,
                    systemImage: "calendar.badge.clock",
                    action: onOpenToday
                )
                metricCard(
                    title: AppLocalization.string("风险"),
                    value: riskValue,
                    color: riskColor,
                    systemImage: "exclamationmark.triangle.fill",
                    action: onOpenRisk
                )
                metricCard(
                    title: AppLocalization.string("待处理"),
                    value: pendingValue,
                    color: pendingColor,
                    systemImage: "checklist",
                    action: onOpenPending
                )
                metricCard(
                    title: AppLocalization.string("交付"),
                    value: deliveryValue,
                    color: deliveryColor,
                    systemImage: "checkmark.seal.fill",
                    action: onOpenDelivery
                )
            }
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: AppSpacing.tight) {
                metric(AppLocalization.string("今日"), todayValue, todayColor, action: onOpenToday)
                metric(AppLocalization.string("风险"), riskValue, riskColor, action: onOpenRisk)
                metric(AppLocalization.string("待处理"), pendingValue, pendingColor, action: onOpenPending)
                metric(AppLocalization.string("交付"), deliveryValue, deliveryColor, action: onOpenDelivery)
            }
        } else {
            Grid(horizontalSpacing: AppSpacing.tight, verticalSpacing: AppSpacing.tight) {
                GridRow {
                    metric(AppLocalization.string("今日"), todayValue, todayColor, action: onOpenToday)
                    metric(AppLocalization.string("风险"), riskValue, riskColor, action: onOpenRisk)
                }
                GridRow {
                    metric(AppLocalization.string("待处理"), pendingValue, pendingColor, action: onOpenPending)
                    metric(AppLocalization.string("交付"), deliveryValue, deliveryColor, action: onOpenDelivery)
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .appListPrimaryTextLayout()
            }
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .padding(.horizontal, AppSpacing.normal - 2)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .fill(Color.appSubCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(Color.appEngineeringStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.appCard)
    }

    private func metricCard(title: String, value: String, color: Color, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                Label(title, systemImage: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .appListPrimaryTextLayout()
                Text(value)
                    .font(.headline.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .appListPrimaryTextLayout()
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .padding(.horizontal, AppSpacing.normal)
            .padding(.vertical, AppSpacing.tight)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .fill(Color.appSubCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(Color.appEngineeringStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.appCard)
    }
}
