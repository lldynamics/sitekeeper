import Foundation
import UIKit

struct LaborWorkloadSummary: Equatable {
    let hours: QuantityValue
    let workdays: QuantityValue
    let unconfirmedValue: QuantityValue
    let unconfirmedCount: Int

    var displayText: String {
        var parts: [String] = []
        if !hours.isZero {
            parts.append("\(AppLocalization.string("总工时")) \(formatted(hours))")
        }
        if !workdays.isZero {
            parts.append("\(AppLocalization.string("总工天")) \(formatted(workdays))")
        }
        if unconfirmedCount > 0 {
            parts.append(String(
                format: AppLocalization.string("待确认 %lld 条（原值合计 %@）"),
                Int64(unconfirmedCount),
                formatted(unconfirmedValue)
            ))
        }
        return parts.isEmpty ? "-" : parts.joined(separator: " · ")
    }

    private func formatted(_ value: QuantityValue) -> String {
        guard let decimal = value.optionalDecimal else { return AppLocalization.string("数量待核对") }
        return decimal.formatted(.number.precision(.fractionLength(0...4)))
    }
}

enum ReportBuilder {

    // MARK: - 本地化助手

    /// 本地化 CSV/PDF/HTML 输出字符串，跟随 App 内语言设置
    static func loc(_ key: String) -> String {
        AppLocalization.string(String.LocalizationValue(stringLiteral: key))
    }

