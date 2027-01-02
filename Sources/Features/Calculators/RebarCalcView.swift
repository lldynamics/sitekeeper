import SwiftUI

struct RebarCalcView: View {
    @State private var dia = "12"
    @State private var len: String
    @State private var qty = "30"
    @State private var price = ""
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @FocusState private var isInputFocused: Bool

    init(prefill: CADCalculatorPrefill? = nil) {
        if let l = prefill?.lengthMeters, l > 0 {
            _len = State(initialValue: String(format: "%.2f", l))
        } else {
            _len = State(initialValue: "9")
        }
    }

    private var diameterRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 4,
            max: 80,
            rangeMessage: calculatorLoc("请输入 4–80")
        )
    }

    private var lengthRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 0.5,
            max: 100,
            rangeMessage: calculatorLoc("请输入 0.5–100")
        )
    }

    private var quantityRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 1,
            max: 100_000,
            rangeMessage: calculatorLoc("请输入 1–100000"),
            wholeNumberOnly: true,
            wholeNumberMessage: calculatorLoc("请输入整数")
        )
    }

    private var priceRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .amount,
            requirement: .optionalNonNegative,
            min: 0.1,
            max: 100_000,
            rangeMessage: calculatorLoc("请输入 0.1–100000")
        )
    }

    private var diameterValidation: NumericInputFieldValidation {
        diameterRule.validate(dia)
    }

    private var lengthValidation: NumericInputFieldValidation {
        lengthRule.validate(len)
    }

    private var quantityValidation: NumericInputFieldValidation {
        quantityRule.validate(qty)
    }

    private var priceValidation: NumericInputFieldValidation {
        priceRule.validate(price)
    }

    var body: some View {
        CalculatorForm(title: CalculatorCopy.rebarTool, focus: $isInputFocused) {
            Section(CalculatorCopy.rebarSpecSection) {
                CalculatorInputField(
                    title: CalculatorCopy.rebarDiameter,
                    placeholder: "12",
                    unit: "mm",
                    text: $dia,
                    rule: diameterRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.rebarCommonDiameter, options: ["6", "8", "10", "12", "14", "16", "20"], selection: $dia)
                CalculatorInputField(
                    title: CalculatorCopy.rebarLengthEach,
                    placeholder: "9",
                    unit: "m",
                    text: $len,
                    rule: lengthRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.rebarCommonLength, options: ["6", "9", "12"], selection: $len)
                CalculatorInputField(
                    title: CalculatorCopy.rebarQuantity,
                    placeholder: "30",
                    unit: CalculatorCopy.unitRoots,
                    text: $qty,
                    rule: quantityRule,
                    keyboardType: .numberPad,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.rebarCommonQuantity, options: ["10", "20", "30", "50", "100"], selection: $qty)
                CalculatorInputField(
                    title: CalculatorCopy.unitPrice,
                    placeholder: CalculatorCopy.optionalPlaceholder,
                    unit: CalculatorCopy.unitYuanPerKilogram,
                    text: $price,
                    rule: priceRule,
                    showWhenEmpty: false,
                    focus: $isInputFocused
                )
            }
            Section {
                CalculatorPrimaryActionButton(title: CalculatorCopy.actionEstimate) {
                    isInputFocused = false
                    didAttemptSubmit = true
                    calc()
                }
            }
            if let resultModel {
                CalculatorResultPanel(cardTitle: CalculatorCopy.rebarResultTitle, result: resultModel)
            }
        }
        .liveCalculator([dia, len, qty, price], result: resultModel, focus: $isInputFocused, parameters: [
            .number(.rebarDiameter, $dia, "12", diameterRule)
        ], calculate: calc)
    }

    private func calc() {
        guard let d = diameterValidation.doubleValue,
              let l = lengthValidation.doubleValue,
              let qValue = quantityValidation.doubleValue,
              priceValidation.errorMessage == nil else {
            resultModel = nil
            return
        }
        let q = qValue.rounded(.towardZero)
        let uw = d * d / 162
        let tw = uw * l * q
        var items: [CalculationResult.ResultItem] = [
            CalculationResult.item(CalculatorResultLabel.unitWeight, CalculatorFormatting.kilogramsPerMeter(uw)),
            CalculationResult.item(CalculatorResultLabel.totalWeight, CalculatorFormatting.kilograms(tw), status: .pass),
            CalculationResult.item(CalculatorResultLabel.tonnage, CalculatorFormatting.tons(tw / 1000)),
        ]
        if let p = priceValidation.doubleValue, p > 0 {
            items.append(CalculationResult.item(CalculatorResultLabel.estimatedCost, CalculatorFormatting.yuan(tw * p)))
        }
        resultModel = .singleSection(
            headline: "\(CalculatorCopy.totalWeightPrefix) \(CalculatorFormatting.kilograms(tw))",
            formula: CalculatorResultCopy.rebarFormula(),
            items: items
        )
        resultModel?.structuredMaterialItems = [
            CalculatorMaterialDraft(
                name: "\(CalculatorCopy.rebarTool) Ø\(dia)",
                quantity: NumericInputSupport.quantity(String(format: "%.2f", tw)),
                unit: "kg"
            )
        ]
        resultModel?.historyDraft = .init(
            tool: CalculatorCopy.rebarTool,
            input: CalculatorFormatting.rebarSpec(diameter: dia, length: len, quantity: qty),
            result: CalculatorHistoryCopy.weightResult(prefix: CalculatorCopy.totalWeightPrefix, value: tw)
        )
    }
}
