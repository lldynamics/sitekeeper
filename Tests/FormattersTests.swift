import Foundation
import Testing
@testable import sitekeeper

struct FormattersTests {
    @Test func milestoneBalancePromptPreservesPercentAndAllThreeArguments() throws {
        for language in [AppLanguage.chinese, .traditionalChinese, .english] {
            let format = AppLocalization.string("progress.milestone.promptMessageFormat", language: language)
            try #require(format.contains("100%%"))
            let prompt = String(format: format, "Phase-A", "Receive-B", "Amount-C")
            #expect(prompt.contains("100%"))
            #expect(!prompt.contains("100%%"))
            for argument in ["Phase-A", "Receive-B", "Amount-C"] {
                #expect(prompt.components(separatedBy: argument).count == 2)
            }
        }
    }

    @Test func translatedCountFormatsPreserveLargeIntegers() {
        let count = Int64(Int32.max) + 42
        for language in [AppLanguage.chinese, .traditionalChinese, .english] {
            let records = AppLocalization.string("人工记录 (%lld)", language: language)
            let items = AppLocalization.string("%lld 项", language: language)
            let importProgress = AppLocalization.string("quick_note_media_importing_files_progress_format", language: language)
            #expect(String(format: records, count).contains("2147483689"))
            #expect(String(format: items, count).contains("2147483689"))
            #expect(String(format: importProgress, count, count + 1).contains("2147483689/2147483690"))
        }
    }

