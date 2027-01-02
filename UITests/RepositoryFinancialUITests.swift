import XCTest

@MainActor
final class RepositoryFinancialUITests: RepositoryUITestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testFinancialPagingStatusEditRestartAndOriginalIsolation() {
        let app = launch(reset: true)
        openLauncher(app)
        app.buttons["repository-workspace-create"].tap()
        openFinance(app)
        assertAmount(app, "income", "5.00")
        assertAmount(app, "expense", "0.60")
        assertAmount(app, "balance", "4.40")
        app.buttons["repository-page-next"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页"].waitForExistence(timeout: 5))
        assertAmount(app, "income", "5.00")
        XCTAssertFalse(app.buttons["repository-page-next"].isEnabled)
        app.buttons["repository-page-previous"].tap()
        openNewestRecord(app)
        let status = app.buttons["repository-finance-status"]
        revealEditorField(status, in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.isHittable)
        status.tap()
        app.buttons["草稿"].tap()
        saveRecord(app)
        assertAmount(app, "expense", "0.40")
        assertAmount(app, "balance", "4.60")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "candidate-finance-after-status-save"
        image.lifetime = .keepAlways
        add(image)
        app.terminate()
        _ = launch(reset: false, app: app)
        openLauncher(app)
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "repository-workspace-open-")).firstMatch
        XCTAssertTrue(existing.waitForExistence(timeout: 8))
        existing.tap()
        openFinance(app)
        assertAmount(app, "expense", "0.40")
        navigateBack(from: "副本财务记录", in: app)
        navigateBack(from: "副本施工日志", in: app)
        XCTAssertTrue(app.buttons["repository-workspace-close"].waitForExistence(timeout: 5))
        app.buttons["repository-workspace-close"].tap()
        app.buttons["repository-workspace-create"].tap()
        openFinance(app)
        assertAmount(app, "expense", "0.60")
    }

    func testCreateValidAmountSearchAndDirectionFilter() {
        let app = launch(reset: true)
        openLauncher(app)
        app.buttons["repository-workspace-create"].tap()
        openFinance(app)
        app.buttons["repository-finance-create"].tap()
        let amount = app.textFields["repository-finance-amount"]
        revealEditorField(amount, in: app)
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-editor-save"].isEnabled)
        amount.tap()
        waitForStableControl(amount, in: app, forInput: true)
        amount.typeText("0")
        XCTAssertTrue(app.staticTexts["repository-finance-amount-error"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["repository-editor-save"].isEnabled)
        amount.typeText(XCUIKeyboardKey.delete.rawValue + "12.34")
        let counterparty = app.textFields["repository-finance-counterparty"]
        dismissNumberPad(app)
        revealEditorField(counterparty, in: app)
        focus(counterparty, app: app)
        waitForStableControl(counterparty, in: app, forInput: true)
        counterparty.typeText("独立财务新增")
        XCTAssertEqual(counterparty.value as? String, "独立财务新增")
        // A compact sheet may collapse its toolbar after scrolling past the keyboard.
        let save = app.buttons["repository-editor-save"]
        if !save.exists {
            counterparty.typeText("\n")
            if !save.waitForExistence(timeout: 2) {
                app.collectionViews.containing(.textField, identifier: "repository-finance-counterparty").firstMatch.swipeDown()
            }
        }
        saveRecord(app)
        assertAmount(app, "expense", "12.94")
        app.segmentedControls["repository-finance-direction-filter"].buttons["收入"].tap()
        assertAmount(app, "income", "5.00")
        assertAmount(app, "expense", "0.00")
        app.segmentedControls["repository-finance-direction-filter"].buttons["全部收支"].tap()
        let search = openSearch(in: app)
        search.typeText("独立财务新增")
        assertAmount(app, "expense", "12.34")
        XCTAssertTrue(app.staticTexts["共 1 条，正式记录 1 条"].exists)
        search.typeText("\n")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["独立财务新增"].waitForExistence(timeout: 5))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "candidate-finance-filtered-summary"
        image.lifetime = .keepAlways
        add(image)
    }

    private func openSearch(in app: XCUIApplication) -> XCUIElement {
        let search = app.searchFields.firstMatch
        let showSearch = app.buttons["搜索"].firstMatch
        if !search.exists && showSearch.exists && showSearch.isHittable {
            showSearch.tap()
        } else {
            app.swipeDown()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        waitForStableControl(search, in: app)
        search.tap()
        return search
    }

    private func navigateBack(from title: String, in app: XCUIApplication) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        // In compact Duo layouts the system puts Back and Search on a side toolbar.
        let inline = bar.buttons["BackButton"]
        let back = inline.exists ? inline : app.buttons.matching(identifier: "BackButton").firstMatch
        waitForStableControl(back, in: app)
        back.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 8))
    }

    private func openNewestRecord(_ app: XCUIApplication) {
        let page = app.staticTexts["repository-page-number"]
        XCTAssertTrue(page.wait(for: \.label, toEqual: "第 1 页", timeout: 5))
        let title = app.staticTexts["财务流水 052"]
        // At accessibility sizes AX can report the title as hittable behind the fixed page controls.
        for _ in 0..<8 {
            if title.exists, title.isHittable, title.frame.maxY < page.frame.minY {
                title.tap()
                return
            }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)))
        }
        XCTFail("The first financial record is not visible above the page controls")
    }

    private func revealEditorField(_ field: XCUIElement, in app: XCUIApplication) {
        // Only a few fields may be loaded in a large-type iPad sheet. Scroll the
        // sheet itself, keeping the gesture and the target above the keyboard.
        let identifiers = ["repository-finance-direction", "repository-finance-amount",
                           "repository-finance-status", "repository-finance-counterparty"]
        let form = app.collectionViews.containing(NSPredicate(format: "identifier IN %@", identifiers)).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            let bounds = form.frame
            let top = app.navigationBars["财务记录"].frame.maxY
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.exists ? min(bounds.maxY, keyboard.frame.minY) : bounds.maxY
            let height = bottom - top
            guard height > 40 else { return XCTFail("Financial editor has no visible input area") }
            if let frame = try? field.snapshot().frame, !frame.isEmpty, frame.minY >= top, frame.maxY <= bottom {
                waitForStableControl(field, in: app)
                return
            }
            let start = form.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: bounds.width / 2, dy: top - bounds.minY + height * 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(180, height * 0.35))))
        }
        XCTFail("Financial editor field is not fully visible: \(field)")
    }

    private func saveRecord(_ app: XCUIApplication) {
        let save = app.buttons["repository-editor-save"]
        tapEditorAction(save, in: app)
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    }

    private func assertAmount(_ app: XCUIApplication, _ field: String, _ value: String) {
        let label = app.staticTexts["repository-finance-summary-\(field)"]
        let title = ["income": "正式收入", "expense": "正式支出", "balance": "收支差额"][field]!
        let predicate = NSPredicate(format: "exists == true AND label == %@", title + "、" + value)
        expectation(for: predicate, evaluatedWith: label)
        waitForExpectations(timeout: 10)
    }

    private func launch(reset: Bool, app: XCUIApplication = XCUIApplication()) -> XCUIApplication {
        app.launchArguments = ["-uitest-skip-onboarding", "-languageCode", "zh-Hans", "-AppleLanguages", "(zh-Hans)"]
        configureRepositoryLaunch(app)
        if reset { app.launchEnvironment.merge(["UITEST_RESET_STATE": "1", "UITEST_REPOSITORY_FIXTURE": "1", "UITEST_REPOSITORY_FINANCE_FIXTURE": "1"]) { _, new in new } }
        app.launch()
        return app
    }

    private func openFinance(_ app: XCUIApplication) {
        let project = app.staticTexts["分页工程 052"]
        XCTAssertTrue(project.waitForExistence(timeout: 30))
        project.tap()
        let entry = app.buttons["repository-finance-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(app.buttons["repository-finance-create"].waitForExistence(timeout: 8))
    }
}
