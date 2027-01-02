import Foundation

enum NumericInputKind: CaseIterable {
    case amount
    case quantity
    case days
    case taxRate
    case discountRate
    case laborRate

    var fieldName: String {
        switch self {
        case .amount:
            return AppLocalization.string("金额")
        case .quantity:
            return AppLocalization.string("数量")
        case .days:
            return AppLocalization.string("天数")
        case .taxRate:
            return AppLocalization.string("税率")
        case .discountRate:
            return AppLocalization.string("折扣")
        case .laborRate:
            return AppLocalization.string("人工费")
        }
    }

    var maximumFractionDigits: Int {
        switch self {
        case .amount, .laborRate:
            return 2
        case .taxRate, .discountRate:
            return 3
        case .quantity, .days:
            return 4
        }
    }
}

enum NumericInputRequirement {
    case requiredNonNegative
    case optionalNonNegative
    case requiredPositive

    var allowsEmpty: Bool {
        switch self {
        case .optionalNonNegative:
            return true
        case .requiredNonNegative, .requiredPositive:
            return false
        }
    }

    var requiresPositive: Bool {
        self == .requiredPositive
    }
}

struct NumericInputValidation {
    enum ErrorKind: Equatable {
        case emptyRequired
        case discountTooHigh
        case invalidFormat
        case negativeNotAllowed
        case notPositive
    }

    let kind: NumericInputKind
    let requirement: NumericInputRequirement
    let rawText: String
    let sanitizedText: String
    let decimalValue: Decimal?
    let error: ErrorKind?

    var isValid: Bool {
        error == nil
    }

    var isEmpty: Bool {
        sanitizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var errorMessage: String? {
        guard let error else { return nil }
        switch error {
        case .emptyRequired:
            return String(format: AppLocalization.string("请输入%@"), kind.fieldName)
        case .discountTooHigh:
            return AppLocalization.string("折扣率需在 0 到 100 之间")
        case .invalidFormat:
            return String(format: AppLocalization.string("%@格式不正确"), kind.fieldName)
        case .negativeNotAllowed:
            return String(format: AppLocalization.string("%@不能为负数"), kind.fieldName)
        case .notPositive:
            return String(format: AppLocalization.string("%@必须大于0"), kind.fieldName)
        }
    }
}

enum NumericInputSupport {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    // Form and import text crosses into typed domain values exactly once.
    static func money(_ text: String) -> MoneyValue { MoneyValue(storage: DecimalFieldStorage(text: text)) }
    static func quantity(_ text: String) -> QuantityValue { QuantityValue(storage: DecimalFieldStorage(text: text)) }

    /// Entry forms must reject fractional cents instead of silently rounding the saved amount.
    static func validateCurrency(
        _ text: String, requirement: NumericInputRequirement = .requiredPositive
    ) -> NumericInputValidation {
        let validation = validate(text, kind: .amount, requirement: requirement)
        guard validation.isValid, let decimal = validation.decimalValue,
              roundedCurrency(decimal) != decimal else { return validation }
        return NumericInputValidation(kind: .amount, requirement: requirement, rawText: text,
            sanitizedText: validation.sanitizedText, decimalValue: nil, error: .invalidFormat)
    }

    static func roundedCurrency(_ value: Decimal) -> Decimal {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, NumericInputKind.amount.maximumFractionDigits, .plain)
        return rounded
    }

    static func validate<Value: DecimalDomainValue>(
        _ value: Value, kind: NumericInputKind,
        requirement: NumericInputRequirement = .requiredNonNegative
    ) -> NumericInputValidation {
        let error: NumericInputValidation.ErrorKind?
        if value.isEmpty {
            error = requirement.allowsEmpty ? nil : .emptyRequired
        } else if let number = value.optionalDecimal {
            error = kind == .discountRate && number > 100 ? .discountTooHigh : number < .zero ? .negativeNotAllowed : (requirement.requiresPositive && number <= .zero ? .notPositive : nil)
        } else {
            error = .invalidFormat
        }
        return NumericInputValidation(kind: kind, requirement: requirement, rawText: value.wireText,
            sanitizedText: value.wireText, decimalValue: value.optionalDecimal, error: error)
    }

