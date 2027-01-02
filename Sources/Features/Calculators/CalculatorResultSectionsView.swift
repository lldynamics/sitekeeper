import SwiftUI

struct CalculatorResultSectionsView: View {
    let sections: [CalculationResult.ResultSection]

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.normal) {
            ForEach(sections, id: \.id) { section in
                CalculatorResultSectionView(section: section)
            }
        }
    }
}

private struct CalculatorResultSectionView: View {
    let section: CalculationResult.ResultSection

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if !section.title.isEmpty {
                Text(section.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(section.items, id: \.id) { item in
                    CalculatorResultItemRow(item: item)
                }
            }
        }
    }
}

private struct CalculatorResultItemRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: CalculationResult.ResultItem

    private var valueBadge: some View {
        HStack(spacing: 6) {
            if item.status != .normal {
                Circle()
                    .fill(item.status.valueColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(item.value)
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                .foregroundStyle(item.status.valueColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    valueBadge
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.tight) {
                        Text(item.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        valueBadge
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        valueBadge
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                .fill(item.status == .normal ? Color.appSubCardBackground : item.status.rowBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 0.75)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(calculatorLocFormat("%@，%@", item.label, item.value))
        .accessibilityValue(accessibilityStatus(item.status))
    }

    private func accessibilityStatus(_ status: CalculationResult.ResultStatus) -> String {
        switch status {
        case .normal:
            return calculatorLoc("普通结果")
        case .pass:
            return calculatorLoc("通过")
        case .warning:
            return calculatorLoc("关注")
        case .fail:
            return calculatorLoc("不通过")
        }
    }
}
