import XCTest
import UIKit
#if targetEnvironment(simulator)
import AVFoundation
#endif

extension SitekeeperUITests {
    func testLanguageSwitchUpdatesGlobalNavigationWithoutRestart() {
        let app = launchPresentationApp()
        func switchLanguage(from module: String, to choice: String, nav: String) {
            tapPrimaryModule(app, name: module)
            let picker = element(app, identifier: "profile-language-picker", scrollingAttempts: 6)
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            picker.tap()
            app.buttons[choice].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[nav].waitForExistence(timeout: 5))
        }
        switchLanguage(from: "我的", to: "English", nav: "My Profile")
        XCTAssertTrue(app.staticTexts["App language updated."].exists)
        tapPrimaryModule(app, name: "Toolbox")
        XCTAssertTrue(app.staticTexts["Watermark Camera"].firstMatch.waitForExistence(timeout: 5))
        switchLanguage(from: "My Profile", to: "繁體中文", nav: "我的")
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(app.staticTexts["浮水印相機"].firstMatch.waitForExistence(timeout: 5))
        switchLanguage(from: "我的", to: "简体中文", nav: "我的")
        let list: XCUIElement = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app
        XCTAssertTrue(waitForElementByScrollingDown(app.links["profile-rate-app-link"].firstMatch, in: list, attempts: 12))
        XCTAssertTrue(app.buttons["profile-share-app-button"].firstMatch.exists || app.buttons["推荐给工友"].firstMatch.exists)
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 5))
    }

    func testIPadProjectWorkspaceKeepsGlobalModuleSidebar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchPresentationApp()
        tapPrimaryModule(app, name: "项目")
        let create = app.buttons["project-create-open"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(create.label, "新建项目")
        XCTAssertGreaterThanOrEqual(create.frame.width, 44)
        XCTAssertGreaterThanOrEqual(create.frame.height, 44)
        XCTAssertFalse(create.frame.intersects(app.buttons["project-file-browser-entry"].frame))
        for tab in ["工作台", "项目", "工具箱", "随手记", "我的"] {
            XCTAssertTrue(app.buttons[tab].firstMatch.isHittable, "Global module missing: \(tab)")
        }
        XCTAssertFalse(app.buttons["project-workspace-modules"].exists)
        attachIPadLandscapeScreenshot(named: "iPad global sidebar with project list and detail")
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 5))
    }

    func testThemeSwitchKeepsNavigationUsable() {
        let app = launchPresentationApp()
        tapPrimaryModule(app, name: "我的")
        app.buttons["profile-theme-picker"].tap()
        app.buttons["晴空蓝"].firstMatch.tap()
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Dashboard sky blue theme")
        tapPrimaryModule(app, name: "我的")
        app.buttons["profile-theme-picker"].tap()
        app.buttons["暖橙"].firstMatch.tap()
        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Dashboard warm amber theme")
    }

    func testIPadProjectSelectionAndDraftSurviveRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchPresentationApp()
        tapPrimaryModule(app, name: "项目")
        app.buttons["project-create-open"].tap()
        let field = app.textFields["project-create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Three Column Project")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Three Column Project")
        tapEditorAction(app.buttons["project-create-submit"], in: app)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        selectCreatedProjectWithBackupTip(app, named: "Three Column Project")
        XCTAssertTrue(app.navigationBars["Three Column Project"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.navigationBars["Three Column Project"].waitForExistence(timeout: 5))
        attachIPadLandscapeScreenshot(named: "Selected project in three columns after rotation")
        tapPrimaryModule(app, name: "工作台")
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.navigationBars["Three Column Project"].waitForExistence(timeout: 5))
    }

    private func launchPresentationApp() -> XCUIApplication {
        let app = XCUIApplication()
        // A -languageCode launch override would mask writes from the actual picker.
        app.launchArguments = ["-uitest-skip-onboarding", "-uitest-reset-state", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        return app
    }

    func testIPadRepeatedProjectDetailSectionJumps() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SITEKEEPER_DEMO_DETAIL_NAV"] == "1",
                          "Requires the dedicated iPad with the existing synthetic demonstration project.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let isolated = ProcessInfo.processInfo.environment["UITEST_VALIDATION_ISOLATED"] == "1"
        let app = launchApp(resetState: isolated, reviewRegressionFixture: isolated)
        tapPrimaryModule(app, name: "项目")
        let project = isolated ? app.staticTexts["Review Site A"].firstMatch :
            app.buttons.matching(identifier: "project-list-row")
                .matching(NSPredicate(format: "label CONTAINS %@", "青禾社区配套工程（演示）")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()

        let picker = app.segmentedControls["项目详情焦点"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        let identifiedList = app.collectionViews["project-detail-list"]
        let list = identifiedList.exists ? identifiedList : app.collectionViews["project-workspace-detail"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))

        // In a narrow third column only the selected section is rendered and
        // the picker scrolls with the list. Exercise that path before widening.
        if list.frame.width < 600 {
            verifyCompactSectionChanges(app, picker: picker, list: list)
            rotateAndWaitForSceneResize(app, to: .landscapeLeft)
        }
        XCTAssertGreaterThanOrEqual(list.frame.width, 600)
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        verifyRepeatedSectionJumps(app, picker: picker, list: list)
    }

    private func verifyCompactSectionChanges(_ app: XCUIApplication, picker: XCUIElement, list: XCUIElement) {
        for (label, anchor) in [("成本", "finance"), ("现场", "records")] {
            picker.buttons[label].tap()
            let section = app.staticTexts["project-detail-section-\(anchor)"]
            XCTAssertTrue(section.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(list.frame.intersects(section.frame))
            for _ in 0..<8 {
                if picker.exists, picker.isHittable { break }
                list.swipeDown()
            }
            XCTAssertTrue(picker.buttons[label].isSelected)
            picker.buttons["概览"].tap()
            XCTAssertTrue(picker.buttons["概览"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
    }

    private func verifyRepeatedSectionJumps(_ app: XCUIApplication, picker: XCUIElement, list: XCUIElement) {
        func sectionIsVisible(_ header: XCUIElement) -> Bool {
            header.exists && header.isHittable && header.frame.height > 0
                && header.frame.intersects(list.frame)
                && picker.exists && header.frame.midY > picker.frame.maxY
        }

        func assertVisible(_ anchor: String, label: String) {
            let header = app.staticTexts["project-detail-section-\(anchor)"]
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                sectionIsVisible(header)
            }, object: nil)
            let result = XCTWaiter.wait(for: [visible], timeout: 8)
            if result != .completed { attachScreenshot(app, named: "Section jump failed \(label)") }
            XCTAssertEqual(result, .completed, "Expected the \(label) section to be visible")
        }

        func manuallyReturnToOverview() {
            let overview = app.staticTexts["project-detail-section-overview"]
            for _ in 0..<20 {
                if sectionIsVisible(overview) { break }
                list.swipeDown(velocity: .fast)
            }
            assertVisible("overview", label: "overview after manual scroll")
            let overviewSelected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true"), object: picker.buttons["概览"]
            )
            XCTAssertEqual(XCTWaiter.wait(for: [overviewSelected], timeout: 5), .completed)
        }

        picker.buttons["成本"].tap()
        assertVisible("finance", label: "first cost selection")
        attachScreenshot(app, named: "First cost selection")
        manuallyReturnToOverview()
        attachScreenshot(app, named: "Manually returned to overview")
        picker.buttons["成本"].tap()
        assertVisible("finance", label: "repeated cost selection")
        attachScreenshot(app, named: "Repeated cost selection")

        picker.buttons["现场"].tap()
        assertVisible("records", label: "first site selection")
        manuallyReturnToOverview()
        picker.buttons["现场"].tap()
        assertVisible("records", label: "repeated site selection")
        attachScreenshot(app, named: "Repeated site selection")
    }

    func testIPadProjectDetailHasNoBlankCardsAndSectionJumpsWork() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "项目")
        let project = app.staticTexts["Review Site A"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        let list = app.collectionViews["project-workspace-detail"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        assertVisibleProjectCardsHaveContent(list)

        let picker = app.segmentedControls["项目详情焦点"]
        XCTAssertTrue(picker.exists)
        let summaryTitle = list.staticTexts["Review Site A"].firstMatch
        assertOverviewTitleVisible(summaryTitle, below: picker, in: list)
        for (title, anchor) in [("现场", "records"), ("资料", "assets"), ("成本", "finance"),
                                ("时间线", "timeline"), ("概览", "overview")] {
            picker.buttons[title].tap()
            let header = app.staticTexts["project-detail-section-\(anchor)"]
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: header)
            let jumpResult = XCTWaiter.wait(for: [visible], timeout: 8)
            if jumpResult != .completed { attachInterfaceSnapshot(app, named: "Section jump failed: \(title)") }
            XCTAssertEqual(jumpResult, .completed, "Section jump failed: \(title)")
            assertVisibleProjectCardsHaveContent(list)
        }

        assertOverviewTitleVisible(summaryTitle, below: picker, in: list)
        assertProjectEntryShortcuts(in: list)
        attachIPadLandscapeScreenshot(named: "iPad detail without blank anchor cards")
        if ProcessInfo.processInfo.environment["UITEST_NATIVE_CAPTURE_WINDOW"] == "1" {
            FileHandle.standardOutput.write(Data("SITEKEEPER_STABLE_RAW_READY\n".utf8))
            let captureWindow = expectation(description: "Keep project detail foreground for raw capture")
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { captureWindow.fulfill() }
            wait(for: [captureWindow], timeout: 15)
        }
    }

    private func assertOverviewTitleVisible(
        _ title: XCUIElement, below picker: XCUIElement, in list: XCUIElement,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertTrue(list.frame.contains(title.frame), file: file, line: line)
        XCTAssertGreaterThan(title.frame.minY, picker.frame.maxY, file: file, line: line)
    }

    private func assertVisibleProjectCardsHaveContent(_ list: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let cells = list.cells.allElementsBoundByIndex.filter {
            $0.frame.height >= 30 && $0.frame.width > 100 && $0.frame.intersects(list.frame)
        }
        XCTAssertFalse(cells.isEmpty, "Expected visible content cards", file: file, line: line)
        let contentTypes: [XCUIElement.ElementType] = [.staticText, .button, .image, .textField, .textView, .picker, .switch]
        for cell in cells {
            let hasContent = !cell.label.isEmpty || contentTypes.contains { cell.descendants(matching: $0).count > 0 }
            XCTAssertTrue(hasContent, "Empty visible project card at \(cell.frame)", file: file, line: line)
        }
    }
}

