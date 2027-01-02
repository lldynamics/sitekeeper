import Foundation

enum AppContact {
    static let supportEmail = "support@chengjinfang.com"
}

enum AppStoreLinks {
    static let appStoreID = "6766023111"
    static let appStoreURL = staticURL("https://apps.apple.com/app/id6766023111")
    static let writeReviewURL = staticURL("https://apps.apple.com/app/id6766023111?action=write-review")
    static let supportURL = staticURL("https://apps.chengjinfang.com/sitekeeper/")

    static func shareMessage(language: AppLanguage? = nil) -> String {
        let brandName = AppLocalization.string("app_brand_display_name", language: language)
        let format = AppLocalization.string("profile.about.shareApp.message", language: language)
        return String(format: format, brandName, appStoreURL.absoluteString)
    }

    private static func staticURL(_ rawValue: String) -> URL {
        URL(string: rawValue) ?? URL(fileURLWithPath: "/")
    }
}

enum AppBrand {
    static var displayName: String {
        let info = Bundle.main.infoDictionary
        if let name = info?["CFBundleDisplayName"] as? String,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        if let name = info?[kCFBundleNameKey as String] as? String,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return "工地掌柜"
    }

    static var exportFilePrefix: String {
        displayName
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: kCFBundleVersionKey as String) as? String ?? "0"
    }
}

enum AppPolicy {
    static let privacyPolicyFallbackLastUpdated = "2026-12-22"

    static func privacyPolicyDocument(
        bundle: Bundle = .main,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> LegalPolicyDocument {
        LegalPolicyResourceLoader.privacyPolicy(
            bundle: bundle,
            preferredLanguages: preferredLanguages
        )
    }
}

enum AppFeatureFlags {
    static var allowsSampleDataImport: Bool {
#if DEBUG
        return true
#else
        return false
#endif
    }

    static var allowsConstructionMethodPackEndpointOverride: Bool {
#if DEBUG
        return true
#else
        return false
#endif
    }
}