    static func sanitize(_ text: String, kind _: NumericInputKind) -> String {
        let normalizedSeparators = normalizeSeparators(in: text)
        var result = ""
        var didConsumePrefix = false
        var signCaptured = false

        for char in normalizedSeparators {
            if char.isWhitespace { continue }

            if char == "-" || char == "+", !didConsumePrefix, !signCaptured {
                result.append(char)
                signCaptured = true
                didConsumePrefix = true
                continue
            }

            didConsumePrefix = true

            if char.isNumber || char == "." || char == "," {
                result.append(char)
            }
        }

        return result
    }

    static func validate(
        _ text: String,
        kind: NumericInputKind,
        requirement: NumericInputRequirement = .requiredNonNegative
    ) -> NumericInputValidation {
        let sanitized = normalizeSeparators(in: text).filter { !$0.isWhitespace }
        let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)

        func result(_ decimal: Decimal?, error: NumericInputValidation.ErrorKind?) -> NumericInputValidation {
            NumericInputValidation(
                kind: kind,
                requirement: requirement,
                rawText: text,
                sanitizedText: sanitized,
                decimalValue: decimal,
                error: error
            )
        }

        guard !trimmed.isEmpty else {
            return result(nil, error: requirement.allowsEmpty ? nil : .emptyRequired)
        }
        guard let decimal = DataValueParser.decimalValueIfPresent(
            from: trimmed,
            requiresEntireString: true
        ) else {
            return result(nil, error: .invalidFormat)
        }
        if kind == .discountRate && decimal > 100 {
            return result(decimal, error: .discountTooHigh)
        }
        if decimal < .zero { return result(decimal, error: .negativeNotAllowed) }
        if requirement.requiresPositive, decimal <= .zero { return result(decimal, error: .notPositive) }
        return result(decimal, error: nil)
    }

    static func normalizedStorageText(
        _ text: String,
        kind: NumericInputKind,
        preservingInvalid: Bool = true
    ) -> String {
        let validation = validate(text, kind: kind, requirement: .optionalNonNegative)
        if validation.isValid, let decimal = validation.decimalValue {
            return format(decimal, kind: kind)
        }
        let trimmed = validation.sanitizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return preservingInvalid ? trimmed : ""
    }
}

extension NumericInputSupport {
    static func firstNumberString(in text: String, kind: NumericInputKind, defaultValue: String = "") -> String {
        let normalizedSeparators = normalizeSeparators(in: text)
        guard let decimal = DataValueParser.decimalValueIfPresent(
            from: normalizedSeparators,
            requiresEntireString: false
        ) else {
            return defaultValue
        }
        return format(decimal, kind: kind)
    }

    static func splitNumberAndUnit(
        in text: String,
        kind: NumericInputKind,
        defaultNumber: String = "1",
        defaultUnit: String = "个"
    ) -> (number: String, unit: String) {
        let normalized = normalizeSeparators(in: text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numberRange = DataValueParser.firstDecimalTokenRange(in: normalized) else {
            let compactUnit = normalized.replacingOccurrences(of: " ", with: "")
            return (defaultNumber, compactUnit.isEmpty ? defaultUnit : compactUnit)
        }

        let numberToken = String(normalized[numberRange])
        let numberValue = firstNumberString(in: numberToken, kind: kind, defaultValue: defaultNumber)

        let prefix = String(normalized[..<numberRange.lowerBound])
        let suffix = String(normalized[numberRange.upperBound...])
        let unit = (prefix + suffix)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")

        return (numberValue.isEmpty ? defaultNumber : numberValue, unit.isEmpty ? defaultUnit : unit)
    }

    static func parseMaterialTemplateLine(
        _ line: String,
        defaultNumber: String = "1",
        defaultUnit: String = "个"
    ) -> (name: String, quantity: String, unit: String) {
        let normalized = normalizeTemplateText(line)
        guard !normalized.isEmpty else {
            return ("", defaultNumber, defaultUnit)
        }

        if let separatorRange = normalized.range(of: #"[×xX＊*✕✖]"#, options: .regularExpression) {
            let rawName = String(normalized[..<separatorRange.lowerBound])
            let quantityChunk = String(normalized[separatorRange.upperBound...])
            let parsed = splitNumberAndUnit(
                in: quantityChunk,
                kind: .quantity,
                defaultNumber: defaultNumber,
                defaultUnit: defaultUnit
            )
            return (
                normalizeTemplateName(rawName),
                parsed.number,
                normalizeTemplateUnit(parsed.unit, defaultUnit: defaultUnit)
            )
        }

        guard let numberRange = DataValueParser.firstDecimalTokenRange(in: normalized) else {
            return (normalizeTemplateName(normalized), defaultNumber, defaultUnit)
        }

        let rawName = String(normalized[..<numberRange.lowerBound])
        let quantityChunk = String(normalized[numberRange.lowerBound...])
        let parsed = splitNumberAndUnit(
            in: quantityChunk,
            kind: .quantity,
            defaultNumber: defaultNumber,
            defaultUnit: defaultUnit
        )
        return (
            normalizeTemplateName(rawName),
            parsed.number,
            normalizeTemplateUnit(parsed.unit, defaultUnit: defaultUnit)
        )
    }

    static func parseQuotationTemplateLine(
        _ line: String,
        defaultPrice: String = "0"
    ) -> (name: String, price: String, unit: String?) {
        let normalized = normalizeTemplateText(line)
        guard !normalized.isEmpty else {
            return ("", defaultPrice, nil)
        }

        let scoped = splitQuotationTemplateScope(normalized)
        let price = firstNumberString(in: scoped.amountChunk, kind: .amount, defaultValue: defaultPrice)
        let unit = extractQuotationUnit(from: scoped.amountChunk)
        return (normalizeTemplateName(scoped.nameChunk), price, unit)
    }

    static func format(_ decimal: Decimal, kind: NumericInputKind) -> String {
        var source = decimal
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, kind.maximumFractionDigits, .plain)
        let number = NSDecimalNumber(decimal: rounded)
        return Formatters.decimalString(
            number,
            locale: posixLocale,
            usesGroupingSeparator: false,
            minFraction: 0,
            maxFraction: kind.maximumFractionDigits
        ) ?? number.stringValue
    }

