import XCTest
import UIKit

extension SitekeeperUITests {
    func testFocusChoiceOpensQuoteWithoutLosingCommonActions() {
        let app = launchApp(skipOnboarding: false, resetState: true)
        let focus = app.buttons["dashboard-focus-picker"]
        XCTAssertTrue(focus.waitForExistence(timeout: 10))
        focus.tap()
        app.buttons["材料与报价"].firstMatch.tap()
        app.buttons["onboarding-skip"].tap()
        let quote = element(app, identifier: "预结算信息")
        XCTAssertTrue(quote.isHittable)
        quote.tap()
        XCTAssertTrue(app.navigationBars["预结算信息"].waitForExistence(timeout: 6))
        app.terminate()
        let relaunched = launchApp()
        XCTAssertTrue(element(relaunched, identifier: "预结算信息").isHittable)
        XCTAssertTrue(element(relaunched, identifier: "记账").isHittable)
    }

    func testPhoneFavoritesRevealRemainingActionsAndPersistOrder() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = launchApp(resetState: true)
        let more = button(app, identifier: "dashboard-actions-more", scrollingAttempts: 5)
        more.tap()
        XCTAssertTrue(app.buttons["扫票据"].waitForExistence(timeout: 6))
        more.tap()
        app.buttons["dashboard-actions-custom"].tap()
        let slot = app.buttons.matching(NSPredicate(format: "label CONTAINS '第 1 项'")).firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 5))
        slot.tap()
        app.buttons["扫票据"].firstMatch.tap()
        XCTAssertTrue(app.buttons["扫票据"].waitForExistence(timeout: 5))
        app.terminate()
        let relaunched = launchApp()
        XCTAssertTrue(relaunched.buttons["扫票据"].waitForExistence(timeout: 8))
        XCTAssertFalse(relaunched.buttons["写日志"].exists)
    }

    func returnFromPreview(_ bar: XCUIElement, in app: XCUIApplication) {
        // Duo can move Back out of the navigation bar into the side toolbar.
        // The sheet and the project beneath it can both expose a BackButton.
        let candidates = app.buttons.matching(identifier: "BackButton")
        let visible = candidates.allElementsBoundByIndex.last { $0.isHittable }
        guard let back = visible else {
            attachInterfaceSnapshot(app, named: "Preview back control")
            XCTFail("Preview has no accessible back button")
            return
        }
        waitForStableControl(back, in: app)
        back.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 6))
    }

    func testSimplifiedSampleShowsLocalReports() {
        checkSampleLanguage("zh-Hans", title: "首次设置", quote: "报价单", statement: "客户精简对账单")
    }

    func testEnglishSampleShowsLocalReports() {
        checkSampleLanguage("en", title: "Initial Setup", quote: "Quotation", statement: "Customer payment statement")
    }

    func testTraditionalSampleShowsLocalReports() {
        checkSampleLanguage("zh-Hant", title: "首次設定", quote: "報價單", statement: "客戶精簡對帳單")
    }

    // A fling at the largest accessibility sizes can skip the entire payment row.
    private func sampleAction(_ app: XCUIApplication, _ identifier: String, backwards: Bool = false) -> XCUIElement {
        let action = app.buttons[identifier]
        let list = app.collectionViews["sample-project-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        for _ in 0..<8 {
            if action.exists && action.isHittable {
                let frame = action.frame
                if list.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) { return action }
            }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: backwards ? 0.34 : 0.74))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: backwards ? 0.74 : 0.34))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(action.isHittable, identifier)
        return action
    }

    private func checkSampleLanguage(_ language: String, title: String, quote: String, statement: String) {
        let app = launchApp(skipOnboarding: false, resetState: true, dynamicTypeSize: "large", languageCode: language)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
        let welcome = language == "en" ? "Welcome to Sitekeeper"
            : (language == "zh-Hant" ? "歡迎使用 工地掌櫃" : "欢迎使用 工地掌柜")
        XCTAssertTrue(app.staticTexts[welcome].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Growth-Start-\(language)")
        app.buttons["onboarding-sample-open"].tap()
        let collect = sampleAction(app, "sample-payment")
        XCTAssertTrue(collect.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Ledger-\(language)")
        let before = collect.label
        collect.tap()
        XCTAssertNotEqual(before, collect.label)
        attachScreenshot(app, named: "Growth-Received-\(language)")
        sampleAction(app, "sample-statement").tap()
        let payment = app.navigationBars[statement]
        XCTAssertTrue(payment.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Statement-\(language)")
        returnFromPreview(payment, in: app)
        sampleAction(app, "sample-quote").tap()
        XCTAssertTrue(app.navigationBars[quote].waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Quote-\(language)")
        returnFromPreview(app.navigationBars[quote], in: app)
        sampleAction(app, "sample-report", backwards: true).tap()
        let reportTitle = language == "en" ? "Daily Construction Report" : (language == "zh-Hant" ? "施工日報" : "施工日报")
        let report = app.navigationBars[reportTitle]
        XCTAssertTrue(report.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Log-\(language)")
        returnFromPreview(report, in: app)
        sampleAction(app, "sample-drawing").tap()
        let lights = app.switches["sample-lights"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 8))
        XCTAssertTrue(lights.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        attachScreenshot(app, named: "Growth-CAD-\(language)")
    }

    func testSampleStartsWithAnEmptyRealProject() {
        let app = launchApp(skipOnboarding: false, resetState: true)
        let open = app.buttons["onboarding-sample-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let create = app.buttons["sample-create-project"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.tap()
        let name = app.textFields["project-create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertFalse((name.value as? String ?? "").contains("青禾"))
        XCTAssertFalse(app.buttons["sample-payment"].exists)
    }

    func testTryPaymentPreviewAndUndoInSample() {
        let app = launchApp(skipOnboarding: false, resetState: true, dynamicTypeSize: "accessibility5")
        let open = app.buttons["onboarding-sample-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        attachScreenshot(app, named: "Growth-Start")
        open.tap()
        let collect = sampleAction(app, "sample-payment")
        XCTAssertTrue(collect.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Ledger")
        collect.tap()
        XCTAssertTrue(collect.wait(for: \.label, toEqual: "撤销这笔示例收款", timeout: 5))
        attachScreenshot(app, named: "Growth-Received")
        sampleAction(app, "sample-statement").tap()
        let statement = app.navigationBars["客户精简对账单"]
        XCTAssertTrue(statement.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Statement")
        returnFromPreview(statement, in: app)
        sampleAction(app, "sample-payment", backwards: true).tap()
        XCTAssertTrue(collect.wait(for: \.label, toEqual: "试记一笔收款 10,000", timeout: 5))
        sampleAction(app, "sample-quote").tap()
        XCTAssertTrue(app.navigationBars["报价单"].waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Growth-Quote")
    }

    func testSamplePreviewShowsReportAndInteractiveCADWithoutCreatingProjects() {
        var app = launchApp(skipOnboarding: false, resetState: true)
        let start = app.buttons["onboarding-sample-open"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let sampleName = "示例 · 青禾办公区改造"
        XCTAssertTrue(app.staticTexts[sampleName].waitForExistence(timeout: 8))
        sampleAction(app, "sample-report").tap()
        let report = app.navigationBars["施工日报"]
        XCTAssertTrue(report.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Synthetic field report preview")
        returnFromPreview(report, in: app)
        sampleAction(app, "sample-drawing").tap()
        let plan = app.navigationBars["照明平面图"]
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        let lights = app.switches["sample-lights"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 8))
        XCTAssertTrue(lights.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertEqual(lights.value as? String, "1")
        attachScreenshot(app, named: "Synthetic lighting plan")
        XCTAssertTrue(lights.isHittable)
        lights.tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: lights)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed)
        XCTAssertEqual(lights.value as? String, "0")
        attachScreenshot(app, named: "Synthetic plan without lighting")
        app.buttons["sample-fit"].tap()
        returnFromPreview(plan, in: app)
        let clear = app.buttons["onboarding-sample-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(start.wait(for: \.isHittable, toEqual: true, timeout: 6))
        app.terminate()
        app = launchApp(skipOnboarding: false)
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 8))
        app.buttons["onboarding-skip"].tap()
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.buttons["project-create-open"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts[sampleName].exists)
        XCTAssertFalse(app.buttons["project-backup-setup"].exists)
    }

    func testCalculatorLiveInvalidationRemembersVoltageButNotPower() {
        var app = launchApp(resetState: true)
        func openCurrentTool() {
            tapPrimaryModule(app, name: "工具箱")
            element(app, identifier: "计算工具", scrollingAttempts: 8).tap()
            app.buttons["电气"].tap()
            app.staticTexts["电流计算"].firstMatch.tap()
            XCTAssertTrue(app.textFields["例如 10"].waitForExistence(timeout: 8))
        }
        openCurrentTool()
        let power = app.textFields["例如 10"]
        power.tap()
        waitForStableControl(power, in: app, forInput: true)
        app.typeText("1")
        let live = app.buttons["calculator-live-preview"]
        XCTAssertTrue(live.waitForExistence(timeout: 5))
        let first = live.label
        app.typeText("2")
        dismissFloatingKeyboardPreview(app)
        XCTAssertTrue(live.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertNotEqual(first, live.label)
        app.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(live.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["calculator-save-history"].exists)
        app.typeText("12")
        dismissKeyboardUsingToolbar(app)
        let voltage = app.textFields["220"]
        voltage.doubleTap()
        waitForStableControl(voltage, in: app, forInput: true)
        app.typeText("380")
        dismissKeyboardUsingToolbar(app)
        XCTAssertEqual(voltage.value as? String, "380")
        app.terminate()
        app = launchApp()
        openCurrentTool()
        XCTAssertEqual(app.textFields["例如 10"].value as? String, "例如 10")
        XCTAssertEqual(app.textFields["220"].value as? String, "380")
        let reopenedPower = app.textFields["例如 10"]
        reopenedPower.tap()
        waitForStableControl(reopenedPower, in: app, forInput: true)
        app.typeText("18")
        dismissKeyboardUsingToolbar(app)
        app.buttons["calculator-reset-parameters"].tap()
        XCTAssertEqual(app.textFields["220"].value as? String, "220")
        XCTAssertEqual(app.textFields["例如 10"].value as? String, "18")
    }

    func testPhoneTabReturnsToFilteredToolCatalogAndProjectRoot() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = launchApp(resetState: true)
        tapPrimaryModule(app, name: "工具箱")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("dizhuan")
        let result = app.buttons["tool-search-calc-地砖排料"]
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        result.tap()
        XCTAssertTrue(app.navigationBars["地砖排料"].waitForExistence(timeout: 6))
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(search.value as? String, "dizhuan")
        tapPrimaryModule(app, name: "项目")
        let project = "Field Entry"
        createBusinessDraftTestProject(app, named: project)
        XCTAssertTrue(app.buttons["project-backup-setup"].waitForExistence(timeout: 6))
        app.staticTexts[project].firstMatch.tap()
        let add = app.buttons["project-detail-add-menu"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.buttons["project-create-open"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(add.waitForNonExistence(timeout: 6))
    }

    func testPhoneCurrentProjectSelectionQuickEntryAndDashboardReturn() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: "House A")
        createBusinessDraftTestProject(app, named: "House B")
        tapPrimaryModule(app, name: "工作台")
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dashboard-select-'"))
        let chip = chips.firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        let selected = chip.label.contains("House A") ? "House A" : "House B"
        let id = chip.identifier.replacingOccurrences(of: "dashboard-select-", with: "")
        chip.tap()
        XCTAssertTrue(chip.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["project-detail-add-menu"].exists)
        tapPrimaryModule(app, name: "随手记")
        let project = app.buttons["quick-note-project-selector"]
        XCTAssertTrue(project.waitForExistence(timeout: 8))
        XCTAssertEqual(project.value as? String, selected)
        tapPrimaryModule(app, name: "工作台")
        button(app, identifier: "dashboard-detail-" + id, scrollingAttempts: 8).tap()
        let menu = app.buttons["project-detail-add-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        verifyRetainedMaterialDraft(app, menu: menu)
        menu.tap()
        app.buttons["新增人工记录"].tap()
        XCTAssertTrue(app.buttons["工天"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["工天"].isSelected)
        XCTAssertFalse(app.buttons["business-form-save"].isEnabled)
        app.buttons["工时"].tap()
        XCTAssertTrue(app.buttons["工时"].isSelected)
        app.navigationBars["记人工"].buttons["取消"].tap()
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(menu.waitForNonExistence(timeout: 6))
        XCTAssertTrue(chip.waitForExistence(timeout: 6))
        let first = app.buttons["dashboard-privacy-mask-toggle"]
        XCTAssertTrue(first.exists)
        app.swipeUp()
        app.swipeUp()
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    private func verifyRetainedMaterialDraft(_ app: XCUIApplication, menu: XCUIElement) {
        menu.tap()
        app.buttons["新增材料"].tap()
        let name = app.textFields["quick-entry-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["business-form-save"].isEnabled)
        name.tap()
        name.typeText("Cable Test")
        app.navigationBars["添加材料"].buttons["取消"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["新增材料"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertEqual(name.value as? String, "Cable Test")
        app.navigationBars["添加材料"].buttons["取消"].tap()
    }
}
