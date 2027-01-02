import XCTest

@MainActor
final class RepositoryWorkspaceUITests: RepositoryUITestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testPagingEditingAndReopeningCandidatePreservesOriginal() {
        let app = launch(reset: true, fixture: true)
        openLauncher(app)
        let create = app.buttons["repository-workspace-create"]
        XCTAssertTrue(create.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        create.tap()
        // Importing the fixture and presenting its first page are separate steps.
        let preparing = app.activityIndicators["正在准备副本"]
        if preparing.waitForExistence(timeout: 2) {
            XCTAssertTrue(preparing.waitForNonExistence(timeout: 60))
        }
        let newestProject = app.staticTexts["分页工程 052"]
        XCTAssertTrue(newestProject.waitForExistence(timeout: 30))
        app.buttons["repository-page-next"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-page-next"].isEnabled)
        app.buttons["repository-page-previous"].tap()
        XCTAssertTrue(newestProject.waitForExistence(timeout: 5))
        newestProject.tap()
        verifyLogPageNavigation(app)
        app.staticTexts["分页日志 101"].tap()
        let content = app.descendants(matching: .any)["repository-log-content"]
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        content.tap()
        content.typeText(" 已修改")
        app.buttons["repository-editor-save"].tap()
        let modified = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "分页日志 101", "已修改")).firstMatch
        XCTAssertTrue(modified.waitForExistence(timeout: 8))
        let savedText = modified.label
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "candidate-log-page-after-save"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
        _ = launch(reset: false, fixture: false, app: app)
        openLauncher(app)
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "repository-workspace-open-")).firstMatch
        XCTAssertTrue(existing.waitForExistence(timeout: 8))
        existing.tap()
        XCTAssertTrue(newestProject.waitForExistence(timeout: 8))
        newestProject.tap()
        XCTAssertTrue(app.staticTexts[savedText].waitForExistence(timeout: 5))
        app.navigationBars["副本施工日志"].buttons["BackButton"].tap()
        app.buttons["repository-workspace-close"].tap()
        // A new copy comes from original JSON, not from the edited candidate.
        app.buttons["repository-workspace-create"].tap()
        XCTAssertTrue(newestProject.waitForExistence(timeout: 30))
        newestProject.tap()
        XCTAssertTrue(app.staticTexts["分页日志 101"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[savedText].exists)
    }

    private func verifyLogPageNavigation(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["分页日志 101"].waitForExistence(timeout: 5))
        app.buttons["repository-page-next"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页"].waitForExistence(timeout: 5))
        app.buttons["repository-page-next"].tap()
        XCTAssertTrue(app.staticTexts["第 3 页"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-page-next"].isEnabled)
        app.buttons["repository-page-previous"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页"].waitForExistence(timeout: 5))
        app.buttons["repository-page-previous"].tap()
        XCTAssertTrue(app.staticTexts["分页日志 101"].waitForExistence(timeout: 5))
    }

    func testCreatesProjectAndLogAndSearchesCommittedChange() {
        let app = launch(reset: true, fixture: false)
        openLauncher(app)
        app.buttons["repository-workspace-create"].tap()
        XCTAssertTrue(app.buttons["repository-project-create"].waitForExistence(timeout: 20))
        app.buttons["repository-project-create"].tap()
        let name = app.textFields["repository-project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("独立新项目")
        app.buttons["repository-editor-save"].tap()
        revealRepositoryRow(app.staticTexts["独立新项目"], in: app)
        XCTAssertTrue(app.staticTexts["独立新项目"].waitForExistence(timeout: 8))
        app.staticTexts["独立新项目"].tap()
        app.buttons["repository-log-create"].tap()
        let content = app.descendants(matching: .any)["repository-log-content"]
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        content.tap()
        waitForStableControl(content, in: app, forInput: true)
        content.typeText("独立新日志")
        app.buttons["repository-editor-save"].tap()
        revealRepositoryRow(app.staticTexts["独立新日志"], in: app)
        XCTAssertTrue(app.staticTexts["独立新日志"].waitForExistence(timeout: 8))
        app.swipeDown()
        let search = app.searchFields.firstMatch
        revealRepositoryRow(search, in: app, towardTop: true)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("不存在的内容\n")
        revealRepositoryRow(app.staticTexts["没有匹配记录"], in: app)
        XCTAssertTrue(app.staticTexts["没有匹配记录"].waitForExistence(timeout: 5))
        let clear = search.buttons["清除文本"]
        revealRepositoryRow(clear, in: app, towardTop: true)
        XCTAssertTrue(clear.wait(for: \.isHittable, toEqual: true, timeout: 5))
        clear.tap()
        XCTAssertTrue(app.staticTexts["没有匹配记录"].waitForNonExistence(timeout: 5))
        // On iPhone the project shortcuts can fill the visible list while
        // the search keyboard is open. Scroll to load the log section.
        let savedLog = app.staticTexts["独立新日志"]
        revealRepositoryRow(savedLog, in: app)
        XCTAssertTrue(savedLog.waitForExistence(timeout: 5))
    }

    // At the largest type sizes, the shortcut groups alone span multiple screens.
    private func revealRepositoryRow(_ row: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        for _ in 0..<6 {
            if row.waitForExistence(timeout: 1), row.isHittable { return }
            if towardTop { app.swipeDown() } else { app.swipeUp() }
        }
    }

    private func launch(reset: Bool, fixture: Bool, app: XCUIApplication = XCUIApplication()) -> XCUIApplication {
        app.launchArguments = ["-uitest-skip-onboarding", "-languageCode", "zh-Hans", "-AppleLanguages", "(zh-Hans)"]
        configureRepositoryLaunch(app)
        if reset { app.launchEnvironment["UITEST_RESET_STATE"] = "1" }
        if fixture { app.launchEnvironment["UITEST_REPOSITORY_FIXTURE"] = "1" }
        app.launch()
        return app
    }
}
