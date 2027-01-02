import XCTest
import UIKit

extension SitekeeperUITests {
    func testPhoneFieldTextPreferenceSurvivesRelaunchAndKeepsTabsReachable() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        var app = launchApp(resetState: true, dynamicTypeSize: "large")
        tapPrimaryModule(app, name: "我的")
        let setting = fieldTextSwitch(in: app)
        XCTAssertEqual(setting.value as? String, "0")
        let standardHeight = setting.frame.height
        attachScreenshot(app, named: "Standard text in quick settings")
        tapFieldTextSwitch(setting, expectedValue: "1")
        app.terminate()

        app = launchApp(dynamicTypeSize: "large")
        tapPrimaryModule(app, name: "我的")
        let restored = fieldTextSwitch(in: app)
        XCTAssertEqual(restored.value as? String, "1")
        XCTAssertGreaterThan(restored.frame.height, standardHeight)
        attachScreenshot(app, named: "Field text in quick settings after relaunch")
        let tabs = ["dashboard", "records", "checklist", "quickNote", "profile"].map {
            app.buttons["primary-module-\($0)"].firstMatch
        }
        XCTAssertTrue(tabs.last?.isSelected == true)
        for tab in tabs {
            XCTAssertTrue(tab.isHittable)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 44)
            XCTAssertGreaterThanOrEqual(tab.frame.width, 44)
        }
        for (a, b) in zip(tabs, tabs.dropFirst()) {
            XCTAssertLessThanOrEqual(a.frame.maxX, b.frame.minX + 1)
        }
        tapFieldTextSwitch(restored, expectedValue: "0")
    }

    private func fieldTextSwitch(in app: XCUIApplication) -> XCUIElement {
        let setting = app.switches["profile-field-large-text"].firstMatch
        for _ in 0..<6 {
            if setting.waitForExistence(timeout: 1), setting.isHittable { return setting }
            performSearchScroll(app, attempt: 0)
        }
        XCTAssertTrue(setting.isHittable)
        return setting
    }

    private func tapFieldTextSwitch(_ setting: XCUIElement, expectedValue: String) {
        let control = setting.switches.firstMatch
        if control.exists { control.tap() } else { setting.tap() }
        let change = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expectedValue), object: setting)
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 6), .completed)
    }

    private func launchLayoutDashboard(size: String, includeReminders: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-uitest-skip-onboarding", "-languageCode", "zh-Hans",
                               "-AppleLanguages", "(zh-Hans)", "-uitest-dynamic-type-size", size]
        app.launchEnvironment["UITEST_REPOSITORY_FIXTURE"] = "1"
        if includeReminders {
            app.launchEnvironment["UITEST_REPOSITORY_FINANCE_FIXTURE"] = "1"
            app.launchEnvironment["UITEST_REPOSITORY_WAREHOUSE_FIXTURE"] = "1"
            app.launchEnvironment["UITEST_REPOSITORY_MATERIAL_FIXTURE"] = "1"
            app.launchEnvironment["UITEST_REPOSITORY_QUOTE_FIXTURE"] = "1"
        }
        app.launch()
        return app
    }

    private func checkStackedQuickActions(_ titles: [String]) {
        let app = launchLayoutDashboard(size: "accessibility5")
        defer { app.terminate() }
        let page = app.scrollViews.containing(.button, identifier: "dashboard-more-overview").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        XCTAssertFalse(app.scrollViews["dashboard-ipad-header-scroll"].exists)
        let controls = titles.map { page.buttons[$0].firstMatch }
        for control in controls { XCTAssertTrue(control.waitForExistence(timeout: 5)) }
        for (first, second) in zip(controls, controls.dropFirst()) {
            XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY)
        }
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.74))
        let end = page.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.40))
        for control in controls {
            for _ in 0..<14 {
                if control.isHittable, page.frame.contains(control.frame) { break }
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(control.isHittable)
            XCTAssertTrue(page.frame.contains(control.frame))
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        }
        attachIPadLandscapeScreenshot(named: "iPad stacked quick actions with maximum text")
    }

    func testIPadLandscapeQuickActionsAreFullyVisible() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_LAYOUT"] == "1",
                          "Requires a dedicated iPad simulator and synthetic repository fixture.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        let titles = ["写日志", "加待办", "拍照片", "记账", "随手记", "扫票据"]
        checkStackedQuickActions(titles)
        let app = launchLayoutDashboard(size: "large")
        let header = app.scrollViews["dashboard-ipad-header-scroll"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        for title in titles {
            let action = header.buttons[title].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            XCTAssertTrue(action.isHittable, "Quick action must be reachable: \(title)")
            XCTAssertTrue(header.frame.contains(action.frame),
                          "Quick action must not be clipped by the header: \(title)")
        }
        attachIPadLandscapeScreenshot(named: "iPad landscape quick actions")
    }

    func testIPadAccessibilityNavigationKeepsModulesReachable() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_LAYOUT"] == "1",
                          "Requires the dedicated wide iPad simulator.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp(dynamicTypeSize: "accessibility5")
        for id in ["dashboard", "records", "checklist", "quickNote", "profile"] {
            let button = app.buttons["primary-module-\(id)"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            XCTAssertTrue(button.isHittable, "Navigation module must remain reachable: \(id)")
        }
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(app.staticTexts["工程工具箱"].firstMatch.waitForExistence(timeout: 8))
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.buttons["primary-module-dashboard"].isSelected)
        attachScreenshot(app, named: "iPad maximum text size navigation")
    }

    func testIPadDashboardRemindersAndIndependentPanesRemainUsable() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_IPAD_LAYOUT"] == "1",
                          "Requires the dedicated wide iPad simulator and synthetic repository fixture.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        // The minimum width of the independent layout scales with text.
        // Exercise both layouts regardless of the simulator's initial setting.
        let stacked = launchLayoutDashboard(size: "accessibility5", includeReminders: true)
        let reminders = stacked.buttons["dashboard-risk-expansion-toggle"]
        XCTAssertTrue(reminders.waitForExistence(timeout: 15))
        XCTAssertTrue(reminders.isHittable)
        XCTAssertTrue(stacked.buttons["dashboard-more-overview"].exists)
        XCTAssertFalse(stacked.scrollViews["dashboard-ipad-timeline-scroll"].exists)
        XCTAssertEqual(reminders.value as? String, "已收起")
        reminders.tap()
        XCTAssertEqual(reminders.value as? String, "已展开")
        XCTAssertTrue(stacked.buttons["dashboard-risk-missingReceipt"].waitForExistence(timeout: 5))
        attachScreenshot(stacked, named: "iPad stacked reminders with maximum text")
        reminders.tap()
        XCTAssertEqual(reminders.value as? String, "已收起")
        stacked.terminate()

        let app = launchLayoutDashboard(size: "large", includeReminders: true)
        checkIndependentDashboardPanes(app)
    }

    private func checkIndependentDashboardPanes(_ app: XCUIApplication) {
        let toggle = app.buttons["dashboard-risk-expansion-toggle"]
        let timeline = app.scrollViews["dashboard-ipad-timeline-scroll"]
        let overview = app.scrollViews["dashboard-ipad-overview-scroll"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        XCTAssertTrue(toggle.isHittable, "Reminders must fit inside the visible iPad workspace.")
        // On an 11-inch iPad the sidebar leaves less than the 820 points
        // required for independent panes. Use the full portrait workspace.
        let hideSidebar = app.buttons["隐藏边栏"].firstMatch
        let didHideSidebar = app.frame.width < 1024 && hideSidebar.isHittable
        if didHideSidebar { hideSidebar.tap() }
        defer {
            if didHideSidebar {
                if app.frame.width > app.frame.height {
                    rotateAndWaitForSceneResize(app, to: .portrait)
                }
                if !hideSidebar.isHittable {
                    let showSidebar = app.buttons["显示边栏"].firstMatch
                    XCTAssertTrue(showSidebar.wait(for: \.isHittable, toEqual: true, timeout: 5))
                    showSidebar.tap()
                }
                XCTAssertTrue(hideSidebar.wait(for: \.isHittable, toEqual: true, timeout: 5))
            }
        }
        assertIndependentScrolling(app, timeline: timeline, overview: overview, toggle: toggle)
        rotateAndWaitForSceneResize(app, to: .landscapeLeft)
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "已展开")
        XCTAssertTrue(timeline.isHittable)
        XCTAssertTrue(overview.isHittable)
        attachIPadLandscapeScreenshot(named: "iPad dashboard reminders and independent panes")
    }

    private func assertIndependentScrolling(
        _ app: XCUIApplication, timeline: XCUIElement, overview: XCUIElement, toggle: XCUIElement
    ) {
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(timeline.frame.height, 150)
        XCTAssertGreaterThan(overview.frame.height, 150)

        toggle.tap()
        XCTAssertTrue(app.buttons["dashboard-risk-missingReceipt"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dashboard-risk-missingTodayLog"].exists)

        let firstActivity = timeline.buttons.firstMatch
        XCTAssertTrue(firstActivity.waitForExistence(timeout: 5))
        let initialActivityY = firstActivity.frame.minY
        let todo = app.buttons["今日待办"].firstMatch
        XCTAssertTrue(todo.isHittable)
        let initialTodoY = todo.frame.minY
        timeline.swipeUp()
        XCTAssertLessThan(firstActivity.frame.minY, initialActivityY - 20)
        XCTAssertEqual(todo.frame.minY, initialTodoY, accuracy: 2,
                       "Scrolling the timeline must not move the overview pane.")
        XCTAssertTrue(toggle.isHittable)

        assertStackedBusinessCards(in: overview)
    }

    private func assertStackedBusinessCards(in overview: XCUIElement) {
        let core = overview.staticTexts["经营核心"].firstMatch
        let insights = overview.staticTexts["经营洞察"].firstMatch
        // The lazy grid may not have created the second row yet. Scroll this
        // pane only after checking that the timeline left the todo in place.
        let start = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50))
        for _ in 0..<12 {
            if insights.exists { break }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(core.waitForExistence(timeout: 5))
        XCTAssertTrue(insights.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(insights.frame.minY, core.frame.maxY,
                             "Narrow overview columns must stack the business cards.")
    }
}
