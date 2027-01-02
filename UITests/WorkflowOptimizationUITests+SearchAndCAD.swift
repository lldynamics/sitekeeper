import UIKit
import XCTest

extension SitekeeperUITests {
    func testDashboardProjectPickerCanReturnToAllProjects() {
        let app = launchApp(resetState: true, dynamicTypeSize: "large", workflowOptimizationFixture: true)
        openWorkflowDashboard(app)
        let picker = app.buttons["dashboard-project-picker"]
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let id = "60000000-0000-0000-0000-000000000002"
        let chip = app.buttons["dashboard-select-" + id]
        let all = app.buttons["dashboard-project-picker-all"]
        for project in ["60000000-0000-0000-0000-000000000001", id] {
            for prefix in ["dashboard-select-", "dashboard-detail-"] {
                let control = app.buttons[prefix + project]
                XCTAssertTrue(control.isHittable, prefix + project)
                XCTAssertTrue(app.frame.contains(control.frame), prefix + project)
                XCTAssertGreaterThanOrEqual(control.frame.width, 44)
                XCTAssertGreaterThanOrEqual(control.frame.height, 44)
            }
        }
        attachScreenshot(app, named: "Dashboard with all projects")
        picker.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected)
        let choice = app.buttons["dashboard-project-picker-" + id]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        XCTAssertTrue(chip.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue((picker.value as? String)?.contains("Workflow Beta") == true)
        attachScreenshot(app, named: "Dashboard focused on second project")
        picker.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertFalse(all.isSelected)
        all.tap()
        XCTAssertTrue(chip.wait(for: \.isSelected, toEqual: false, timeout: 5))
        XCTAssertFalse((picker.value as? String)?.contains("Workflow Beta") == true)
        XCTAssertFalse(app.buttons["dashboard-project-shortcuts"].exists)
    }

