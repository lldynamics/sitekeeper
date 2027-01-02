import XCTest
import UIKit

extension SitekeeperUITests {
    private func openTodoWithKeyboard() throws -> (XCUIApplication, XCUIElement, XCUIElement)? {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        let addTodo = button(app, identifier: "加待办", scrollingAttempts: 8)
        XCTAssertTrue(addTodo.waitForExistence(timeout: 10))
        addTodo.tap()
        let note = keyboardTestInput(app, title: "新增待办", identifier: "todo-draft-note")
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        guard waitForKeyboard(keyboard, in: app) else {
            attachInterfaceSnapshot(app, named: "Keyboard outside display")
            XCTFail("Expected the keyboard on screen before changing its mode")
            return nil
        }
        let originalKeyboard = keyboard.frame
        addTeardownBlock { @MainActor in self.restoreKeyboard(in: app, original: originalKeyboard) }
        return (app, note, keyboard)
    }

    func testIPadFloatingKeyboardAllowsTodoInput() throws {
        guard let (app, note, keyboard) = try openTodoWithKeyboard() else { return }
        if keyboard.frame.width >= app.frame.width * 0.8 {
            keyboard.pinch(withScale: 0.4, velocity: -1)
            XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: false))
        }
        attachScreenshot(app, named: "iPad floating keyboard")
        XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.8,
                          "The system keyboard must actually be floating.")
        let original = note.value as? String ?? ""
        keyboard.keys["q"].tap()
        XCTAssertNotEqual(note.value as? String ?? "", original,
                          "The floating keyboard must enter text into the focused note.")
    }

    func testIPadFloatingKeyboardTodoCancelPreservesDraft() throws {
        guard let (app, note, keyboard) = try openTodoWithKeyboard() else { return }
        guard keyboard.frame.intersection(app.frame).height > 50 else {
            XCTFail("The software keyboard must be visible before testing movement.")
            return
        }
        if keyboard.frame.width >= app.frame.width * 0.8 {
            keyboard.pinch(withScale: 0.4, velocity: -1)
            XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: false))
        }
        XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.8)
        let draft = note.value as? String ?? ""
        if keyboard.frame.midX < app.frame.midX * 1.3 || keyboard.frame.midY < app.frame.midY {
            keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.85)))
        }
        let before = keyboard.frame
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.30)))
        XCTAssertNotEqual(keyboard.frame.origin, before.origin)
        let cancel = app.buttons["keyboard-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5) && cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        let reopen = app.buttons["todo-add"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reopen.tap()
        revealFormControl(note, in: sheetForm(app, title: "新增待办"), app: app, title: "新增待办")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String ?? "", draft, "Cancel must preserve the existing todo draft.")
    }

    func testIPadFloatingKeyboardLaborNavigation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        // Rotate the live scene. Rotating the previous process just before
        // relaunch can leave a landscape sheet clipped to portrait bounds.
        rotateAndWaitForSceneResize(app, to: .landscapeLeft)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "人工记录", scrollingAttempts: 10).tap()
        let add = app.buttons["labor-add-record"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let workers = keyboardTestInput(app, title: "添加记录", identifier: "labor-workers-input")
        workers.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        guard waitForKeyboard(keyboard, in: app) else {
            attachInterfaceSnapshot(app, named: "Keyboard outside display")
            return XCTFail("Expected the keyboard on screen before changing its mode")
        }
        let originalKeyboard = keyboard.frame
        addTeardownBlock { @MainActor in self.restoreKeyboard(in: app, original: originalKeyboard) }
        if keyboard.frame.width >= app.frame.width * 0.8 {
            keyboard.pinch(withScale: 0.4, velocity: -1)
            XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: false))
        }
        XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.8)
        let next = app.buttons["keyboard-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        attachIPadLandscapeScreenshot(named: "iPad labor floating keyboard before navigation")
        XCTAssertTrue(next.isHittable)
        XCTAssertFalse(next.frame.intersects(keyboard.frame))
        next.tap()
        XCTAssertTrue(app.buttons["keyboard-previous"].isEnabled)
        attachIPadLandscapeScreenshot(named: "iPad labor floating keyboard")
        let done = app.buttons["keyboard-done"]
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons["取消"].firstMatch.tap()
    }

    private func openFloatingQuotation(in app: XCUIApplication) -> (price: XCUIElement, keyboard: XCUIElement)? {
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "预结算信息", scrollingAttempts: 12).tap()
        let more = app.buttons["更多操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        app.buttons["从材料/人工生成报价"].tap()
        let mode = app.buttons["quotation-material-price-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        app.buttons["统一设置对外报价"].tap()
        let price = keyboardTestInput(app, title: "生成报价", identifier: "quotation-generate-material-price")
        XCTAssertTrue(price.waitForExistence(timeout: 5))
        tapLabeledNumber(price)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        guard waitForKeyboard(keyboard, in: app) else {
            attachInterfaceSnapshot(app, named: "Keyboard outside display")
            XCTFail("Expected the keyboard on screen before changing its mode")
            return nil
        }
        let originalKeyboard = keyboard.frame
        addTeardownBlock { @MainActor in self.restoreKeyboard(in: app, original: originalKeyboard) }
        guard keyboard.frame.intersection(app.frame).height > 50 else {
            XCTFail("The software keyboard must be visible before testing movement.")
            return nil
        }
        if keyboard.frame.width >= app.frame.width * 0.8 {
            keyboard.pinch(withScale: 0.4, velocity: -1)
            XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: false))
        }
        XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.8)
        return (price, keyboard)
    }

    func testIPadFloatingKeyboardQuotationNavigation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        guard let (price, keyboard) = openFloatingQuotation(in: app) else { return }
        let original = price.value as? String ?? ""
        keyboard.keys["1"].tap()
        XCTAssertNotEqual(price.value as? String ?? "", original)
        let next = app.buttons["keyboard-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        attachScreenshot(app, named: "iPad quotation floating keyboard before navigation")
        XCTAssertTrue(next.isHittable)
        XCTAssertFalse(next.frame.intersects(keyboard.frame))
        next.tap()
        let previous = app.buttons["keyboard-previous"]
        XCTAssertTrue(previous.isEnabled)
        XCTAssertTrue(previous.isHittable)
        XCTAssertFalse(previous.frame.intersects(keyboard.frame))
        let rate = app.textFields["quotation-generate-labor-rate"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        let initialRate = rate.value as? String ?? ""
        keyboard.keys["2"].tap()
        XCTAssertNotEqual(rate.value as? String ?? "", initialRate)
        attachScreenshot(app, named: "iPad quotation floating keyboard")
        let done = app.buttons["keyboard-done"]
        XCTAssertTrue(done.isHittable)
        XCTAssertFalse(done.frame.intersects(keyboard.frame))
        done.tap()
        app.navigationBars["生成报价"].buttons["取消"].tap()
    }

    func testIPadFloatingKeyboardQuotationCancelAfterMove() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        guard let (price, keyboard) = openFloatingQuotation(in: app) else { return }
        XCTAssertTrue(app.buttons["keyboard-next"].waitForExistence(timeout: 5))
        if keyboard.frame.midX > app.frame.midX * 0.7 && keyboard.frame.midX < app.frame.midX * 1.3 {
            keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.85)))
        }
        let before = keyboard.frame
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.40)))
        XCTAssertNotEqual(keyboard.frame.origin, before.origin)
        let next = app.buttons["keyboard-next"]
        if !next.waitForExistence(timeout: 5) { attachInterfaceSnapshot(app, named: "After moving quotation keyboard") }
        attachScreenshot(app, named: "iPad quotation after moving floating keyboard")
        let title = app.navigationBars["生成报价"]
        XCTAssertTrue(price.isHittable)
        XCTAssertGreaterThanOrEqual(price.frame.minY, title.frame.maxY)
        XCTAssertTrue(next.exists && next.isHittable)
        XCTAssertFalse(next.frame.intersects(keyboard.frame))
        next.tap()
        XCTAssertTrue(app.buttons["keyboard-previous"].isEnabled)
        let cancel = app.buttons["keyboard-cancel"]
        XCTAssertTrue(cancel.exists && cancel.isHittable)
        XCTAssertFalse(cancel.frame.intersects(keyboard.frame))
        cancel.tap()
        XCTAssertTrue(price.waitForNonExistence(timeout: 5))
    }

    func testIPadTodoNoteStaysAboveSoftwareKeyboard() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        let addTodo = button(app, identifier: "加待办", scrollingAttempts: 8)
        XCTAssertTrue(addTodo.waitForExistence(timeout: 10))
        addTodo.tap()
        let note = keyboardTestInput(app, title: "新增待办", identifier: "todo-draft-note")
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "Software keyboard must be visible for this check.")
        guard waitForKeyboard(keyboard, in: app) else {
            attachInterfaceSnapshot(app, named: "Keyboard outside display")
            return XCTFail("Expected the keyboard on screen before changing its mode")
        }
        let originalKeyboard = keyboard.frame
        addTeardownBlock { @MainActor in self.restoreKeyboard(in: app, original: originalKeyboard) }
        if keyboard.frame.width < app.frame.width * 0.8 {
            dockKeyboard(keyboard, in: app)
            XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: true))
        }
        XCTAssertGreaterThanOrEqual(keyboard.frame.width, app.frame.width * 0.8,
                                    "This check requires the full docked keyboard.")
        let positioned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            // Read each frame once per sample. Re-querying the entire tree can
            // consume the wait interval before the keyboard is measured.
            let fieldFrame = note.frame
            let keyboardFrame = keyboard.frame
            return fieldFrame.height > 0 && keyboardFrame.height > 0 && fieldFrame.maxY <= keyboardFrame.minY + 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [positioned], timeout: 5), .completed,
                       "The focused note must be fully above the keyboard.")
        keyboard.keys["q"].tap()
        XCTAssertTrue((note.value as? String ?? "").contains("q"),
                      "Typing on the software keyboard must reach the focused note.")
        attachIPadLandscapeScreenshot(named: "iPad todo note above software keyboard")
    }
}
