import SitekeeperCalc
import SwiftUI

struct SteelSectionCalcView: View {
    private typealias Category = EngineeringCalculations.StructuralSteelCategory

    @State private var category: Category = .hBeam
    @State private var selectedSpecID: String = EngineeringCalculations.structuralSteelPresets(for: .hBeam).first?.id ?? ""
    @State private var lengthMeters: String
    @State private var quantity = "10"
    @State private var pricePerTon = ""
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @FocusState private var isInputFocused: Bool

    init(prefill: CADCalculatorPrefill? = nil) {
        if let len = prefill?.lengthMeters, len > 0 {
            _lengthMeters = State(initialValue: String(format: "%.2f", len))
        } else {
            _lengthMeters = State(initialValue: "6")
        }
    }

    private var presets: [EngineeringCalculations.StructuralSteelSpec] {
        EngineeringCalculations.structuralSteelPresets(for: category)
    }

    private var activeSpec: EngineeringCalculations.StructuralSteelSpec? {
        presets.first(where: { $0.id == selectedSpecID }) ?? presets.first
    }

    private var lengthRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .quantity, requirement: .requiredPositive, min: 0.1, max: 1_000, rangeMessage: AppLocalization.string("calc_steel_range_length"))
    }
    private var qtyRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity, requirement: .requiredPositive, min: 1, max: 100_000,
            rangeMessage: calculatorLoc("请输入 1–100000"), wholeNumberOnly: true,
            wholeNumberMessage: calculatorLoc("请输入整数")
        )
    }
    private var priceRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(kind: .amount, requirement: .optionalNonNegative, min: 1, max: 1_000_000, rangeMessage: AppLocalization.string("calc_steel_range_price"))
    }

    private func categoryTitle(_ cat: Category) -> String {
        switch cat {
        case .hBeam: AppLocalization.string("calc_steel_cat_hbeam")
        case .iBeam: AppLocalization.string("calc_steel_cat_ibeam")
        case .channel: AppLocalization.string("calc_steel_cat_channel")
        case .equalAngle: AppLocalization.string("calc_steel_cat_angle")
        case .rectangularTube: AppLocalization.string("calc_steel_cat_rect_tube")
        case .roundPipe: AppLocalization.string("calc_steel_cat_round_pipe")
        }
    }

    var body: some View {
        CalculatorForm(title: AppLocalization.string("calc_steel_title"), focus: $isInputFocused) {
            Section(AppLocalization.string("calc_steel_section_spec")) {
                Picker(AppLocalization.string("calc_steel_category"), selection: $category) {
                    ForEach(Category.allCases) { item in
                        Text(categoryTitle(item)).tag(item)
                    }
                }
                .onChange(of: category) { _, next in
                    selectedSpecID = EngineeringCalculations.structuralSteelPresets(for: next).first?.id ?? ""
                }
                Picker(AppLocalization.string("calc_steel_spec"), selection: $selectedSpecID) {
                    ForEach(presets) { spec in
                        Text("\(spec.label) (\(String(format: "%.2f", spec.unitWeightKgPerM)) kg/m)").tag(spec.id)
                    }
                }
                CalculatorInputField(
                    title: CalculatorCopy.rebarLengthEach, placeholder: "6", unit: "m",
                    text: $lengthMeters, rule: lengthRule, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.rebarCommonLength, options: ["6", "9", "12"], selection: $lengthMeters)
                CalculatorInputField(
                    title: CalculatorCopy.rebarQuantity, placeholder: "10", unit: CalculatorCopy.unitRoots,
                    text: $quantity, rule: qtyRule, keyboardType: .numberPad, showWhenEmpty: didAttemptSubmit, focus: $isInputFocused
                )
                CalculatorInputField(
                    title: AppLocalization.string("calc_steel_price_ton"), placeholder: CalculatorCopy.optionalPlaceholder,
                    unit: AppLocalization.string("calc_steel_unit_yuan_ton"),
                    text: $pricePerTon, rule: priceRule, showWhenEmpty: false, focus: $isInputFocused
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
                CalculatorResultPanel(cardTitle: AppLocalization.string("calc_steel_result_title"), result: resultModel)
            }
        }
        .liveCalculator(
            [category.rawValue, selectedSpecID, lengthMeters, quantity, pricePerTon],
            result: resultModel,
            focus: $isInputFocused,
            parameters: [
                .unit(.steelSectionCategory, $category, .hBeam)
            ],
            calculate: calc
        )
    }

    private func calc() {
        let lv = lengthRule.validate(lengthMeters)
        let qv = qtyRule.validate(quantity)
        let pv = priceRule.validate(pricePerTon)
        guard let spec = activeSpec, let len = lv.doubleValue, let qty = qv.doubleValue,
              pv.errorMessage == nil else {
            resultModel = nil
            return
        }
        switch EngineeringCalculations.structuralSteelWeightValidated(
            unitWeightKgPerM: spec.unitWeightKgPerM,
            lengthMeters: len,
            quantity: qty.rounded(.towardZero)
        ) {
        case .failure:
            resultModel = nil
        case .success(let m):
            var items: [CalculationResult.ResultItem] = [
                CalculationResult.item(CalculatorResultLabel.unitWeight, CalculatorFormatting.kilogramsPerMeter(m.unitWeightKgPerM)),
                CalculationResult.item(AppLocalization.string("calc_steel_single_weight"), CalculatorFormatting.kilograms(m.singlePieceKg)),
                CalculationResult.item(CalculatorResultLabel.totalWeight, CalculatorFormatting.kilograms(m.totalWeightKg), status: .pass),
                CalculationResult.item(CalculatorResultLabel.tonnage, CalculatorFormatting.tons(m.tonnage, digits: 4))
            ]
            if let price = pv.doubleValue, price > 0 {
                items.append(CalculationResult.item(CalculatorResultLabel.estimatedCost, CalculatorFormatting.yuan(m.tonnage * price)))
            }
            resultModel = .singleSection(
                headline: "\(CalculatorCopy.totalWeightPrefix) \(CalculatorFormatting.kilograms(m.totalWeightKg))",
                formula: "W = w(kg/m) × L × N",
                items: items
            )
            resultModel?.structuredMaterialItems = [
                CalculatorMaterialDraft(
                    name: "\(categoryTitle(category)) \(spec.label)",
                    quantity: CalculatorFormatting.materialQuantity(m.tonnage < 0.001 ? m.totalWeightKg : m.tonnage),
                    unit: m.tonnage < 0.001 ? "kg" : AppLocalization.string("吨")
                )
            ]
            resultModel?.historyDraft = .init(
                tool: AppLocalization.string("calc_steel_title"),
                input: "\(categoryTitle(category)) \(spec.label) × \(lengthMeters)m × \(quantity)",
                result: "\(CalculatorFormatting.kilograms(m.totalWeightKg)) (\(CalculatorFormatting.tons(m.tonnage)))"
            )
        }
    }
}
