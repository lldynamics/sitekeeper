import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct CalculatorNumericFieldRule {
    let kind: NumericInputKind
    let requirement: NumericInputRequirement
    let min: Double?
    let max: Double?
    let rangeMessage: String?
    let wholeNumberOnly: Bool
    let wholeNumberMessage: String?

    init(
        kind: NumericInputKind,
        requirement: NumericInputRequirement,
        min: Double? = nil,
        max: Double? = nil,
        rangeMessage: String? = nil,
        wholeNumberOnly: Bool = false,
        wholeNumberMessage: String? = nil
    ) {
        self.kind = kind
        self.requirement = requirement
        self.min = min
        self.max = max
        self.rangeMessage = rangeMessage
        self.wholeNumberOnly = wholeNumberOnly
        self.wholeNumberMessage = wholeNumberMessage
    }

    func validate(_ text: String) -> NumericInputFieldValidation {
        let base = InputValidator.validateField(
            text,
            kind: kind,
            requirement: requirement,
            min: min,
            max: max,
            rangeMessage: rangeMessage
        )

        guard wholeNumberOnly,
              base.validation.error == nil,
              base.rangeErrorMessage == nil,
              let decimal = base.decimalValue else {
            return base
        }

        let value = NSDecimalNumber(decimal: decimal).doubleValue
        guard value.rounded(.towardZero) != value else {
            return base
        }

        return NumericInputFieldValidation(
            validation: base.validation,
            rangeErrorMessage: wholeNumberMessage ?? calculatorLoc("请输入整数")
        )
    }
}

struct CalculatorValidatedNumericField: View {
    let title: String
    let placeholder: String
    let unit: String?
    let rule: CalculatorNumericFieldRule
    let keyboardType: UIKeyboardType
    let showWhenEmpty: Bool

    @Binding private var text: String
    private let focusBinding: FocusState<Bool>.Binding?

    init(
        title: String,
        placeholder: String,
        unit: String? = nil,
        text: Binding<String>,
        rule: CalculatorNumericFieldRule,
        keyboardType: UIKeyboardType = .decimalPad,
        showWhenEmpty: Bool = false,
        focus: FocusState<Bool>.Binding? = nil
    ) {
        self.title = title
        self.placeholder = placeholder
        self.unit = unit
        _text = text
        self.rule = rule
        self.keyboardType = keyboardType
        self.showWhenEmpty = showWhenEmpty
        focusBinding = focus
    }

    var validation: NumericInputFieldValidation {
        rule.validate(text)
    }

    private var isFieldFocused: Bool {
        focusBinding?.wrappedValue == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                HStack(spacing: 6) {
                    field
                    if let unit, !unit.isEmpty {
                        Text(unit)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                        .fill(Color.appSubCardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                        .stroke(
                            shouldShowError
                                ? Color.appRisk
                                : (isFieldFocused ? Color.appPrimaryAction : Color.appEngineeringStroke),
                            lineWidth: (shouldShowError || isFieldFocused) ? 1.5 : 1
                        )
                )
            } label: {
                Text(title)
            }

            NumericInputFieldValidationHint(
                validation: validation,
                showWhenEmpty: showWhenEmpty
            )
        }
    }

    private var shouldShowError: Bool {
        guard validation.errorMessage != nil else { return false }
        return showWhenEmpty || !validation.isEmpty
    }

    @ViewBuilder
    private var field: some View {
        if let focusBinding {
            TextField(placeholder, text: $text.numericInput(rule.kind))
                .keyboardType(keyboardType)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused(focusBinding)
        } else {
            TextField(placeholder, text: $text.numericInput(rule.kind))
                .keyboardType(keyboardType)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }
}

typealias CalculatorInputField = CalculatorValidatedNumericField

struct CalculatorPrimaryActionButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.calculatorReview) private var review

    var body: some View {
        if let review {
            Button {
                review.show()
            } label: {
                HStack(spacing: AppSpacing.tight) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(review.headline)
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(Color.appPrimaryAction)
                            .fixedSize(horizontal: false, vertical: true)
                        Label(calculatorLoc("查看明细与保存选项"), systemImage: "chevron.down")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.appPrimaryAction)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, AppSpacing.normal)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .fill(Color.appPrimarySurfaceSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .stroke(Color.appPrimaryAction.opacity(0.45), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.appCard)
        } else {
            Button(action: action) {
                Text(title)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.appProminent())
        }
    }
}

struct CalculatorInlineNotice: View {
    let message: String
    var tone: InlineNoticeTone = .info

    var body: some View {
        InlineNotice(
            title: calculatorLoc("提示"),
            message: message,
            tone: tone
        )
    }
}

struct CalculatorResultPanel: View {
    let sectionTitle: String
    let cardTitle: String
    let result: CalculationResult

    init(
        sectionTitle: String = calculatorLoc("结果"),
        cardTitle: String,
        result: CalculationResult
    ) {
        self.sectionTitle = sectionTitle
        self.cardTitle = cardTitle
        self.result = result
    }

    var body: some View {
        Section(sectionTitle) {
            if result.historyDraft == nil, result.primaryStatus == .fail {
                Text(result.headline)
                    .foregroundStyle(.appRisk)
            } else {
                CalculatorResultCard(title: cardTitle, result: result)
                    .id("calculator-result")
            }
        }
    }
}

struct CalculatorForm<Content: View>: View {
    @Environment(\.calculatorReview) private var review
    let title: String
    private let focusBinding: FocusState<Bool>.Binding?
    @ViewBuilder let content: Content

    init(
        title: String,
        focus: FocusState<Bool>.Binding? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        focusBinding = focus
        self.content = content()
    }

    var body: some View {
        Form {
            content
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .appKeyboardToolbar(hasFocusedField: focusBinding?.wrappedValue == true) {
            if let focusBinding {
                HStack(spacing: 12) {
                    if focusBinding.wrappedValue, let review {
                        Button(action: review.show) {
                            HStack(spacing: 6) {
                                Text(calculatorLoc("实时结果"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(review.headline)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                Image(systemName: "chevron.down")
                                    .font(.caption)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("calculator-live-preview")
                    } else {
                        Spacer(minLength: 0)
                    }
                    KeyboardDismissToolbar {
                        focusBinding.wrappedValue = false
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }
}

struct CalculatorPresetChips: View {
    let title: String
    let options: [String]
    @Binding var selection: String

    var body: some View {
        HStack(alignment: .center, spacing: AppSpacing.tight) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { option in
                        let isSelected = selection == option
                        Button {
                            selection = option
                            AppHaptics.impact(.light, intensity: 0.65)
                        } label: {
                            Text(option)
                                .font(.caption.weight(isSelected ? .bold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
                                )
                                .frame(minHeight: 44)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.appCard)
                        .accessibilityLabel("\(title) \(option)")
                        .accessibilityValue(isSelected ? calculatorLoc("已选中") : calculatorLoc("未选中"))
                        .accessibilityHint(calculatorLoc("双击切换"))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }
}
