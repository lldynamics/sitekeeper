import XCTest
import UIKit

extension SitekeeperUITests {
    func testIPadOnboardingProjectComposerDoesNotReopenAfterModuleSwitch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires the iPad split navigation shell.")
        let app = launchApp(skipOnboarding: false, resetState: true)
        let onboardingCreate = app.buttons["onboarding-create-project"]
        let projectNameField = app.textFields["project-create-name"]
        let projectName = "Onboarding Navigation Project"

        XCTAssertTrue(onboardingCreate.waitForExistence(timeout: 5))
        onboardingCreate.tap()
        XCTAssertTrue(projectNameField.waitForExistence(timeout: 5))
        app.navigationBars["新建工程"].buttons["取消"].tap()
        XCTAssertTrue(projectNameField.waitForNonExistence(timeout: 5))

        // Cancelling consumes only this request; a new onboarding action must still work.
        XCTAssertTrue(onboardingCreate.waitForExistence(timeout: 5))
        onboardingCreate.tap()
        XCTAssertTrue(projectNameField.waitForExistence(timeout: 5))
        projectNameField.tap()
        waitForStableControl(projectNameField, in: app, forInput: true)
        projectNameField.typeText(projectName)
        XCTAssertEqual(projectNameField.value as? String, projectName)
        tapEditorAction(app.buttons["project-create-submit"], in: app)
        XCTAssertTrue(projectNameField.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["首次设置"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[projectName].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.exists)

        assertIPadProjectListReturnsWithoutComposer(app, projectName: projectName)

        // The normal toolbar action remains available after the one-time request is consumed.
        let manualCreate = app.buttons["project-create-open"]
        XCTAssertTrue(manualCreate.waitForExistence(timeout: 5))
        manualCreate.tap()
        XCTAssertTrue(projectNameField.waitForExistence(timeout: 5))
        app.navigationBars["新建工程"].buttons["取消"].tap()
        XCTAssertTrue(projectNameField.waitForNonExistence(timeout: 5))
        assertIPadProjectListReturnsWithoutComposer(app, projectName: projectName)
    }

    private func assertIPadProjectListReturnsWithoutComposer(_ app: XCUIApplication, projectName: String) {
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(app.navigationBars["工程工具箱"].waitForExistence(timeout: 5))
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts[projectName].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["project-create-name"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["project-create-open"].isHittable)
    }

