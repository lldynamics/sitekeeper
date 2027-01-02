import XCTest

@MainActor
final class RepositoryContactUITests: RepositoryUITestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testPagingEditingRestartAndOriginalIsolation() {
        let app = launch(reset: true)
        openLauncher(app)
        app.buttons["repository-workspace-create"].tap()
        openContacts(app)
        XCTAssertTrue(app.staticTexts["候选联系人 000"].waitForExistence(timeout: 8))
        app.buttons["repository-page-next"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["候选联系人 052"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-page-next"].isEnabled)
        app.buttons["repository-page-previous"].tap()
        tapAfterScrolling(app.staticTexts["候选联系人 000"], app: app)
        let phone = app.textFields["repository-contact-phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        replace("010-98765432", in: phone, app: app)
        XCTAssertTrue(app.staticTexts["保留主项目及 1 个其他项目关联"].exists)
        saveContact(app)
        XCTAssertTrue(app.staticTexts["010-98765432"].waitForExistence(timeout: 8))
        attachScreenshot(app, named: "candidate-contact-edited")
        app.terminate()
        _ = launch(reset: false, app: app)
        openLauncher(app)
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "repository-workspace-open-")).firstMatch
        XCTAssertTrue(existing.waitForExistence(timeout: 8))
        existing.tap()
        openContacts(app)
        XCTAssertTrue(app.staticTexts["010-98765432"].waitForExistence(timeout: 8))
        app.navigationBars["副本往来单位"].buttons["BackButton"].tap()
        app.navigationBars["副本施工日志"].buttons["BackButton"].tap()
        app.buttons["repository-workspace-close"].tap()
        app.buttons["repository-workspace-create"].tap()
        openContacts(app)
        tapAfterScrolling(app.staticTexts["候选联系人 000"], app: app)
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        XCTAssertEqual(phone.value as? String, "00000000000")
    }

    func testCreateSearchRoleAndAllProjectScope() {
        let app = launch(reset: true)
        openLauncher(app)
        app.buttons["repository-workspace-create"].tap()
        openContacts(app)
        app.buttons["repository-contact-create"].tap()
        let name = app.textFields["repository-contact-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-editor-save"].isEnabled)
        replace("独立新增联系人", in: name, app: app)
        replace("独立新增单位", in: app.textFields["repository-contact-company"], app: app)
        replace("021-12345678", in: app.textFields["repository-contact-phone"], app: app)
        saveContact(app)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        focus(search, app: app)
        search.typeText("021-12345678\n")
        XCTAssertTrue(app.staticTexts["独立新增联系人"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["独立新增单位"].exists)
        attachScreenshot(app, named: "candidate-contact-search")
        search.tap()
        search.buttons["清除文本"].tap()
        finishSearch(app)
        for _ in 0..<3 { app.swipeDown() }
        app.buttons["repository-contact-role-filter"].tap()
        app.buttons["供应商"].tap()
        XCTAssertTrue(app.staticTexts["候选联系人 000"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["独立新增联系人"].exists)
        XCTAssertFalse(app.buttons["repository-page-next"].isEnabled)
        app.navigationBars["副本往来单位"].buttons["BackButton"].tap()
        app.navigationBars["副本施工日志"].buttons["BackButton"].tap()
        tapAfterScrolling(app.buttons["repository-all-contacts-entry"], app: app)
        XCTAssertTrue(app.staticTexts["新增往来单位请先进入对应项目。"].waitForExistence(timeout: 5))
        let allSearch = app.searchFields.firstMatch
        focus(allSearch, app: app)
        allSearch.typeText("其他项目联系人\n")
        XCTAssertTrue(app.staticTexts["其他项目联系人"].waitForExistence(timeout: 8))
    }

    private func saveContact(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        if UIDevice.current.userInterfaceIdiom == .pad && keyboard.exists {
            let hide = keyboard.buttons["隐藏键盘"].firstMatch
            if hide.isHittable {
                hide.tap()
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            }
        }
        let save = app.buttons["repository-editor-save"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    }

    private func replace(_ value: String, in field: XCUIElement, app: XCUIApplication) {
        focus(field, app: app)
        let old = field.value as? String ?? ""
        let count = old == field.placeholderValue ? 0 : old.count
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + value)
        XCTAssertEqual(field.value as? String, value)
    }

    private func finishSearch(_ app: XCUIApplication) {
        let navigation = app.navigationBars["副本往来单位"]
        // Compact search replaces the navigation bar; regular-width search
        // keeps it visible and may have no dismiss button at all.
        if !navigation.waitForExistence(timeout: 1) {
            let close = app.buttons["关闭"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    }

    private func launch(reset: Bool, app: XCUIApplication = XCUIApplication()) -> XCUIApplication {
        app.launchArguments = ["-uitest-skip-onboarding", "-languageCode", "zh-Hans", "-AppleLanguages", "(zh-Hans)"]
        configureRepositoryLaunch(app)
        if reset { app.launchEnvironment.merge(["UITEST_RESET_STATE": "1", "UITEST_REPOSITORY_FIXTURE": "1", "UITEST_REPOSITORY_CONTACTS_FIXTURE": "1"]) { _, new in new } }
        app.launch()
        return app
    }

    private func openContacts(_ app: XCUIApplication) {
        let project = app.staticTexts["分页工程 052"]
        XCTAssertTrue(project.waitForExistence(timeout: 30))
        project.tap()
        let entry = app.buttons["repository-contacts-entry"]
        tapAfterScrolling(entry, app: app)
        XCTAssertTrue(app.buttons["repository-contact-create"].waitForExistence(timeout: 8))
    }
}
