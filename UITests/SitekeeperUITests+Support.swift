import XCTest
import UIKit

@MainActor
extension XCTestCase {
    func dismissPadKeyboardIfVisible(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        let hide = keyboard.buttons.matching(NSPredicate(format: "label IN %@", ["隐藏键盘", "Hide Keyboard"])).firstMatch
        if hide.exists && hide.isHittable {
            hide.tap()
            // After rotation iPadOS can keep a zero-height keyboard at the screen edge in the AX tree.
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard keyboard.exists else { return true }
                let window = app.frame
                guard !window.isEmpty, !hide.exists || !hide.isHittable else { return false }
                return app.keyboards.allElementsBoundByIndex.allSatisfy { element in
                    guard let frame = try? element.snapshot().frame else { return false }
                    return frame.intersection(window).isEmpty
                }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed,
                           "The keyboard still covers the editor after dismissal", file: file, line: line)
        }
    }

    func tapEditorAction(_ control: XCUIElement, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) {
        dismissPadKeyboardIfVisible(app, file: file, line: line)
        waitForStableControl(control, in: app, file: file, line: line)
        XCTAssertTrue(control.isEnabled, file: file, line: line)
        XCTAssertTrue(control.isHittable, file: file, line: line)
        control.tap()
    }

    /// The keyboard can move an iPad form after the field has accepted its text.
    /// Check consecutive layout samples before sending a single gesture.
    func waitForStableControl(_ control: XCUIElement, in app: XCUIApplication, forInput: Bool = false,
                              file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = app.keyboards.firstMatch
        let window = app.frame
        let sample: () -> [CGRect]? = {
            // A focused iPad field can be covered by the number pad. Typing targets
            // the first responder, whereas a tap needs an unobstructed hit point.
            guard let snapshot = try? control.snapshot(), snapshot.isEnabled,
                  forInput || control.isHittable else { return nil }
            let frame = snapshot.frame
            guard !frame.isEmpty, window.intersects(frame) else { return nil }
            var frames = [frame]
            if forInput {
                // A keyboard off the bottom of the scene is still in the AX tree.
                let visible = (try? keyboard.snapshot().frame.intersection(window)) ?? .null
                if visible.isEmpty {
                    // Floating number pad or a hardware keyboard.
                    guard app.popovers.keys["1"].exists ||
                        control.debugDescription.split(separator: "\n").first?.contains("Keyboard Focused") == true else {
                        return nil
                    }
                }
                frames.append(visible)
            }
            return frames
        }
        // The first AX snapshot of a newly presented sheet can take several
        // seconds. Obtain the baseline before timing subsequent layout samples.
        var previous = sample()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let current = sample()
            defer { previous = current }
            return current != nil && current == previous
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed,
                       "Control did not settle: \(control)", file: file, line: line)
    }
}

extension SitekeeperUITests {
    var shouldWriteAppStoreScreenshots: Bool {
        let value = ProcessInfo.processInfo.environment["UITEST_CAPTURE_APP_STORE_SCREENSHOTS"]?.lowercased()
        return value == "1" || value == "true" || value == "yes"
            || FileManager.default.fileExists(atPath: screenshotCaptureFlagURL.path)
    }

    private var screenshotCaptureFlagURL: URL {
        screenshotRootDirectory.deletingLastPathComponent()
            .appendingPathComponent(".capture-app-store-screenshots")
    }

    var shouldRunExtendedScenarios: Bool {
        let value = ProcessInfo.processInfo.environment["UITEST_RUN_EXTENDED_SCENARIOS"]?.lowercased()
        return value == "1" || value == "true" || value == "yes"
    }

