import XCTest
import UIKit

extension SitekeeperUITests {
    func testAttendanceRequiresConfirmationAndEditsFractionalDays() {
        let app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: "Attendance Site")
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "人工记录", scrollingAttempts: 10).tap()
        button(app, identifier: "labor-attendance-matrix-button").tap()
        let team = app.textFields["labor-attendance-team"]
        XCTAssertTrue(team.waitForExistence(timeout: 8))
        team.tap()
        team.typeText("Crew\n")
        let cell = app.buttons["labor-attendance-Crew-1"]
        XCTAssertTrue(cell.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertGreaterThanOrEqual(cell.frame.height, 36)
        XCTAssertGreaterThanOrEqual(cell.frame.width, 36)
        let original = cell.label
        cell.tap()
        let preset = app.buttons["attendance-preset-0.5"]
        XCTAssertTrue(preset.waitForExistence(timeout: 6))
        preset.tap()
        app.navigationBars.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(preset.waitForNonExistence(timeout: 6))
        XCTAssertEqual(cell.label, original)
        cell.tap()
        XCTAssertTrue(preset.waitForExistence(timeout: 6))
        preset.tap()
        button(app, identifier: "labor-attendance-confirm").tap()
        XCTAssertTrue(preset.waitForNonExistence(timeout: 6))
        XCTAssertTrue(cell.label.hasSuffix("0.5 工天"))
        cell.tap()
        let records = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'attendance-record-'"))
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(records.count, 1)
        records.firstMatch.tap()
        let duration = app.textFields["labor-edit-duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 6))
        XCTAssertEqual(duration.value as? String, "0.5")
        duration.doubleTap()
        app.typeText("0.75")
        XCTAssertEqual(duration.value as? String, "0.75")
        dismissKeyboardUsingToolbar(app)
        let save = app.navigationBars["编辑人工记录"].buttons["business-form-save"]
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(duration.waitForNonExistence(timeout: 8))
        XCTAssertEqual(records.count, 1)
        app.navigationBars.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(preset.waitForNonExistence(timeout: 6))
        XCTAssertTrue(cell.label.hasSuffix("0.75 工天"))
    }
}