    @Test func relativeDatesUseTheSuppliedZoneAtMidnight() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-10-21T16:05:00Z"))
        let east = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let today = AppLocalization.string("今天")
        let yesterday = AppLocalization.string("昨天")
        #expect(Formatters.displayRelativeOrShortDate("2026-10-21", timeZone: east, now: now) == yesterday)
        #expect(Formatters.displayRelativeOrShortDate("2026-10-21", timeZone: west, now: now) == today)
        let previous = "2026-10-21 15:59:00Z"
        #expect(Formatters.displayRelativeOrShortDate(previous, timeZone: east, now: now) == "\(yesterday) 23:59")
        #expect(Formatters.displayRelativeOrShortDate(previous, timeZone: west, now: now) == "\(today) 08:59")
        #expect(Formatters.displayRelativeOrShortDate("unknown", timeZone: east, now: now) == "unknown")
        let samples = ["2026-10-21", "2026/10/22", previous, "2026-10-21T16:08:03.000Z", "2026-01-22", "unknown", ""]
        for zone in [east, west] {
            for raw in samples {
                let typed = BusinessDateValue(legacyText: raw)
                #expect(Formatters.displayRelativeOrShortDate(typed, timeZone: zone, now: now)
                        == Formatters.displayRelativeOrShortDate(raw, timeZone: zone, now: now))
            }
        }
    }

    @Test(arguments: [
        ("Asia/Shanghai", "2026-10-13T01:30:00+08:00", "2026-10-13", "2026-10-13 01:30"),
        ("America/Los_Angeles", "2026-10-12T23:30:00-07:00", "2026-10-12", "2026-10-12 23:30"),
        ("America/Los_Angeles", "2026-03-08T03:30:00-07:00", "2026-03-08", "2026-03-08 03:30")
    ])
    func businessDatesKeepTheSelectedLocalDay(
        zoneID: String, instantText: String, dayText: String, dateTimeText: String
    ) throws {
        let zone = try #require(TimeZone(identifier: zoneID))
        let instant = try #require(ISO8601DateFormatter().date(from: instantText))
        let dayFormatter = Formatters.dateFormatter(timeZone: zone)
        let timeFormatter = Formatters.dateTimeFormatter(timeZone: zone)
        #expect(dayFormatter.string(from: instant) == dayText)
        #expect(timeFormatter.string(from: instant) == dateTimeText)
        #expect(Formatters.parseDateOrDateTime(Formatters.timestamp(instant), timeZone: zone) == instant)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let storedDay = try #require(Formatters.parseDateOrDateTime(dayText, timeZone: zone))
        #expect(storedDay == calendar.startOfDay(for: instant))
        #expect(instant >= storedDay)
        #expect(instant < calendar.date(byAdding: .day, value: 1, to: storedDay)!)
    }

    @Test func defaultBusinessFormattersFollowCurrentTimeZone() {
        #expect(Formatters.date.timeZone == TimeZone.current)
        #expect(Formatters.dateTime.timeZone == TimeZone.current)
        #expect(Formatters.date.calendar.identifier == .gregorian)
    }

    @Test func changingBusinessTimeZoneDoesNotReuseThePreviousZone() throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-10-12T17:30:00Z"))
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(Formatters.dateFormatter(timeZone: shanghai).string(from: instant) == "2026-10-13")
        #expect(Formatters.dateFormatter(timeZone: losAngeles).string(from: instant) == "2026-10-12")
        #expect(Formatters.dateFormatter(timeZone: shanghai).string(from: instant) == "2026-10-13")
    }

    @Test func legacyBusinessTextAndExplicitTimestampsRemainReadable() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let legacyText = "2026-10-12 17:30"
        let legacyDate = try #require(Formatters.parseDateOrDateTime(legacyText, timeZone: zone))
        #expect(Formatters.dateTimeFormatter(timeZone: zone).string(from: legacyDate) == "2026-10-13 01:30")
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-10-12T17:30:00Z"))
        #expect(Formatters.parseDateOrDateTime("2026-10-13T01:30:00+08:00", timeZone: zone) == expected)
        #expect(Formatters.parseDateOrDateTime("2026-10-12T17:30:00.000Z", timeZone: zone) == expected)
        let fallback = try #require(Formatters.parseDateOrDateTime("2026/10/13 01:30:00", timeZone: zone))
        #expect(Formatters.dateTimeFormatter(timeZone: zone).string(from: fallback) == "2026-10-13 09:30")
    }

    @Test func nowReturnsNonEmpty() {
        let result = Formatters.now()
        #expect(!result.isEmpty)
    }

    @Test func nowFormatIsCorrect() {
        let result = Formatters.now()
        #expect(result.count == 20)
        #expect(result.hasSuffix("Z"))
        #expect(result.contains("-"))
        #expect(result.contains(":"))
        #expect(result.contains(" "))
    }

    @Test func numberInteger() {
        #expect(Formatters.number(42, minFraction: 0, maxFraction: 0) == "42")
        #expect(Formatters.number(1000, minFraction: 0, maxFraction: 0) == "1,000")
    }

    @Test func numberFractional() {
        let r = Formatters.number(3.14159, minFraction: 2, maxFraction: 2)
        #expect(r == "3.14")
    }

    @Test func numberZero() {
        #expect(Formatters.number(0, minFraction: 2, maxFraction: 2) == "0.00")
    }

    @Test func moneyFormat() {
        #expect(Formatters.money(12.5) == "12.50")
        #expect(Formatters.money(0) == "0.00")
        #expect(Formatters.money(1234.567) == "1234.57")
    }

    @Test func moneyNegative() {
        #expect(Formatters.money(-5.1) == "-5.10")
    }

    @Test func groupedMoneyAndLocalizedSpellout() {
        #expect(Formatters.groupedMoney(decimal: 0) == "0.00")
        #expect(Formatters.groupedMoney(decimal: Decimal(string: "1234.567")!) == "1,234.57")
        #expect(Formatters.groupedMoney(decimal: Decimal(string: "-120000")!) == "-120,000.00")
        #expect(Formatters.groupedMoney(decimal: Decimal(string: "9007199254740993.02")!) == "9,007,199,254,740,993.02")
        #expect(Formatters.chineseCurrencySpellout("12345.60", language: .traditionalChinese) == "壹萬貳仟參佰肆拾伍元陸角整")
        #expect(Formatters.chineseCurrencySpellout("100000500", language: .traditionalChinese) == "壹億零伍佰元整")
        #expect(Formatters.chineseCurrencySpellout("12000", language: .english) == nil)
        #expect(ExportCurrencyDisplayMode.hkd.formatGrouped(decimal: 120_000) == "HK$120,000.00")
        #expect(ExportCurrencyDisplayMode.twd.formatGrouped(decimal: 120_000) == "NT$120,000.00")
    }

    @Test func editableProjectDatesPreserveLegacyClockAndUnknownText() {
        for text in [" 2026-05-17 ", "2026-05-17 08:30", "   ", "待现场确认"] {
            #expect(BusinessDateValue(legacyText: text).storageText == text)
        }
    }

    @Test func chineseCurrencySpelloutHandlesCrossSectionZerosTinyValuesAndGrouping() {
        #expect(Formatters.chineseCurrencySpellout("0") == "零元整")
        #expect(Formatters.chineseCurrencySpellout("0.004") == "零元整")
        #expect(Formatters.chineseCurrencySpellout("0.05") == "伍分")
        #expect(Formatters.chineseCurrencySpellout("10.05") == "壹拾元零伍分")
        #expect(Formatters.chineseCurrencySpellout("10001") == "壹万零壹元整")
        #expect(Formatters.chineseCurrencySpellout("10100") == "壹万零壹佰元整")
        #expect(Formatters.chineseCurrencySpellout("11000") == "壹万壹仟元整")
        #expect(Formatters.chineseCurrencySpellout("100100") == "壹拾万零壹佰元整")
        #expect(Formatters.chineseCurrencySpellout("100000500") == "壹亿零伍佰元整")
        #expect(Formatters.chineseCurrencySpellout("12,345.60") == "壹万贰仟叁佰肆拾伍元陆角整")
        #expect(Formatters.chineseCurrencySpellout("12abc") == nil)
    }

    @Test func receiptOCRParsesGroupedIntegersWithoutCommasAndValidatesDates() {
        let parsed = ReceiptOCRService.parseStructuredResult(from: """
        开票日期：2026-02-31
        交易日期：2026-02-28
        价税合计：¥12,000
        销售方名称：江南建设工程有限公司
        发票号码：12345678
        """)
        #expect(parsed.amount == "12000.00")
        #expect(Formatters.chineseCurrencySpellout(parsed.amount ?? "") == "壹万贰仟元整")
        #expect(parsed.date == "2026-02-28")
        #expect(parsed.counterparty == "江南建设工程有限公司")
        #expect(parsed.invoiceNumber == "12345678")
    }

    @Test func receiptOCRExtractsAmountFromCombinedDateAndAmountLine() {
        let parsed = ReceiptOCRService.parseStructuredResult(from: """
        2026年03月15日 合计 ¥1,280.00
        """)
        #expect(parsed.date == "2026-03-15")
        #expect(parsed.amount == "1280.00")
        #expect(parsed.amountCandidates.map(\.amount) == ["1280.00"])
    }

    @Test func receiptOCRExtractsDeliveryNoteLineItemsAndSkipsTotals() {
        let parsed = ReceiptOCRService.parseStructuredResult(from: """
        水泥 50 袋 25
        PPR管 20m 12.5
        合计金额 1500.00
        地址：工业园路8号
        """)
        #expect(parsed.lineItems.count == 2)
        #expect(parsed.lineItems.first?.name == "水泥")
        #expect(parsed.lineItems.first?.quantity == "50")
        #expect(parsed.lineItems.first?.unit == "袋")
        #expect(parsed.lineItems.first?.unitPrice == "25")
        #expect(parsed.lineItems.last?.name == "PPR管")
        #expect(parsed.lineItems.last?.quantity == "20")
        #expect(parsed.lineItems.last?.unit == "m")
        #expect(parsed.lineItems.last?.unitPrice == "12.5")
    }
}

