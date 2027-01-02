import Foundation
import SitekeeperModel
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

enum AppLocalization {
    // Prefixes own a single catalog. The localization guard checks both directions
    // so a key cannot be shadowed by a legacy table or sent to the wrong catalog.
    private static let catalogRoutes = [
        "fieldReport.": "FieldReports",
        "report.photos.": "FieldReports",
        "report.preview.": "FieldReports",
        "settings.fieldLargeText": "FieldReports"
    ]

    private static func defaultTable(for key: String) -> String {
        catalogRoutes.first { key.hasPrefix($0.key) }?.value ?? "Localizable"
    }

    // Resource lookup needs the selected language bundle; locale also controls
    // interpolation. SwiftUI's locale cannot update an already resolved String.
    static func string(
        _ key: String.LocalizationValue,
        table: String? = nil,
        bundle: Bundle = .main,
        locale: Locale? = nil,
        language: AppLanguage? = nil,
        comment: StaticString? = nil
    ) -> String {
        let resolvedLanguage = language ?? AppLanguage.current
        let resolvedLocale = locale ?? resolvedLanguage.preferredLocale
        return String(
            localized: key,
            table: table ?? defaultTable(for: LocalizedStringResource(key, locale: resolvedLocale).key),
            bundle: localizedBundle(language: resolvedLanguage, bundle: bundle),
            locale: resolvedLocale,
            comment: comment
        )
    }

    static func string(
        _ key: String,
        table: String? = nil,
        bundle: Bundle = .main,
        locale: Locale? = nil,
        language: AppLanguage? = nil,
        comment: StaticString? = nil
    ) -> String {
        string(
            String.LocalizationValue(key),
            table: table ?? defaultTable(for: key),
            bundle: bundle,
            locale: locale,
            language: language,
            comment: comment
        )
    }

    private final class LocalizedBundleCache: @unchecked Sendable {
        private let lock = NSLock()
        private var bundles: [ObjectIdentifier: [String: Bundle]] = [:]

        func bundle(language: AppLanguage, base: Bundle) -> Bundle {
            let code = language.resourceLanguageCode
            let bundleKey = ObjectIdentifier(base)
            lock.lock()
            if let cached = bundles[bundleKey]?[code] {
                lock.unlock()
                return cached
            }
            lock.unlock()

            let resolved: Bundle
            if let path = base.path(forResource: code, ofType: "lproj"),
               let localized = Bundle(path: path) {
                resolved = localized
            } else {
                resolved = base
            }

            lock.lock()
            bundles[bundleKey, default: [:]][code] = resolved
            lock.unlock()
            return resolved
        }
    }

    private static let bundleCache = LocalizedBundleCache()

    static func localizedBundle(language: AppLanguage, bundle: Bundle = .main) -> Bundle {
        bundleCache.bundle(language: language, base: bundle)
    }
}

