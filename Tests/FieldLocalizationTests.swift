import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct FieldLocalizationTests {
    @Test func fieldReportCatalogResolvesBothKeyTypesAndSelectedBundles() {
        for language in [AppLanguage.chinese, .traditionalChinese, .english] {
            let selected = AppLocalization.localizedBundle(language: language)
            for key in ["fieldReport.today", "report.photos.help", "report.photos.included",
                        "report.preview.combined", "settings.fieldLargeText", "settings.fieldLargeText.detail"] {
                let value = selected.localizedString(forKey: key, value: nil, table: "FieldReports")
                #expect(value != key && !value.isEmpty)
                #expect(AppLocalization.string(key, language: language) == value)
                #expect(AppLocalization.string(String.LocalizationValue(key), language: language) == value)
                #expect(AppLocalization.string(key, table: "Localizable", language: language) == key)
            }
        }
        let format = AppLocalization.string(String.LocalizationValue("report.photos.included"), language: .english)
        #expect(String(format: format, Int64(12)).contains("Selected photos (12)"))
    }

    @Test func severitySortAndMarkupLabelsFollowSelectedLanguage() {
        withLanguage(.english) {
            #expect(DataHealthIssueSeverity.allCases.map(\.title) == ["Critical", "High", "Medium", "Low"])
            #expect(DataHealthIssueSortOption.allCases.map(\.title) == [
                "Severity (high to low)", "Severity (low to high)", "Title (A–Z)", "Title (Z–A)"
            ])
            #expect(CADMarkupColor.allCases.map(\.localizedTitle) == ["Red", "Orange", "Yellow", "Green", "Blue"])
        }
        withLanguage(.traditionalChinese) {
            #expect(DataHealthIssueSeverity.allCases.map(\.title) == ["嚴重", "高", "中", "低"])
            #expect(DataHealthIssueSortOption.severityAscending.title == "嚴重程度（低到高）")
            #expect(CADMarkupColor.allCases.map(\.localizedTitle) == ["紅色", "橙色", "黃色", "綠色", "藍色"])
        }
        withLanguage(.chinese) {
            #expect(DataHealthIssueSeverity.allCases.map(\.title) == ["严重", "高", "中", "低"])
            #expect(DataHealthIssueSortOption.titleDescending.title == "标题（Z-A）")
            #expect(CADMarkupColor.allCases.map(\.localizedTitle) == ["红色", "橙色", "黄色", "绿色", "蓝色"])
        }
    }

    @Test func importErrorsDescribeTheMissingFileAndActualLimitInTheSelectedLanguage() {
        let missing = ProjectDocument(projectId: UUID(), title: "Fixture", fileName: UUID().uuidString + ".pdf")
        let duration = QuickNoteVideoTransferError.tooLong(312)
        let video = QuickNoteVideoTransferError.tooLarge(QuickNoteVideoTransfer.maxVideoBytes + 1)
        let attachment = QuickNoteFileAttachmentImportError.tooLarge(QuickNoteFileAttachmentImport.maxAttachmentBytes + 1)
        withLanguage(.english) {
            guard case .failure(let message) = ProjectDetailFinanceDocumentActions.previewURL(for: missing) else {
                Issue.record("Expected a missing document error")
                return
            }
            #expect(message == "The document could not be found. It may have been removed.")
            #expect(duration.localizedDescription == "This video is about 6 minutes long. Choose one no longer than 5 minutes.")
            #expect(video.localizedDescription.hasPrefix("Video is too large"))
            #expect(attachment.localizedDescription.hasPrefix("Attachment is too large"))
        }
        withLanguage(.traditionalChinese) {
            #expect(duration.localizedDescription == "影片過長（約 6 分鐘），請控制在 5 分鐘內。")
        }
        withLanguage(.chinese) {
            #expect(duration.localizedDescription == "视频过长（约 6 分钟），请控制在 5 分钟内。")
        }
    }

    private func withLanguage(_ language: AppLanguage, checks: () -> Void) {
        let preferences = UserPreferencesStore.shared
        let key = UserPreferenceKeys.languageCode
        let previous = preferences.object(for: key) as? String
        defer {
            if let previous {
                preferences.set(previous, for: key)
            } else {
                preferences.removeObject(for: key)
            }
        }
        preferences.set(language.rawValue, for: key)
        checks()
    }
}
