import XCTest
import UIKit

extension SitekeeperUITests {
    private func openOriginalFromDrawingDetail(_ app: XCUIApplication) {
        let detail = app.navigationBars["图纸详情"]
        let original = app.buttons["打开原件"]
        // The original is below the drawing fields. A downward swipe at the
        // top of the form dismisses its sheet on compact iPads.
        for _ in 0..<14 {
            guard detail.exists else { return XCTFail("Drawing details closed before opening the original") }
            if original.exists && original.isHittable {
                original.tap()
                return
            }
            performSearchScroll(app, attempt: 0)
        }
        XCTAssertTrue(detail.exists)
        XCTAssertTrue(original.wait(for: \.isHittable, toEqual: true, timeout: 5))
        original.tap()
    }

    private func selectRedlineTool(_ app: XCUIApplication) {
        let tools = app.scrollViews["pdf-blueprint-tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        let redline = app.buttons["pdf-blueprint-tool-redline"]
        // On compact screens XCTest can fail the test just by querying
        // isHittable for an offscreen button. Reveal its center first.
        let visible = tools.frame.intersection(app.frame).insetBy(dx: 22, dy: 0)
        for attempt in 0...5 {
            let frame = redline.exists ? redline.frame : CGRect.null
            if !frame.isEmpty, visible.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                XCTAssertTrue(redline.wait(for: \.isHittable, toEqual: true, timeout: 5))
                redline.tap()
                return
            }
            guard attempt < 5 else { break }
            let left = frame.isEmpty || frame.midX > visible.midX
            let start = tools.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.75 : 0.25, dy: 0.5))
            let end = tools.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.25 : 0.75, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTFail("Could not reveal the redline tool in the PDF toolbar")
    }

    func testPDFBlueprintClearRequiresConfirmationAndSupportsUndo() {
        let app = launchApp(resetState: true, duoWorkflowFixture: true)
        openDuoDrawingDetail(app)
        openOriginalFromDrawingDetail(app)
        let markup = app.buttons["app-pdf-preview-markup-toggle"]
        XCTAssertTrue(markup.waitForExistence(timeout: 10))
        markup.tap()
        let page = app.descendants(matching: .any)["pdf-blueprint-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        selectRedlineTool(app)
        let clear = app.buttons["pdf-blueprint-clear"]
        let strokeUndo = app.buttons["pdf-blueprint-undo-stroke"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertFalse(clear.isEnabled)
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
        let end = page.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        start.press(forDuration: 0.2, thenDragTo: end)
        XCTAssertTrue(clear.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)
        XCTAssertFalse(clear.frame.intersects(strokeUndo.frame))
        clear.tap()
        let alert = app.alerts["清空本页批注"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第 1 页的 1 笔红线和 0 条测量记录")).firstMatch.exists)
        alert.buttons["取消"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(strokeUndo.isEnabled)
        clear.tap()
        alert.buttons["确认清空"].tap()
        let undo = app.buttons["pdf-blueprint-undo-clear"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(clear.isEnabled)
        app.buttons["pdf-blueprint-next"].tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertFalse(clear.isEnabled)
        app.buttons["pdf-blueprint-previous"].tap()
        XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertTrue(strokeUndo.isEnabled)
        XCTAssertTrue(clear.isEnabled)
    }

    func testQuickNotePDFPreviewSupportsSearchCloseAndReopen() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
        if isPad {
            XCUIDevice.shared.orientation = .landscapeLeft
            checkQuickNotePDFSearchAndReopen()
            XCUIDevice.shared.orientation = .portrait
        }
        checkQuickNotePDFSearchAndReopen()
    }

    private func checkQuickNotePDFSearchAndReopen() {
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "随手记")
        XCTAssertTrue(app.staticTexts["Review Preview Attachments"].waitForExistence(timeout: 10))
        let attachment = pdfAttachment(in: app, name: "Review Preview.pdf")
        if app.frame.width < app.frame.height {
            attachScreenshot(app, named: "Quick note document names")
        }
        attachment.tap()
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(page.label, "1 / 2")
        app.buttons["pdf-preview-next"].tap()
        XCTAssertEqual(page.label, "2 / 2")
        app.buttons["pdf-preview-search"].tap()
        let find = app.descendants(matching: .any)["pdf-preview-search-input"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("Page One\n")
        let results = app.staticTexts["pdf-preview-search-results"]
        XCTAssertTrue(results.waitForExistence(timeout: 5))
        XCTAssertEqual(results.label, "1 / 1")
        XCTAssertEqual(page.label, "1 / 2")
        attachScreenshot(app, named: "Quick note PDF text search")
        find.tap()
        find.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        find.typeText("NoSuchPDFMatch\n")
        XCTAssertEqual(results.label, "0 / 0")
        let close = app.buttons["quick-note-attachment-close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(attachment.waitForExistence(timeout: 5))
        attachment.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(page.label, "1 / 2")
        app.buttons["quick-note-attachment-close"].tap()
    }

    func testCorruptPDFShowsFailureAndAnotherAttachmentStillOpens() {
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "随手记")
        XCTAssertTrue(app.staticTexts["Review Preview Attachments"].waitForExistence(timeout: 10))
        let broken = pdfAttachment(in: app, name: "Review Broken.pdf")
        attachScreenshot(app, named: "Quick note damaged document name")
        broken.tap()
        let message = app.staticTexts["pdf-preview-error"]
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        XCTAssertEqual(message.label, "无法预览 PDF，文件可能已丢失或损坏。")
        XCTAssertFalse(app.buttons["pdf-preview-search"].isEnabled)
        XCTAssertFalse(app.buttons["pdf-preview-next"].isEnabled)
        attachScreenshot(app, named: "Corrupt PDF failure state")
        app.buttons["quick-note-attachment-close"].tap()
        pdfAttachment(in: app, name: "Review Preview.pdf").tap()
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(page.label, "1 / 2")
        app.buttons["quick-note-attachment-close"].tap()
    }

    func testPDFSearchKeepsQueryResultsAndKeyboardAcrossRotation() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "随手记")
        pdfAttachment(in: app, name: "Review Preview.pdf").tap()
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        app.buttons["pdf-preview-search"].tap()
        let find = app.descendants(matching: .any)["pdf-preview-search-input"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("Page One\n")
        let results = app.staticTexts["pdf-preview-search-results"]
        XCTAssertEqual(results.label, "1 / 1")
        find.tap()
        // A visible PDF opts the phone into landscape. The surrounding note
        // editor still uses the regular portrait-only policy.
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            let before = app.windows.firstMatch.frame
            rotateAndWaitForSceneResize(app, to: orientation)
            XCTAssertEqual(XCUIDevice.shared.orientation, orientation)
            if UIDevice.current.userInterfaceIdiom == .phone {
                let after = app.windows.firstMatch.frame
                XCTAssertEqual(after.width, before.height, accuracy: 1)
                XCTAssertEqual(after.height, before.width, accuracy: 1)
                XCTAssertEqual(after.width > after.height, orientation.isLandscape)
            }
            XCTAssertEqual(find.value as? String, "Page One")
            XCTAssertEqual(results.label, "1 / 1")
            XCTAssertEqual(page.label, "1 / 2")
            XCTAssertTrue(app.keyboards.firstMatch.exists)
            attachScreenshot(app, named: "PDF query and page retained after device orientation change")
        }
        find.tap()
        find.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        find.typeText("NoSuchPDFMatch\n")
        XCTAssertEqual(results.label, "0 / 0")
        let close = app.buttons["quick-note-attachment-close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        pdfAttachment(in: app, name: "Review Preview.pdf").tap()
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(page.label, "1 / 2")
        app.buttons["quick-note-attachment-close"].tap()
    }

    func testDuoPDFSearchSurvivesNativeFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, reviewRegressionFixture: true)
        tapPrimaryModule(app, name: "随手记")
        pdfAttachment(in: app, name: "Review Preview.pdf").tap()
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        app.buttons["pdf-preview-search"].tap()
        let find = app.descendants(matching: .any)["pdf-preview-search-input"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("Page One\n")
        let results = app.staticTexts["pdf-preview-search-results"]
        XCTAssertEqual(results.label, "1 / 1")
        find.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let foldedWidth = app.frame.width
        try waitForDuoResize(find, app: app, stage: "pdf-expand")
        XCTAssertEqual(find.value as? String, "Page One")
        XCTAssertEqual(results.label, "1 / 1")
        XCTAssertEqual(page.label, "1 / 2")
        assertDuoPDFTypingWithoutRefocus(find, app: app)
        try waitForDuoResize(find, app: app, stage: "pdf-fold", returningToWidth: foldedWidth)
        XCTAssertEqual(find.value as? String, "Page One")
        XCTAssertEqual(results.label, "1 / 1")
        XCTAssertEqual(page.label, "1 / 2")
        assertDuoPDFTypingWithoutRefocus(find, app: app)
        app.typeText("NoSuchPDFMatch\n")
        XCTAssertEqual(results.label, "0 / 0")
        XCTAssertTrue(app.buttons["quick-note-attachment-close"].isHittable)
        app.buttons["quick-note-attachment-close"].tap()
        pdfAttachment(in: app, name: "Review Preview.pdf").tap()
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(page.label, "1 / 2")
    }

    private func assertDuoPDFTypingWithoutRefocus(_ find: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.typeText("x")
        let value = find.value as? String ?? ""
        XCTAssertEqual(value.count, "Page One".count + 1)
        XCTAssertEqual(value.filter { $0 != "x" }, "Page One")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(find.value as? String, "Page One")
        // Editing invalidates search matches. Submit again before checking the next fold.
        app.typeText("\n")
        XCTAssertEqual(app.staticTexts["pdf-preview-search-results"].label, "1 / 1")
        find.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    private func pdfAttachment(in app: XCUIApplication, name: String) -> XCUIElement {
        let attachment = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", name)).firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 5))
        let frame = attachment.frame
        // Subtracting converted screen coordinates can put a 44-point row
        // one representable coordinate step below its actual height.
        let coordinateULP = max(frame.minY.ulp, frame.maxY.ulp)
        XCTAssertGreaterThanOrEqual(frame.height + coordinateULP, 44)
        XCTAssertGreaterThan(frame.width, 82)
        let history = app.collectionViews["quick-note-records-pane"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        revealFormControl(attachment, in: history, app: app, title: "随手记")
        XCTAssertTrue(history.frame.contains(attachment.frame))
        XCTAssertLessThanOrEqual(attachment.frame.maxY, app.buttons["quick-note-project-selector"].frame.minY)
        if UIDevice.current.userInterfaceIdiom == .pad, app.frame.width > app.frame.height {
            attachIPadLandscapeScreenshot(named: "Quick note attachment above draft")
        }
        XCTAssertTrue(attachment.isHittable)
        return attachment
    }
}
