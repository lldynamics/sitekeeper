import SitekeeperCalc
import SwiftUI

struct BreakerSelectView: View {
    @State private var calcCurrent = ""
    @State private var loadTypeRawValue: String = LoadType.socket.rawValue
    @State private var resultModel: CalculationResult?
    @State private var didAttemptSubmit = false
    @FocusState private var isInputFocused: Bool

    private var currentRule: CalculatorNumericFieldRule {
        CalculatorNumericFieldRule(
            kind: .quantity,
            requirement: .requiredPositive,
            min: 0.1,
            max: 100_000,
            rangeMessage: CalculatorCopy.breakerCurrentRange
        )
    }

    private var currentValidation: NumericInputFieldValidation {
        currentRule.validate(calcCurrent)
    }

    private var loadType: LoadType {
        StringEnumFallback.value(loadTypeRawValue, default: LoadType.socket)
    }

    var body: some View {
        CalculatorForm(title: CalculatorCopy.breakerTool, focus: $isInputFocused) {
            Section(CalculatorCopy.breakerLoadSection) {
                CalculatorInputField(
                    title: CalculatorCopy.breakerCurrent,
                    placeholder: CalculatorCopy.breakerCurrentPlaceholder,
                    unit: "A",
                    text: $calcCurrent,
                    rule: currentRule,
                    showWhenEmpty: didAttemptSubmit,
                    focus: $isInputFocused
                )
                CalculatorPresetChips(
                    title: CalculatorCopy.breakerCommonCurrent,
                    options: ["16", "20", "25", "32", "40", "63"],
                    selection: $calcCurrent
                )
                Picker(CalculatorCopy.breakerLoadType, selection: $loadTypeRawValue) {
                    ForEach(LoadType.allCases, id: \.self) { Text($0.displayName).tag($0.rawValue) }
                }
            }
            Section(CalculatorCopy.breakerReferenceSection) {
                CalculatorInlineNotice(
                    message: CalculatorResultCopy.breakerReference(
                        loadType: loadType.displayName,
                        factor: loadType.factor
                    )
                )
            }
            Section {
                CalculatorPrimaryActionButton(title: CalculatorCopy.actionSelect) {
                    isInputFocused = false
                    didAttemptSubmit = true
                    select()
                }
            }
            if let resultModel {
                CalculatorResultPanel(
                    sectionTitle: CalculatorCopy.breakerResultSection,
                    cardTitle: CalculatorCopy.breakerResultTitle,
                    result: resultModel
                )
            }
        }
        .liveCalculator([calcCurrent, loadTypeRawValue], result: resultModel, focus: $isInputFocused, parameters: [
            .raw(.breakerLoad, $loadTypeRawValue, LoadType.socket)
        ], calculate: select)
    }

    private func select() {
        guard let i = currentValidation.doubleValue else {
            resultModel = didAttemptSubmit ? .error(CalculatorCopy.breakerCurrentRequired) : nil
            return
        }
        let rated = i * loadType.factor
        guard let breaker = EngineeringCalculations.recommendedBreaker(
            current: i,
            safetyFactor: loadType.factor
        ) else {
            presentError(
                calculatorLocFormat(
                    "计算整定值 %@ 已超出 250A 标准表，请按设计选用更高规格并校核保护配合。",
                    CalculatorFormatting.amperes(rated, digits: 1)
                )
            )
            return
        }
        let rcdRecommended = loadType == .socket
        let warning = rated > 100
        resultModel = .singleSection(
            headline: CalculatorResultCopy.breakerHeadline(breaker: breaker, poles: loadType.poles),
            formula: CalculatorResultCopy.breakerFormula(),
            items: [
                CalculationResult.item(
                    CalculatorResultLabel.current,
                    CalculatorFormatting.amperes(i, digits: 1)
                ),
                CalculationResult.item(
                    CalculatorResultLabel.currentRating,
                    CalculatorFormatting.amperes(rated, digits: 1),
                    status: warning ? .warning : .pass
                ),
                CalculationResult.item(
                    CalculatorResultLabel.rcdAdvice,
                    CalculatorResultCopy.breakerRcdAdvice(recommended: rcdRecommended),
                    status: rcdRecommended ? .pass : .normal
                ),
            ]
        )
        resultModel?.historyDraft = .init(
            tool: CalculatorCopy.breakerTool,
            input: CalculatorHistoryCopy.breakerInput(
                current: i,
                loadType: loadType.displayName
            ),
            result: CalculatorHistoryCopy.breakerResult(breaker)
        )
    }

    private func presentError(_ message: String) {
        resultModel = .error(message)
    }
}

enum LoadType: String, CaseIterable {
    case socket
    case power

    var displayName: String {
        switch self {
        case .socket: CalculatorCopy.breakerSocketLoad
        case .power: CalculatorCopy.breakerPowerLoad
        }
    }
    var factor: Double { switch self { case .socket: 1.25
    case .power: 1.5 } }
    var poles: String { switch self { case .socket: "1P+N"
    case .power: "3P" } }
}