enum AppAppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system:
            return "跟随系统"
        case .light:
            return "浅色"
        case .dark:
            return "深色"
        }
    }
}

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case chinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .chinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }

    private static let chineseLocale = Locale(identifier: AppLanguage.chinese.rawValue)
    private static let traditionalChineseLocale = Locale(identifier: AppLanguage.traditionalChinese.rawValue)
    private static let englishLocale = Locale(identifier: AppLanguage.english.rawValue)

    private final class SystemLanguageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: (code: String, locale: Locale)?
        private var observer: NSObjectProtocol?

        init() {
            observer = NotificationCenter.default.addObserver(
                forName: NSLocale.currentLocaleDidChangeNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.invalidate()
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func invalidate() {
            lock.lock()
            cached = nil
            lock.unlock()
        }

        func resolved() -> (code: String, locale: Locale) {
            lock.lock()
            if let cached {
                lock.unlock()
                return cached
            }
            lock.unlock()
            let code = AppLanguage.resolveSystemResourceLanguage(for: Locale.preferredLanguages)
            let pair = (code: code, locale: Locale(identifier: code))
            lock.lock()
            cached = pair
            lock.unlock()
            return pair
        }
    }

    private static let systemLanguageCache = SystemLanguageCache()

    var preferredLocale: Locale {
        switch self {
        case .system:
            return Self.systemLanguageCache.resolved().locale
        case .chinese:
            return Self.chineseLocale
        case .traditionalChinese:
            return Self.traditionalChineseLocale
        case .english:
            return Self.englishLocale
        }
    }

    var appleLanguageCodes: [String]? {
        switch self {
        case .system:
            return nil
        case .chinese, .traditionalChinese, .english:
            return [rawValue]
        }
    }

    var resourceLanguageCode: String {
        guard self == .system else { return rawValue }
        return Self.systemLanguageCache.resolved().code
    }

    static func resolveSystemResourceLanguage(for preferredLanguages: [String]) -> String {
        Bundle.preferredLocalizations(
            from: ["zh-Hans", "zh-Hant", "en"],
            forPreferences: preferredLanguages
        ).first ?? "en"
    }

    static var current: AppLanguage {
        UserPreferencesStore.shared.currentLanguage
    }

    static func apply(_ language: AppLanguage) {
        if let appleLanguageCodes = language.appleLanguageCodes {
            UserPreferencesStore.shared.set(appleLanguageCodes, for: "AppleLanguages")
        } else {
            UserPreferencesStore.shared.removeObject(for: "AppleLanguages")
        }
        systemLanguageCache.invalidate()
        UserPreferencesStore.shared.set(language.rawValue, for: UserPreferenceKeys.languageCode)
        syncWidgetLanguage(language)
        reloadWidgetLanguage()
    }

    static func restoreFromStorage() {
        let lang = UserPreferencesStore.shared.currentLanguage
        if let appleLanguageCodes = lang.appleLanguageCodes {
            UserPreferencesStore.shared.set(appleLanguageCodes, for: "AppleLanguages")
        } else {
            UserPreferencesStore.shared.removeObject(for: "AppleLanguages")
        }
        systemLanguageCache.invalidate()
        let widgetLanguageChanged = syncWidgetLanguage(lang)
        if widgetLanguageChanged {
            reloadWidgetLanguage()
        }
    }

    @discardableResult
    private static func syncWidgetLanguage(_ language: AppLanguage) -> Bool {
        guard let defaults = UserDefaults(suiteName: WidgetSharedDefaults.suiteName) else { return false }
        let previousCode = defaults.string(forKey: WidgetSharedDefaults.languageCodeKey)
        let previousAppleLanguages = defaults.stringArray(forKey: WidgetSharedDefaults.appleLanguagesKey)
        let nextAppleLanguages = language.appleLanguageCodes
        let didChange = previousCode != language.rawValue || previousAppleLanguages != nextAppleLanguages
        defaults.set(language.rawValue, forKey: WidgetSharedDefaults.languageCodeKey)
        if let nextAppleLanguages {
            defaults.set(nextAppleLanguages, forKey: WidgetSharedDefaults.appleLanguagesKey)
        } else {
            defaults.removeObject(forKey: WidgetSharedDefaults.appleLanguagesKey)
        }
        return didChange
    }

    private static func reloadWidgetLanguage() {
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedDefaults.widgetKind)
#endif
    }
}

@MainActor
@Observable
final class AppPrivacyMaskObserver {
    static let shared = AppPrivacyMaskObserver()
    private(set) var changeToken = 0

    func notifyChanged() {
        changeToken &+= 1
    }
}

enum AppPrivacyMask {
    static let placeholder = "••••"

    static var isEnabled: Bool {
        UserPreferencesStore.shared.isPrivacyMaskEnabled
    }

    @MainActor
    static func setEnabled(_ enabled: Bool) {
        UserPreferencesStore.shared.set(enabled, for: UserPreferenceKeys.privacyMaskAmountsEnabled)
        AppPrivacyMaskObserver.shared.notifyChanged()
    }

    @MainActor
    static func toggle() {
        setEnabled(!isEnabled)
    }

    static func money(_ text: String, masked: Bool? = nil) -> String {
        let shouldMask = masked ?? isEnabled
        return shouldMask ? placeholder : text
    }

    static func money(_ value: MoneyValue, masked: Bool? = nil) -> String {
        money(ReportBuilder.money(value), masked: masked)
    }

    @MainActor
    static var isEnabledForDisplay: Bool {
        _ = AppPrivacyMaskObserver.shared.changeToken
        return isEnabled
    }

    @MainActor
    static func displayMoney(_ text: String, masked: Bool? = nil) -> String {
        _ = AppPrivacyMaskObserver.shared.changeToken
        return money(text, masked: masked)
    }

    @MainActor
    static func displayMoney(_ value: MoneyValue, masked: Bool? = nil) -> String {
        displayMoney(ReportBuilder.money(value), masked: masked)
    }
}

// App-only presentation stays outside the model compiled into the widget target.
extension WidgetProjectStatus {
    var displayName: String {
        switch self {
        case .active:
            return AppLocalization.string("widget_project_status_active")
        case .paused:
            return AppLocalization.string("widget_project_status_paused")
        case .completed:
            return AppLocalization.string("widget_project_status_completed")
        case .settled:
            return AppLocalization.string("widget_project_status_settled")
        case .archived:
            return AppLocalization.string("widget_project_status_archived")
        case .unknown:
            return AppLocalization.string("widget_project_status_unknown")
        }
    }
}
