import Accessibility
import Foundation
import Observation
import PDFKit
import SitekeeperCalc
import SwiftUI
import Testing
@testable import sitekeeper

@Suite(.serialized, SharedSandbox())
@MainActor
struct AppPresentationTests {
    @Test func languageChangesResolveStringsAndStaticCalculatorCopyWithoutRestart() {
        let preferences = UserPreferencesStore.shared
        let previous = preferences.string(UserPreferenceKeys.languageCode)
        defer { restore(previous, key: UserPreferenceKeys.languageCode) }
        let invalidLength = CalculationError.invalidNumber(field: "长度")
        let fieldError: any Error = invalidLength

        preferences.set(AppLanguage.traditionalChinese.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(invalidLength.userMessage == "長度 不是有效數字")
        #expect(fieldError.localizedDescription == invalidLength.userMessage)
        #expect(AppLocalization.string("fieldReport.today") == "今日日報")
        #expect(AppLocalization.string("项目") == "項目")
        #expect(CalculatorResultLabel.input == "輸入")
        #expect(ToolboxCatalog.practicalTools.first?.title == "浮水印相機")
        #expect(AppTheme.highContrast.displayName == "高對比")
        #expect(String(format: AppLocalization.string("%lld 天"), Int64(12)) == "12 天")

        preferences.set(AppLanguage.chinese.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(invalidLength.userMessage == "长度 不是有效数字")
        #expect(fieldError.localizedDescription == invalidLength.userMessage)
        #expect(AppLocalization.string("fieldReport.today") == "今日日报")
        #expect(AppLocalization.string("项目") == "项目")
        #expect(CalculatorResultLabel.input == "输入")
        #expect(ToolboxCatalog.practicalTools.first?.title == "水印相机")
        let tutorialIDs = ConstructionMethodTutorialBlockCatalog.quickTools.map(\.id)
        let changed = PresentationObservationFlag()
        withObservationTracking { _ = AppLocalization.string("项目") } onChange: { changed.set() }

        preferences.set(AppLanguage.english.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(invalidLength.userMessage == "Length is not a valid number")
        #expect(fieldError.localizedDescription == invalidLength.userMessage)
        #expect(AppLocalization.string("fieldReport.today") == "Today’s report")
        #expect(changed.isSet)
        #expect(AppLocalization.string("项目") == "Projects")
        #expect(CalculatorResultLabel.input == "Input")
        #expect(ToolboxCatalog.practicalTools.first?.title == "Watermark Camera")
        #expect(ConstructionMethodTutorialBlockCatalog.quickTools.map(\.id) == tutorialIDs)
        #expect(Tab.dashboard.title == "Dashboard")
        #expect(PaymentStatus.partial.displayName == "Partially Paid")
        #expect(ProjectFinancialStatus.active.displayName == "Active")
        #expect(AppTheme.dropboxBlue.displayName == "Sky Blue")
        #expect(String(format: AppLocalization.string("%lld 天"), Int64(12)) == "12 days")

        preferences.set(AppLanguage.traditionalChinese.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(AppLocalization.string("项目") == "項目")
        #expect(CalculatorResultLabel.input == "輸入")
        #expect(ToolboxCatalog.practicalTools.first?.title == "浮水印相機")
        #expect(AppTheme.highContrast.displayName == "高對比")
        #expect(String(format: AppLocalization.string("%lld 天"), Int64(12)) == "12 天")

        preferences.set(AppLanguage.chinese.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(AppLocalization.string("项目") == "项目")
        #expect(CalculatorResultLabel.input == "输入")
    }

    @Test func cachedThemesKeepReadableSelectionsInBothAppearances() {
        var environment = EnvironmentValues()
        func luminance(_ color: Color) -> Float {
            let value = color.resolve(in: environment)
            return 0.2126 * value.linearRed + 0.7152 * value.linearGreen + 0.0722 * value.linearBlue
        }
        for theme in AppTheme.allCases {
            let palette = theme.palette
            #expect(palette.primaryUIColor === theme.palette.primaryUIColor)
            for mode in [ColorScheme.light, .dark] {
                environment.colorScheme = mode
                let fill = luminance(palette.primary), text = luminance(palette.onPrimary)
                #expect((max(fill, text) + 0.05) / (min(fill, text) + 0.05) >= 4.5)
            }
        }
        // High-contrast dark primary surface must tint with the bright dark-mode yellow pigment,
        // not the light-mode near-black primary UIColor.
        environment.colorScheme = .dark
        let hcDarkSurface = AppTheme.highContrast.palette.primarySurface.resolve(in: environment)
        #expect(hcDarkSurface.red > 0.8 && hcDarkSurface.green > 0.6 && hcDarkSurface.opacity > 0.15)
    }

    @Test func projectRecordAndStatusSymbolsResolveOnThisDevice() {
        let names = [
            AppSymbol.receipt, AppSymbol.receiptFilled, AppSymbol.missingPhoto, AppSymbol.missingDocument,
            AppSymbol.dataSecurity, AppSymbol.scanOriginals, AppSymbol.receiptOriginal, AppSymbol.emptyMethods
        ]
        for name in names {
            #expect(UIImage(systemName: name) != nil, "Missing system image \(name)")
        }
    }

    @Test func businessChartAudioGraphUsesDisplayedOrderScaleAndExactAmounts() throws {
        let chart = ProjectBusinessChartDescriptor(bars: [
            .init(id: "contract", label: "Contract", amount: 200, color: .blue),
            .init(id: "expense", label: "Expense", amount: NumericInputSupport.money("123.45"), color: .orange)
        ])
        let descriptor = chart.makeChartDescriptor()
        let categories = try #require(descriptor.xAxis as? AXCategoricalDataAxisDescriptor)
        #expect(categories.categoryOrder == ["Contract", "Expense"])
        #expect(descriptor.yAxis?.range == 0...200)
        #expect(descriptor.series.count == 1)
        let series = try #require(descriptor.series.first)
        #expect(!series.isContinuous)
        #expect(series.dataPoints.compactMap(\.label) == ["¥200.00", "¥123.45"])

        let key = UserPreferenceKeys.exportCurrencyDisplayMode
        let previous = UserPreferencesStore.shared.string(key)
        defer { restore(previous, key: key) }
        for (mode, expected) in [(ExportCurrencyDisplayMode.hkd, "HK$123.45"), (.usd, "$123.45"), (.numberOnly, "123.45")] {
            UserPreferencesStore.shared.set(mode.rawValue, for: key)
            let updated = chart.makeChartDescriptor()
            let axis = try #require(updated.yAxis)
            #expect(axis.valueDescriptionProvider(123.45) == expected)
            #expect(updated.series.first?.dataPoints.last?.label == expected)
        }
    }

    @Test func themeColorReadsParticipateInObservation() {
        let preferences = UserPreferencesStore.shared
        let previous = preferences.string(UserPreferenceKeys.appTheme)
        defer { restore(previous, key: UserPreferenceKeys.appTheme) }
        preferences.set(AppTheme.dropboxBlue.rawValue, for: UserPreferenceKeys.appTheme)
        let blue = UIColor(Color.appPrimaryAction).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let changed = PresentationObservationFlag()
        withObservationTracking {
            _ = Color.appPrimaryAction
            _ = Color.appFinanceSurface
        } onChange: { changed.set() }

        AppTheme.warmAmber.apply()
        #expect(changed.isSet)
        #expect(AppTheme.current == .warmAmber)
        let amber = UIColor(Color.appPrimaryAction).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        #expect(!blue.isEqual(amber))
    }

    @Test func privacyMaskAndHighContrastThemeWorkAsExpected() {
        #expect(AppPrivacyMask.money("¥12,345.00", masked: false) == "¥12,345.00")
        #expect(AppPrivacyMask.money("¥12,345.00", masked: true) == AppPrivacyMask.placeholder)
        #expect(AppTheme.allCases.contains(.highContrast))
        let previousLang = UserPreferencesStore.shared.string(UserPreferenceKeys.languageCode)
        defer { restore(previousLang, key: UserPreferenceKeys.languageCode) }
        UserPreferencesStore.shared.set(AppLanguage.english.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(AppTheme.highContrast.displayName == "High Contrast")
        UserPreferencesStore.shared.set(AppLanguage.chinese.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(AppTheme.highContrast.displayName == "高对比")
    }

    @Test func quickActionDeepLinksParseValidActionsAndRejectUnknownPaths() throws {
        let logURL = try #require(URL(string: "sitekeeper://action/newLog"))
        let todoURL = try #require(URL(string: "sitekeeper://action/newTodo"))
        let cameraURL = try #require(URL(string: "sitekeeper://action/watermarkCamera"))
        let noteURL = try #require(URL(string: "sitekeeper://action/quickNote"))
        let invalidURL = try #require(URL(string: "sitekeeper://action/unknown"))
        let wrongHostURL = try #require(URL(string: "sitekeeper://project/newLog"))

        #expect(SitekeeperQuickAction(url: logURL) == .newLog)
        #expect(SitekeeperQuickAction(url: todoURL) == .newTodo)
        #expect(SitekeeperQuickAction(url: cameraURL) == .watermarkCamera)
        #expect(SitekeeperQuickAction(url: noteURL) == .quickNote)
        #expect(SitekeeperQuickAction(url: invalidURL) == nil)
        #expect(SitekeeperQuickAction(url: wrongHostURL) == nil)
    }

    @Test func resourceBundlesAndUnknownKeysHavePredictableFallbacks() {
        #expect(AppLocalization.localizedBundle(language: .english).bundleURL.lastPathComponent == "en.lproj")
        #expect(AppLocalization.localizedBundle(language: .chinese).bundleURL.lastPathComponent == "zh-Hans.lproj")
        #expect(AppLocalization.localizedBundle(language: .traditionalChinese).bundleURL.lastPathComponent == "zh-Hant.lproj")
        #expect(AppLocalization.string("uiux-missing-key") == "uiux-missing-key")
        #expect(["zh-Hans", "zh-Hant", "en"].contains(AppLanguage.system.resourceLanguageCode))
        #expect(AppLanguage.resolveSystemResourceLanguage(for: ["zh-HK"]) == "zh-Hant")
        #expect(AppLanguage.resolveSystemResourceLanguage(for: ["zh-TW"]) == "zh-Hant")
        #expect(AppLanguage.resolveSystemResourceLanguage(for: ["zh-Hant-HK"]) == "zh-Hant")
        #expect(AppLanguage.resolveSystemResourceLanguage(for: ["zh-Hans-CN"]) == "zh-Hans")
        #expect(AppLanguage.resolveSystemResourceLanguage(for: ["en-US"]) == "en")
    }

    @Test func pdfBrandingFooterHonorsPreferenceAndLocalizedAppStoreLink() throws {
        let preferences = UserPreferencesStore.shared
        let previousLang = preferences.string(UserPreferenceKeys.languageCode)
        let hadFooterSetting = preferences.contains(UserPreferenceKeys.pdfExportBrandingFooterEnabled)
        let previousFooter = preferences.bool(UserPreferenceKeys.pdfExportBrandingFooterEnabled, default: false)
        defer {
            restore(previousLang, key: UserPreferenceKeys.languageCode)
            if hadFooterSetting {
                preferences.set(previousFooter, for: UserPreferenceKeys.pdfExportBrandingFooterEnabled)
            } else {
                preferences.removeObject(for: UserPreferenceKeys.pdfExportBrandingFooterEnabled)
            }
        }

        preferences.removeObject(for: UserPreferenceKeys.pdfExportBrandingFooterEnabled)
        #expect(ReportBuilder.isPDFBrandingFooterEnabled == false)
        let plainPDF = try #require(PDFDocument(data: ReportBuilder.pdfData(lines: ["Test Report"])))
        let plainText = plainPDF.page(at: 0)?.string ?? ""
        #expect(!plainText.contains(ReportBuilder.pdfBrandingFooterText(language: .chinese)))

        preferences.set(true, for: UserPreferenceKeys.pdfExportBrandingFooterEnabled)
        for language in [AppLanguage.chinese, .traditionalChinese, .english] {
            preferences.set(language.rawValue, for: UserPreferenceKeys.languageCode)
            let brandedPDF = try #require(PDFDocument(data: ReportBuilder.pdfData(lines: ["Test Report"])))
            let page = try #require(brandedPDF.page(at: 0))
            let text = page.string ?? ""
            #expect(text.contains(ReportBuilder.pdfBrandingFooterText(language: language)))
            #expect(page.annotations.contains { $0.url == AppStoreLinks.appStoreURL })
            let label = ReportBuilder.pdfBrandingFooterText(language: language)
            let selection = try #require(brandedPDF.findString(label, withOptions: []).first)
            let rect = selection.bounds(for: page)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            #expect(page.annotation(at: point)?.url == AppStoreLinks.appStoreURL)
            let mirror = CGPoint(x: point.x, y: page.bounds(for: .mediaBox).maxY - point.y)
            #expect(page.annotation(at: mirror) == nil)
        }
    }
}

// MARK: - Review prompts and localized reports

extension AppPresentationTests {
    @Test func reviewPrompterRespectsMilestonesCooldownVersionAndAutomatedSessions() {
        let suiteName = "com.chengjinfang.sitekeeper.tests.review.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = UserPreferencesStore(defaults: defaults)

        verifyAutomatedReviewIsSuppressed(preferences: preferences)

        let clock = MutableTestClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let version = MutableTestVersion(value: "1.0.5")
        let prompter = AppReviewPrompter(
            preferences: preferences,
            nowProvider: { clock.now },
            appVersionProvider: { version.value },
            isAutomatedSessionProvider: { false },
            requestReviewHandler: {}
        )

        #expect(prompter.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == false)
        #expect(prompter.recordCompletedMilestone(.reportPrepared, delayNanoseconds: 0) == false)
        #expect(prompter.recordCompletedMilestone(.cadTakeoffOrMeasurement, delayNanoseconds: 0) == true)
        #expect(preferences.int(UserPreferenceKeys.reviewPromptRequestCount, default: 0) == 1)
        #expect(preferences.string(UserPreferenceKeys.reviewPromptLastRequestedVersion) == "1.0.5")
        #expect(prompter.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == false)

        // New app session on same version should not re-prompt.
        let sameVersionSession = AppReviewPrompter(
            preferences: preferences,
            nowProvider: { clock.now.addingTimeInterval(100 * 86_400) },
            appVersionProvider: { "1.0.5" },
            isAutomatedSessionProvider: { false },
            requestReviewHandler: {}
        )
        #expect(sameVersionSession.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == false)

        // New version inside 90-day cooldown should not prompt.
        let withinCooldownSession = AppReviewPrompter(
            preferences: preferences,
            nowProvider: { clock.now.addingTimeInterval(30 * 86_400) },
            appVersionProvider: { "1.0.6" },
            isAutomatedSessionProvider: { false },
            requestReviewHandler: {}
        )
        #expect(withinCooldownSession.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == false)

        // New version after 90-day cooldown prompts once more.
        let afterCooldownSession = AppReviewPrompter(
            preferences: preferences,
            nowProvider: { clock.now.addingTimeInterval(95 * 86_400) },
            appVersionProvider: { "1.0.6" },
            isAutomatedSessionProvider: { false },
            requestReviewHandler: {}
        )
        #expect(afterCooldownSession.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == true)
        #expect(preferences.int(UserPreferenceKeys.reviewPromptRequestCount, default: 0) == 2)
    }

    private func verifyAutomatedReviewIsSuppressed(preferences: UserPreferencesStore) {
        let automatedPrompter = AppReviewPrompter(
            preferences: preferences,
            isAutomatedSessionProvider: { true },
            requestReviewHandler: {}
        )
        #expect(automatedPrompter.recordCompletedMilestone(.documentExport, delayNanoseconds: 0) == false)
        #expect(preferences.int(UserPreferenceKeys.reviewPromptMilestoneCount, default: 0) == 0)
    }

    @Test func generalPDFTemplatesFollowSelectedLanguageAndPreserveUserContent() throws {
        let preferences = UserPreferencesStore.shared
        let previous = preferences.string(UserPreferenceKeys.languageCode)
        defer { restore(previous, key: UserPreferenceKeys.languageCode) }
        let snapshot = pdfLocalizationSnapshot()
        var options = ExportContentOptions()
        options.currencyDisplayMode = .numberOnly

        // Switch both ways in one process, independently of the device language.
        for language in [AppLanguage.chinese, .english, .chinese] {
            preferences.set(language.rawValue, for: UserPreferenceKeys.languageCode)
            var lines: [String] = []
            ReportBuilderPDFSections.appendSections(snapshot: snapshot, options: options, lines: &lines)
            let isEnglish = language == .english
            let material = isEnglish
                ? "- 材料 50% %@  2.5 千克  Unit Price 1.24  Amount 3.09"
                : "- 材料 50% %@  2.5 千克  单价1.24  金额3.09"
            let quote = isEnglish ? "Quotation Details  Total 21.26" : "报价明细  合计 21.26"
            let labor = isEnglish
                ? "- 2026-10-30  2 people × 1.5 Work Hours  Unit Price 3.34/Work Hours  Amount 10.01  备注 50% %@"
                : "- 2026-10-30  2人 × 1.5工时  单价3.34/工时  金额10.01  备注 50% %@"
            let expected = [material, quote, labor]
            for line in expected { #expect(lines.contains(line)) }
            #expect(lines.contains { $0.contains(isEnglish ? "  Due 2026-11-01 " : "  到期2026-11-01 ") })
            #expect(lines.contains { $0.contains(isEnglish ? "对方 50% %@  Receipts: 2" : "对方 50% %@  票据2份") })
            #expect(lines.contains { $0.contains(isEnglish ? "资料 50% %@  Pages: 3  7.13" : "资料 50% %@  3页  7.13") })
            #expect(lines.contains { $0.contains(isEnglish ? "  Attachments: 1" : "  附件1个") })
            #expect(lines.contains { $0.contains("工程 原样 50%") })

            let document = try #require(PDFDocument(data: ReportBuilder.makePDF(snapshot: snapshot, options: options)))
            let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
            #expect(text.contains(isEnglish ? "Data Export" : "数据导出"))
            #expect(text.contains(isEnglish ? "Generated at:" : "生成时间:"))
            #expect(text.range(of: #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}"#, options: .regularExpression) != nil)
            let compactText = text.filter { !$0.isWhitespace }
            for line in expected {
                #expect(compactText.contains(line.filter { !$0.isWhitespace }))
            }
            for content in ["备注 50% %@", "对方 50% %@", "资料 50% %@", "笔记 50% %@", "工程 原样 50%", "千克", "米"] {
                #expect(compactText.contains(content.filter { !$0.isWhitespace }))
            }
            if isEnglish {
                for label in ["单价", "金额", "合计", "到期", "票据2份", "3页", "附件1个"] {
                    #expect(!text.contains(label))
                }
            }
        }
    }

    @Test func quotationPDFKeepsLocalizedHeadersOnEveryPage() throws {
        let preferences = UserPreferencesStore.shared
        let previous = preferences.string(UserPreferenceKeys.languageCode)
        defer { restore(previous, key: UserPreferenceKeys.languageCode) }

        let item = QuoteItem(name: "Cable", unitPrice: 14, quantity: 120, unit: "m", notes: "",
                             taxRate: 0, discountRate: 0)
        let items = Array(repeating: item, count: 32)
        for language in [AppLanguage.english, .chinese, .traditionalChinese] {
            preferences.set(language.rawValue, for: UserPreferenceKeys.languageCode)
            let headers = ReportBuilder.loc(["quote.table.item", "单位", "数量", "单价", "税率", "折扣", "金额", "备注"])
            // The first column describes a quotation line item in all three languages.
            #expect(headers.first == (language == .english ? "Item" : (language == .chinese ? "项目" : "項目")))
            let data = ReportBuilder.makeQuotationPDF(title: "Quote", items: items, projects: [])
            let document = try #require(PDFDocument(data: data))
            #expect(document.pageCount > 1)
            let rows = document.findString(item.name, withOptions: [])
            for index in 0..<document.pageCount {
                let page = try #require(document.page(at: index))
                // PDFKit may extract columns out of order. Locate the header one row above the first item.
                let firstRowY = try #require(rows.filter { $0.pages.contains(page) }.map { $0.bounds(for: page).midY }.max())
                for title in headers {
                    let matches = document.findString(title, withOptions: [])
                    let inHeader = matches.contains {
                        $0.pages.contains(page) && abs($0.bounds(for: page).midY - (firstRowY + 24)) < 6
                    }
                    #expect(inHeader, "Page \(index + 1): \(title)")
                }
            }
        }
    }

    @Test func generalPDFKeepsCustomTitleAndCurrencySelection() throws {
        let preferences = UserPreferencesStore.shared
        let previous = preferences.string(UserPreferenceKeys.languageCode)
        defer { restore(previous, key: UserPreferenceKeys.languageCode) }
        preferences.set(AppLanguage.english.rawValue, for: UserPreferenceKeys.languageCode)
        let snapshot = pdfLocalizationSnapshot()
        let title = "自定标题 50% %@"
        for (mode, amount) in [(ExportCurrencyDisplayMode.cny, "¥3.09"), (.usd, "$3.09"), (.eur, "€3.09"), (.numberOnly, "3.09")] {
            var options = ExportContentOptions()
            options.currencyDisplayMode = mode
            let document = try #require(PDFDocument(data: ReportBuilder.makePDF(snapshot: snapshot, options: options, title: title)))
            let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
            #expect(text.hasPrefix(title))
            #expect(text.contains("Amount \(amount)"))
        }
    }

    private func pdfLocalizationSnapshot() -> BackupSnapshot {
        let project = Project(name: "工程 原样 50%", location: "")
        let document = ProjectDocument(projectId: project.id, title: "资料 50% %@", fileName: "synthetic.pdf", pageCount: 3,
                                       amount: NumericInputSupport.money("7.125"))
        return BackupSnapshot(
            materialItems: [MaterialItem(name: "材料 50% %@", quantity: NumericInputSupport.quantity("2.5"), unit: "千克",
                                         unitPrice: NumericInputSupport.money("1.235"))],
            quoteItems: [QuoteItem(name: "报价 原样", unitPrice: NumericInputSupport.money("10.125"), quantity: 2, unit: "米", notes: "", taxRate: 10, discountRate: 5)],
            laborRecords: [LaborRecord(date: BusinessDateValue(legacyText: "2026-10-30"), workers: 2, hours: NumericInputSupport.quantity("1.5"),
                                       unitRate: NumericInputSupport.money("3.335"), note: "备注 50% %@")],
            projects: [project], dailyLogs: [], historyRecords: [],
            projectFinancialRecords: [ProjectFinancialRecord(projectId: project.id, amount: NumericInputSupport.money("7.125"), counterparty: "对方 50% %@",
                                                             linkedDocumentIds: [document.id, UUID()], dueDate: BusinessDateValue(legacyText: "2026-11-01"), reminderStatus: .pending)],
            projectDocuments: [document],
            quickNotes: [QuickNote(title: "笔记 50% %@", attachments: [QuickNoteAttachment(kind: .file, fileName: "synthetic.txt", originalName: "原样.txt")])],
            templates: []
        )
    }

    private func restore(_ value: String, key: String) {
        if value.isEmpty {
            UserPreferencesStore.shared.removeObject(for: key)
        } else {
            UserPreferencesStore.shared.set(value, for: key)
        }
    }
}

private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(now: Date) { value = now }

    var now: Date {
        lock.withLock { value }
    }
}

private final class MutableTestVersion: @unchecked Sendable {
    let value: String

    init(value: String) { self.value = value }
}

private final class PresentationObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        defer { lock.unlock() }
        value = true
    }
}
