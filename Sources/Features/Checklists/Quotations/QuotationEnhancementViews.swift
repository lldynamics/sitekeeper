import SwiftUI

struct QuotationSectionInputField: View {
    @Binding var sectionName: String

    private static var presetSections: [String] {
        [
            AppLocalization.string("quote.section.preset.demolition"),
            AppLocalization.string("quote.section.preset.mep"),
            AppLocalization.string("quote.section.preset.masonry"),
            AppLocalization.string("quote.section.preset.carpentry"),
            AppLocalization.string("quote.section.preset.painting"),
            AppLocalization.string("quote.section.preset.management")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            LabeledContent(AppLocalization.string("quote.section.label")) {
                TextField(AppLocalization.string("quote.section.placeholder"), text: $sectionName)
                    .multilineTextAlignment(.trailing)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.tight) {
                    ForEach(Self.presetSections, id: \.self) { preset in
                        let selected = sectionName.trimmingCharacters(in: .whitespacesAndNewlines) == preset
                        Button(preset) {
                            sectionName = selected ? "" : preset
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .tint(selected ? Color.appPrimaryAction : .secondary)
                    }
                }
            }
        }
    }
}

struct QuotationExportTermsSection: View {
    @Binding var termsText: String
    @Binding var bankAccountInfo: String

    var body: some View {
        Section(AppLocalization.string("quote.termsSection.title")) {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                HStack {
                    Text(AppLocalization.string("quote.terms.label"))
                        .font(.subheadline)
                    Spacer()
                    Button(AppLocalization.string("quote.terms.fillDefault")) {
                        termsText = AppLocalization.string("quote.terms.defaultBody")
                    }
                    .font(.caption)
                }
                TextField(
                    AppLocalization.string("quote.terms.placeholder"),
                    text: $termsText,
                    axis: .vertical
                )
                .lineLimit(3...6)
            }
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                Text(AppLocalization.string("quote.bank.label"))
                    .font(.subheadline)
                TextField(
                    AppLocalization.string("quote.bank.placeholder"),
                    text: $bankAccountInfo,
                    axis: .vertical
                )
                .lineLimit(2...4)
            }
            Text(AppLocalization.string("quote.termsSection.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct QuotationMarginSection: View {
    let estimate: QuotationMarginEstimate
    let versionName: String
    @Binding var isExpanded: Bool

    var body: some View {
        Section(AppLocalization.string("quote.margin.title")) {
            Toggle(AppLocalization.string("quote.margin.toggle"), isOn: $isExpanded)
                .accessibilityIdentifier("quotation-internal-margin-toggle")
            if isExpanded {
                LabeledContent(AppLocalization.string("quote_business_selection_version"), value: versionName)
                if let total = estimate.quoteTotal {
                    LabeledContent(AppLocalization.string("quote_business_selection_amount"), value: AppPrivacyMask.displayMoney(total))
                }
                if let materialCost = estimate.materialCost {
                    LabeledContent(
                        AppLocalization.string("quote.margin.materialCost"),
                        value: AppPrivacyMask.displayMoney(materialCost)
                    )
                }
                if let laborCost = estimate.laborCost {
                    LabeledContent(
                        AppLocalization.string("quote.margin.laborCost"),
                        value: AppPrivacyMask.displayMoney(laborCost)
                    )
                }
                if let totalCost = estimate.estimatedTotalCost {
                    LabeledContent(
                        AppLocalization.string("quote.margin.totalCost"),
                        value: AppPrivacyMask.displayMoney(totalCost)
                    )
                }
                if let profit = estimate.estimatedGrossProfit {
                    LabeledContent(
                        AppLocalization.string("quote.margin.grossProfit"),
                        value: AppPrivacyMask.displayMoney(profit)
                    )
                    .foregroundStyle(profit.isNegative ? Color.appRisk : Color.appSuccess)
                }
                if let margin = estimate.estimatedMarginPercent {
                    let displayMargin = AppPrivacyMask.isEnabledForDisplay
                        ? AppPrivacyMask.placeholder
                        : "\(NSDecimalNumber(decimal: margin).stringValue)%"
                    LabeledContent(AppLocalization.string("quote.margin.rate"), value: displayMargin)
                        .font(.headline)
                        .foregroundStyle(margin < .zero ? Color.appRisk : Color.appPrimaryAction)
                } else {
                    Text(AppLocalization.string("quote.margin.incomplete"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text(AppLocalization.string("quote.margin.internalNotice"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