    func testProjectListSearchAndStatusStayInSync() {
        let app = launchApp(resetState: true, dynamicTypeSize: "large", workflowOptimizationFixture: true)
        tapPrimaryModule(app, name: "项目")
        let rows = app.buttons.matching(identifier: "project-list-row")
        let alpha = rows.matching(NSPredicate(format: "label CONTAINS %@", "Workflow Alpha")).firstMatch
        let beta = rows.matching(NSPredicate(format: "label CONTAINS %@", "Workflow Beta")).firstMatch
        XCTAssertTrue(alpha.waitForExistence(timeout: 12))
        XCTAssertTrue(beta.waitForExistence(timeout: 5))
        assertProjectFiltersFit(app)
        attachScreenshot(app, named: "Project list and filters")
        let field = app.textFields["搜项目、地点、客户或负责人"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        waitForStableControl(field, in: app, forInput: true)
        field.typeText("North")
        let suggestion = app.buttons["search-suggestion-project-60000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 6))
        XCTAssertTrue(alpha.exists)
        XCTAssertFalse(beta.exists)
        XCTAssertTrue(alpha.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["project-show-filters"].isHittable)
        XCTAssertTrue(alpha.label.contains("缺票 1"))
        if app.keyboards.firstMatch.exists {
            XCTAssertFalse(alpha.frame.intersects(app.keyboards.firstMatch.frame), "The keyboard covers the first project's status or badges.")
        }
        // XCTest can still read the old hierarchy while another window is
        // in front. Check the keyboard layout and tap in the active scene.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        waitForStableControl(suggestion, in: app)
        attachScreenshot(app, named: "Project location search")
        suggestion.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Workflow Alpha"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        let paused = app.buttons["project-status-暂停"]
        XCTAssertTrue(paused.wait(for: \.isHittable, toEqual: true, timeout: 5))
        paused.tap()
        XCTAssertTrue(app.staticTexts["没有匹配项目"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(suggestion.exists)
        XCTAssertFalse(alpha.exists || beta.exists)
        app.buttons["project-list-clear-all"].tap()
        XCTAssertTrue(alpha.waitForExistence(timeout: 5))
        XCTAssertTrue(beta.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["project-status-all"].isSelected)
        checkSelectedProjectOnPad(app, appearance: "light")
    }

    func testEnglishProjectSearchAndClearInDarkMode() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-uitest-skip-onboarding", "-uitest-reset-state",
                               "-languageCode", "en", "-AppleLanguages", "(en)", "-appearanceMode", "dark"]
        app.launchEnvironment["UITEST_WORKFLOW_OPTIMIZATION_FIXTURE"] = "1"
        app.launchEnvironment["UITEST_RESET_STATE"] = "1"
        app.configureTestContentSize("large")
        app.launch()
        XCTAssertTrue(app.buttons["dashboard-project-picker"].waitForExistence(timeout: 15))
        attachScreenshot(app, named: "English dashboard in dark mode")
        tapPrimaryModule(app, name: "Projects")
        let field = app.textFields["Project, location, client or manager"].firstMatch
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        assertProjectFiltersFit(app)
        attachScreenshot(app, named: "English project filters in dark mode")
        field.tap()
        waitForStableControl(field, in: app, forInput: true)
        field.typeText("South")
        let suggestion = app.buttons["search-suggestion-project-60000000-0000-0000-0000-000000000002"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 6))
        let rows = app.buttons.matching(identifier: "project-list-row")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("Workflow Beta"))
        let clear = app.buttons["Clear Search"].firstMatch
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        XCTAssertTrue(suggestion.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        let filters = app.buttons["project-show-filters"]
        // Removing the clear button also moves the trailing filter control.
        waitForStableControl(filters, in: app)
        XCTAssertTrue(filters.isHittable)
        filters.tap()
        XCTAssertTrue(app.buttons["project-status-all"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        assertProjectFiltersFit(app)
        checkSelectedProjectOnPad(app, appearance: "dark")
    }

    private func checkSelectedProjectOnPad(_ app: XCUIApplication, appearance: String) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let row = app.buttons.matching(identifier: "project-list-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Workflow Alpha")).firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Workflow Alpha"].waitForExistence(timeout: 8))
        XCTAssertTrue(row.wait(for: \.isSelected, toEqual: true, timeout: 5))
        attachScreenshot(app, named: "Selected project with risks in " + appearance)
    }

    private func assertProjectFiltersFit(_ app: XCUIApplication) {
        var frames: [CGRect] = []
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        for key in ["all", "进行中", "暂停", "已完成", "已结算", "已归档"] {
            let control = app.buttons["project-status-" + key]
            XCTAssertTrue(control.isHittable, key)
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(frame.height, 44, key)
            XCTAssertGreaterThanOrEqual(frame.width, 44, key)
            let words = control.label.split(separator: " ")
            XCTAssertFalse(words.isEmpty, key)
            let widestWord = words.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            let paddingAndMark: CGFloat = control.isSelected ? 26 : 12
            XCTAssertGreaterThanOrEqual(frame.width, widestWord + paddingAndMark, "Status label wraps inside a word: \(key)")
            XCTAssertTrue(app.frame.contains(frame), key)
            XCTAssertFalse(frames.contains { $0.intersects(frame.insetBy(dx: 1, dy: 1)) }, key)
            frames.append(frame)
        }
    }

    func testBusinessSearchFiltersByProjectAndTypeAndOpensExactQuote() {
        var app = launchWorkflowApp(resetState: true)
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "SharedSearch")
        let firstID = "search-suggestion-quote-60000000-0000-0000-0000-000000000010"
        let secondID = "search-suggestion-quote-60000000-0000-0000-0000-000000000011"
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[secondID].exists)
        selectWorkflowSearchFilter(app, kind: "category", optionID: "dashboard-search-category-option-financial", title: "财务记录")
        XCTAssertFalse(app.buttons[firstID].exists)
        selectWorkflowSearchFilter(app, kind: "category", optionID: "dashboard-search-category-option-quote", title: "预结算信息")
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 5))
        selectWorkflowSearchFilter(app, kind: "project", optionID: "dashboard-search-project-option-60000000-0000-0000-0000-000000000001", title: "Workflow Alpha")
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[secondID].exists)
        app.buttons[firstID].tap()
        let opened = app.navigationBars["编辑报价"].waitForExistence(timeout: 8)
        attachScreenshot(app, named: "Search quote destination")
        if !opened { print("Quote destination hierarchy: \(app.debugDescription)") }
        XCTAssertTrue(opened)
        XCTAssertEqual(app.textFields["项目名称"].value as? String, "SharedSearch")
        attachScreenshot(app, named: "Search project and type filters open exact quote")
        let save = app.buttons["business-form-save"]
        XCTAssertTrue(save.isEnabled)
        let name = app.textFields["项目名称"]
        name.tap()
        waitForStableControl(name, in: app, forInput: true)
        name.typeText(" Revised")
        XCTAssertEqual(name.value as? String, "SharedSearch Revised")
        tapEditorAction(save, in: app)
        XCTAssertTrue(app.navigationBars["编辑报价"].waitForNonExistence(timeout: 8))
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "SharedSearch")
        // Suggestions are published asynchronously after the restarted app loads.
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[secondID].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-suggestion-quote-")).count, 2)
        XCTAssertEqual(app.buttons.matching(identifier: firstID).count, 1)
        let restoredTitle = app.buttons[firstID].label
        if !restoredTitle.contains("SharedSearch Revised") {
            attachInterfaceSnapshot(app, named: "Quote results after save and immediate restart")
        }
        XCTAssertTrue(restoredTitle.contains("SharedSearch Revised"), "Restored quote label: \(restoredTitle)")
        app.buttons[firstID].tap()
        XCTAssertTrue(app.navigationBars["编辑报价"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["项目名称"].value as? String, "SharedSearch Revised")
    }

    func testBusinessSearchOpensExactFinancialRecord() {
        assertWorkflowSearchDestination(keyword: "INV-WORKFLOW-001", category: "financial", suffix: "020", title: "编辑账目")
    }

    func testBusinessSearchOpensExactHistoricalDrawing() {
        assertWorkflowSearchDestination(keyword: "DWG-WORKFLOW-001", category: "drawing", suffix: "040", title: "图纸详情")
    }

    func testDashboardCADOpensFilePickerWithoutProject() {
        let app = launchApp()
        tapPrimaryModule(app, name: "工作台")
        let shortcut = app.buttons["dashboard-cad-open"]
        XCTAssertTrue(shortcut.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(shortcut.label, "CAD 看图")
        XCTAssertTrue(app.buttons["dashboard-privacy-mask-toggle"].isHittable)
        shortcut.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        // The Files extension publishes its controls before the presentation animation finishes.
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(shortcut.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testCADSearchAndMarkupAccessibilityLabels() {
        let app = openCADSample(UUID(), create: "dxf")
        app.buttons["cad-preview-search"].tap()
        let close = app.buttons["cad-preview-search-close"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(close.label, "关闭")
        XCTAssertEqual(app.buttons["cad-preview-search-previous"].label, "上一个搜索结果")
        XCTAssertEqual(app.buttons["cad-preview-search-next"].label, "下一个搜索结果")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.buttons["cad-preview-markup"].tap()
        let blue = app.buttons["cad-markup-color-blue"]
        XCTAssertTrue(blue.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(app.buttons["cad-markup-color-red"].label, "红色")
        XCTAssertEqual(blue.label, "蓝色")
        blue.tap()
        XCTAssertTrue(blue.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["cad-markup-color-red"].isSelected)
    }

    func testCADMarkupSurvivesDWGReopen() {
        let id = UUID()
        let note = "Verify-" + id.uuidString.prefix(8)
        var app = openCADSample(id, create: "dwg")
        app.buttons["cad-preview-markup"].tap()
        let textTool = app.buttons.matching(NSPredicate(format: "label == %@", "文字")).firstMatch
        XCTAssertTrue(textTool.waitForExistence(timeout: 5))
        textTool.tap()
        app.otherElements["cad-preview-canvas"].coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.3)).tap()
        let alert = app.alerts["添加批注文字"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.typeText(note)
        let filled = alert.textFields.matching(NSPredicate(format: "value == %@", note)).firstMatch
        XCTAssertTrue(filled.waitForExistence(timeout: 5))
        let confirm = alert.buttons["确定"]
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts[note].firstMatch.waitForExistence(timeout: 5))
        attachScreenshot(app, named: "DWG markup before close")
        closeCAD(app)
        app.terminate()

        app = openCADSample(id)
        XCTAssertTrue(app.staticTexts[note].firstMatch.waitForExistence(timeout: 5))
        app.buttons["cad-preview-markup"].tap()
        app.buttons["批注管理"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["批注管理"].waitForExistence(timeout: 5))
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", note))
        revealSheetRow(saved.firstMatch, in: app)
        XCTAssertEqual(saved.count, 1)
        attachScreenshot(app, named: "DWG markup restored once")
    }

    func testCADMeasurementSurvivesDXFReopenAndTextSearch() {
        let id = UUID()
        var app = openCADSample(id, create: "dxf")
        app.buttons["cad-preview-measure"].tap()
        XCTAssertTrue(app.buttons["测量记录"].firstMatch.waitForExistence(timeout: 5))
        let tips = app.buttons["cad-dismiss-measure-tips"]
        if tips.waitForExistence(timeout: 2) {
            tips.tap()
            XCTAssertTrue(tips.waitForNonExistence(timeout: 3))
        }
        let canvas = app.otherElements["cad-preview-canvas"]
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.42)).tap()
        attachScreenshot(app, named: "DXF measurement tools")
        app.buttons["测量记录"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["测量记录"].waitForExistence(timeout: 5))
        let save = app.buttons["保存"].firstMatch
        revealSheetRow(save, in: app)
        save.tap()
        let positiveTotal = NSPredicate(format: "label BEGINSWITH '净面积 ' AND NOT (label ENDSWITH '独立线长 0.000 m')")
        let total = app.staticTexts.matching(positiveTotal).firstMatch
        revealSheetRow(total, in: app)
        let original = total.label
        app.navigationBars["测量记录"].buttons["关闭"].tap()
        closeCAD(app)
        app.terminate()

        app = openCADSample(id)
        app.buttons["cad-preview-measure"].tap()
        XCTAssertFalse(app.buttons["cad-dismiss-measure-tips"].exists)
        app.buttons["测量记录"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["测量记录"].waitForExistence(timeout: 5))
        revealSheetRow(app.staticTexts[original].firstMatch, in: app)
        attachScreenshot(app, named: "DXF measurement restored")
        app.navigationBars["测量记录"].buttons["关闭"].tap()
        app.buttons["cad-preview-measure"].tap()
        app.buttons["cad-preview-search"].tap()
        let query = app.textFields["cad-preview-search-input"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("AL1\n")
        let count = app.staticTexts["cad-preview-search-count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1/1", timeout: 8))
        attachScreenshot(app, named: "DXF text located")
    }

    private func revealSheetRow(_ row: XCUIElement, in app: XCUIApplication) {
        // Large Dynamic Type can move form rows below the iPad sheet's visible area.
        for attempt in 0..<5 {
            if row.exists && row.isHittable { break }
            performSearchScroll(app, attempt: attempt)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.isHittable)
    }

    private func openCADSample(_ id: UUID, create fileType: String? = nil) -> XCUIApplication {
        // The second launch receives no fixture arguments. Only persisted data can satisfy the lookup.
        let app = launchApp(workflowOptimizationFixture: fileType != nil,
                            cadSample: fileType.map { (id, $0) })
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "CAD-" + id.uuidString.prefix(8))
        let drawing = app.buttons["search-suggestion-drawing-\(id.uuidString)"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 8))
        drawing.tap()
        XCTAssertTrue(app.navigationBars["图纸详情"].waitForExistence(timeout: 8))
        let preview = app.buttons["drawing-cad-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(preview.isHittable)
        if fileType == "dwg" { attachScreenshot(app, named: "CAD drawing actions above register") }
        preview.tap()
        XCTAssertTrue(app.buttons["cad-preview-fit"].waitForExistence(timeout: 15))
        let canvas = app.otherElements["cad-preview-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(canvas.frame), "Canvas outside window: \(canvas.frame)")
        XCTAssertTrue(app.buttons["cad-preview-markup"].isHittable)
        return app
    }

    private func closeCAD(_ app: XCUIApplication) {
        app.buttons["app-cad-preview-close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["cad-preview-fit"].waitForNonExistence(timeout: 8))
    }

    func testBusinessSearchOpensExactDocument() {
        assertWorkflowSearchDestination(keyword: "DOC-WORKFLOW-001", category: "document", suffix: "030", title: "扫描件详情")
    }

    private func selectWorkflowSearchFilter(_ app: XCUIApplication, kind: String, optionID: String, title: String) {
        // A tall nested menu can run out of room above a docked iPad keyboard.
        dismissPadKeyboardIfVisible(app)
        let separateFilter = app.buttons["dashboard-search-\(kind)-filter"]
        if separateFilter.exists && separateFilter.isHittable {
            separateFilter.tap()
        } else {
            let combinedFilter = app.buttons["dashboard-search-combined-filter"]
            XCTAssertTrue(combinedFilter.waitForExistence(timeout: 5))
            combinedFilter.tap()
            let submenu = app.buttons["dashboard-search-\(kind)-submenu"]
            XCTAssertTrue(submenu.waitForExistence(timeout: 5))
            submenu.tap()
        }
        // UIKit can expose nested SwiftUI menu actions by title without their identifier.
        let option = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", optionID, title)).firstMatch
        if kind == "category", !option.waitForExistence(timeout: 1) || !option.isHittable {
            revealCategoryOption(option, in: app)
        }
        let optionExists = option.waitForExistence(timeout: 5)
        if !optionExists { print("Search filter hierarchy for \(title): \(app.debugDescription)") }
        XCTAssertTrue(optionExists, title)
        option.tap()
    }

    private func revealCategoryOption(_ option: XCUIElement, in app: XCUIApplication) {
        // The nested system menu loads its rows lazily. Its collection view can
        // report the entire content height, so drag within the first visible rows.
        let first = app.buttons["全部类型"].firstMatch
        guard first.waitForExistence(timeout: 3), first.isHittable else { return }
        let row = first.frame
        let end = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: row.midX - app.frame.minX, dy: row.midY - app.frame.minY))
        let start = end.withOffset(CGVector(dx: 0, dy: 2 * row.height))
        for _ in 0..<8 {
            if option.exists && option.isHittable { return }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
    }

    private func assertWorkflowSearchDestination(keyword: String, category: String, suffix: String, title: String) {
        let app = launchWorkflowApp(resetState: true)
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: keyword)
        let result = app.buttons["search-suggestion-\(category)-60000000-0000-0000-0000-000000000\(suffix)"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), keyword)
        result.tap()
        let opened = app.navigationBars[title].waitForExistence(timeout: 8)
        attachScreenshot(app, named: "Search exact record \(category)")
        if !opened { print("Search destination hierarchy: \(app.debugDescription)") }
        XCTAssertTrue(opened, keyword)
        if category == "document" {
            let reference = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", keyword)).firstMatch
            revealSheetRow(reference, in: app)
        }
    }
}
