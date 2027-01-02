import Foundation
import SitekeeperCalc

// Resolve on each read so a language change also updates existing failures.
extension SitekeeperCalc.CalculationError: @retroactive LocalizedError {
    var userMessage: String {
        let localizedName = AppLocalization.string(fieldName)
        switch self {
        case .invalidNumber:
            return String(format: AppLocalization.string("%@ 不是有效数字"), localizedName)
        case .notFinite:
            return String(format: AppLocalization.string("%@ 数值异常，请检查输入"), localizedName)
        case .mustBeNonNegative:
            return String(format: AppLocalization.string("%@ 不能小于 0"), localizedName)
        case .mustBeGreaterThanZero:
            return String(format: AppLocalization.string("%@ 必须大于 0"), localizedName)
        case .outOfRange(_, let min, let max):
            return String(format: AppLocalization.string("%@ 超出范围（%@ - %@）"), localizedName, Self.display(min), Self.display(max))
        case .countOutOfRange(_, let min, let max):
            return String(format: AppLocalization.string("%@ 超出范围（%@ - %@）"), localizedName, String(min), String(max))
        }
    }

    public var errorDescription: String? { userMessage }

    private static func display(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }
}