    static func locFormat(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: loc(key), arguments: arguments)
    }

    /// 本地化字符串数组
    static func loc(_ keys: [String]) -> [String] {
        keys.map { loc($0) }
    }

    /// 机器可读导出段名保持稳定英文 key，避免语言切换影响后续解析。
    static func csvMachineSection(_ key: String) -> String {
        "[\(key)]"
    }

    /// 常用状态值
    static var locYes: String { loc("是") }
    static var locNo: String { loc("否") }
    static var locDone: String { loc("完成") }
    static var locOverdue: String { loc("延期") }
    static var locPending: String { loc("待办") }
    static var locNotFilled: String { loc("未填写") }

    static func quoteLineTotal(_ item: QuoteItem) -> MoneyValue {
        let quantity = item.quantity
        let unitPrice = item.unitPrice
        return quantity * unitPrice
    }

    static func quoteTaxValue(_ item: QuoteItem) -> MoneyValue {
        let line = quoteLineTotal(item)
        let taxRate = item.taxRate.ratioFromPercent
        return line * taxRate
    }

    static func quoteDiscountValue(_ item: QuoteItem) -> MoneyValue {
        let line = quoteLineTotal(item)
        let ratio = item.discountRate.ratioFromPercent
        guard !ratio.isNaN else { return MoneyValue(.nan) }
        let discountRate = min(max(ratio, .zero), 1)
        return line * discountRate
    }

    static func materialLineTotal(_ item: MaterialItem) -> MoneyValue {
        item.quantity * item.unitPrice
    }

    // Preserve raw arithmetic for editing and previews. Exported amounts have
    // the same completeness requirements as the project's cost breakdown.
    static func materialExportAmount(_ item: MaterialItem) -> MoneyValue {
        guard item.quantity.isValid, !item.quantity.isNegative,
              item.unitPrice.isValid, !item.unitPrice.isNegative else { return MoneyValue(.nan) }
        return materialLineTotal(item)
    }

    static func laborExportAmount(_ record: LaborRecord) -> MoneyValue {
        LaborSettlementWorkflowService.lineGross(record)
    }

    static func costDisplay(_ value: MoneyValue, currencyDisplayMode: ExportCurrencyDisplayMode) -> String {
        value.isValid ? money(value, currencyDisplayMode: currencyDisplayMode) : loc("金额待核对")
    }

    static func laborHours(_ record: LaborRecord) -> QuantityValue {
        record.totalWorkload
    }

    static func laborWorkloadSummary(_ records: [LaborRecord]) -> LaborWorkloadSummary {
        var hours = QuantityValue.zero
        var workdays = QuantityValue.zero
        var unconfirmedValue = QuantityValue.zero
        var unconfirmedCount = 0
        for record in records {
            let workload = record.hours.isValid ? record.totalWorkload : QuantityValue(.nan)
            switch record.workloadUnit {
            case .legacyUnspecified:
                unconfirmedValue = unconfirmedValue + workload
                unconfirmedCount += 1
            case .hour:
                hours = hours + workload
            case .workday:
                workdays = workdays + workload
            }
        }
        return LaborWorkloadSummary(
            hours: hours,
            workdays: workdays,
            unconfirmedValue: unconfirmedValue,
            unconfirmedCount: unconfirmedCount
        )
    }

    static func laborLineTotal(_ record: LaborRecord) -> MoneyValue {
        record.totalWorkload * record.unitRate
    }

    static func laborAdvanceDeduction(_ record: LaborRecord) -> MoneyValue {
        LaborSettlementWorkflowService.lineDeduction(record)
    }

    static func laborNetPayable(_ record: LaborRecord) -> MoneyValue {
        MoneyValue(LaborSettlementWorkflowService.lineNetDecimal(record) ?? .nan)
    }

    static func quoteGrandTotal(_ item: QuoteItem) -> MoneyValue {
        let line = quoteLineTotal(item)
        let tax = quoteTaxValue(item)
        let discount = quoteDiscountValue(item)
        return line + tax - discount
    }

    static func amountRaw(_ value: MoneyValue) -> String {
        guard value.isValid || value.isEmpty else { return "" }
        return Formatters.money(decimal: value.decimal)
    }

    static func amountDisplay(
        _ value: MoneyValue,
        currencyDisplayMode: ExportCurrencyDisplayMode = AppCurrency.current
    ) -> String {
        guard !value.isEmpty else { return "" }
        guard value.isValid else { return "—" }
        return currencyDisplayMode.format(decimal: value.decimal)
    }

    static func money(_ value: MoneyValue) -> String {
        AppCurrency.display(value)
    }

    static func money(
        _ value: MoneyValue,
        currencyDisplayMode: ExportCurrencyDisplayMode
    ) -> String {
        amountDisplay(value, currencyDisplayMode: currencyDisplayMode)
    }

    static func amountDisplay(value: MoneyValue, currencyDisplayMode: ExportCurrencyDisplayMode) -> String {
        guard !value.isEmpty else { return "" }
        guard value.isValid else { return value.wireText }
        return currencyDisplayMode.format(decimal: value.decimal)
    }

    static func csv(_ values: [any CustomStringConvertible]) -> String {
        var row = ""
        for value in values {
            if !row.isEmpty { row.append(",") }
            let field = spreadsheetText(value.description)
            row.append("\"")
            if field.utf8.contains(0x22) {
                row += field.replacingOccurrences(of: "\"", with: "\"\"")
            } else {
                row += field
            }
            row.append("\"")
        }
        return row
    }

    private static let ignoredPrefix = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
    private static let plainNumber = try? NSRegularExpression(
        pattern: #"\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z"#
    )

    /// CSV quoting alone does not stop spreadsheet formula evaluation. Preserve plain
    /// numbers (including negative amount_raw values), and force formula-like text to text.
    static func spreadsheetText(_ raw: String) -> String {
        if let first = raw.unicodeScalars.first, "\t\r\n".unicodeScalars.contains(first) { return "'" + raw }
        let significant = raw.unicodeScalars.drop(while: { ignoredPrefix.contains($0) })
        guard let first = significant.first, "=+-@|".unicodeScalars.contains(first) else { return raw }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        if plainNumber?.firstMatch(in: raw, range: range) != nil { return raw }
        return "'" + raw
    }

    static func escapeHTML(_ text: String) -> String {
        // Preserve Foundation's Unicode replacement semantics for special characters.
        var result = text
        if text.utf8.contains(0x26) { result = result.replacingOccurrences(of: "&", with: "&amp;") }
        if text.utf8.contains(0x3C) { result = result.replacingOccurrences(of: "<", with: "&lt;") }
        if text.utf8.contains(0x3E) { result = result.replacingOccurrences(of: ">", with: "&gt;") }
        if text.utf8.contains(0x22) { result = result.replacingOccurrences(of: "\"", with: "&quot;") }
        return result
    }
}
