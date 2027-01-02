import XCTest
import UIKit

extension SitekeeperUITests {
    @discardableResult
    func launchApp(
        skipOnboarding: Bool = true,
        resetState: Bool = false,
        enableBackupPreview: Bool = false,
        captureStoreScreenshots: Bool = false,
        allowClearWithoutBackup: Bool = false,
        backupRoundTripSlot: String? = nil,
        disableAnimations: Bool = false,
        dynamicTypeSize: String? = nil,
        languageCode: String = "zh-Hans",
        reviewRegressionFixture: Bool = false,
        workflowOptimizationFixture: Bool = false,
        fieldReportFixture: Bool = false,
        linkedWorkflowFixture: Bool = false,
        cadSample: (id: UUID, fileType: String)? = nil,
        duoWorkflowFixture: Bool = false,
        duoScrollFixture: Bool = false
    ) -> XCUIApplication {
        if ProcessInfo.processInfo.environment["UITEST_REQUIRE_ANIMATIONS"] == "1" {
            XCTAssertFalse(UIAccessibility.isReduceMotionEnabled, "Animation regression requires Reduce Motion to be off")
        }
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-languageCode", languageCode, "-AppleLanguages", "(\(languageCode))"]
        app.launchEnvironment["UITEST_CAPTURE_APP_STORE_SCREENSHOTS"] = captureStoreScreenshots ? "1" : "0"
        if skipOnboarding {
            app.launchArguments += ["-uitest-skip-onboarding"]
            app.launchEnvironment["UITEST_SKIP_ONBOARDING"] = "1"
        }
        if resetState {
            app.launchArguments += ["-uitest-reset-state"]
            app.launchEnvironment["UITEST_RESET_STATE"] = "1"
        }
        if enableBackupPreview {
            app.launchArguments += ["-uitest-backup-preview"]
            app.launchEnvironment["UITEST_BACKUP_PREVIEW"] = "1"
        }
        if allowClearWithoutBackup {
            app.launchArguments += ["-uitest-allow-clear-without-backup"]
            app.launchEnvironment["UITEST_ALLOW_CLEAR_WITHOUT_BACKUP"] = "1"
        }
        if let backupRoundTripSlot {
            app.launchEnvironment["UITEST_BACKUP_ROUNDTRIP"] = "1"
            app.launchEnvironment["UITEST_BACKUP_ROUNDTRIP_SLOT"] = backupRoundTripSlot
        }
        configureAnimationsAndTextSize(app, disableAnimations: disableAnimations, dynamicTypeSize: dynamicTypeSize)
        if reviewRegressionFixture {
            app.launchEnvironment["UITEST_REVIEW_REGRESSION_FIXTURE"] = "1"
        }
        if linkedWorkflowFixture {
            app.launchEnvironment["UITEST_LINKED_WORKFLOW_FIXTURE"] = "1"
        }
        app.launchEnvironment["UITEST_WORKFLOW_OPTIMIZATION_FIXTURE"] = workflowOptimizationFixture ? "1" : "0"
        if fieldReportFixture {
            app.launchEnvironment["UITEST_FIELD_REPORT_FIXTURE"] = "1"
        }
        if let cadSample {
            app.launchEnvironment["UITEST_CAD_SAMPLE_ID"] = cadSample.id.uuidString
            app.launchEnvironment["UITEST_CAD_SAMPLE_TYPE"] = cadSample.fileType
        }
        app.launchEnvironment["UITEST_DUO_WORKFLOW_FIXTURE"] = duoWorkflowFixture ? "1" : "0"
        app.launchEnvironment["UITEST_DUO_SCROLL_FIXTURE"] = duoScrollFixture ? "1" : "0"
        app.launch()
        return app
    }

    private func configureAnimationsAndTextSize(_ app: XCUIApplication, disableAnimations: Bool, dynamicTypeSize: String?) {
        // Forward the runner's explicit functional-test setting to each new app
        // process. Animation validation always uses the production transitions.
        let environment = ProcessInfo.processInfo.environment
        if disableAnimations || environment["UITEST_DISABLE_ANIMATIONS"] == "1",
           environment["UITEST_REQUIRE_ANIMATIONS"] != "1" {
            app.launchEnvironment["UITEST_DISABLE_ANIMATIONS"] = "1"
        }
        if let dynamicTypeSize = dynamicTypeSize ?? environment["UITEST_STANDARD_CONTENT_SIZE"] {
            app.configureTestContentSize(dynamicTypeSize)
        }
    }