extension SitekeeperUITests {
    func testProjectDetailFieldActionsAtMaximumTextSize() {
        let previous = XCUIDevice.shared.orientation
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if XCUIDevice.shared.orientation != previous { XCUIDevice.shared.orientation = previous } }
        let app = launchApp(resetState: true, dynamicTypeSize: "accessibility5", reviewRegressionFixture: true)
        let navigation = app.buttons.matching(NSPredicate(format: "identifier IN %@",
                                                         ["primary-module-menu", "primary-module-records"])).firstMatch
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        tapPrimaryModule(app, name: "项目")
        openReviewProjectDetail(app)
        for (action, label, title) in [("log", "写日志", "写日志"), ("finance", "记账", "项目记账")] {
            let control = fieldAction(app, action, label: label)
            if action == "log" {
                let name = "Project field actions at maximum text size"
                if UIDevice.current.userInterfaceIdiom == .pad {
                    attachIPadLandscapeScreenshot(named: name)
                } else {
                    attachScreenshot(app, named: name)
                }
            }
            control.tap()
            let sheet = app.navigationBars[title]
            XCTAssertTrue(sheet.waitForExistence(timeout: 8))
            let save = app.buttons["business-form-save"]
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertFalse(save.isEnabled)
            tapEditorAction(sheet.buttons["取消"], in: app)
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 8))
        }
        let camera = fieldAction(app, "camera", label: "拍照")
        XCTAssertTrue(camera.isEnabled)
        #if targetEnvironment(simulator)
        // Exercise the app's unavailable-camera path without requesting camera access.
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) == nil else {
            return XCTFail("Camera fallback requires a simulator without a rear camera")
        }
        camera.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.staticTexts["当前设备不可用相机。"].waitForExistence(timeout: 10))
        alert.buttons["知道了"].tap()
        let form = app.collectionViews["watermark-camera-form"]
        let project = form.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", "Review Site A", "Review Site A"
        )).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 8))
        #endif
    }

    private func fieldAction(_ app: XCUIApplication, _ id: String, label: String) -> XCUIElement {
        let control = app.buttons["project-detail-field-\(id)"]
        let strip = app.scrollViews["project-detail-field-actions-scroll"]
        if !control.exists { _ = strip.waitForExistence(timeout: 3) }
        if strip.exists {
            let viewport = strip.frame.intersection(app.frame).insetBy(dx: -1, dy: -1)
            for _ in 0..<3 {
                if control.exists, control.isHittable, viewport.contains(control.frame) { break }
                if control.exists, control.frame.minX < viewport.minX { strip.swipeRight() } else { strip.swipeLeft() }
            }
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            XCTAssertTrue(viewport.contains(control.frame))
        }
        waitForStableControl(control, in: app)
        XCTAssertEqual(control.label, label)
        XCTAssertEqual(control.value as? String, "Review Site A")
        XCTAssertGreaterThanOrEqual(control.frame.width, 44)
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        XCTAssertGreaterThan(control.frame.midY, app.frame.midY)
        XCTAssertTrue(app.frame.contains(control.frame))
        let menu = app.buttons["primary-module-menu"]
        if menu.exists { XCTAssertLessThanOrEqual(control.frame.maxY, menu.frame.minY) }
        return control
    }

    func testIPadReturnsToProjectFilterAndDetailMode() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let previous = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = previous }
        let app = launchApp(resetState: true, dynamicTypeSize: "large", reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "项目")
        let active = app.buttons["project-status-进行中"]
        XCTAssertTrue(active.wait(for: \.isHittable, toEqual: true, timeout: 10))
        active.tap()
        XCTAssertTrue(active.wait(for: \.isSelected, toEqual: true, timeout: 5))
        openReviewProjectDetail(app)
        let finance = app.segmentedControls["项目详情焦点"].buttons["成本"]
        let summary = app.staticTexts["project-detail-section-finance"]
        XCTAssertTrue(finance.wait(for: \.isHittable, toEqual: true, timeout: 8))
        finance.tap()
        XCTAssertTrue(summary.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(finance.isSelected)

        tapPrimaryModule(app, name: "工作台")
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 8))
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.navigationBars["Review Site A"].waitForExistence(timeout: 8))
        XCTAssertTrue(active.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(summary.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertTrue(finance.isSelected)
    }

    func testIPadReturnsToSelectedToolAndSearch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let previous = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = previous }
        let app = launchApp(resetState: true, dynamicTypeSize: "large")
        tapPrimaryModule(app, name: "工具箱")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 8))
        search.tap()
        waitForStableControl(search, in: app, forInput: true)
        search.typeText("dizhuan")
        let result = app.buttons["tool-search-calc-地砖排料"]
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 8))
        result.tap()
        let calculator = app.navigationBars["地砖排料"]
        XCTAssertTrue(calculator.waitForExistence(timeout: 8))
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.buttons["project-create-open"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(calculator.waitForExistence(timeout: 8))
        returnFromPreview(calculator, in: app)
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(search.value as? String, "dizhuan")
    }

    private func openReviewProjectDetail(_ app: XCUIApplication) {
        let project = app.buttons.matching(identifier: "project-list-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Review Site A")).firstMatch
        XCTAssertTrue(project.wait(for: \.isHittable, toEqual: true, timeout: 10))
        project.tap()
        XCTAssertTrue(app.navigationBars["Review Site A"].waitForExistence(timeout: 8))
    }
}

extension SitekeeperUITests {
    @MainActor
    func rotateAndVerifySupportedSceneGeometry(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            rotateAndWaitForSceneResize(app, to: orientation)
            return
        }
        // The app intentionally supports portrait only on iPhone. Rotating the
        // device must keep that scene geometry while callers verify editor state.
        let window = app.windows.firstMatch
        let before = window.frame
        XCTAssertLessThan(before.width, before.height)
        XCUIDevice.shared.orientation = orientation
        XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
        let after = window.frame
        XCTAssertEqual(after.width, before.width, accuracy: 1)
        XCTAssertEqual(after.height, before.height, accuracy: 1)
        XCTAssertLessThan(after.width, after.height)
        let evidence = XCTAttachment(string: "Requested device orientation: \(orientation.rawValue); actual: \(XCUIDevice.shared.orientation.rawValue); scene before: \(before); after: \(after)")
        evidence.name = "iPhone portrait lock during device orientation change"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
