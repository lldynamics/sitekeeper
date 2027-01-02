import SwiftUI

/// Only reusable specifications have keys. Measurements, job details and result drafts stay in the form.
@MainActor
struct CalculatorParameter {
    enum Key: String, CaseIterable {
        case currentVoltage, currentFactor, currentThreePhase
        case dropMaterial, dropSection, dropVoltage, dropThreePhase, dropLoop
        case breakerLoad, conduitDiameter, conduitWire, trayWidth, trayHeight
        case concreteGrade, concreteWaste, rebarDiameter, tileLength, tileWidth, tileWaste, tileBox, wallHeight
        case converterCategory, converterFrom, converterTo, usageUnit, usageCoats, usageWaste
        case slopeMode, slopeDistanceUnit, slopeHeightUnit, slopeUnit, checkUnit, cuttingUnit, circuitPhase
        case earthworkSlope, earthworkMargin, earthworkSwell, steelSectionCategory

        var storageKey: String { UserPreferenceKeys.calculatorParameterPrefix + rawValue }
    }

    let key: Key
    let text: Binding<String>
    let fallback: String
    let normalized: (String) -> String?

    static func number(_ key: Key, _ text: Binding<String>, _ fallback: String,
                       _ rule: CalculatorNumericFieldRule) -> Self {
        Self(key: key, text: text, fallback: fallback) { raw in
            guard let decimal = rule.validate(raw).decimalValue else { return nil }
            return DecimalFieldStorage.value(decimal).text
        }
    }

    static func choice(_ key: Key, _ text: Binding<String>, _ fallback: String, choices: [String]) -> Self {
        Self(key: key, text: text, fallback: fallback) { choices.contains($0) ? $0 : nil }
    }

    static func raw<T: RawRepresentable>(_ key: Key, _ text: Binding<String>, _ fallback: T) -> Self
    where T.RawValue == String {
        Self(key: key, text: text, fallback: fallback.rawValue) { T(rawValue: $0)?.rawValue }
    }

    static func unit<T: RawRepresentable>(_ key: Key, _ value: Binding<T>, _ fallback: T) -> Self
    where T.RawValue == String {
        raw(key, Binding(get: { value.wrappedValue.rawValue }, set: { raw in
            if let newValue = T(rawValue: raw) { value.wrappedValue = newValue }
        }), fallback)
    }

    static func flag(_ key: Key, _ value: Binding<Bool>, _ fallback: Bool = false) -> Self {
        choice(key, Binding(get: { String(value.wrappedValue) }, set: { value.wrappedValue = $0 == "true" }),
               String(fallback), choices: ["true", "false"])
    }

    func restore(from store: UserPreferencesStore = .shared) {
        let value = normalized(store.string(key.storageKey)) ?? fallback
        if value != text.wrappedValue { text.wrappedValue = value }
    }

    func remember(in store: UserPreferencesStore = .shared) {
        guard let value = normalized(text.wrappedValue), !value.isEmpty else { return }
        if value == fallback {
            if store.contains(key.storageKey) { store.removeObject(for: key.storageKey) }
        } else if store.string(key.storageKey) != value {
            store.set(value, for: key.storageKey)
        }
    }

    func reset(in store: UserPreferencesStore = .shared) {
        store.removeObject(for: key.storageKey)
        text.wrappedValue = fallback
    }
}

@MainActor
struct CalculatorReview {
    let headline: String
    let show: @MainActor () -> Void
}

private struct CalculatorReviewKey: EnvironmentKey {
    static let defaultValue: CalculatorReview? = nil
}

extension EnvironmentValues {
    var calculatorReview: CalculatorReview? {
        get { self[CalculatorReviewKey.self] }
        set { self[CalculatorReviewKey.self] = newValue }
    }
}

private struct LiveCalculator<Inputs: Equatable>: ViewModifier {
    let inputs: Inputs
    let result: CalculationResult?
    let focus: FocusState<Bool>.Binding
    let parameters: [CalculatorParameter]
    let restore: Bool
    let calculate: () -> Void
    @State private var initialized = false

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            let review: CalculatorReview? = result.flatMap { result in
                guard result.historyDraft != nil else { return nil }
                return CalculatorReview(headline: result.headline) {
                    focus.wrappedValue = false
                    withAnimation { proxy.scrollTo("calculator-result", anchor: .top) }
                }
            }
            content
                .environment(\.calculatorReview, review)
                .onChange(of: inputs, initial: true) { _, _ in
                    if !initialized {
                        initialized = true
                        if restore { parameters.forEach { $0.restore() } }
                    }
                    calculate()
                }
                .onChange(of: parameters.map { $0.text.wrappedValue }) { old, new in
                    for index in parameters.indices where new[index] != old[index] {
                        parameters[index].remember()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(calculatorLoc("重置默认")) {
                            focus.wrappedValue = false
                            parameters.forEach { $0.reset() }
                        }
                        .accessibilityIdentifier("calculator-reset-parameters")
                        .accessibilityHint(calculatorLoc("仅重置本工具的常用参数，保留本次试算数据"))
                    }
                }
        }
    }
}

extension View {
    func liveCalculator<Inputs: Equatable>(_ inputs: Inputs, result: CalculationResult?,
                                          focus: FocusState<Bool>.Binding, parameters: [CalculatorParameter],
                                          restore: Bool = true, calculate: @escaping () -> Void) -> some View {
        modifier(LiveCalculator(inputs: inputs, result: result, focus: focus, parameters: parameters,
                                restore: restore, calculate: calculate))
    }
}
