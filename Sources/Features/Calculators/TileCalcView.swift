import SitekeeperCalc
import SwiftUI

struct TileCalcView: View {
    @State private var rl: String
    @State private var rw: String
    @State private var tl = "600"
    @State private var tw = "600"
    @State private var waste = "8"
    @State private var box = "4"
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @State private var measuredArea: Double?

    private var areaNotice: String? {
        measuredArea.map { String(format: AppLocalization.string("cad.area.source"), CalculatorFormatting.squareMeters($0)) }
    }

    @FocusState private var isInputFocused: Bool

    init(prefill: CADCalculatorPrefill? = nil) {
        _measuredArea = State(initialValue: prefill?.areaSquareMeters.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
        if let l = prefill?.lengthMeters, let w = prefill?.widthMeters, l > 0, w > 0 {
            _rl = State(initialValue: NSDecimalNumber(value: l).stringValue)
            _rw = State(initialValue: NSDecimalNumber(value: w).stringValue)
        } else if let area = prefill?.areaSquareMeters, area.isFinite, area > 0 {
            let side = sqrt(area)
            _rl = State(initialValue: NSDecimalNumber(value: side).stringValue)
            _rw = State(initialValue: NSDecimalNumber(value: side).stringValue)
        } else if let l = prefill?.lengthMeters, l > 0 {
            _rl = State(initialValue: NSDecimalNumber(value: l).stringValue)
            _rw = State(initialValue: "4")
        } else {
            _rl = State(initialValue: "6")
            _rw = State(initialValue: "4")
        }
    }

    private var roomDimensionRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: measuredArea == nil ? 0.5 : 0,
            max: 10_000,
            rangeMessage: calculatorLoc("请输入 0.5–10000")
        )
    }

    private var tileDimensionRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 100,
            max: 2_000,
            rangeMessage: calculatorLoc("请输入 100–2000")
        )
    }

    private var wasteRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredNonNegative,
            min: 0,
            max: 30,
            rangeMessage: calculatorLoc("请输入 0–30")
        )
    }

    private var boxRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 1,
            max: 200,
            rangeMessage: calculatorLoc("请输入 1–200"),
            wholeNumberOnly: true,
            wholeNumberMessage: calculatorLoc("请输入整数")
        )
    }

    private var roomLengthValidation: NumericInputFieldValidation {
        roomDimensionRule.validate(rl)
    }

    private var roomWidthValidation: NumericInputFieldValidation {
        roomDimensionRule.validate(rw)
    }

    private var tileLengthValidation: NumericInputFieldValidation {
        tileDimensionRule.validate(tl)
    }

    private var tileWidthValidation: NumericInputFieldValidation {
        tileDimensionRule.validate(tw)
    }

    private var wasteValidation: NumericInputFieldValidation {
        wasteRule.validate(waste)
    }

    private var boxValidation: NumericInputFieldValidation {
        boxRule.validate(box)
    }

    var body: some View {
        CalculatorForm(title: CalculatorCopy.tileTool, focus: $isInputFocused) {
            Section(CalculatorCopy.tileRoomSection) {
                if let areaNotice { CalculatorInlineNotice(message: areaNotice) }
                CalculatorInputField(
                    title: CalculatorCopy.tileRoomLength,
                    placeholder: "6",
                    unit: "m",
                    text: $rl,
                    rule: roomDimensionRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.lengthPreset, options: ["4", "6", "8", "10"], selection: $rl)
                CalculatorInputField(
                    title: CalculatorCopy.tileRoomWidth,
                    placeholder: "4",
                    unit: "m",
                    text: $rw,
                    rule: roomDimensionRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.widthPreset, options: ["3", "4", "5", "6"], selection: $rw)
            }
            Section(CalculatorCopy.tileMaterialSection) {
                CalculatorInputField(
                    title: CalculatorCopy.tileLength,
                    placeholder: "600",
                    unit: "mm",
                    text: $tl,
                    rule: tileDimensionRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.commonLength, options: ["300", "600", "800"], selection: $tl)
                CalculatorInputField(
                    title: CalculatorCopy.tileWidth,
                    placeholder: "600",
                    unit: "mm",
                    text: $tw,
                    rule: tileDimensionRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.commonWidth, options: ["300", "600", "800"], selection: $tw)
                CalculatorInputField(
                    title: CalculatorCopy.tileWaste,
                    placeholder: "8",
                    unit: "%",
                    text: $waste,
                    rule: wasteRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.wastePreset, options: ["5", "8", "10", "12"], selection: $waste)
                CalculatorInputField(
                    title: CalculatorCopy.tileBoxPieces,
                    placeholder: "4",
                    unit: CalculatorCopy.unitPieces,
                    text: $box,
                    rule: boxRule,
                    keyboardType: .numberPad,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(title: CalculatorCopy.tileBoxPieces, options: ["4", "6", "8", "10"], selection: $box)
            }
            Section {
                CalculatorPrimaryActionButton(title: CalculatorCopy.actionEstimate) {
                    isInputFocused = false
                    didAttemptSubmit = true
                    calc()
                }
            }
            if let resultModel {
                CalculatorResultPanel(cardTitle: CalculatorCopy.tileResultTitle, result: resultModel)
            }
        }
        .onChange(of: [rl, rw]) { _, _ in measuredArea = nil }
        .liveCalculator([measuredArea.map { String($0) } ?? "", rl, rw, tl, tw, waste, box], result: resultModel, focus: $isInputFocused, parameters: [
            .number(.tileLength, $tl, "600", tileDimensionRule),
            .number(.tileWidth, $tw, "600", tileDimensionRule),
            .number(.tileWaste, $waste, "8", wasteRule),
            .number(.tileBox, $box, "4", boxRule)
        ], calculate: calc)
    }

    private func calc() {
        guard let roomLength = roomLengthValidation.decimalValue,
              let roomWidth = roomWidthValidation.decimalValue,
              let tileLength = tileLengthValidation.decimalValue,
              let tileWidth = tileWidthValidation.decimalValue,
              let wastePercent = wasteValidation.decimalValue,
              let boxPiecesValue = boxValidation.doubleValue else {
            resultModel = nil
            return
        }
        let boxPieces = Int(boxPiecesValue.rounded(.towardZero))
        guard let estimate = EngineeringCalculations.tileEstimate(
            roomLengthMeters: roomLength,
            roomWidthMeters: roomWidth,
            tileLengthMillimeters: tileLength,
            tileWidthMillimeters: tileWidth,
            wastePercent: wastePercent,
            piecesPerPackage: boxPieces,
            measuredArea: measuredArea.flatMap { Decimal(string: String($0)) }
        ) else {
            resultModel = nil
            return
        }
        presentEstimate(estimate)
    }

    private func presentEstimate(_ estimate: EngineeringCalculations.TileEstimateMetrics) {
        let area = estimate.floorArea
        let ra = estimate.adjustedArea
        let count = estimate.pieceCount
        let boxes = estimate.packageCount
        resultModel = .singleSection(
            headline: "\(CalculatorCopy.tileHeadlinePrefix) \(CalculatorFormatting.pieces(count)) / \(CalculatorFormatting.packages(boxes))",
            formula: CalculatorResultCopy.tileFormula(),
            items: [
                CalculationResult.item(CalculatorResultLabel.floorArea, CalculatorFormatting.squareMeters(area)),
                CalculationResult.item(CalculatorResultLabel.adjustedArea, CalculatorFormatting.squareMeters(ra)),
                CalculationResult.item(CalculatorResultLabel.adhesive, CalculatorFormatting.kilograms(estimate.adhesiveKg)),
                CalculationResult.item(CalculatorResultLabel.packageCount, CalculatorFormatting.packages(boxes), status: .pass),
            ]
        )
        resultModel?.structuredMaterialItems = [
            CalculatorMaterialDraft(
                name: CalculatorCopy.tileTool,
                quantity: NumericInputSupport.quantity("\(boxes)"),
                unit: calculatorLoc("箱")
            ),
            CalculatorMaterialDraft(
                name: CalculatorResultLabel.adhesive,
                quantity: NumericInputSupport.quantity(String(format: "%.1f", estimate.adhesiveKg)),
                unit: "kg"
            )
        ]
        resultModel?.historyDraft = .init(
            tool: CalculatorCopy.tileTool,
            input: (areaNotice.map { $0 + "\n" } ?? "") + CalculatorHistoryCopy.tileInput(
                roomLength: rl,
                roomWidth: rw,
                tileLength: tl,
                tileWidth: tw
            ),
            result: CalculatorHistoryCopy.tileResult(
                pieceCount: count,
                packageCount: boxes
            )
        )
    }
}
