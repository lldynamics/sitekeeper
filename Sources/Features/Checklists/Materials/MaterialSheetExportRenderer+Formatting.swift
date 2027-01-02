import Foundation
import UIKit

extension MaterialSheetExportRenderer {

static func amountRaw(_ value: MoneyValue) -> String {
        ReportBuilder.amountRaw(value)
    }

    static func parsedAmountRaw(_ text: String) -> String {
        guard let decimal = DataValueParser.decimalValueIfPresent(from: text) else {
            return ""
        }
        return ReportBuilder.amountRaw(MoneyValue(decimal))
    }

    static func amountDisplay(
        _ value: MoneyValue,
        currencyDisplayMode: ExportCurrencyDisplayMode
    ) -> String {
        ReportBuilder.amountDisplay(value, currencyDisplayMode: currencyDisplayMode)
    }

    static func displayText(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "-" : trimmed
    }

    static func currentCurrencyDisplayMode() -> ExportCurrencyDisplayMode {
        let rawValue = UserPreferencesStore.shared.string(
            UserPreferenceKeys.exportCurrencyDisplayMode,
            default: ExportCurrencyDisplayMode.defaultMode.rawValue
        )
        return StringEnumFallback.value(rawValue, default: ExportCurrencyDisplayMode.defaultMode)
    }

    static func text(_ key: String) -> String {
        AppLocalization.string(String.LocalizationValue(stringLiteral: key))
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), arguments: arguments)
    }

    static var accentColor: UIColor {
        AppTheme.current.palette.inventoryUIColor
    }

    static var titleColor: UIColor {
        UIColor(red: 0.12, green: 0.16, blue: 0.14, alpha: 1)
    }

    static var bodyColor: UIColor {
        UIColor(red: 0.20, green: 0.24, blue: 0.22, alpha: 1)
    }

    static var mutedColor: UIColor {
        UIColor(red: 0.48, green: 0.52, blue: 0.49, alpha: 1)
    }

    static var tableBorderColor: UIColor {
        UIColor(red: 0.78, green: 0.82, blue: 0.79, alpha: 1)
    }

    static var tableHeaderFillColor: UIColor {
        accentColor.withAlphaComponent(0.12)
    }

    static var sectionFillColor: UIColor {
        accentColor.withAlphaComponent(0.08)
    }
}
