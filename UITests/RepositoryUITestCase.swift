import XCTest

@MainActor
class RepositoryUITestCase: XCTestCase {
    func configureRepositoryLaunch(_ app: XCUIApplication, disableAnimations: Bool = false) {
        app.launchEnvironment = ["UITEST_SKIP_ONBOARDING": "1"]
        let environment = ProcessInfo.processInfo.environment
        if let size = environment["UITEST_STANDARD_CONTENT_SIZE"] {
            app.configureTestContentSize(size)
        }
        // After numeric form edits iOS 27.2 can omit XCTest's animation-idle
        // notification. Explicit animation runs always use the normal UI.
        if disableAnimations || environment["UITEST_DISABLE_ANIMATIONS"] == "1",
           environment["UITEST_REQUIRE_ANIMATIONS"] != "1" {
            app.launchEnvironment["UITEST_DISABLE_ANIMATIONS"] = "1"
        }
    }

    func openLauncher(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["我的"]
        let button = app.buttons["primary-module-profile"]
        let menu = app.descendants(matching: .any)["primary-module-menu"].firstMatch
        let navigation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            [button, menu, tab].contains { $0.exists && $0.isHittable }
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [navigation], timeout: 10), .completed)
        if menu.exists && menu.isHittable {
            menu.tap()
            let profile = app.buttons["我的"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 5))
            XCTAssertTrue(profile.isHittable)
            profile.tap()
        } else {
            let profile = button.exists && button.isHittable ? button : tab
            XCTAssertTrue(profile.exists && profile.isHittable)
            profile.tap()
        }
        tapAfterScrolling(app.buttons["profile-settings-link"], app: app)
        tapAfterScrolling(app.buttons["repository-workspace-entry"], app: app)
        // At accessibility sizes the explanatory text fills the first screen.
        let create = app.buttons["repository-workspace-create"]
        for _ in 0..<4 {
            if create.waitForExistence(timeout: 1), create.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        XCTAssertTrue(create.isHittable)
    }

    func tapAfterScrolling(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<8 {
            if element.exists && element.isHittable {
                element.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Missing entry: \(element)")
    }

    func focus(_ field: XCUIElement, app: XCUIApplication, acceptsNumberPad: Bool = false) {
        // The iPad decimal keyboard preview owns accessibility focus and can
        // intercept the first tap on the next field. Dismiss it explicitly.
        dismissNumberPad(app)
        tapAfterScrolling(field, app: app)
        let focused = NSPredicate { _, _ in
            field.debugDescription.split(separator: "\n").first?.contains("Keyboard Focused") == true
                || (acceptsNumberPad && app.popovers.keys["1"].exists)
        }
        let ready = XCTNSPredicateExpectation(predicate: focused, object: field)
        // Fetching a large accessibility tree can itself take several seconds.
        // Avoid a second tap (and the edit menu) while focus is settling.
        if XCTWaiter.wait(for: [ready], timeout: 8) == .completed { return }
        field.tap()
        let retry = XCTNSPredicateExpectation(predicate: focused, object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [retry], timeout: 8), .completed, "Input did not focus: \(field.identifier)")
    }

    func enterNumber(_ value: String, into field: XCUIElement, app: XCUIApplication) {
        focus(field, app: app, acceptsNumberPad: true)
        let previous = field.value as? String ?? ""
        let count = previous == field.placeholderValue ? 0 : previous.count
        if app.popovers.keys["1"].exists {
            // Exercise the visible floating keypad rather than requiring a
            // full keyboard's focus flag from the underlying text field.
            let delete = app.popovers.keys.matching(NSPredicate(format: "label IN %@", ["删除", "Delete", "delete"])).firstMatch
            for _ in 0..<count { delete.tap() }
            for digit in value { app.popovers.keys[String(digit)].tap() }
        } else {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + value)
        }
        let entered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 5), .completed, "Unexpected input: \(field.identifier)")
        dismissNumberPad(app)
    }

    func dismissNumberPad(_ app: XCUIApplication) {
        let dismissRegion = app.otherElements["PopoverDismissRegion"]
        if dismissRegion.exists {
            dismissRegion.tap()
            XCTAssertTrue(dismissRegion.waitForNonExistence(timeout: 5))
        }
    }
}
