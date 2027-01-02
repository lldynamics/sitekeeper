import XCTest
import UIKit

extension SitekeeperUITests {
    var isolatedKeyboardRun: Bool {
        ProcessInfo.processInfo.environment["UITEST_VALIDATION_ISOLATED"] == "1"
    }

    func keyboardTestInput(_ app: XCUIApplication, title: String, identifier: String) -> XCUIElement {
        let input = app.textFields[identifier].firstMatch
        revealFormControl(input, in: sheetForm(app, title: title), app: app, title: title)
        return input
    }

    func waitForKeyboard(_ keyboard: XCUIElement, in app: XCUIApplication, docked: Bool? = nil) -> Bool {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard keyboard.exists, keyboard.frame.intersection(app.frame).height > 50 else { return false }
            return docked.map { (keyboard.frame.width >= app.frame.width * 0.8) == $0 } ?? true
        }, object: nil)
        return XCTWaiter.wait(for: [visible], timeout: 6) == .completed
    }

    func dockKeyboard(_ keyboard: XCUIElement, in app: XCUIApplication) {
        // Move away from screen edges before spreading both fingers.
        let grip = keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
        grip.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68)))
        for _ in 0..<2 {
            guard waitForKeyboard(keyboard, in: app, docked: false) else { return }
            keyboard.pinch(withScale: 4, velocity: 5)
            if waitForKeyboard(keyboard, in: app, docked: true) { return }
        }
    }

    func restoreKeyboard(in app: XCUIApplication, original: CGRect) {
        guard original.width > 0 else { return }
        let keyboard = app.keyboards.firstMatch
        let docked = original.width >= app.frame.width * 0.8
        let orientation = XCUIDevice.shared.orientation
        defer {
            if XCUIDevice.shared.orientation != orientation { XCUIDevice.shared.orientation = orientation }
        }
        // Spreading on the portrait keyboard can leave it floating.
        // Use the landscape text keyboard for a consistent restoration gesture.
        if docked && waitForKeyboard(keyboard, in: app, docked: true) { return }
        if docked {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        if docked || !waitForKeyboard(keyboard, in: app) {
            app.terminate()
            app.launch()
            let add = button(app, identifier: "加待办", scrollingAttempts: 8)
            guard add.waitForExistence(timeout: 10) else { return XCTFail("Cannot reopen keyboard to restore its mode") }
            add.tap()
            let note = keyboardTestInput(app, title: "新增待办", identifier: "todo-draft-note")
            guard note.waitForExistence(timeout: 8) else { return XCTFail("Missing keyboard restoration field") }
            note.tap()
        }
        guard waitForKeyboard(keyboard, in: app) else { return XCTFail("Keyboard unavailable during restoration") }
        restoreKeyboardGeometry(keyboard, in: app, docked: docked, original: original)
    }

    private func restoreKeyboardGeometry(_ keyboard: XCUIElement, in app: XCUIApplication, docked: Bool, original: CGRect) {
        if docked != (keyboard.frame.width >= app.frame.width * 0.8) {
            if docked {
                dockKeyboard(keyboard, in: app)
            } else {
                keyboard.pinch(withScale: 0.4, velocity: -1)
            }
        }
        XCTAssertTrue(waitForKeyboard(keyboard, in: app, docked: docked), "Keyboard mode was not restored")
        XCTAssertEqual(keyboard.frame.width >= app.frame.width * 0.8, docked)
        if !docked, keyboard.frame.origin != original.origin {
            let grip = CGVector(dx: 0.5, dy: 1.15)
            let start = keyboard.coordinate(withNormalizedOffset: grip)
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(
                dx: original.midX - keyboard.frame.midX, dy: original.midY - keyboard.frame.midY
            )))
            XCTAssertEqual(keyboard.frame.midX, original.midX, accuracy: 12)
            XCTAssertEqual(keyboard.frame.midY, original.midY, accuracy: 12)
        }
    }

    func testIPadFloatingKeyboardMovementKeepsNavigationAccessible() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_KEYBOARD"] == "1",
                          "Requires a dedicated iPad with the software keyboard enabled.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp(resetState: isolatedKeyboardRun, reviewRegressionFixture: isolatedKeyboardRun)
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "人工记录", scrollingAttempts: 10).tap()
        app.buttons["labor-add-record"].tap()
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
        XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.8,
                          "The movement check requires the floating keyboard.")
        let firstPosition = keyboard.frame.midX < app.frame.midX
            ? ("lower right", CGVector(dx: 0.85, dy: 0.85))
            : ("upper left", CGVector(dx: 0.15, dy: 0.30))
        for (name, destination) in [
            firstPosition,
            ("upper center", CGVector(dx: 0.50, dy: 0.40)),
            ("upper left", CGVector(dx: 0.15, dy: 0.30))
        ] {
            let (next, previous) = moveFloatingKeyboard(keyboard, in: app, name: name, destination: destination)
            verifyRateInput(app, keyboard: keyboard, next: next, name: name)
            previous.tap()
            previous.tap()
            if name == "upper center" {
                let done = app.buttons["keyboard-done"]
                XCTAssertTrue(done.exists && done.isHittable)
                done.tap()
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
                workers.tap()
                XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
            }
        }
        let cancel = app.buttons["keyboard-cancel"]
        XCTAssertTrue(cancel.exists && cancel.isHittable, "Cancel must remain reachable while the keyboard floats.")
        cancel.tap()
        XCTAssertFalse(app.buttons["keyboard-next"].exists)
    }

    private func moveFloatingKeyboard(_ keyboard: XCUIElement, in app: XCUIApplication, name: String, destination: CGVector) -> (XCUIElement, XCUIElement) {
        let before = keyboard.frame
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: destination))
        attachScreenshot(app, named: "floating keyboard \(name)")
        XCTAssertNotEqual(keyboard.frame.origin, before.origin, "Keyboard must move to \(name).")
        let next = app.buttons["keyboard-next"]
        XCTAssertTrue(next.exists && next.isHittable, "Next must be accessible at \(name).")
        XCTAssertFalse(next.frame.intersects(keyboard.frame), "Next must not be covered at \(name).")
        next.tap()
        let previous = app.buttons["keyboard-previous"]
        XCTAssertTrue(previous.isEnabled && previous.isHittable, "Previous must work at \(name).")
        XCTAssertFalse(previous.frame.intersects(keyboard.frame), "Previous must not be covered at \(name).")
        attachScreenshot(app, named: "floating keyboard settled \(name)")
        return (next, previous)
    }

    private func verifyRateInput(_ app: XCUIApplication, keyboard: XCUIElement, next: XCUIElement, name: String) {
        let duration = app.textFields["labor-duration-input"]
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isHittable, "The next numeric field must keep navigation reachable at \(name).")
        let keyboardBeforeFocusChange = keyboard.frame
        next.tap()
        let rate = app.textFields["labor-rate-input"]
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        let keyboardSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.frame.width > 100 && keyboard.frame.height > 100
                && abs(keyboard.frame.minX - keyboardBeforeFocusChange.minX) <= 1
                && abs(keyboard.frame.minY - keyboardBeforeFocusChange.minY) <= 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardSettled], timeout: 5), .completed,
                       "This check requires the floating keyboard to stay in place after focus changes.")
        XCTAssertEqual(keyboard.frame.minX, keyboardBeforeFocusChange.minX, accuracy: 1,
                       "This check requires a stationary floating keyboard during focus change.")
        XCTAssertEqual(keyboard.frame.minY, keyboardBeforeFocusChange.minY, accuracy: 1,
                       "This check requires a stationary floating keyboard during focus change.")
        let unobscuredRate = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            // SwiftUI exposes the whole labeled row as the text field frame.
            // Its numeric text and caret are right aligned within that row.
            let inputPoint = CGPoint(x: rate.frame.maxX - min(20, rate.frame.width / 2), y: rate.frame.midY)
            return rate.isHittable && rate.frame.height > 0 && !keyboard.frame.contains(inputPoint)
        }, object: nil)
        let rateResult = XCTWaiter.wait(for: [unobscuredRate], timeout: 5)
        if rateResult != .completed {
            print("Rate frame: \(rate.frame), hittable: \(rate.isHittable), keyboard frame: \(keyboard.frame)")
            attachScreenshot(app, named: "floating keyboard rate field \(name)")
        }
        XCTAssertEqual(rateResult, .completed,
                       "The newly focused rate field must be reachable outside the floating keyboard at \(name).")
        let previousRate = rate.value as? String ?? ""
        keyboard.keys["1"].tap()
        XCTAssertNotEqual(rate.value as? String ?? "", previousRate,
                          "The visible rate input must accept numeric input at \(name).")
    }
}
