import SwiftUI

struct WallAreaView: View {
    @State private var l1: String
    @State private var l2 = ""
    @State private var l3 = ""
    @State private var l4 = ""
    @State private var height = "2.8"
    @State private var doors = ""
    @State private var windows = ""
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @FocusState private var isInputFocused: Bool

    init(prefill: CADCalculatorPrefill? = nil) {
        if let value = prefill?.perimeterMeters ?? prefill?.lengthMeters, value > 0 {
            _l1 = State(initialValue: String(format: "%.2f", value))
        } else {
            _l1 = State(initialValue: "")
        }
    }

    private var wallLengthRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .optionalNonNegative,
            min: 0,
            max: 10_000,
            rangeMessage: CalculatorCopy.wallLengthRange
        )
    }

    private var heightRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 1.8,
            max: 20,
            rangeMessage: CalculatorCopy.wallHeightRange
        )
    }

    private var openingAreaRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .optionalNonNegative,
            min: 0,
            max: 5_000,
            rangeMessage: CalculatorCopy.wallOpeningRange
        )
    }

    var body: some View {
        CalculatorForm(title: CalculatorCopy.wallTool, focus: $isInputFocused) {
            Section(CalculatorCopy.wallDimensionSection) {
                CalculatorInputField(title: CalculatorCopy.wallLength1, placeholder: "0", unit: "m", text: $l1, rule: wallLengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorInputField(title: CalculatorCopy.wallLength2, placeholder: "0", unit: "m", text: $l2, rule: wallLengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorInputField(title: CalculatorCopy.wallLength3, placeholder: "0", unit: "m", text: $l3, rule: wallLengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorInputField(title: CalculatorCopy.wallLength4, placeholder: "0", unit: "m", text: $l4, rule: wallLengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorInputField(title: CalculatorCopy.wallHeight, placeholder: "2.8", unit: "m", text: $height, rule: heightRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorPresetChips(title: CalculatorCopy.wallHeightPreset, options: ["2.6", "2.8", "3.0", "3.2", "3.6"], selection: $height)
                if let wallLengthMessage {
                    CalculatorInlineNotice(message: wallLengthMessage, tone: .warning)
                }
            }
            Section(CalculatorCopy.wallOpeningSection) {
                CalculatorInputField(title: CalculatorCopy.wallDoorArea, placeholder: "0", unit: "m²", text: $doors, rule: openingAreaRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
                CalculatorInputField(title: CalculatorCopy.wallWindowArea, placeholder: "0", unit: "m²", text: $windows, rule: openingAreaRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused)
            }
            Section {
                CalculatorPrimaryActionButton(title: CalculatorCopy.actionCalculate) {
                    isInputFocused = false
                    didAttemptSubmit = true
                    calc()
                }
            }
            if let resultModel {
                CalculatorResultPanel(cardTitle: CalculatorCopy.wallResultTitle, result: resultModel)
            }
        }
        .liveCalculator([l1, l2, l3, l4, height, doors, windows], result: resultModel, focus: $isInputFocused, parameters: [
            .number(.wallHeight, $height, "2.8", heightRule)
        ], calculate: calc)
    }

    private func calc() {
        let rawWalls = [l1, l2, l3, l4]
        let walls = rawWalls.compactMap { rawValue -> Double? in
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return wallLengthRule.validate(rawValue).doubleValue
        }
        guard rawWalls.allSatisfy({ rawValue in
            rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || wallLengthRule.validate(rawValue).isValid
        }), walls.contains(where: { $0 > 0 }) else {
            presentError(CalculatorCopy.wallLengthRequired)
            return
        }
        guard let h = heightRule.validate(height).doubleValue else {
            presentError(CalculatorCopy.wallHeightRange)
            return
        }
        guard let d = optionalOpeningArea(doors), let w = optionalOpeningArea(windows) else {
            presentError(CalculatorCopy.wallOpeningRange)
            return
        }
        let perimeter = walls.reduce(0, +)
        let gross = perimeter * h
        let deduction = d + w
        guard deduction <= gross else {
            presentError(calculatorLoc("扣除门窗面积不能大于墙面毛面积。"))
            return
        }
        let net = max(gross - deduction, 0)
        resultModel = .singleSection(
            headline: calculatorLocFormat("净面积 %@", CalculatorFormatting.squareMeters(net)),
            formula: CalculatorResultCopy.wallAreaFormula(),
            items: [
                CalculationResult.item(CalculatorResultLabel.perimeter, CalculatorFormatting.meters(perimeter, digits: 2)),
                CalculationResult.item(CalculatorResultLabel.grossArea, CalculatorFormatting.squareMeters(gross)),
                CalculationResult.item(CalculatorResultLabel.deductionArea, CalculatorFormatting.squareMeters(deduction)),
                CalculationResult.item(CalculatorResultLabel.netArea, CalculatorFormatting.squareMeters(net), status: .pass),
            ]
        )
        resultModel?.historyDraft = .init(
            tool: CalculatorCopy.wallTool,
            input: CalculatorHistoryCopy.wallAreaInput(perimeter: perimeter, height: height, deduction: deduction),
            result: CalculatorHistoryCopy.areaResult(
                prefix: CalculatorResultLabel.netArea,
                value: net
            )
        )
    }

    private func optionalOpeningArea(_ rawValue: String) -> Double? {
        guard !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        return openingAreaRule.validate(rawValue).doubleValue
    }

    private var wallLengthMessage: String? {
        let values = [l1, l2, l3, l4]
            .compactMap { CalculatorInputParser.double($0) }
            .filter { $0 > 0 }
        return didAttemptSubmit && values.isEmpty ? CalculatorCopy.wallLengthRequiredHint : nil
    }

    private func presentError(_ message: String) {
        resultModel = .error(message)
    }
}