extension FormattersTests {
    @MainActor @Test func exportDateFilterReadsStoredInstantsAsUTCAndCalendarDaysLocally() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 12)))
        var utc = calendar
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        // 07:30 on 22 Oct in Shanghai, as written by v2 (zone-less UTC) and by v3 (explicit Z).
        for stored in ["2026-10-21 23:30", "2026-10-21 23:30:00Z"] {
            #expect(ExportView.isDate(BusinessDateValue(legacyText: stored), within: day, day, calendar: calendar) == true)
            #expect(ExportView.isDate(BusinessDateValue(legacyText: stored), within: day, day, calendar: utc) == false)
        }
        #expect(ExportView.isDate(BusinessDateValue(legacyText: "2026-10-22"), within: day, day, calendar: calendar) == true)
        #expect(ExportView.isDate(BusinessDateValue(legacyText: "2026-10-21"), within: day, day, calendar: calendar) == false)
        #expect(ExportView.isDate(BusinessDateValue(legacyText: "待确认"), within: day, day, calendar: calendar) == nil)
    }

    @MainActor @Test func compactUnpaidAmountFormatsCorrectlyInChineseAndEnglish() {
        let samples: [(String, String, String)] = [
            ("9500", "¥9500.00", "¥9500.00"),
            ("10000", "¥1万", "¥10k"),
            ("15000", "¥1.5万", "¥15k"),
            ("15500", "¥1.6万", "¥15.5k"),
            ("125000", "¥12.5万", "¥125k"),
            ("1250000", "¥125万", "¥1.3M")
        ]
        for (raw, expectedZh, expectedEn) in samples {
            let amount = NumericInputSupport.money(raw)
            #expect(ProjectRowContent.formattedCompactUnpaidAmount(amount, language: .chinese) == expectedZh)
            #expect(ProjectRowContent.formattedCompactUnpaidAmount(amount, language: .traditionalChinese) == expectedZh.replacingOccurrences(of: "万", with: "萬"))
            #expect(ProjectRowContent.formattedCompactUnpaidAmount(amount, language: .english) == expectedEn)
        }
    }

    @Test func numericInputFormatUsesCommercialHalfAwayFromZeroRounding() {
        #expect(NumericInputSupport.format(Decimal(string: "1000.005")!, kind: .amount) == "1000.01")
        #expect(NumericInputSupport.format(Decimal(string: "1000.015")!, kind: .amount) == "1000.02")
        #expect(NumericInputSupport.format(Decimal(string: "1000.004")!, kind: .amount) == "1000")
    }

    @Test func calculatorSectionFormattingUsesPOSIXDotDecimal() {
        #expect(CalculatorFormatting.section(1.5) == "1.5")
        #expect(CalculatorFormatting.section(2.5) == "2.5")
        #expect(CalculatorFormatting.section(10) == "10")
        #expect(CalculatorFormatting.section(120) == "120")
    }

    @Test func fastUTCTimestampParserMatchesISO8601AndRejectsInvalidCalendarDays() throws {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        for sample in ["1970-01-01T00:00:00Z", "2024-02-29T23:59:59Z", "2026-12-31T12:34:56Z"] {
            let expected = try #require(isoPlain.date(from: sample))
            #expect(Formatters.parseDateOrDateTime(sample) == expected)
        }
        for sample in ["2024-02-29T23:59:59.500Z", "2026-10-12T17:30:00.125Z"] {
            let expected = try #require(isoFrac.date(from: sample))
            let actual = try #require(Formatters.parseDateOrDateTime(sample))
            #expect(abs(actual.timeIntervalSince(expected)) < 0.0001)
        }
        #expect(Formatters.parseDateOrDateTime("2026-02-29T12:00:00Z") == nil)
        #expect(Formatters.parseDateOrDateTime("2026-02-31T12:00:00Z") == nil)
        #expect(Formatters.parseDateOrDateTime("2026-10-12T25:00:00Z") == nil)
    }
}