    static func normalizeSeparators(in text: String) -> String {
        text
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: "．", with: ".")
    }

    private static func normalizeTemplateText(_ text: String) -> String {
        normalizeSeparators(in: text)
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeTemplateName(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[：:;\-–—·•|]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(单价|价格|金额|报价)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeTemplateUnit(_ text: String, defaultUnit: String) -> String {
        let compact = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        let stripped = compact.replacingOccurrences(
            of: #"^(数量|qty|Qty|QTY|约|大约|约为|每|\/|:|：|=|≈|~)+"#,
            with: "",
            options: .regularExpression
        )
        return stripped.isEmpty ? defaultUnit : stripped
    }

    private static func splitQuotationTemplateScope(_ line: String) -> (nameChunk: String, amountChunk: String) {
        if let currencyRange = line.range(of: #"[¥￥]"#, options: .regularExpression) {
            return (
                String(line[..<currencyRange.lowerBound]),
                String(line[currencyRange.upperBound...])
            )
        }

        for keyword in ["单价", "价格"] {
            if let keywordRange = line.range(of: keyword) {
                return (
                    String(line[..<keywordRange.lowerBound]),
                    String(line[keywordRange.upperBound...])
                )
            }
        }

        if let colonRange = line.range(of: #"[：:]"#, options: .regularExpression) {
            let rhs = String(line[colonRange.upperBound...])
            if DataValueParser.decimalValueIfPresent(from: rhs, requiresEntireString: false) != nil {
                return (
                    String(line[..<colonRange.lowerBound]),
                    rhs
                )
            }
        }

        if let firstNumberRange = DataValueParser.firstDecimalTokenRange(in: line) {
            return (
                String(line[..<firstNumberRange.lowerBound]),
                String(line[firstNumberRange.lowerBound...])
            )
        }

        return (line, line)
    }

    private static func extractQuotationUnit(from amountChunk: String) -> String? {
        let normalized = normalizeTemplateText(amountChunk)
        guard let numberRange = DataValueParser.firstDecimalTokenRange(in: normalized) else {
            return nil
        }

        var unit = String(normalized[numberRange.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        unit = unit.replacingOccurrences(
            of: #"^(元|人民币|RMB|CNY|￥|¥)+"#,
            with: "",
            options: .regularExpression
        )
        unit = unit.replacingOccurrences(
            of: #"^(\/|每|per)+"#,
            with: "",
            options: .regularExpression
        )
        unit = unit.replacingOccurrences(of: " ", with: "")
        return unit.isEmpty ? nil : unit
    }
}