    func testLocalBackupRoundTripRestoresClearedProjectAfterRestart() {
        let slot = UUID().uuidString
        let projectName = "Backup Round Trip Project"
        let app = launchApp(
            skipOnboarding: false,
            resetState: true,
            allowClearWithoutBackup: true,
            backupRoundTripSlot: slot,
            disableAnimations: true
        )

        createProjectFromOnboarding(app, named: projectName)
        exportAndValidateRoundTripBackup(app)
        clearLocalDataForBackupRoundTrip(app)

        // After leaving Settings, the tab and its child may both expose the
        // Projects label while navigation is settling. Target the tab itself.
        let projects = app.buttons["primary-module-records"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        waitForStableControl(projects, in: app)
        projects.tap()
        XCTAssertTrue(app.buttons["project-create-open"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(app.buttons["project-list-row"].exists)
        XCTAssertFalse(app.staticTexts[projectName].waitForExistence(timeout: 2))

        restoreRoundTripBackup(app)

        persistAndRestart(app)
        let restarted = launchApp()
        tapPrimaryModule(restarted, name: "项目")
        XCTAssertTrue(restarted.staticTexts[projectName].firstMatch.waitForExistence(timeout: 8))
    }

    func testClearRejectsVerifiedExportMadeBeforeCurrentFlow() {
        let app = launchApp(
            skipOnboarding: false,
            resetState: true,
            backupRoundTripSlot: UUID().uuidString,
            disableAnimations: true
        )
        createProjectFromOnboarding(app, named: "Previously verified backup")
        exportAndValidateRoundTripBackup(app)
        app.buttons["BackButton"].firstMatch.tap()
        openClearLocalDataFromProfile(app)
        let next = app.buttons["继续清空"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        let warning = app.staticTexts["请先完成本机备份后再继续清空。"]
        XCTAssertTrue(warning.exists)
        if !warning.isHittable {
            let instructions = app.scrollViews.containing(.staticText, identifier: warning.label).firstMatch
            XCTAssertTrue(instructions.waitForExistence(timeout: 5))
            instructions.swipeUp()
        }
        XCTAssertTrue(warning.isHittable)
        XCTAssertTrue(app.buttons["取消"].isHittable)
        attachScreenshot(app, named: "Fresh backup required before clearing")

        let backupLink = app.buttons["去备份并导出 ZIP"]
        if !backupLink.isHittable {
            app.scrollViews.containing(.staticText, identifier: warning.label).firstMatch.swipeDown()
        }
        XCTAssertTrue(backupLink.isHittable)
        backupLink.tap()
        let safety = app.navigationBars["数据安全中心"]
        XCTAssertTrue(safety.waitForExistence(timeout: 5))
        XCTAssertTrue(roundTripBackupElement(app, identifier: "backup-export-local").isHittable)
        attachScreenshot(app, named: "Local backup inside clear-data sheet")
        safety.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        app.buttons["取消"].tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 5))
    }

    func openClearLocalDataFromProfile(_ app: XCUIApplication) {
        let settings = button(app, identifier: "profile-settings-link", scrollingAttempts: 8)
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        let clear = button(app, identifier: "清空本机全部数据（需先备份）", scrollingAttempts: 8)
        XCTAssertTrue(clear.isHittable)
        clear.tap()
    }

    private func createProjectFromOnboarding(_ app: XCUIApplication, named projectName: String) {
        let create = app.buttons.containing(.staticText, identifier: "新建项目").firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        let name = app.textFields["project-create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        waitForStableControl(name, in: app, forInput: true)
        name.typeText(projectName)
        XCTAssertEqual(name.value as? String, projectName)
        tapEditorAction(app.buttons["project-create-submit"], in: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    }

    private func exportAndValidateRoundTripBackup(_ app: XCUIApplication) {
        openRoundTripBackupPage(app)
        let export = roundTripBackupElement(app, identifier: "backup-export-local")
        XCTAssertTrue(export.isHittable)
        attachScreenshot(app, named: "Local backup actions")
        export.tap()
        let ready = roundTripBackupElement(app, identifier: "ui-test-backup-roundtrip-ready")
        XCTAssertTrue(ready.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["ui-test-backup-roundtrip-restore"].isEnabled)
    }

    private func clearLocalDataForBackupRoundTrip(_ app: XCUIApplication) {
        app.buttons["BackButton"].firstMatch.tap()
        openClearLocalDataFromProfile(app)
        let continueClear = app.buttons["继续清空"]
        XCTAssertTrue(continueClear.waitForExistence(timeout: 5))
        continueClear.tap()
        let phrase = app.textFields["确认删除数据"]
        XCTAssertTrue(phrase.waitForExistence(timeout: 5))
        phrase.tap()
        phrase.typeText("确认删除数据")
        let confirmClear = clearDataConfirmationAction(app, title: "确认清空")
        XCTAssertTrue(confirmClear.isEnabled)
        confirmClear.tap()
        XCTAssertTrue(phrase.waitForNonExistence(timeout: 15))
        assertLocalDataCleared(app)
        tapEditorAction(app.buttons["BackButton"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    private func restoreRoundTripBackup(_ app: XCUIApplication) {
        openRoundTripBackupPage(app)
        let restore = roundTripBackupElement(app, identifier: "ui-test-backup-roundtrip-restore")
        XCTAssertTrue(restore.isEnabled)
        restore.tap()
        XCTAssertTrue(app.navigationBars["确认导入"].waitForExistence(timeout: 15))
        let confirmImport = app.buttons["backup-import-confirm"]
        XCTAssertTrue(waitForElementByScrollingDown(confirmImport, in: app, attempts: 24))
        confirmImport.tap()
        let status = roundTripBackupElement(app, identifier: "backup-status-message")
        XCTAssertTrue(status.exists)
        XCTAssertTrue(status.isHittable)
        XCTAssertTrue(status.label.contains("导入完成"))
    }

    private func openRoundTripBackupPage(_ app: XCUIApplication) {
        openDataSafetyCenter(app)
        let shortcut = app.buttons["data-management-shortcut-backup"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        shortcut.tap()
    }

    func assertIPadBackupActionsAfterRotation(_ app: XCUIApplication) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let window = app.windows.firstMatch
        let frame = window.frame
        let landscape = frame.width > frame.height
        // A freshly booted simulator can report .unknown even with a portrait scene.
        let original = XCUIDevice.shared.orientation
        let restore = original.isValidInterfaceOrientation ? original : (landscape ? .landscapeLeft : .portrait)
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.orientation = restore
            let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                window.exists && abs(window.frame.width - frame.width) < 2
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [resized], timeout: 8), .completed)
            XCTAssertEqual(XCUIDevice.shared.orientation, restore)
        }
        rotateAndWaitForSceneResize(app, to: landscape ? .portrait : .landscapeLeft)
        let localExport = roundTripBackupElement(app, identifier: "backup-export-local")
        XCTAssertTrue(localExport.isHittable)
        XCTAssertTrue(app.buttons["导入备份 ZIP"].waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Backup actions after rotation"
        capture.lifetime = .keepAlways
        add(capture)
    }

    func roundTripBackupElement(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        let compact = app.descendants(matching: .any).matching(identifier: "backup-local-form").firstMatch
        let form = compact.waitForExistence(timeout: 2)
            ? compact
            : app.scrollViews.containing(.button, identifier: "backup-export-local").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<30 {
            if match.waitForExistence(timeout: 1), match.isHittable { return match }
            // The result is the last row, past all iCloud settings at large Dynamic Type.
            if identifier == "backup-status-message" {
                form.swipeUp()
                continue
            }
            // A full flick can skip the local actions when the safety header collapses.
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let end = start.withOffset(CGVector(dx: 0, dy: -100))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        return match
    }

    func testEnglishLaborEntryUsesTranslatedLabels() {
        let app = launchApp(resetState: true, languageCode: "en")
        tapPrimaryModule(app, name: "Toolbox")
        element(app, identifier: "Labor Records", scrollingAttempts: 10).tap()
        XCTAssertTrue(app.navigationBars["Labor Records"].waitForExistence(timeout: 5))
        app.buttons["labor-add-record"].tap()
        XCTAssertTrue(app.textFields["labor-work-type-input"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["工种"].exists)
        XCTAssertEqual(app.buttons["business-form-save"].label, "Save")
        attachScreenshot(app, named: "English labor entry")
    }

    func testCreatedProjectSurvivesRestart() {
        let app = launchApp(skipOnboarding: false, resetState: true)
        createProjectFromOnboarding(app, named: "Audit Project 2026")
        persistAndRestart(app)
        let restarted = launchApp()
        tapPrimaryModule(restarted, name: "项目")
        XCTAssertTrue(restarted.staticTexts["Audit Project 2026"].firstMatch.waitForExistence(timeout: 8))
    }

    func testCreatedDailyLogSurvivesRestart() {
        let app = launchApp(resetState: true)
        button(app, identifier: "写日志").tap()
        let content = element(app, identifier: "daily-log-compose-content", scrollingAttempts: 8)
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        focusDailyLogContent(content, in: app)
        content.typeText("Audit concrete inspection complete")
        dismissKeyboardUsingToolbar(app)
        let save = app.buttons["business-form-save"]
        if !save.waitForExistence(timeout: 2) {
            app.swipeDown()
            XCTAssertTrue(save.waitForExistence(timeout: 5))
        }
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(content.waitForNonExistence(timeout: 5))
        persistAndRestart(app)
        let restarted = launchApp()
        button(restarted, identifier: "写日志").tap()
        let cancel = restarted.buttons["取消"].firstMatch
        if cancel.waitForExistence(timeout: 3) { cancel.tap() }
        XCTAssertTrue(restarted.staticTexts["Audit concrete inspection complete"].firstMatch.waitForExistence(timeout: 8))
    }

    func testCustomLaborTypesRemainEditableAfterHistoryAndRestart() {
        let app = launchApp(resetState: true, disableAnimations: true)
        openLaborRecords(app)
        addAuditLabor(app, workType: "Audit Electrician", team: "Audit Team A")
        addAuditLabor(app, workType: "Audit Plumber", team: "Audit Team B")
        persistAndRestart(app)
        let restarted = launchApp()
        openLaborRecords(restarted)
        let second = restarted.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Audit Plumber")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        let first = restarted.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Audit Electrician")).firstMatch
        XCTAssertTrue(first.exists)
    }

    private func openLaborRecords(_ app: XCUIApplication) {
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "人工记录", scrollingAttempts: 10).tap()
        XCTAssertTrue(app.navigationBars["人工记录"].waitForExistence(timeout: 5))
    }

    private func addAuditLabor(_ app: XCUIApplication, workType: String, team: String) {
        app.buttons["labor-add-record"].tap()
        let fields = [
            ("labor-work-type-input", workType),
            ("labor-team-input", team),
            ("labor-workers-input", "2"),
            ("labor-duration-input", "1"),
            ("labor-rate-input", "300")
        ]
        let identifiers = fields.map { $0.0 }
        let form = app.collectionViews.containing(NSPredicate(format: "identifier IN %@", identifiers)).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for (identifier, value) in fields {
            let field = app.textFields[identifier]
            revealFormControl(field, in: form, app: app, title: "添加记录")
            XCTAssertTrue(field.exists)
            field.tap()
            waitForStableControl(field, in: app, forInput: true)
            if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
            }
            field.typeText(value)
            XCTAssertEqual(field.value as? String, value)
            if ["labor-workers-input", "labor-duration-input", "labor-rate-input"].contains(identifier) {
                dismissFloatingKeyboardPreview(app)
            }
        }
        if app.buttons["keyboard-done"].exists {
            tapKeyboardToolbarButton(app, identifier: "keyboard-done")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
        let save = app.buttons["business-form-save"]
        XCTAssertTrue(save.isEnabled)
        tapEditorAction(save, in: app)
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
    }

    func sheetForm(_ app: XCUIApplication, title: String) -> XCUIElement {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        // A modal form can share the AX tree with the sidebar and the list behind it.
        let bounds = bar.frame
        let point = CGPoint(x: bounds.midX, y: bounds.maxY + 30)
        let form = app.collectionViews.allElementsBoundByIndex.last { candidate in
            let frame = candidate.frame
            return abs(frame.minX - bounds.minX) < 2 && abs(frame.width - bounds.width) < 2
                && frame.contains(point) && candidate.isHittable
        }
        if form == nil {
            attachInterfaceSnapshot(app, named: "Missing modal form")
        }
        XCTAssertNotNil(form, "Missing form in \(title)")
        return form ?? app.collectionViews.firstMatch
    }

    func revealFormControl(
        _ field: XCUIElement, in form: XCUIElement, app: XCUIApplication, title: String,
        searchingUp: Bool = false, dragInMargin: Bool = false
    ) {
        // A full swipe can leave a field underneath the sheet title, even when
        // accessibility reports it as hittable. Keep the entire field in view.
        let navigation = app.navigationBars[title]
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        for _ in 0..<20 {
            let bounds = form.frame
            var top = max(bounds.minY, navigation.frame.maxY)
            var bottom = bounds.maxY
            for obstacle in [app.keyboards.firstMatch, app.buttons["keyboard-done"]] {
                if obstacle.exists, let frame = try? obstacle.snapshot().frame, frame.intersects(bounds) {
                    if frame.midY <= top + frame.height {
                        top = max(top, frame.maxY)
                    } else {
                        bottom = min(bottom, frame.minY)
                    }
                }
            }
            let height = bottom - top
            guard height > 80 else { return XCTFail("Editor has no visible input area") }
            let frame = field.exists ? field.frame : .null
            if !frame.isEmpty, frame.minY >= top, frame.maxY <= bottom, field.isHittable {
                waitForStableControl(field, in: app)
                return
            }
            let direction: CGFloat = (frame.isEmpty ? searchingUp : frame.minY < top) ? 1 : -1
            // A multiline field may scroll its own text instead of moving the form.
            let start = form.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: dragInMargin ? 10 : bounds.width / 2,
                dy: top - bounds.minY + height * (direction > 0 ? 0.3 : 0.7)
            ))
            let distance = frame.isEmpty ? min(280, height * 0.47) : min(150, height * 0.35)
            let end = start.withOffset(CGVector(dx: 0, dy: direction * distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("Control is not fully visible: \(field)")
    }

    private func persistAndRestart(_ app: XCUIApplication) {
        // Backgrounding exercises the production scene-phase flush before process termination.
        XCUIDevice.shared.press(.home)
        // On the cover display Home can leave the app in the foreground.
        if app.state == .runningForeground {
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        }
        let background = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 5), .completed)
        app.terminate()
    }
}