    func tapPrimaryModule(_ app: XCUIApplication, name: String) {
        if tapSidebarModuleIfAvailable(app, name: name) { return }

        let compactMenu = app.descendants(matching: .any)["primary-module-menu"].firstMatch
        if compactMenu.exists, compactMenu.isHittable {
            compactMenu.tap()
            let option = app.buttons[name].firstMatch
            guard option.waitForExistence(timeout: 3), option.isHittable else {
                XCTFail("Missing primary module in navigation menu: \(name)")
                return
            }
            option.tap()
            return
        }

        let tabIdentifier = tabSymbol(for: name)

        if let tabIdentifier,
           app.tabBars.buttons[tabIdentifier].waitForExistence(timeout: 2) {
            app.tabBars.buttons[tabIdentifier].tap()
            return
        }

        let tabButton = app.tabBars.buttons[name]
        if tabButton.waitForExistence(timeout: 2) {
            tabButton.tap()
            return
        }

        let sidebarButton = app.buttons[name]
        if sidebarButton.waitForExistence(timeout: 2) {
            sidebarButton.tap()
            return
        }

        let sidebarText = app.staticTexts[name]
        if sidebarText.waitForExistence(timeout: 2) {
            sidebarText.tap()
        }
    }

    private func tapSidebarModuleIfAvailable(_ app: XCUIApplication, name: String) -> Bool {
        let moduleIDs = [
            "工作台": "dashboard", "Dashboard": "dashboard", "项目": "records", "Projects": "records",
            "工具箱": "checklist", "Toolbox": "checklist", "随手记": "quickNote", "Quick Notes": "quickNote",
            "我的": "profile", "My Profile": "profile"
        ]
        if let moduleID = moduleIDs[name] {
            let sidebarModule = app.buttons["primary-module-\(moduleID)"]
            // Compact iPad windows hide the global sidebar when Projects
            // opens its own list and detail columns.
            if UIDevice.current.userInterfaceIdiom == .pad && !sidebarModule.isHittable {
                let showSidebar = app.buttons.matching(NSPredicate(
                    format: "label IN %@", ["显示边栏", "Show Sidebar"]
                )).firstMatch
                if showSidebar.exists && showSidebar.isHittable {
                    showSidebar.tap()
                    XCTAssertTrue(sidebarModule.wait(for: \.isHittable, toEqual: true, timeout: 5))
                }
            }
            if sidebarModule.exists, sidebarModule.isHittable {
                sidebarModule.tap()
                return true
            }
        }
        return false
    }

    private func tabSymbol(for name: String) -> String? {
        switch name {
        case "工作台": "house.fill"
        case "项目": "building.2.fill"
        case "工具箱": "books.vertical.fill"
        case "随手记": "square.and.pencil"
        case "我的": "person.circle"
        default: nil
        }
    }

    func waitForPrimaryModule(_ app: XCUIApplication, name: String, timeout: TimeInterval = 5) -> Bool {
        if app.tabBars.buttons[name].waitForExistence(timeout: timeout) {
            return true
        }
        if app.buttons[name].waitForExistence(timeout: timeout) {
            return true
        }
        return app.staticTexts[name].waitForExistence(timeout: timeout)
    }

    func dismissFloatingKeyboardPreview(_ app: XCUIApplication) {
        // iPad's floating keypad captures taps and hides the form's other fields.
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let keypad = app.popovers.keys["1"]
        guard keypad.waitForExistence(timeout: 2) else { return }
        let regions = app.otherElements.matching(identifier: "PopoverDismissRegion")
        guard let dismiss = regions.allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            XCTFail("Floating keypad has no dismissal region")
            return
        }
        dismiss.tap()
        XCTAssertTrue(keypad.waitForNonExistence(timeout: 5))
    }

    func clearDataConfirmationAction(_ app: XCUIApplication, title: String) -> XCUIElement {
        let action = app.buttons[title]
        let form = app.scrollViews.containing(.textField, identifier: "确认删除数据").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            var viewport = form.frame.intersection(app.frame)
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists, keyboard.frame.intersects(viewport) {
                viewport.size.height = max(0, min(viewport.maxY, keyboard.frame.minY) - viewport.minY)
            }
            // AX can mark a clipped button hittable when only its top edge is visible.
            if action.exists, action.isHittable, viewport.insetBy(dx: 0, dy: 8).contains(action.frame) {
                return action
            }
            XCTAssertGreaterThan(viewport.height, 40)
            // Keep the drag above the keyboard, which can cover most of an iPhone form.
            let start = form.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.midX - form.frame.minX,
                dy: viewport.minY - form.frame.minY + viewport.height * 0.65
            ))
            let distance = min(140, viewport.height * 0.35)
            let direction: CGFloat = action.exists && action.frame.maxY < viewport.minY ? 1 : -1
            let end = start.withOffset(CGVector(dx: 0, dy: distance * direction))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTFail("Clear-data action is not fully visible: \(title)")
        return action
    }
}
