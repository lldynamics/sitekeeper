import XCTest
import UIKit

extension SitekeeperUITests {
    func testDuoProgressScrollPositionSurvivesNativeFoldCycle() throws {
        try verifyDuoProgressScrollPosition(listMode: false)
    }

    func testDuoProgressListScrollPositionSurvivesNativeFoldCycle() throws {
        try verifyDuoProgressScrollPosition(listMode: true)
    }

    func testDuoProgressLargeTextSurvivesNativeFoldCycle() throws {
        try verifyDuoProgressScrollPosition(listMode: false, dynamicType: "accessibility3")
    }

    func testDuoFilteredProgressDeletionSurvivesNativeFoldCycle() throws {
        try verifyDuoFilteredProgressDeletion(listMode: false)
    }

    func testDuoFilteredProgressListDeletionSurvivesNativeFoldCycle() throws {
        try verifyDuoFilteredProgressDeletion(listMode: true)
    }

    private func verifyDuoFilteredProgressDeletion(listMode: Bool) throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, duoScrollFixture: true)
        let entry = app.buttons["duo-progress-test-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        if listMode { app.segmentedControls.buttons["列表"].tap() }
        let completed = app.buttons["已完成"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 10))
        completed.tap()
        XCTAssertTrue(completed.isSelected)
        XCTAssertTrue(app.staticTexts["Duo Progress Completed"].waitForExistence(timeout: 5))
        let overdue = app.buttons["逾期"].firstMatch
        XCTAssertTrue(overdue.waitForExistence(timeout: 10))
        overdue.tap()
        XCTAssertTrue(overdue.isSelected)
        let row = app.staticTexts["Duo Progress 12"].firstMatch
        for _ in 0..<30 {
            if row.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(row.isHittable)
        guard row.isHittable else { return }
        XCTAssertFalse(app.staticTexts["Duo Progress Completed"].exists, "Completed tasks must be excluded by the overdue filter.")
        row.swipeLeft()
        let delete = app.buttons["删除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        guard delete.exists else { return }
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let neighbor = app.staticTexts["Duo Progress 11"].firstMatch
        XCTAssertTrue(neighbor.waitForExistence(timeout: 5))
        XCTAssertTrue(neighbor.isHittable)
        guard neighbor.isHittable else { return }
        let foldedWidth = app.frame.width
        try waitForDuoResize(neighbor, app: app, stage: "progress-delete-expand")
        try waitForDuoResize(neighbor, app: app, stage: "progress-delete-fold", returningToWidth: foldedWidth)
        XCTAssertFalse(row.exists)
        XCTAssertTrue(neighbor.isHittable)
        XCTAssertFalse(app.staticTexts["Duo Progress Completed"].exists)
        for _ in 0..<20 {
            if overdue.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(overdue.isHittable)
        XCTAssertTrue(overdue.isSelected, "The overdue filter must remain selected after the fold cycle.")
    }

    private func verifyDuoProgressScrollPosition(listMode: Bool, dynamicType: String? = nil) throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, dynamicTypeSize: dynamicType, duoScrollFixture: true)
        let entry = app.buttons["duo-progress-test-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        XCTAssertTrue(app.navigationBars["施工进度"].waitForExistence(timeout: 10))
        if listMode { app.segmentedControls.buttons["列表"].tap() }
        let row = app.staticTexts["Duo Progress 12"].firstMatch
        for _ in 0..<30 {
            if row.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(row.isHittable)
        guard row.isHittable else { return }
        let foldedWidth = app.frame.width
        try waitForDuoResize(row, app: app, stage: "progress-scroll-expand")
        try waitForDuoResize(row, app: app, stage: "progress-scroll-fold", returningToWidth: foldedWidth)
        XCTAssertTrue(row.isHittable)
    }

    func testDuoDrawingGestureSelectsPreviewWhenFolded() throws {
        try verifyDuoDrawingGestureSelectsPreview(pinch: false)
    }

    func testDuoDrawingZoomSelectsPreviewWhenFolded() throws {
        try verifyDuoDrawingGestureSelectsPreview(pinch: true)
    }

    private func verifyDuoDrawingGestureSelectsPreview(pinch: Bool) throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, duoWorkflowFixture: true)
        openDuoDrawingIssue(app)
        let field = app.descendants(matching: .any)["drawing-issue-description"].firstMatch
        let foldedWidth = app.frame.width
        try waitForDuoResize(field, app: app, stage: "drawing-gesture-expand")
        let pdf = app.descendants(matching: .any)["pdf-preview-document"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 10))
        if pinch {
            pdf.pinch(withScale: 1.7, velocity: 1)
        } else {
            pdf.swipeUp()
        }
        let picker = app.segmentedControls["review-workspace-pane"]
        try waitForDuoResize(picker, app: app, stage: "drawing-gesture-fold", returningToWidth: foldedWidth)
        XCTAssertTrue(picker.buttons["图纸"].isSelected, "Folding after interacting with the drawing should keep the drawing visible.")
        XCTAssertTrue(pdf.isHittable)
    }

    func testDuoTodoScrollPositionSurvivesNativeFoldCycle() throws {
        try verifyDuoTodoScrollPosition(dynamicType: nil)
    }

    func testDuoTodoLargeTextSurvivesNativeFoldCycle() throws {
        try verifyDuoTodoScrollPosition(dynamicType: "accessibility3")
    }

    private func verifyDuoTodoScrollPosition(dynamicType: String?) throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, dynamicTypeSize: dynamicType, duoScrollFixture: true)
        let entry = app.buttons["今日待办"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Duo Todo 12")).firstMatch
        // Anchor the same row the list preserves on a split change. A fling can
        // leave only its bottom edge hittable, especially at accessibility sizes.
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let viewport = list.frame
        let step = viewport.height * 0.4
        let tolerance = viewport.height * 0.06
        for _ in 0..<24 {
            let delta = row.exists ? viewport.midY - row.frame.midY : -step
            if abs(delta) <= tolerance, row.isHittable { break }
            let distance = max(-step, min(step, delta))
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
                .withOffset(CGVector(dx: 0, dy: -distance / 2))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        waitForStableControl(row, in: app)
        XCTAssertEqual(row.frame.midY, viewport.midY, accuracy: tolerance)
        XCTAssertTrue(row.isHittable, "The middle todo must be visible before folding.")
        guard row.isHittable else { return }
        let foldedWidth = app.frame.width
        attachScreenshot(app, named: "Todo before expand")
        try waitForDuoResize(row, app: app, stage: "todo-scroll-expand")
        try waitForDuoResize(row, app: app, stage: "todo-scroll-fold", returningToWidth: foldedWidth)
        XCTAssertTrue(row.isHittable)
    }

    func testDuoFilteredTodoDeletionSurvivesNativeFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, duoScrollFixture: true)
        let entry = app.buttons["今日待办"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        let filter = app.buttons["todo-project-filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        app.buttons["Duo Scroll Site"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Duo Todo 12")).firstMatch
        for _ in 0..<30 {
            if row.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(row.isHittable)
        guard row.isHittable else { return }
        if row.frame.midY < app.frame.minY + 150 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        row.swipeLeft()
        let delete = app.buttons["删除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let neighbor = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Duo Todo 13")).firstMatch
        XCTAssertTrue(neighbor.waitForExistence(timeout: 5))
        XCTAssertTrue(neighbor.isHittable)
        guard neighbor.isHittable else { return }
        let foldedWidth = app.frame.width
        try waitForDuoResize(neighbor, app: app, stage: "todo-delete-expand")
        try waitForDuoResize(neighbor, app: app, stage: "todo-delete-fold", returningToWidth: foldedWidth)
        XCTAssertFalse(row.exists)
        XCTAssertTrue(neighbor.isHittable)
    }

    func testDrawingReferenceAndIssueRemainLinkedAfterSaveAndRestart() {
        var app = launchApp(resetState: true, duoWorkflowFixture: true)
        openDuoDrawingIssue(app)
        showReviewPane(app, title: "图纸")
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["pdf-preview-next"].isHittable)
        app.buttons["pdf-preview-next"].tap()
        XCTAssertEqual(page.label, "2 / 3")
        app.buttons["drawing-reference-page"].tap()
        showReviewPane(app, title: "记录问题")
        let content = app.descendants(matching: .any)["drawing-issue-description"].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        content.tap()
        app.typeText("Duo linked inspection")
        if app.buttons["keyboard-done"].isHittable { app.buttons["keyboard-done"].tap() }
        let reference = element(app, identifier: "drawing-issue-page", scrollingAttempts: 8)
        XCTAssertEqual(reference.value as? String, "第 2 页")
        attachScreenshot(app, named: "Drawing reference and issue editor")
        app.buttons["drawing-issue-save"].tap()
        XCTAssertTrue(app.navigationBars["新建问题"].waitForNonExistence(timeout: 8))
        app.terminate()
        app = launchApp(duoWorkflowFixture: true)
        openDuoDrawingDetail(app)
        // The drawing summary and issue title repeat the description. Locate
        // the source note before checking its persisted drawing and page.
        let savedNote = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "来源: 图纸问题单", "Duo linked inspection"
        )).firstMatch
        XCTAssertTrue(waitForElementByScrollingDown(savedNote, in: app, attempts: 10))
        XCTAssertTrue(savedNote.label.contains("DUO-PDF-001"))
        XCTAssertTrue(savedNote.label.contains("第 2 页"))
        attachScreenshot(app, named: "Drawing issue persisted with its source")
    }

    func testMaterialReviewUpdatesTotalAndPersistsEditedQuantity() {
        verifyMaterialReview(dynamicType: nil)
    }

    func testMaterialReviewRemainsUsableWithAccessibilityText() {
        verifyMaterialReview(dynamicType: "accessibility3")
    }

    func testDuoDrawingIssueSurvivesNativeFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, duoWorkflowFixture: true)
        openDuoDrawingIssue(app)
        showReviewPane(app, title: "图纸")
        let page = app.staticTexts["pdf-preview-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        app.buttons["pdf-preview-next"].tap()
        XCTAssertEqual(page.label, "2 / 3")
        app.buttons["drawing-reference-page"].tap()
        showReviewPane(app, title: "记录问题")
        let content = app.descendants(matching: .any)["drawing-issue-description"].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        content.tap()
        app.typeText("Folded issue")
        let width = app.frame.width
        try waitForDuoResize(content, app: app, stage: "drawing-workspace-expand")
        XCTAssertEqual(content.value as? String, "Folded issue")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(content, in: app, forInput: true)
        app.typeText(" expanded")
        try waitForDuoResize(content, app: app, stage: "drawing-workspace-fold", returningToWidth: width)
        XCTAssertEqual(content.value as? String, "Folded issue expanded")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(content, in: app, forInput: true)
        app.typeText(" retained")
        XCTAssertEqual(content.value as? String, "Folded issue expanded retained")
        app.buttons["keyboard-done"].tap()
        showReviewPane(app, title: "图纸")
        XCTAssertEqual(page.label, "2 / 3")
        showReviewPane(app, title: "记录问题")
        let reference = element(app, identifier: "drawing-issue-page", scrollingAttempts: 8)
        XCTAssertEqual(reference.value as? String, "第 2 页")
        app.buttons["drawing-issue-save"].tap()
        XCTAssertTrue(app.navigationBars["新建问题"].waitForNonExistence(timeout: 8))
    }

    func testDuoMaterialQuantitySurvivesNativeFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true, duoWorkflowFixture: true)
        let quantity = openDuoMaterialQuantity(app)
        quantity.tap()
        app.typeText("5")
        let width = app.frame.width
        try waitForDuoResize(quantity, app: app, stage: "material-workspace-expand")
        XCTAssertEqual(quantity.value as? String, "25")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(quantity, in: app, forInput: true)
        app.typeText("0")
        app.buttons["keyboard-done"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let columns = app.descendants(matching: .any)["review-workspace-columns"].firstMatch
        // In landscape the toolbox catalog shares the inner display. Expand
        // the detail before checking the two material panes inside it.
        if !columns.exists {
            let expand = app.buttons["展开全屏"].firstMatch
            if expand.isHittable { expand.tap() }
        }
        if !columns.waitForExistence(timeout: 8) {
            attachInterfaceSnapshot(app, named: "Duo material after keyboard dismissal")
            XCTFail("Expanded material workspace did not present both columns")
            return
        }
        XCTAssertTrue(app.buttons["material-sheet-more-menu"].isHittable)
        XCTAssertTrue(app.buttons["material-sheet-create"].isHittable)
        quantity.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue(quantity.isHittable)
        try waitForDuoResize(quantity, app: app, stage: "material-workspace-fold", returningToWidth: width)
        XCTAssertEqual(quantity.value as? String, "250")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        waitForStableControl(quantity, in: app, forInput: true)
        app.typeText("0")
        XCTAssertEqual(quantity.value as? String, "2500")
        app.buttons["keyboard-done"].tap()
        showReviewPane(app, title: "核对明细")
        if !app.otherElements["review-workspace-columns"].exists { XCTAssertFalse(quantity.isHittable) }
        XCTAssertTrue(app.staticTexts["2500 m"].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Material quantity and review survived native fold")
        XCTAssertTrue(app.buttons["material-sheet-create"].isHittable)
        let more = app.buttons["material-sheet-more-menu"]
        XCTAssertTrue(more.isHittable)
        more.tap()
        XCTAssertTrue(app.buttons["导出 PDF"].waitForExistence(timeout: 5))
    }

    private func verifyMaterialReview(dynamicType: String?) {
        var app = launchApp(resetState: true, dynamicTypeSize: dynamicType, duoWorkflowFixture: true)
        let quantity = openDuoMaterialQuantity(app)
        quantity.tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue + "3")
        XCTAssertEqual(quantity.value as? String, "3")
        app.buttons["keyboard-done"].tap()
        showReviewPane(app, title: "核对明细")
        if !app.otherElements["review-workspace-columns"].exists { XCTAssertFalse(quantity.isHittable) }
        XCTAssertTrue(app.staticTexts["3 m"].waitForExistence(timeout: 5))
        let total = app.descendants(matching: .any)["material-review-total"].firstMatch
        // The sticky total settles independently of the list after keyboard dismissal.
        waitForStableControl(total, in: app)
        XCTAssertTrue(total.isHittable)
        XCTAssertTrue(total.label.contains("42.50"), total.label)
        attachScreenshot(app, named: "Material review and sticky total \(dynamicType ?? "default")")
        app.terminate()
        app = launchApp(dynamicTypeSize: dynamicType, duoWorkflowFixture: true)
        XCTAssertEqual(openDuoMaterialQuantity(app).value as? String, "3")
    }

    private func openDuoMaterialQuantity(_ app: XCUIApplication) -> XCUIElement {
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "材料中心", scrollingAttempts: 12).tap()
        app.segmentedControls.buttons["材料单"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Duo Copper")).firstMatch
        let workspace = app.otherElements["review-workspace-single"].firstMatch
        let singlePane = workspace.waitForExistence(timeout: 5)
        func reveal(_ control: XCUIElement, attempts: Int) -> Bool {
            guard singlePane else { return waitForElementByScrollingDown(control, in: app, attempts: attempts) }
            // Even a sliver above the sticky total can be hittable. Keep the center
            // clear of both the pane selector and total, without flinging past the row.
            let visible = workspace.frame.insetBy(dx: 0, dy: 44)
            for attempt in 0...attempts {
                let frame = control.exists ? control.frame : CGRect.null
                if !frame.isNull, visible.contains(CGPoint(x: frame.midX, y: frame.midY)), control.isHittable { return true }
                if attempt == attempts { break }
                let up = frame.isNull || frame.midY > visible.midY
                let start = workspace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.8 : 0.5))
                let end = workspace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.5 : 0.8))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            return false
        }
        XCTAssertTrue(reveal(row, attempts: singlePane ? 30 : 12))
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        if singlePane {
            waitForStableControl(row, in: app)
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else { row.tap() }
        let field = app.textFields["material-quantity-71000000-0000-0000-0000-000000000002"]
        XCTAssertTrue(reveal(field, attempts: 8))
        return field
    }

    func openDuoDrawingDetail(_ app: XCUIApplication) {
        tapPrimaryModule(app, name: "项目")
        XCTAssertTrue(app.staticTexts["Duo Workflow Site"].firstMatch.waitForExistence(timeout: 12))
        tapPrimaryModule(app, name: "工作台")
        let search = app.textFields["搜索项目、票号、报价、图纸或资料"]
        if !search.isHittable { app.swipeDown() }
        search.tap()
        search.typeText("DUO-PDF-001\n")
        let result = app.buttons["search-suggestion-drawing-71000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        result.tap()
        XCTAssertTrue(app.navigationBars["图纸详情"].waitForExistence(timeout: 8))
    }

    private func openDuoDrawingIssue(_ app: XCUIApplication) {
        openDuoDrawingDetail(app)
        element(app, identifier: "drawing-review-open", scrollingAttempts: 12).tap()
        XCTAssertTrue(app.navigationBars["新建问题"].waitForExistence(timeout: 8))
    }

    private func showReviewPane(_ app: XCUIApplication, title: String) {
        let selector = app.segmentedControls.containing(.button, identifier: title).firstMatch
        if selector.exists {
            let button = selector.buttons[title]
            XCTAssertTrue(button.isHittable)
            button.tap()
            XCTAssertTrue(button.isSelected)
        } else {
            XCTAssertTrue(app.otherElements["review-workspace-columns"].exists)
        }
    }
}
