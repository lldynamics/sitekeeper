import SitekeeperCalc
import SwiftUI

struct EarthworkCalcView: View {
    @State private var bottomLength: String
    @State private var bottomWidth = "4"
    @State private var depth = "2.5"
    @State private var slopeRatio = "0.33"
    @State private var workingMargin = "0.3"
    @State private var swellFactor = "1.25"
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @FocusState private var isInputFocused: Bool

    init(prefill: CADCalculatorPrefill? = nil) {
        if let len = prefill?.lengthMeters, len > 0 {
            _bottomLength = State(initialValue: String(format: "%.2f", len))
        } else {
            _bottomLength = State(initialValue: "10")
        }
    }

    private var lengthRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .requiredPositive, min: 0.1, max: 10_000, rangeMessage: AppLocalization.string("calc_earthwork_range_dim"))
    }
    private var depthRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .requiredPositive, min: 0.1, max: 100, rangeMessage: AppLocalization.string("calc_earthwork_range_depth"))
    }
    private var slopeRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .optionalNonNegative, min: 0, max: 5, rangeMessage: AppLocalization.string("calc_earthwork_range_slope"))
    }
    private var marginRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .optionalNonNegative, min: 0, max: 20, rangeMessage: AppLocalization.string("calc_earthwork_range_margin"))
    }
    private var swellRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .requiredPositive, min: 1.0, max: 2.5, rangeMessage: AppLocalization.string("calc_earthwork_range_swell"))
    }

    var body: some View {
        CalculatorForm(title: AppLocalization.string("calc_earthwork_title"), focus: $isInputFocused) {
            Section(AppLocalization.string("calc_earthwork_section_pit")) {
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_bottom_length"), placeholder: "10", unit: "m",
                    text: $bottomLength, rule: lengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
                )
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_bottom_width"), placeholder: "4", unit: "m",
                    text: $bottomWidth, rule: lengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
                )
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_depth"), placeholder: "2.5", unit: "m",
                    text: $depth, rule: depthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
                )
            }
            Section(AppLocalization.string("calc_earthwork_section_slope")) {
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_slope_ratio"), placeholder: "0.33", unit: "k",
                    text: $slopeRatio, rule: slopeRule, showWhenEmpty: false, focus: $isInputFocused
                )
                CalculatorPresetChips(
                    title: AppLocalization.string("calc_earthwork_slope_presets"),
                    options: ["0", "0.25", "0.33", "0.50", "0.75"],
                    selection: $slopeRatio
                )
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_working_margin"), placeholder: "0.3", unit: "m",
                    text: $workingMargin, rule: marginRule, showWhenEmpty: false, focus: $isInputFocused
                )
                CalculatorInputField(
                    title: AppLocalization.string("calc_earthwork_swell_factor"), placeholder: "1.25", unit: "Ks",
                    text: $swellFactor, rule: swellRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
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
                CalculatorResultPanel(cardTitle: AppLocalization.string("calc_earthwork_result_title"), result: resultModel)
            }
        }
        .liveCalculator(
            [bottomLength, bottomWidth, depth, slopeRatio, workingMargin, swellFactor],
            result: resultModel,
            focus: $isInputFocused,
            parameters: [
                .number(.earthworkSlope, $slopeRatio, "0.33", slopeRule),
                .number(.earthworkMargin, $workingMargin, "0.3", marginRule),
                .number(.earthworkSwell, $swellFactor, "1.25", swellRule)
            ],
            calculate: calc
        )
    }

    private func calc() {
        let lv = lengthRule.validate(bottomLength)
        let wv = lengthRule.validate(bottomWidth)
        let hv = depthRule.validate(depth)
        let kv = slopeRule.validate(slopeRatio)
        let cv = marginRule.validate(workingMargin)
        let sv = swellRule.validate(swellFactor)
        guard let l = lv.doubleValue, let w = wv.doubleValue, let h = hv.doubleValue,
              let s = sv.doubleValue, kv.errorMessage == nil, cv.errorMessage == nil else {
            resultModel = nil
            return
        }
        let k = kv.doubleValue ?? 0
        let c = cv.doubleValue ?? 0
        switch EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: l, bottomWidth: w, depth: h, slopeRatio: k, workingMargin: c, swellFactor: s
        ) {
        case .failure:
            resultModel = nil
        case .success(let m):
            let items: [CalculationResult.ResultItem] = [
                CalculationResult.item(AppLocalization.string("calc_earthwork_natural_volume"), String(format: "%.2f m³", m.naturalVolumeM3), status: .pass),
                CalculationResult.item(AppLocalization.string("calc_earthwork_loose_volume"), String(format: "%.2f m³", m.looseVolumeM3)),
                CalculationResult.item(AppLocalization.string("calc_earthwork_bottom_size"), String(format: "%.2f × %.2f m (%.2f m²)", m.effectiveBottomLength, m.effectiveBottomWidth, m.bottomArea)),
                CalculationResult.item(AppLocalization.string("calc_earthwork_top_size"), String(format: "%.2f × %.2f m (%.2f m²)", m.topLength, m.topWidth, m.topArea))
            ]
            resultModel = .singleSection(
                headline: String(format: AppLocalization.string("calc_earthwork_headline_fmt"), m.naturalVolumeM3),
                formula: "V = h ÷ 6 × (A₁ + A₂ + 4Aₘ)",
                items: items
            )
            resultModel?.structuredMaterialItems = [
                CalculatorMaterialDraft(
                    name: AppLocalization.string("calc_earthwork_material_name"),
                    quantity: NumericInputSupport.quantity(String(format: "%.2f", m.naturalVolumeM3)),
                    unit: "m³"
                )
            ]
            resultModel?.historyDraft = .init(
                tool: AppLocalization.string("calc_earthwork_title"),
                input: String(format: "%.2f×%.2f×%.2fm k=%.2f c=%.2fm", l, w, h, k, c),
                result: String(format: "%.2f m³ / %.2f m³", m.naturalVolumeM3, m.looseVolumeM3)
            )
        }
    }
}
