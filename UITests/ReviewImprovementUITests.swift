import XCTest
import UIKit

extension SitekeeperUITests {
    func testFileSearchOpensFileOnlyMatchAndKeepsIPadSelectionAfterRotation() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts["Review Site A"].firstMatch.waitForExistence(timeout: 10))
        let browser = app.buttons["project-file-browser-entry"]
        XCTAssertTrue(browser.waitForExistence(timeout: 5))
        browser.tap()
        let search = app.textFields["搜索项目或资料文件"].firstMatch
        if UIDevice.current.userInterfaceIdiom == .pad, !search.exists {
            let sidebar = app.navigationBars["文件预览"].buttons["显示边栏"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
            sidebar.tap()
            let projectSidebar = app.navigationBars["文件分类"].buttons["显示边栏"]
            XCTAssertTrue(projectSidebar.waitForExistence(timeout: 5))
            projectSidebar.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Acceptance")

        if UIDevice.current.userInterfaceIdiom == .pad {
            assertIPadFileSearchSelectionAndPreview(app)
        } else {
            let actions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "project-file-actions-")).firstMatch
            XCTAssertTrue(actions.waitForExistence(timeout: 10))
            actions.tap()
            let preview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "project-file-preview-")).firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            preview.tap()
            assertPDFPreviewPagingAndClose(app)
            XCTAssertTrue(app.staticTexts["Review Acceptance"].firstMatch.waitForExistence(timeout: 5))
        }
    }

    private func assertIPadFileSearchSelectionAndPreview(_ app: XCUIApplication) {
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "project-file-result-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        let previewID = result.identifier.replacingOccurrences(of: "project-file-result-", with: "project-file-preview-")
        result.tap()
        let hideKeyboard = app.keyboards.buttons["隐藏键盘"].firstMatch
        if hideKeyboard.exists && hideKeyboard.isHittable { hideKeyboard.tap() }
        let selected = app.staticTexts["project-file-selected-title"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.label, "Review Acceptance")
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        if !selected.wait(for: \.isHittable, toEqual: true, timeout: 2) {
            let sidebar = app.buttons["隐藏边栏"].firstMatch
            if sidebar.exists && sidebar.isHittable { sidebar.tap() }
        }
        XCTAssertTrue(selected.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(selected.label, "Review Acceptance")
        attachIPadLandscapeScreenshot(named: "File-only search selection iPad landscape")
        selected.tap()
        let preview = app.buttons[previewID]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let details = app.scrollViews.containing(.staticText, identifier: "project-file-selected-title").firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        revealFormControl(preview, in: details, app: app, title: "文件预览")
        XCTAssertTrue(preview.isHittable)
        attachIPadLandscapeScreenshot(named: "Exact file preview action after rotation")
        preview.tap()
        assertPDFPreviewPagingAndClose(app)
        XCTAssertEqual(selected.label, "Review Acceptance")
    }

    func attachIPadLandscapeScreenshot(named name: String) {
        // App captures can retain portrait bounds after the simulator rotates.
        let screen = XCUIScreen.main.screenshot()
        let size = screen.image.size
        XCTAssertGreaterThan(size.width, size.height)
        let attachment = XCTAttachment(screenshot: screen)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func assertProjectEntryShortcuts(in list: XCUIElement) {
        var frames: [CGRect] = []
        for title in ["汇报对账", "交付检查", "快捷记一笔", "写日志"] {
            let button = list.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + "，")).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), title)
            let frame = button.frame
            XCTAssertGreaterThanOrEqual(frame.height, 44, title)
            XCTAssertGreaterThanOrEqual(frame.minX, list.frame.minX, title)
            XCTAssertLessThanOrEqual(frame.maxX, list.frame.maxX, title)
            XCTAssertFalse(frames.contains { $0.intersects(frame) }, title)
            frames.append(frame)
        }
    }

    private func assertPDFPreviewPagingAndClose(_ app: XCUIApplication) {
        let done = app.buttons["app-pdf-preview-close"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.label, "1 / 2")
        XCTAssertFalse(app.buttons["pdf-preview-previous"].isEnabled)
        XCTAssertTrue(app.buttons["app-pdf-preview-share"].isEnabled)
        XCTAssertTrue(app.buttons["pdf-preview-search"].isEnabled)
        app.buttons["pdf-preview-next"].tap()
        let nextPage = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2 / 2"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [nextPage], timeout: 5), .completed)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .portrait
            let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.height > app.frame.width }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
            XCTAssertEqual(page.label, "2 / 2")
            XCTAssertTrue(app.buttons["pdf-preview-search"].isHittable)
        }
        XCTAssertFalse(app.buttons["pdf-preview-next"].isEnabled)
        app.buttons["pdf-preview-previous"].tap()
        XCTAssertEqual(page.label, "1 / 2")
        attachScreenshot(app, named: "PDF preview with paging and share")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    func testQuotationKeyboardNavigationUsesVisibleFieldsForBothPriceModes() {
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "预结算信息", scrollingAttempts: 12).tap()
        let more = app.buttons["更多操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        app.buttons["从材料/人工生成报价"].tap()
        let mode = app.buttons["quotation-material-price-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        let form = sheetForm(app, title: "生成报价")
        for choice in ["沿用材料单价（成本参考）", "留空待补"] {
            selectQuotationMode(choice, mode: mode, form: form, app: app)
            let labor = app.textFields["quotation-generate-labor-rate"]
            revealFormControl(labor, in: form, app: app, title: "生成报价")
            XCTAssertTrue(labor.waitForExistence(timeout: 5))
            tapLabeledNumber(labor)
            XCTAssertTrue(app.buttons["keyboard-previous"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["keyboard-previous"].isEnabled)
            tapKeyboardToolbarButton(app, identifier: "keyboard-next")
            XCTAssertTrue(app.buttons["keyboard-previous"].isEnabled)
            tapKeyboardToolbarButton(app, identifier: "keyboard-previous")
            XCTAssertFalse(app.buttons["keyboard-previous"].isEnabled)
            dismissKeyboardUsingToolbar(app)
            revealFormControl(mode, in: form, app: app, title: "生成报价", searchingUp: true)
        }
        selectQuotationMode("统一设置对外报价", mode: mode, form: form, app: app)
        let material = app.textFields["quotation-generate-material-price"]
        revealFormControl(material, in: form, app: app, title: "生成报价")
        XCTAssertTrue(material.waitForExistence(timeout: 5))
        tapLabeledNumber(material)
        XCTAssertTrue(app.buttons["keyboard-previous"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["keyboard-previous"].isEnabled)
        tapKeyboardToolbarButton(app, identifier: "keyboard-next")
        XCTAssertTrue(app.buttons["keyboard-previous"].isEnabled)
        attachScreenshot(app, named: "Quotation visible-field keyboard navigation")
        dismissKeyboardUsingToolbar(app)
        tapEditorAction(app.navigationBars["生成报价"].buttons["取消"], in: app)
        XCTAssertFalse(app.buttons["keyboard-done"].exists)
    }

    private func selectQuotationMode(
        _ title: String, mode: XCUIElement, form: XCUIElement, app: XCUIApplication
    ) {
        mode.tap()
        let option = app.buttons[title]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        revealFormControl(mode, in: form, app: app, title: "生成报价")
        XCTAssertTrue(mode.label.contains(title) || mode.value as? String == title)
        attachScreenshot(app, named: "Selected quotation mode \(title)")
    }

    func testConstructionStepActionsAnnouncePositionAndReorder() {
        let app = launchApp(resetState: true, disableAnimations: true, dynamicTypeSize: "large")
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "施工工艺库", scrollingAttempts: 12).tap()
        let menu = app.buttons["施工工艺操作"].firstMatch
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 8))
        menu.tap()
        let create = app.buttons["新建施工工艺"].firstMatch
        XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 5))
        create.tap()
        let title = "新增施工工艺"
        let form = sheetForm(app, title: title)
        for step in ["现场交底", "材料进场验收"] {
            let template = form.buttons[step]
            revealFormControl(template, in: form, app: app, title: title, dragInMargin: true)
            template.tap()
        }
        let down = form.buttons.matching(NSPredicate(format: "label == '下移' AND value == '步骤 1'")).firstMatch
        revealFormControl(down, in: form, app: app, title: title, searchingUp: true, dragInMargin: true)
        let up = form.buttons.matching(NSPredicate(format: "label == '上移' AND value == '步骤 1'")).firstMatch
        let remove = form.buttons.matching(NSPredicate(format: "label == '删除' AND value == '步骤 1'")).firstMatch
        XCTAssertFalse(up.isEnabled)
        XCTAssertTrue(down.isEnabled)
        XCTAssertTrue(remove.isHittable)
        XCTAssertGreaterThanOrEqual(down.frame.width, 44)
        XCTAssertGreaterThanOrEqual(down.frame.height, 44)
        XCTAssertFalse(up.frame.intersects(down.frame))
        XCTAssertFalse(remove.frame.intersects(down.frame))
        let fields = form.descendants(matching: .any)
        XCTAssertTrue(fields.matching(NSPredicate(format: "label == '步骤 1' AND value == '现场交底'")).firstMatch.exists)
        down.tap()
        let moved = fields.matching(NSPredicate(format: "label == '步骤 1' AND value == '材料进场验收'")).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 5))
        tapEditorAction(app.navigationBars[title].buttons["取消"], in: app)
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 5))
    }

    func testMaterialLibraryRejectsZeroQuantityForSingleAndBatchAppend() {
        let app = launchApp(resetState: true, disableAnimations: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "材料中心", scrollingAttempts: 12).tap()
        let library = app.segmentedControls.buttons["材料库"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        let add = app.buttons["添加Review Copper到材料单"]
        XCTAssertTrue(waitForElementByScrollingDown(add, in: app, attempts: 20))
        add.tap()
        assertAppendQuantityValidation(app, title: "添加到材料单", identifier: "material-library-append-quantity")
        app.navigationBars.buttons["取消"].firstMatch.tap()

        let batch = app.buttons["material-library-batch-select"]
        XCTAssertTrue(batch.waitForExistence(timeout: 5))
        batch.tap()
        let material = app.staticTexts["Review Copper"].firstMatch
        XCTAssertTrue(material.waitForExistence(timeout: 5))
        material.tap()
        let append = app.buttons["material-library-batch-append"]
        XCTAssertTrue(append.isEnabled)
        append.tap()
        assertAppendQuantityValidation(app, title: "批量加入材料单", identifier: "material-library-batch-quantity")
        app.navigationBars.buttons["取消"].firstMatch.tap()
    }

    private func assertAppendQuantityValidation(_ app: XCUIApplication, title: String, identifier: String) {
        let quantity = app.textFields[identifier]
        revealFormControl(quantity, in: sheetForm(app, title: title), app: app, title: title)
        XCTAssertTrue(quantity.waitForExistence(timeout: 5))
        quantity.tap()
        waitForStableControl(quantity, in: app, forInput: true)
        quantity.typeText(XCUIKeyboardKey.delete.rawValue + "0")
        XCTAssertEqual(quantity.value as? String, "0")
        let save = app.buttons["business-form-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        quantity.typeText(XCUIKeyboardKey.delete.rawValue + "2")
        XCTAssertEqual(quantity.value as? String, "2")
        XCTAssertTrue(save.isEnabled)
        attachScreenshot(app, named: "Material quantity validation \(identifier)")
        dismissKeyboardUsingToolbar(app)
    }
}