    private var screenshotRootDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["UITEST_SCREENSHOT_OUTPUT_DIRECTORY"],
           !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("AppStoreShots", isDirectory: true)
    }

    private var screenshotOutputDirectory: URL {
        let environmentFamily = ProcessInfo.processInfo.environment["UITEST_SCREENSHOT_DEVICE_FAMILY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceFamily = environmentFamily?.isEmpty == false
            ? environmentFamily!
            : (UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        return screenshotRootDirectory.appendingPathComponent(deviceFamily, isDirectory: true)
    }

    func prepareScreenshotDirectory() {
        guard shouldWriteAppStoreScreenshots else { return }
        let manager = FileManager.default
        let directory = screenshotOutputDirectory
        if manager.fileExists(atPath: directory.path) {
            try? manager.removeItem(at: directory)
        }
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func assertBackupReadyForStoreScreenshot(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["数据安全状态"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["data-management-import-sample-data"].exists)
        XCTAssertFalse(app.buttons["ui-test-backup-preview"].exists)
        XCTAssertFalse(app.buttons["ui-test-overwrite-confirm"].exists)
        XCTAssertFalse(app.buttons["ui-test-backup-roundtrip-restore"].exists)
        XCTAssertFalse(app.staticTexts["ui-test-backup-roundtrip-ready"].exists)
    }

    func saveScreenshot(_ app: XCUIApplication, named name: String, line: UInt = #line) {
        guard shouldWriteAppStoreScreenshots else { return }
        let url = screenshotOutputDirectory.appendingPathComponent("\(name).png")
        do {
            try FileManager.default.createDirectory(at: screenshotOutputDirectory, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        } catch {
            XCTFail("截图保存失败: \(error.localizedDescription)", line: line)
        }
    }

    func button(
        _ app: XCUIApplication,
        identifier: String,
        scrollingAttempts: Int = 4
    ) -> XCUIElement {
        let button = app.buttons[identifier]
        if button.waitForExistence(timeout: 2), button.isHittable {
            return button
        }

        for attempt in 0..<scrollingAttempts {
            performSearchScroll(app, attempt: attempt)

            if button.waitForExistence(timeout: 1), button.isHittable {
                break
            }
        }
        return button
    }

    func element(
        _ app: XCUIApplication,
        identifier: String,
        scrollingAttempts: Int = 6
    ) -> XCUIElement {
        let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        if match.waitForExistence(timeout: 2), match.isHittable {
            return match
        }

        for attempt in 0..<scrollingAttempts {
            performSearchScroll(app, attempt: attempt)

            if match.waitForExistence(timeout: 1), match.isHittable {
                break
            }
        }
        return match
    }

    func performSearchScroll(_ app: XCUIApplication, attempt: Int) {
        // Expand the search in both directions instead of bouncing between the
        // same two offsets, which cannot reveal a lazy row above the start.
        var remaining = attempt
        var distance = 1
        while remaining >= distance {
            remaining -= distance
            distance += 1
        }
        let shouldSwipeUp = !distance.isMultiple(of: 2)
        let candidates = app.tables.allElementsBoundByIndex
            + app.collectionViews.allElementsBoundByIndex + app.scrollViews.allElementsBoundByIndex
        // An iPad keyboard accessory can expose a 49-point horizontal scroll view.
        // Scroll the actual form instead of selecting the first scroll view by type.
        let visible = candidates.filter { $0.isHittable && $0.frame.height > 100 }
        let frontNavigation = app.navigationBars.allElementsBoundByIndex.last { $0.isHittable }
        let foreground = visible.filter { candidate in
            guard let navigation = frontNavigation else { return false }
            return abs(candidate.frame.minX - navigation.frame.minX) < 2
                && abs(candidate.frame.width - navigation.frame.width) < 2
        }
        let container = (foreground.isEmpty ? visible : foreground)
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let container, container.identifier == "primary-module-sidebar" {
            // A full-width detail list may report its leading edge under the sidebar.
            // Drag within the visible portion of the detail pane.
            let window = app.frame
            let edge = container.frame.maxX
            if edge < window.maxX {
                let x = (edge + window.maxX) / 2 - window.minX
                let delta = window.height * 0.18 * (shouldSwipeUp ? 1 : -1)
                let mid = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: window.height / 2))
                mid.withOffset(CGVector(dx: 0, dy: delta)).press(
                    forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 0, dy: -delta))
                )
                return
            }
        }
        if let container {
            shouldSwipeUp ? container.swipeUp() : container.swipeDown()
            return
        }
        shouldSwipeUp ? app.swipeUp() : app.swipeDown()
    }

    func waitForElementByScrollingDown(
        _ element: XCUIElement,
        in container: XCUIElement,
        attempts: Int = 12,
        timeoutPerAttempt: TimeInterval = 1
    ) -> Bool {
        if element.waitForExistence(timeout: timeoutPerAttempt) {
            return true
        }

        for _ in 0..<attempts {
            container.swipeUp()

            if element.waitForExistence(timeout: timeoutPerAttempt) {
                return true
            }
        }
        return false
    }

    func openDataSafetyCenter(_ app: XCUIApplication) {
        for attempt in 0..<3 {
            tapPrimaryModule(app, name: "我的")

            if app.navigationBars["我的"].waitForExistence(timeout: 2) {
                let dataEntry = button(app, identifier: "profile-data-management-link", scrollingAttempts: 8)
                if dataEntry.waitForExistence(timeout: 4), dataEntry.isHittable {
                    dataEntry.tap()
                    if app.navigationBars["数据安全中心"].waitForExistence(timeout: 10) {
                        return
                    }
                }

                let dataLabel = app.staticTexts["数据管理"]
                if dataLabel.waitForExistence(timeout: 2), dataLabel.isHittable {
                    dataLabel.tap()
                    if app.navigationBars["数据安全中心"].waitForExistence(timeout: 10) {
                        return
                    }
                }
            }

            // AXXXL 字号下 tab 切换偶发失效，补一次明确点击 profile 图标。
            let profileTabByIdentifier = app.buttons["person.circle"]
            if profileTabByIdentifier.waitForExistence(timeout: 1), profileTabByIdentifier.isHittable {
                profileTabByIdentifier.tap()
            }

            if attempt == 2 {
                break
            }
        }

        XCTFail("Unable to open profile data management entry")
    }

    func openSampleDataImportConfirmation(_ app: XCUIApplication) {
        openDataSafetyCenter(app)
        let backup = app.buttons["data-management-shortcut-backup"]
        if backup.exists && backup.isHittable { backup.tap() }

        let directImportButton = app.buttons["data-management-import-sample-data"]
        if directImportButton.waitForExistence(timeout: 2), directImportButton.isHittable {
            directImportButton.tap()
        } else {
            let actionMenu = app.buttons["data-management-actions-menu"]
            XCTAssertTrue(actionMenu.waitForExistence(timeout: 5))
            actionMenu.tap()
            let importButton = app.buttons["导入测试数据"]
            XCTAssertTrue(importButton.waitForExistence(timeout: 5))
            importButton.tap()
        }

        XCTAssertTrue(app.alerts["恢复测试数据？"].waitForExistence(timeout: 5))
    }

    func importSampleDataThroughUI(_ app: XCUIApplication) {
        openSampleDataImportConfirmation(app)
        app.alerts["恢复测试数据？"].buttons["清空并导入"].tap()
        XCTAssertTrue(app.alerts["恢复测试数据？"].waitForNonExistence(timeout: 10))
        // The success toast can expire while XCTest waits for animations to idle.
        // Verify durable imported records rather than that transient notification.
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts["虚构项目-1"].firstMatch.waitForExistence(timeout: 10))
    }

    func rotateAndWaitForSceneResize(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        let window = app.windows.firstMatch
        let width = window.frame.width
        XCUIDevice.shared.orientation = orientation
        let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            window.exists && abs(window.frame.width - width) > 40
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resized], timeout: 8), .completed)
    }

    func attachInterfaceSnapshot(_ app: XCUIApplication, named name: String) {
        attachScreenshot(app, named: name)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + " hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    func ensureDashboardBusinessMetricsVisible(_ app: XCUIApplication) {
        let metricId = "dashboard-business-receivable-aging"
        let metric = app.descendants(matching: .any).matching(identifier: metricId).firstMatch
        if metric.waitForExistence(timeout: 1) {
            return
        }

        let disclosure = app.buttons["dashboard-more-overview"]
        if disclosure.exists {
            let toggle = button(app, identifier: "dashboard-more-overview", scrollingAttempts: 6)
            XCTAssertTrue(toggle.isHittable)
            toggle.tap()
            _ = metric.waitForExistence(timeout: 3)
            return
        }

        let moreOverviewButton = app.buttons["更多概况"]
        if moreOverviewButton.waitForExistence(timeout: 2), moreOverviewButton.isHittable {
            moreOverviewButton.tap()
            _ = metric.waitForExistence(timeout: 3)
            return
        }

        let moreOverviewText = app.staticTexts["更多概况"]
        if moreOverviewText.waitForExistence(timeout: 2), moreOverviewText.isHittable {
            moreOverviewText.tap()
            _ = metric.waitForExistence(timeout: 3)
        }
    }

    @discardableResult
    func openImportedProject(
        _ app: XCUIApplication,
        preferredName: String = "虚构项目-1"
    ) -> String {
        let preferredProject = app.staticTexts[preferredName]
        if preferredProject.waitForExistence(timeout: 6) {
            XCTAssertTrue(preferredProject.wait(for: \.isHittable, toEqual: true, timeout: 6))
            preferredProject.tap()
            if !app.navigationBars[preferredName].waitForExistence(timeout: 3) {
                attachInterfaceSnapshot(app, named: "After selecting imported project")
            }
            return preferredName
        }

        let rowButton = app.buttons["project-list-row"].firstMatch
        if rowButton.waitForExistence(timeout: 4), rowButton.isHittable {
            rowButton.tap()
        } else {
            let firstCollectionCell = app.collectionViews.cells.firstMatch
            if firstCollectionCell.waitForExistence(timeout: 4), firstCollectionCell.isHittable {
                firstCollectionCell.tap()
            } else {
                let firstTableCell = app.tables.cells.firstMatch
                if firstTableCell.waitForExistence(timeout: 4), firstTableCell.isHittable {
                    firstTableCell.tap()
                } else {
                    XCTFail("Unable to open any project row after sample import")
                }
            }
        }

        let navigationBar = app.navigationBars.firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 6))
        return navigationBar.identifier
    }
}

@MainActor
extension XCTestCase {
    func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
extension XCUIApplication {
    /// Match SwiftUI to UIKit for sheets and full-screen covers, without
    /// changing any setting outside the test application process.
    func configureTestContentSize(_ size: String) {
        launchArguments += ["-uitest-dynamic-type-size", size]
        launchEnvironment["UITEST_DYNAMIC_TYPE_SIZE"] = size
        let category: UIContentSizeCategory
        switch size {
        case "large": category = .large
        case "accessibility5": category = .accessibilityExtraExtraExtraLarge
        default: return
        }
        launchArguments += ["-UIPreferredContentSizeCategoryName", category.rawValue]
    }
}
