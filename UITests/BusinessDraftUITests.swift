import XCTest
import UIKit

extension SitekeeperUITests {
    func testPhoneResumesDailyDraftFromProjectAfterRestart() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let project = "Resume Draft Project"
        let text = "Unfinished daily report from this project."
        var app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: project)
        XCTAssertFalse(app.buttons["project-resume-daily-draft"].exists)
        openDailyLogDraftFromDashboard(app, projectName: project)
        let field = businessDraftField(app, identifier: "daily-log-compose-content")
        focusDailyLogContent(field, in: app)
        field.typeText(text)
        assertBusinessDraftValue(field, equals: text)
        cancelBusinessDraftForm(app, title: "写日志", field: field)
        app.terminate()
        app = launchApp()
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts[project].firstMatch.waitForExistence(timeout: 10))
        let resume = app.buttons["project-resume-daily-draft"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        let restored = businessDraftField(app, identifier: "daily-log-compose-content")
        assertBusinessDraftValue(restored, equals: text)
        discardBusinessDraft(app, identifier: "daily-log-discard-draft", field: restored)
        XCTAssertTrue(resume.waitForNonExistence(timeout: 5))
    }

    func testDailyLogDraftKeepsTextAndKeyboardAcrossRotation() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let name = "Rotating Draft Project"
        var text = "Unsaved rotating inspection"
        var app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: name)
        openDailyLogDraftFromDashboard(app, projectName: name)
        let content = businessDraftField(app, identifier: "daily-log-compose-content")
        focusDailyLogContent(content, in: app)
        content.typeText(text)
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            rotateAndVerifySupportedSceneGeometry(app, to: orientation)
            assertBusinessDraftValue(content, equals: text)
            XCTAssertTrue(app.keyboards.firstMatch.exists)
            content.tap()
            content.typeText(" retained")
            text += " retained"
            assertBusinessDraftValue(content, equals: text)
            attachScreenshot(app, named: "Daily log draft retained after device orientation change")
        }
        assertBusinessDraftValue(content, equals: text)
        cancelBusinessDraftForm(app, title: "写日志", field: content)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.terminate()
        app = launchApp()
        openDailyLogDraftFromDashboard(app, projectName: name)
        assertBusinessDraftValue(businessDraftField(app, identifier: "daily-log-compose-content"), equals: text)
    }

    func testUnfinishedDailyLogDraftSurvivesRestartCancelAndExplicitDiscard() {
        let projectName = "Daily Draft Recovery Project"
        let contentText = "Draft inspection still unfinished; retain this exact text."
        var app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: projectName)
        openDailyLogDraftFromDashboard(app, projectName: projectName)
        let content = businessDraftField(app, identifier: "daily-log-compose-content")
        XCTAssertFalse(app.buttons["daily-log-discard-draft"].exists)
        XCTAssertTrue(app.buttons["dictate-log-content"].exists)
        focusDailyLogContent(content, in: app)
        content.typeText(contentText)
        assertBusinessDraftValue(content, equals: contentText)
        attachScreenshot(app, named: "Unfinished daily log before forced termination")

        // No Save or Cancel: only the automatic draft writer can recover this form.
        app.terminate()
        app = launchApp()
        openDailyLogDraftFromDashboard(app, projectName: projectName)
        let recovered = businessDraftField(app, identifier: "daily-log-compose-content")
        assertBusinessDraftValue(recovered, equals: contentText)
        attachScreenshot(app, named: "Daily log draft recovered after restart")

        cancelBusinessDraftForm(app, title: "写日志", field: recovered)
        app.terminate()
        app = launchApp()
        openDailyLogDraftFromDashboard(app, projectName: projectName)
        let retained = businessDraftField(app, identifier: "daily-log-compose-content")
        assertBusinessDraftValue(retained, equals: contentText)

        discardBusinessDraft(app, identifier: "daily-log-discard-draft", field: retained)
        app.terminate()
        app = launchApp()
        openDailyLogDraftFromDashboard(app, projectName: projectName)
        assertBusinessDraftEmpty(businessDraftField(app, identifier: "daily-log-compose-content"))
        attachScreenshot(app, named: "Daily log form blank after explicit draft discard")
    }

    func testDailyLogWeatherStartsUnselectedAndManualWeatherSurvivesRestart() {
        let name = "Weather Observation Project"
        var app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: name)
        openDailyLogDraftFromDashboard(app, projectName: name)
        let picker = button(app, identifier: "daily-log-weather-picker", scrollingAttempts: 10)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, "待填写")
        picker.tap()
        app.buttons["大雨"].tap()
        XCTAssertEqual(picker.value as? String, "大雨")
        app.terminate()
        app = launchApp()
        openDailyLogDraftFromDashboard(app, projectName: name)
        let restoredPicker = button(app, identifier: "daily-log-weather-picker", scrollingAttempts: 10)
        XCTAssertEqual(restoredPicker.value as? String, "大雨")
        attachScreenshot(app, named: "Actual site weather restored from draft")
    }

    func testFinancialDraftRestoresRawAmountAndNoteThenCommitsExactlyOnce() {
        let projectName = "Financial Draft Recovery Project"
        let noteText = "Draft finance once-only ledger evidence"
        var app = launchApp(resetState: true, disableAnimations: true)
        createBusinessDraftTestProject(app, named: projectName)
        openFinancialDraftFromDashboard(app, projectName: projectName)
        enterFinancialDraft(app, noteText: noteText)

        // Relaunch without resetting or manually saving the business record.
        app.terminate()
        app = launchApp()
        openFinancialDraftFromDashboard(app, projectName: projectName)
        let recoveredAmount = businessDraftField(app, identifier: "finance-draft-amount")
        assertBusinessDraftValue(recoveredAmount, equals: "12.")
        let recoveredNote = businessDraftField(app, identifier: "finance-draft-note")
        assertBusinessDraftValue(recoveredNote, equals: noteText)
        attachScreenshot(app, named: "Exact financial draft values recovered after restart")

        let amountToFinish = businessDraftField(app, identifier: "finance-draft-amount", searchingUp: true)
        assertBusinessDraftValue(amountToFinish, equals: "12.")
        focusFinancialAmount(amountToFinish, in: app)
        amountToFinish.typeText("34")
        assertBusinessDraftValue(amountToFinish, equals: "12.34")
        dismissFloatingKeyboardPreview(app)
        let keyboardDone = app.buttons["keyboard-done"]
        if keyboardDone.exists, keyboardDone.isHittable { keyboardDone.tap() }
        let save = app.buttons["business-form-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        waitForStableControl(save, in: app)
        // A rapid repeated confirmation must not append a second ledger record.
        save.doubleTap()
        XCTAssertTrue(amountToFinish.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["项目记账"].waitForNonExistence(timeout: 10))
        assertSingleFinancialDraftLedgerRecord(app, note: noteText)

        app.terminate()
        app = launchApp()
        openFinancialDraftFromDashboard(app, projectName: projectName)
        let freshAmount = businessDraftField(app, identifier: "finance-draft-amount")
        assertBusinessDraftEmpty(freshAmount)
        assertBusinessDraftEmpty(businessDraftField(app, identifier: "finance-draft-note"))
        XCTAssertFalse(app.buttons["business-form-save"].isEnabled)
        attachScreenshot(app, named: "New financial form blank after successful draft commit")
        cancelBusinessDraftForm(app, title: "项目记账", field: freshAmount)
        assertSingleFinancialDraftLedgerRecord(app, note: noteText)
    }

    // Opt-in native Device Hub fold/unfold run; never substitute rotation or a trait override.
    func testDuoDailyLogKeepsUnsavedTextAndKeyboardAcrossFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true)
        createBusinessDraftTestProject(app, named: "Duo State Project")
        openDailyLogDraftFromDashboard(app, projectName: "Duo State Project")
        let content = businessDraftField(app, identifier: "daily-log-compose-content")
        content.tap()
        content.typeText("Duo unsaved inspection")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let foldedWidth = app.frame.width
        try waitForDuoResize(content, app: app, stage: "editor-expand")
        XCTAssertTrue(app.navigationBars["写日志"].exists)
        assertBusinessDraftValue(content, equals: "Duo unsaved inspection")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(content, in: app, forInput: true)
        app.typeText(" retained")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        try waitForDuoResize(content, app: app, stage: "editor-fold", returningToWidth: foldedWidth)
        XCTAssertTrue(app.navigationBars["写日志"].exists)
        assertBusinessDraftValue(content, equals: "Duo unsaved inspection retained")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(content, in: app, forInput: true)
        app.typeText(" twice")
        let done = app.buttons["keyboard-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        assertBusinessDraftValue(content, equals: "Duo unsaved inspection retained twice")
        attachScreenshot(app, named: "Duo folded editor retained text and dismissed keyboard")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-uitest-reset-state" }
        app.launchEnvironment.removeValue(forKey: "UITEST_RESET_STATE")
        app.launch()
        openDailyLogDraftFromDashboard(app, projectName: "Duo State Project")
        assertBusinessDraftValue(businessDraftField(app, identifier: "daily-log-compose-content"),
                                equals: "Duo unsaved inspection retained twice")
    }

    func createBusinessDraftTestProject(_ app: XCUIApplication, named projectName: String) {
        let create = app.buttons["project-create-open"]
        if !create.exists || !create.isHittable { tapPrimaryModule(app, name: "项目") }
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.tap()
        let name = app.textFields["project-create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        waitForStableControl(name, in: app, forInput: true)
        name.typeText(projectName)
        XCTAssertEqual(name.value as? String, projectName)
        tapEditorAction(app.buttons["project-create-submit"], in: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts[projectName].firstMatch.waitForExistence(timeout: 8))
    }

    func selectCreatedProjectWithBackupTip(_ app: XCUIApplication, named projectName: String) {
        // Identify the project list by its selectable rows.
        let projects = app.collectionViews.containing(.button, identifier: "project-list-row").firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertEqual(projects.buttons.matching(identifier: "project-list-row").count, 1)
        let setup = app.buttons["project-backup-setup"]
        if !setup.exists || !setup.isHittable { projects.swipeUp() }
        revealFormControl(setup, in: projects, app: app, title: "项目")
        XCTAssertTrue(setup.isHittable)
        XCTAssertGreaterThanOrEqual(setup.frame.height, 44)
        attachInterfaceSnapshot(app, named: "Project backup tip after creation")

        let project = app.staticTexts[projectName].firstMatch
        revealFormControl(project, in: projects, app: app, title: "项目", searchingUp: true)
        XCTAssertTrue(project.isHittable)
        if setup.exists { XCTAssertFalse(setup.frame.intersects(project.frame)) }
        let row = projects.buttons["project-list-row"].firstMatch
        XCTAssertTrue(row.isHittable)
        let title = app.staticTexts["iCloud 自动备份"].firstMatch
        if title.exists { XCTAssertLessThanOrEqual(row.frame.maxY, title.frame.minY) }
        attachInterfaceSnapshot(app, named: "Project name clear of backup tip")
        project.tap()
    }

    private func openBusinessDraftDashboard(_ app: XCUIApplication, projectName: String) {
        // Wait for actual persisted project loading before choosing the project-scoped draft.
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts[projectName].firstMatch.waitForExistence(timeout: 10))
        tapPrimaryModule(app, name: "工作台")
        let dashboard = app.buttons["primary-module-dashboard"]
        if UIDevice.current.userInterfaceIdiom == .phone, dashboard.exists {
            XCTAssertTrue(dashboard.wait(for: \.isSelected, toEqual: true, timeout: 8),
                          "The compact navigation did not switch back to the dashboard")
        } else if UIDevice.current.userInterfaceIdiom == .phone {
            // Accessibility sizes replace the tab buttons with a menu whose
            // value is the title of the selected module.
            let menu = app.buttons["primary-module-menu"]
            let selected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND value == %@", "工作台"),
                object: menu
            )
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 8), .completed,
                           "The navigation menu did not switch back to the dashboard")
        }
    }

    private func openDailyLogDraftFromDashboard(_ app: XCUIApplication, projectName: String) {
        openBusinessDraftDashboard(app, projectName: projectName)
        let writeLog = button(app, identifier: "写日志", scrollingAttempts: 8)
        XCTAssertTrue(writeLog.isHittable)
        writeLog.tap()
        // Opening the form must not scroll past its weather/date controls.
        XCTAssertTrue(app.navigationBars["写日志"].waitForExistence(timeout: 5))
    }

    private func openFinancialDraftFromDashboard(_ app: XCUIApplication, projectName: String) {
        openBusinessDraftDashboard(app, projectName: projectName)
        let bookkeeping = button(app, identifier: "记账", scrollingAttempts: 8)
        XCTAssertTrue(bookkeeping.isHittable)
        bookkeeping.tap()
        XCTAssertTrue(app.navigationBars["项目记账"].waitForExistence(timeout: 5))
    }

    func focusDailyLogContent(_ content: XCUIElement, in app: XCUIApplication) {
        let bar = app.navigationBars["写日志"]
        let form = app.collectionViews.containing(.textField, identifier: "daily-log-compose-content").firstMatch
        // A few visible points below the navigation bar can satisfy isHittable
        // while the center of the editor is still covered by the bar.
        for _ in 0..<3 {
            if content.frame.minY >= bar.frame.maxY { break }
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            let offset = bar.frame.maxY - content.frame.minY + 100
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)),
                        withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertGreaterThanOrEqual(content.frame.minY, bar.frame.maxY)
        content.tap()
        let focused = NSPredicate { _, _ in
            content.debugDescription.split(separator: "\n").first?.contains("Keyboard Focused") == true
        }
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: content)], timeout: 5) != .completed {
            content.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    }

    private func businessDraftField(
        _ app: XCUIApplication, identifier: String, searchingUp: Bool = false
    ) -> XCUIElement {
        let field = app.textFields[identifier].firstMatch
        let title = identifier.hasPrefix("finance-") ? "项目记账" : "写日志"
        let form = sheetForm(app, title: title)
        revealFormControl(field, in: form, app: app, title: title, searchingUp: searchingUp,
                          dragInMargin: identifier == "daily-log-compose-content")
        XCTAssertTrue(field.exists)
        XCTAssertTrue(field.isHittable)
        return field
    }

    private func focusFinancialAmount(_ amount: XCUIElement, in app: XCUIApplication) {
        amount.tap()
        // iPad can present a decimal keypad as a popover with no docked keyboard.
        let keypad = app.popovers.keys["1"]
        if UIDevice.current.userInterfaceIdiom == .pad, keypad.waitForExistence(timeout: 3) {
            waitForStableControl(keypad, in: app)
            XCTAssertTrue(app.buttons["keyboard-done"].exists)
        } else {
            waitForStableControl(amount, in: app, forInput: true)
        }
    }

    private func enterFinancialDraft(_ app: XCUIApplication, noteText: String) {
        let amount = businessDraftField(app, identifier: "finance-draft-amount")
        focusFinancialAmount(amount, in: app)
        amount.typeText("12.")
        assertBusinessDraftValue(amount, equals: "12.")
        dismissFloatingKeyboardPreview(app)
        let done = app.buttons["keyboard-done"].firstMatch
        if done.exists && done.isHittable {
            done.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
        let note = businessDraftField(app, identifier: "finance-draft-note")
        note.tap()
        waitForStableControl(note, in: app, forInput: true)
        note.typeText(noteText)
        assertBusinessDraftValue(note, equals: noteText)
        dismissKeyboardUsingToolbar(app)
        // At large sizes the note and amount occupy separate screens in the lazy Form.
        let original = businessDraftField(app, identifier: "finance-draft-amount", searchingUp: true)
        assertBusinessDraftValue(original, equals: "12.")
        attachScreenshot(app, named: "Raw unfinished financial amount before forced termination")
    }

    private func assertBusinessDraftValue(_ field: XCUIElement, equals value: String, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, line: line)
        XCTAssertEqual(field.value as? String, value, line: line)
    }

    private func assertBusinessDraftEmpty(_ field: XCUIElement, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let value = field.value as? String ?? ""
            return value.isEmpty || value == field.placeholderValue
        }, object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, line: line)
    }

    private func cancelBusinessDraftForm(_ app: XCUIApplication, title: String, field: XCUIElement) {
        let cancel = app.navigationBars[title].buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        tapEditorAction(cancel, in: app)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 5))
    }

    private func discardBusinessDraft(_ app: XCUIApplication, identifier: String, field: XCUIElement) {
        let discard = app.buttons[identifier]
        revealFormControl(discard, in: sheetForm(app, title: "写日志"), app: app, title: "写日志",
                          searchingUp: true, dragInMargin: true)
        XCTAssertTrue(discard.isHittable)
        discard.tap()
        // Exclude the form's trigger, which has the same visible destructive title.
        let confirmation = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "丢弃草稿", identifier
        )).firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["写日志"].waitForNonExistence(timeout: 5))
    }

    private func assertSingleFinancialDraftLedgerRecord(_ app: XCUIApplication, note: String) {
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", note))
        XCTAssertTrue(waitForElementByScrollingDown(rows.firstMatch, in: app, attempts: 18))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("12.34"))
        attachScreenshot(app, named: "Exactly one persisted financial ledger record")
    }
}
