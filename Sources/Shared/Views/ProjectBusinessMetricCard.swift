import SwiftUI

struct ProjectBusinessCardMetric: Identifiable {
    let title: String
    let value: String
    var color: Color = .primary
    var action: (() -> Void)? = nil
    var accessibilityIdentifier: String? = nil
    var id: String { title }
}

struct ProjectBusinessMetricCard: View {
    let title: String
    let systemImage: String
    let tint: Color
    let metrics: [ProjectBusinessCardMetric]
    var action: (() -> Void)? = nil

    private var hasMetricActions: Bool {
        metrics.contains(where: { $0.action != nil })
    }

    var body: some View {
        Group {
            if let action, !hasMetricActions {
                Button(action: action) {
                    cardContent
                }
                .buttonStyle(.appCard)
            } else {
                cardContent
            }
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if let action, hasMetricActions {
                Button(action: action) {
                    HStack(spacing: AppSpacing.tight * 0.75) {
                        Image(systemName: systemImage)
                            .foregroundStyle(tint)
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: AppSpacing.tight * 0.75) {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    if action != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 2)
            }

            Divider()
                .overlay(Color.appEngineeringStroke.opacity(0.6))

            ForEach(metrics) { metric in
                if let metricAction = metric.action {
                    Button(action: metricAction) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(metric.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: AppSpacing.tight)
                            Text(metric.value)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(metric.color)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(metric.accessibilityIdentifier ?? "")
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(metric.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: AppSpacing.tight)
                        Text(metric.value)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(metric.color)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .topLeading)
        .padding(AppSpacing.normal)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
    }
}
