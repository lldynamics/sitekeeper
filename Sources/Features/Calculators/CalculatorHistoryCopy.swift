import Foundation

enum CalculatorHistoryCopy {
    static func tileInput(
        roomLength: String,
        roomWidth: String,
        tileLength: String,
        tileWidth: String
    ) -> String {
        calculatorLocFormat("%@×%@ m, %@×%@ mm", roomLength, roomWidth, tileLength, tileWidth)
    }

    static func tileResult(pieceCount: Int, packageCount: Int) -> String {
        "\(CalculatorFormatting.pieces(pieceCount)) / \(CalculatorFormatting.packages(packageCount))"
    }

    static func concreteInput(
        length: String,
        width: String,
        thickness: String,
        waste: String,
        grade: String
    ) -> String {
        calculatorLocFormat("%@×%@ m, %@ cm, 损耗 %@%%, %@", length, width, thickness, waste, grade)
    }

    static func volumeResult(prefix: String, value: Double) -> String {
        calculatorLocFormat("%@ %@", prefix, CalculatorFormatting.cubicMeters(value))
    }

    static func wallAreaInput(perimeter: Double, height: String, deduction: Double) -> String {
        calculatorLocFormat(
            "周长 %@, 层高 %@, 扣除 %@",
            CalculatorFormatting.meters(perimeter, digits: 2),
            CalculatorFormatting.valueWithUnitString(height, unit: "m"),
            CalculatorFormatting.squareMeters(deduction)
        )
    }

    static func areaResult(prefix: String, value: Double) -> String {
        calculatorLocFormat("%@ %@", prefix, CalculatorFormatting.squareMeters(value))
    }

    static func currentInput(power: String, voltage: String) -> String {
        calculatorLocFormat(
            "%@ / %@",
            CalculatorFormatting.valueWithUnitString(power, unit: "kW"),
            CalculatorFormatting.valueWithUnitString(voltage, unit: "V")
        )
    }

    static func voltageDropInput(current: String, length: String, section: String) -> String {
        calculatorLocFormat(
            "%@, %@, %@",
            CalculatorFormatting.valueWithUnitString(current, unit: "A"),
            CalculatorFormatting.valueWithUnitString(length, unit: "m"),
            CalculatorFormatting.valueWithUnitString(section, unit: "mm²")
        )
    }

    static func breakerInput(current: Double, loadType: String) -> String {
        calculatorLocFormat("%@, %@", CalculatorFormatting.amperes(current, digits: 1), loadType)
    }

    static func breakerResult(_ amperes: Int) -> String {
        CalculatorFormatting.amperes(Double(amperes), digits: 0)
    }

    static func weightResult(prefix: String, value: Double) -> String {
        calculatorLocFormat("%@ %@", prefix, CalculatorFormatting.kilograms(value))
    }
}

enum CalculatorPlainTextExport {
    static func text(from result: CalculationResult?, title: String) -> String {
        guard let result else { return "" }
        return result.plainText(title: title)
    }

    static func headline(from result: CalculationResult?, title: String) -> String {
        text(from: result, title: title)
            .components(separatedBy: "\n")
            .first ?? ""
    }

    static func dailyLogBlock(title: String, copyText: String) -> String {
        [
            calculatorLocFormat("【计算结果】%@", title),
            copyText,
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: "\n")
    }
}

enum CalculatorInputParser {
    static func double(_ value: String) -> Double? {
        guard let decimal = DataValueParser.decimalValueIfPresent(
            from: value,
            requiresEntireString: true
        ) else {
            return nil
        }
        return NSDecimalNumber(decimal: decimal).doubleValue
    }

    static func int(_ value: String) -> Int? {
        guard let decimal = DataValueParser.decimalValueIfPresent(
            from: value,
            requiresEntireString: true
        ) else {
            return nil
        }
        // Decimal preserves all Int digits. A Double round trip can turn Int.max into 2^63.
        return Int(NSDecimalNumber(decimal: decimal).stringValue)
    }
}