extension SitekeeperUITests {
    func testPhoneProjectSwipesKeepDeleteOffTheRowAndBackupTipIsOnceOnly() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        var app = launchApp(resetState: true)
        let name = "First West Site"
        createBusinessDraftTestProject(app, named: name)
        let setup = app.buttons["project-backup-setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(setup.waitForNonExistence(timeout: 5))

        let row = app.buttons["project-list-row"].firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 6))
        row.swipeLeft()
        let todo = app.buttons["待办"].firstMatch
        XCTAssertTrue(todo.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["加资料"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["删除"].exists)
        XCTAssertFalse(app.buttons["联系客户"].exists)
        attachScreenshot(app, named: "Trailing project actions")
        todo.tap()
        XCTAssertTrue(app.navigationBars["现场待办"].waitForExistence(timeout: 8))

        app.terminate()
        app = launchApp()
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 8))
        createBusinessDraftTestProject(app, named: "Second West Site")
        let first = app.buttons["project-list-row"].firstMatch
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(app.buttons["project-backup-setup"].exists)
        first.swipeRight()
        let log = app.buttons["写日志"].firstMatch
        XCTAssertTrue(log.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["记账"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["删除"].exists)
        XCTAssertFalse(app.buttons["联系客户"].exists)
        attachScreenshot(app, named: "Leading project actions")
        log.tap()
        XCTAssertTrue(app.navigationBars["写日志"].waitForExistence(timeout: 8))
        let dictate = button(app, identifier: "dictate-log-content", scrollingAttempts: 6)
        XCTAssertTrue(dictate.isHittable)
    }

    func testClientPreviewHidesInternalCountsUntilApproved() {
        let app = launchApp(resetState: true)
        let name = "Client preview project"
        createBusinessDraftTestProject(app, named: name)
        app.staticTexts[name].firstMatch.tap()
        let menu = app.buttons["project-detail-more-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let startSetup = app.buttons["project-client-mode"].firstMatch
        XCTAssertTrue(startSetup.waitForExistence(timeout: 5))
        startSetup.tap()
        let preview = app.buttons["client-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["client-start"].exists)
        preview.tap()
        let start = app.buttons["client-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        let count = app.staticTexts["整改完成 0 / 0"]
        XCTAssertFalse(count.exists)
        XCTAssertTrue(app.staticTexts[name].firstMatch.exists)
        returnFromPreview(app.navigationBars["预览展示内容"], in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let review = app.switches["显示整改完成数和总数"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        let toggle = review.switches.firstMatch
        (toggle.exists ? toggle : review).tap()
        preview.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 5))
    }

    func testPhoneProjectOverviewOpensBookkeepingAndDeliveryDirectly() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = launchApp(resetState: true)
        let name = "Shore Office"
        createBusinessDraftTestProject(app, named: name)
        app.staticTexts[name].firstMatch.tap()
        XCTAssertTrue(app.buttons["project-detail-add-menu"].waitForExistence(timeout: 8))

        func shortcut(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + "，")).firstMatch
        }
        let book = shortcut("快捷记一笔")
        XCTAssertTrue(waitForElementByScrollingDown(book, in: app, attempts: 6))
        XCTAssertTrue(shortcut("汇报对账").exists)
        XCTAssertTrue(shortcut("交付检查").exists)
        XCTAssertTrue(shortcut("写日志").exists)
        attachScreenshot(app, named: "Overview project shortcuts")
        tapProjectDetailRow(book, in: app, projectName: name, below: true)
        let sheet = app.navigationBars["项目记账"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        let importReceipt = button(app, identifier: "finance-ocr-import", scrollingAttempts: 6)
        XCTAssertTrue(importReceipt.isHittable)
        XCTAssertTrue(app.buttons["business-form-save"].exists)
        XCTAssertFalse(app.buttons["business-form-save"].isEnabled)
        sheet.buttons["取消"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
        let delivery = shortcut("交付检查")
        XCTAssertTrue(delivery.wait(for: \.isHittable, toEqual: true, timeout: 6))
        tapProjectDetailRow(delivery, in: app, projectName: name, below: false)
        XCTAssertTrue(app.navigationBars["完工交付向导"].waitForExistence(timeout: 8))
    }
}

extension SitekeeperUITests {
    func testTodayReportFromDashboardAndDailyLogsIncludesSelectedPhoto() {
        let app = launchApp(resetState: true, dynamicTypeSize: "large", workflowOptimizationFixture: true, fieldReportFixture: true)
        openWorkflowDashboard(app)
        let projectID = "60000000-0000-0000-0000-000000000001"
        let dashboard = button(app, identifier: "dashboard-today-report")
        XCTAssertTrue(dashboard.isHittable)
        XCTAssertEqual(dashboard.label, "今日日报")
        dashboard.tap()
        let choice = app.buttons["dashboard-today-report-project-" + projectID]
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(choice.label.contains("Workflow Alpha"))
        choice.tap()
        assertTodayReportForAlpha(app)
        selectReportPhotoAndPreview(app)
        returnFromPreview(app.navigationBars["日报与周报"], in: app)

        let chip = app.buttons["dashboard-select-" + projectID]
        XCTAssertTrue(chip.wait(for: \.isSelected, toEqual: true, timeout: 6))
        button(app, identifier: "写日志", scrollingAttempts: 6).tap()
        let editor = app.navigationBars["写日志"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        tapEditorAction(editor.buttons["取消"], in: app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
        let logs = app.buttons["dailylog-today-report"]
        XCTAssertTrue(logs.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(logs.label, "今日日报")
        XCTAssertEqual(logs.value as? String, "Workflow Alpha")
        logs.tap()
        assertTodayReportForAlpha(app)
    }

    private func assertTodayReportForAlpha(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["日报与周报"].waitForExistence(timeout: 8))
        let project = app.staticTexts["field-report-project"]
        XCTAssertTrue(project.wait(for: \.label, toEqual: "Workflow Alpha", timeout: 5))
        let count = app.staticTexts["field-report-photo-count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "已选 0 / 2 张", timeout: 5))
    }

    private func selectReportPhotoAndPreview(_ app: XCUIApplication) {
        let orange = app.buttons["field-report-photo-0"]
        let blue = app.buttons["field-report-photo-1"]
        XCTAssertTrue(blue.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(orange.label.contains("Orange conduit"))
        XCTAssertTrue(blue.label.contains("Blue panel"))
        let preview = app.buttons["field-report-combined"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
        blue.tap()
        XCTAssertTrue(blue.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(orange.isSelected)
        let count = app.staticTexts["field-report-photo-count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "已选 1 / 2 张", timeout: 5))
        attachScreenshot(app, named: "Daily report with blue photo selected")
        let combined = button(app, identifier: "field-report-combined")
        XCTAssertTrue(combined.isHittable && combined.isEnabled)
        XCTAssertEqual(combined.label, "预览图文合一 PDF")
        combined.tap()
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.wait(for: \.label, toEqual: "1 / 2", timeout: 10))
        XCTAssertTrue(app.buttons["app-pdf-preview-share"].isEnabled)
        app.buttons["pdf-preview-next"].tap()
        XCTAssertTrue(page.wait(for: \.label, toEqual: "2 / 2", timeout: 5))
        XCTAssertFalse(app.buttons["pdf-preview-next"].isEnabled)
        attachScreenshot(app, named: "Combined daily report photo page")
        let close = app.buttons["app-pdf-preview-close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
    }
}
