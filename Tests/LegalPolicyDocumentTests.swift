import Testing
@testable import sitekeeper

struct LegalPolicyDocumentTests {
    @Test func traditionalChinesePreservesLanguageAutonymsAndTranslatedLabels() {
        #expect(AppLocalization.string("简体中文", language: .traditionalChinese) == "简体中文")
        #expect(AppLocalization.string("繁體中文", language: .traditionalChinese) == "繁體中文")
        #expect(AppLocalization.string("人工记录 (%lld)", language: .traditionalChinese) == "人工記錄 (%lld)")
    }

    @Test func brandMatchesDocumentWhenPreferredLanguagesDiffer() {
        let examples = [
            ("zh-TW", "zh-Hant", "工地掌櫃"), ("en-GB", "en", "Sitekeeper"),
            ("zh-CN", "zh-Hans", "工地掌柜"), ("zh_SG", "zh-Hans", "工地掌柜"), ("zh", "zh-Hans", "工地掌柜")
        ]
        for (preferred, code, name) in examples {
            let document = AppPolicy.privacyPolicyDocument(preferredLanguages: [preferred, "en", "zh-Hans"])
            #expect(document.localeIdentifier == code)
            #expect(document.body.contains(name))
            #expect(!document.body.contains("{APP_NAME}"))
            if code != "zh-Hans" { #expect(!document.body.contains("工地掌柜")) }
        }
    }

    @Test func privacyPolicyLoadsVersionedChineseSource() {
        let document = AppPolicy.privacyPolicyDocument(preferredLanguages: ["zh-Hans"])

        #expect(document.policyId == "sitekeeper.privacy")
        #expect(document.version == "2026-12-22")
        #expect(document.localeIdentifier == "zh-Hans")
        #expect(document.lastUpdatedDisplay == "2026年12月22日")
        #expect(document.body.contains("工地掌柜"))
        #expect(document.body.contains(AppContact.supportEmail))
        #expect(document.body.contains("语音识别"))
        #expect(document.body.contains("施工日志、现场待办或图纸问题"))
        #expect(document.body.contains("CoreSpotlight"))
        #expect(document.body.contains("App Group"))
        #expect(!document.body.contains("{APP_NAME}"))
        #expect(!document.body.contains("{SUPPORT_EMAIL}"))
    }

    @Test func privacyPolicyFallsBackToEnglishBaseLanguage() {
        let document = AppPolicy.privacyPolicyDocument(preferredLanguages: ["en-US"])

        #expect(document.localeIdentifier == "en")
        #expect(document.lastUpdatedDisplay == "December 22, 2026")
        #expect(document.body.contains(AppContact.supportEmail))
        #expect(document.body.contains("Drawing Originals"))
        #expect(document.body.contains("Speech Recognition"))
        #expect(document.body.contains("daily logs, site tasks or drawing issues"))
        #expect(document.body.contains("CoreSpotlight"))
        #expect(document.body.contains("App Group"))
    }

    @Test func privacyPolicyLoadsVersionedTraditionalChineseSource() {
        for preferred in [["zh-Hant"], ["zh-HK"], ["zh-TW"]] {
            let document = AppPolicy.privacyPolicyDocument(preferredLanguages: preferred)
            #expect(document.policyId == "sitekeeper.privacy")
            #expect(document.version == "2026-12-22")
            #expect(document.localeIdentifier == "zh-Hant")
            #expect(document.lastUpdatedDisplay == "2026年12月22日")
            #expect(document.body.contains(AppContact.supportEmail))
            #expect(document.body.contains("語音辨識"))
            #expect(document.body.contains("隱私鎖"))
            #expect(document.body.contains("CoreSpotlight"))
            #expect(document.body.contains("App Group"))
            #expect(!document.body.contains("{APP_NAME}"))
            #expect(!document.body.contains("{SUPPORT_EMAIL}"))
        }
    }
}
