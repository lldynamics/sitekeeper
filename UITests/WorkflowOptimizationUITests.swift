import XCTest

extension SitekeeperUITests {
    func testWeeklyProgressIncludesSpanningTasksAndExcludesOtherWeeks() {
        let app = launchWorkflowApp(resetState: true)
        openWorkflowDashboard(app)
        let overview = app.buttons["dashboard-more-overview"]
        if overview.exists { overview.tap() }
        let past = overdueProgressLink(app)
        XCTAssertTrue(past.isHittable)
        XCTAssertGreaterThanOrEqual(past.frame.height, 44)
        past.tap()
        let modePicker = app.descendants(matching: .any)["progress-mode-picker"].firstMatch
        if !modePicker.waitForExistence(timeout: 2) {
            let sidebar = app.buttons["显示边栏"].firstMatch
            if sidebar.exists && sidebar.isHittable { sidebar.tap() }
        }
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        let week = app.buttons["本周"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        week.tap()
        XCTAssertTrue(app.staticTexts["Spanning Week Work"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Inside Week Work"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Past Week Work"].exists)
        XCTAssertFalse(app.staticTexts["Next Week Work"].exists)
        attachScreenshot(app, named: "Weekly progress includes continuous construction")
    }

    func assertAccessiblePhoneModulePicker(_ app: XCUIApplication) {
        let menu = app.buttons["primary-module-menu"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(menu.value as? String, "项目")
        menu.tap()
        let close = app.buttons["primary-module-close"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let modules = [("dashboard", "工作台"), ("records", "项目"), ("checklist", "工具箱"),
                       ("quickNote", "随手记"), ("profile", "我的")]
        let bounds = app.frame
        for (id, title) in modules {
            let button = app.buttons["primary-module-option-\(id)"]
            XCTAssertTrue(button.isHittable, title)
            XCTAssertTrue(bounds.contains(button.frame), title)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, title)
            XCTAssertEqual(button.label, title)
            XCTAssertEqual(button.isSelected, id == "records", title)
        }
        attachScreenshot(app, named: "All phone modules at maximum text size")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(menu.value as? String, "项目")
    }

    func assertCanReturnFromProjectsToDashboard(_ app: XCUIApplication) {
        let projects = app.navigationBars["项目"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        // Compact Duo places the system back button in a separate toolbar.
        let back = app.buttons["BackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.matching(identifier: "BackButton").count, 1)
        XCTAssertTrue(projects.buttons["BackButton"].exists || app.toolbars.buttons["BackButton"].exists)
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 3))
        back.tap()
        XCTAssertTrue(projects.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["今日工作台"].waitForExistence(timeout: 5))
    }

    func assertBusinessComparisonRows(in app: XCUIApplication) {
        let expected = [("contract", "合同", "¥430.00"), ("material", "材料估算", "¥1,168.00"),
                        ("labor", "人工估算", "¥1,696.00"), ("expense", "正式账目支出", "¥244.00")]
        let elements = app.descendants(matching: .any)
        var previous: CGRect?
        for (id, title, amount) in expected {
            let row = elements["dashboard-business-chart-" + id].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), title)
            let contents = row.label + (row.value as? String ?? "")
            XCTAssertTrue(contents.contains(title), contents)
            XCTAssertTrue(contents.contains(amount), contents)
            let frame = row.frame
            if let previous { XCTAssertGreaterThanOrEqual(frame.minY, previous.maxY, title) }
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertGreaterThanOrEqual(frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX)
            previous = frame
        }
        XCTAssertFalse(elements["dashboard-business-chart-collected"].firstMatch.exists)
    }

    func assertAccessibleDashboardMetrics(after previousApp: XCUIApplication) {
        previousApp.terminate()
        let app = launchApp(resetState: true, dynamicTypeSize: "accessibility5", workflowOptimizationFixture: true)
        openWorkflowDashboard(app, checkLargeTextList: true)
        let metrics = app.buttons.matching(identifier: "dashboard-compact-kpi-strip")
        XCTAssertTrue(metrics.firstMatch.waitForExistence(timeout: 8))
        let tiles = metrics.allElementsBoundByIndex
        XCTAssertEqual(tiles.count, 4)
        for (tile, title) in zip(tiles, ["进行中", "已收款", "待收款", "已逾期"]) {
            XCTAssertTrue(tile.label.contains(title))
            XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
        }
        for (first, second) in zip(tiles, tiles.dropFirst()) {
            XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY)
        }
        let overview = app.buttons["dashboard-more-overview"]
        XCTAssertTrue(overview.exists)
        XCTAssertEqual(overview.value as? String, "已收起")
        overview.tap()
        XCTAssertEqual(overview.value as? String, "已展开")
        attachScreenshot(app, named: "axxxl-dashboard-metrics")
        let amount = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "正式账目支出", "123.45"
        )).firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let expenseBar = app.descendants(matching: .any)["dashboard-business-chart-expense"].firstMatch
        XCTAssertTrue(expenseBar.waitForExistence(timeout: 5))
        let privacy = app.buttons["dashboard-privacy-mask-toggle"]
        privacy.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        XCTAssertTrue(expenseBar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["经营金额与图表已隐藏，点击右上角眼睛图标可恢复显示"].exists)
        privacy.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(expenseBar.waitForExistence(timeout: 5))
        overview.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        XCTAssertEqual(overview.value as? String, "已收起")
    }

    private func overdueProgressLink(_ app: XCUIApplication) -> XCUIElement {
        // The timeline can show the same title but opens a different destination.
        let link = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "dashboard-overdue-item-", "Past Week Work"
        )).firstMatch
        let overview = app.scrollViews["dashboard-ipad-overview-scroll"]
        if overview.exists {
            for _ in 0..<8 where !link.isHittable { overview.swipeUp() }
        } else {
            // After expanding the compact overview, the overdue panel is always below it.
            let detail = app.scrollViews.containing(.button, identifier: "dashboard-more-overview").firstMatch
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            let start = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.76))
            let end = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.29))
            XCTAssertEqual(app.buttons.matching(identifier: "dashboard-more-overview").count, 1)
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            XCTAssertLessThan(app.buttons["dashboard-more-overview"].frame.maxY, link.frame.minY)
            for _ in 0..<14 {
                if link.isHittable { break }
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            }
        }
        if !link.isHittable { attachInterfaceSnapshot(app, named: "Overdue link unavailable") }
        return link
    }

    func testTodoDraftRestoresTextAndBothPhotosAfterRestartCancelAndDiscard() {
        var app = launchWorkflowApp(resetState: true)
        openWorkflowTodoDraft(app)
        let title = element(app, identifier: "todo-draft-title", scrollingAttempts: 8)
        title.tap()
        XCTAssertTrue(app.buttons["dictate-todo-title"].exists)
        title.typeText("Unfinished Workflow Todo")
        let owner = app.textFields["todo-draft-owner"]
        revealTodoControl(owner, app: app)
        owner.tap()
        waitForStableControl(owner, in: app, forInput: true)
        owner.typeText("Workflow Owner")
        XCTAssertEqual(owner.value as? String, "Workflow Owner")
        // A full swipe with the keyboard open can overshoot the note and
        // dismiss the sheet on the reverse swipe. First reveal the whole form.
        if app.keyboards.firstMatch.exists {
            tapKeyboardToolbarButton(app, identifier: "keyboard-done")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
        let note = app.descendants(matching: .any)["todo-draft-note"].firstMatch
        revealTodoControl(note, app: app)
        XCTAssertTrue(note.isHittable)
        note.tap()
        XCTAssertTrue(app.buttons["dictate-todo-note"].exists)
        waitForStableControl(note, in: app, forInput: true)
        note.typeText("Exact unsaved inspection notes")
        XCTAssertEqual(note.value as? String, "Exact unsaved inspection notes")
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowTodoDraft(app)
        XCTAssertEqual(element(app, identifier: "todo-draft-title", scrollingAttempts: 8).value as? String, "Unfinished Workflow Todo")
        XCTAssertEqual(element(app, identifier: "todo-draft-owner", scrollingAttempts: 8).value as? String, "Workflow Owner")
        XCTAssertEqual(element(app, identifier: "todo-draft-note", scrollingAttempts: 8).value as? String, "Exact unsaved inspection notes")
        // Both photos follow the note. Alternating directions can keep a
        // large-text form above the lazy photo rows for the entire search.
        for identifier in ["todo-draft-before-photo", "todo-draft-after-photo"] {
            let photo = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(waitForElementByScrollingDown(photo, in: app, attempts: 12), identifier)
        }
        attachScreenshot(app, named: "Todo text and both draft photos restored")
        app.navigationBars["新增待办"].buttons["取消"].tap()
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowTodoDraft(app)
        XCTAssertEqual(element(app, identifier: "todo-draft-title", scrollingAttempts: 8).value as? String, "Unfinished Workflow Todo")
        discardWorkflowTodoDraft(app)
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowTodoDraft(app)
        let fresh = element(app, identifier: "todo-draft-title", scrollingAttempts: 8)
        XCTAssertTrue((fresh.value as? String ?? "").isEmpty || fresh.value as? String == fresh.placeholderValue)
        XCTAssertFalse(app.images["todo-draft-before-photo"].exists)
        XCTAssertFalse(app.images["todo-draft-after-photo"].exists)
    }

    func testDashboardTodoCanUndoCompletionAndOpensPendingReview() {
        var app = launchWorkflowApp(resetState: true)
        openWorkflowTodoDraft(app)
        let title = element(app, identifier: "todo-draft-title", scrollingAttempts: 8)
        title.tap()
        title.typeText("Daily verification")
        app.buttons["todo-draft-save"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        let toggleID = "dashboard-todo-toggle-60000000-0000-0000-0000-000000000050"
        let toggle = button(app, identifier: toggleID, scrollingAttempts: 10)
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        let undo = app.buttons["operation-toast-action"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertEqual(undo.label, "撤销")
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        undo.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        enableTodoReview(app)
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        button(app, identifier: "dashboard-todo-submit", scrollingAttempts: 10).tap()
        let pending = app.buttons["dashboard-todo-review"]
        XCTAssertTrue(pending.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons[toggleID].exists)
        pending.tap()
        XCTAssertTrue(app.navigationBars["编辑待办"].waitForExistence(timeout: 8))
        let pass = app.buttons["todo.review.pass"]
        revealReviewControl(pass, in: app)
        XCTAssertTrue(pass.exists)
        XCTAssertFalse(pass.isEnabled)
        let sendBack = app.buttons["todo.review.return"]
        revealReviewControl(sendBack, in: app)
        XCTAssertTrue(sendBack.exists)
        XCTAssertFalse(sendBack.isEnabled)
        attachScreenshot(app, named: "Pending review waits for reviewer")
    }

    private func enableTodoReview(_ app: XCUIApplication) {
        button(app, identifier: "dashboard-todo-open-60000000-0000-0000-0000-000000000050", scrollingAttempts: 8).tap()
        XCTAssertTrue(app.navigationBars["编辑待办"].waitForExistence(timeout: 8))
        let review = app.switches["todo.review.enabled"].firstMatch
        revealReviewControl(review, in: app)
        XCTAssertEqual(review.value as? String, "0")
        XCTAssertTrue(review.isEnabled)
        let control = review.switches.firstMatch
        if control.exists { control.tap() } else { review.tap() }
        // Enabling review replaces the completion row and inserts the submission controls.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: review)
        let update = XCTWaiter.wait(for: [enabled], timeout: 8)
        if update != .completed { attachInterfaceSnapshot(app, named: "Review switch after one tap") }
        XCTAssertEqual(update, .completed)
        XCTAssertEqual(review.value as? String, "1")
        let submit = app.buttons["todo.review.submit"]
        revealReviewControl(submit, in: app)
        XCTAssertTrue(submit.waitForExistence(timeout: 6))
        XCTAssertTrue(submit.isHittable)
        app.buttons["todo-draft-save"].tap()
        XCTAssertTrue(app.navigationBars["编辑待办"].waitForNonExistence(timeout: 10))
    }

    private func revealReviewControl(_ control: XCUIElement, in app: XCUIApplication) {
        // The review section is below the title. Searching back up can dismiss the iPad sheet.
        let bar = app.navigationBars["编辑待办"]
        let height = min(500, app.frame.maxY - bar.frame.maxY)
        let origin = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 1))
        let start = origin.withOffset(CGVector(dx: 0, dy: height * 0.8))
        let end = origin.withOffset(CGVector(dx: 0, dy: height * 0.25))
        for _ in 0..<10 {
            if control.exists, !control.isEnabled || control.isHittable { return }
            XCTAssertTrue(bar.exists)
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        XCTAssertTrue(!control.isEnabled || control.isHittable)
    }

    func testTodoSaveCommitsOnceAndEditDraftNeedsExplicitRecovery() {
        var app = launchWorkflowApp(resetState: true)
        openWorkflowTodoDraft(app)
        let title = app.textFields["todo-draft-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        waitForStableControl(title, in: app, forInput: true)
        title.typeText("Workflow Saved Todo")
        XCTAssertEqual(title.value as? String, "Workflow Saved Todo")
        let save = app.buttons["todo-draft-save"]
        waitForStableControl(save, in: app)
        save.doubleTap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "Workflow Saved Todo")
        let resultID = "search-suggestion-todo-60000000-0000-0000-0000-000000000050"
        XCTAssertTrue(app.buttons[resultID].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: resultID).count, 1)
        app.buttons[resultID].tap()
        let owner = element(app, identifier: "todo-draft-owner", scrollingAttempts: 8)
        owner.tap()
        waitForStableControl(owner, in: app, forInput: true)
        owner.typeText("Unsaved owner")
        XCTAssertEqual(owner.value as? String, "Unsaved owner")
        let cancel = app.navigationBars["编辑待办"].buttons["取消"]
        waitForStableControl(cancel, in: app)
        cancel.tap()
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "Workflow Saved Todo")
        app.buttons[resultID].tap()
        XCTAssertTrue(app.buttons["todo-restore-draft"].waitForExistence(timeout: 5))
        assertUnrestoredOwner(app)
        let restore = app.buttons["todo-restore-draft"]
        revealTodoControl(restore, app: app, searchingUp: true)
        restore.tap()
        XCTAssertEqual(element(app, identifier: "todo-draft-owner", scrollingAttempts: 8).value as? String, "Unsaved owner")
        discardWorkflowTodoDraft(app)
        app.terminate()
        app = launchWorkflowApp()
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "Workflow Saved Todo")
        app.buttons[resultID].tap()
        XCTAssertFalse(app.buttons["todo-restore-draft"].exists)
        assertUnrestoredOwner(app)
    }

    private func assertUnrestoredOwner(_ app: XCUIApplication) {
        let savedOwner = element(app, identifier: "todo-draft-owner", scrollingAttempts: 8)
        XCTAssertTrue(savedOwner.exists)
        XCTAssertNotEqual(savedOwner.value as? String, "Unsaved owner")
    }

    func launchWorkflowApp(resetState: Bool = false) -> XCUIApplication {
        launchApp(resetState: resetState, workflowOptimizationFixture: true)
    }

    func openWorkflowDashboard(_ app: XCUIApplication, checkLargeTextList: Bool = false) {
        tapPrimaryModule(app, name: "项目")
        let first = app.staticTexts["Workflow Alpha"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        if checkLargeTextList {
            let menu = app.buttons["primary-module-menu"]
            let bottom = menu.exists ? menu.frame.minY : app.frame.maxY
            XCTAssertLessThanOrEqual(first.frame.maxY, bottom)
            let count = app.staticTexts["project-list-result-count"]
            XCTAssertTrue(count.exists)
            XCTAssertEqual(count.label, "共 2 个")
            XCTAssertTrue(app.buttons["project-status-filter-menu"].isHittable)
            XCTAssertTrue(app.buttons["project-sort-menu"].isHittable)
            attachScreenshot(app, named: "First project below filters at maximum text size")
        }
        tapPrimaryModule(app, name: "工作台")
    }

    func searchWorkflow(_ app: XCUIApplication, keyword: String) {
        let search = app.textFields["搜索项目、票号、报价、图纸或资料"]
        if !search.isHittable { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        waitForStableControl(search, in: app, forInput: true)
        search.typeText(keyword)
        if app.keyboards.firstMatch.exists { search.typeText("\n") }
    }

    private func openWorkflowTodoDraft(_ app: XCUIApplication) {
        openWorkflowDashboard(app)
        searchWorkflow(app, keyword: "新建待办")
        let command = app.buttons["search-suggestion-command-new-todo"]
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        command.tap()
        XCTAssertTrue(app.navigationBars["新增待办"].waitForExistence(timeout: 5))
    }

    private func revealTodoControl(_ field: XCUIElement, app: XCUIApplication, searchingUp: Bool = false) {
        let identifiers = ["todo-draft-title", "todo-draft-owner", "todo-draft-note", "todo-discard-draft", "todo-restore-draft"]
        let form = app.collectionViews.containing(NSPredicate(format: "identifier IN %@", identifiers)).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        let title = app.navigationBars["新增待办"].exists ? "新增待办" : "编辑待办"
        revealFormControl(field, in: form, app: app, title: title, searchingUp: searchingUp)
    }

    private func discardWorkflowTodoDraft(_ app: XCUIApplication) {
        let discard = app.buttons["todo-discard-draft"]
        revealTodoControl(discard, app: app, searchingUp: true)
        discard.tap()
        let confirmation = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "丢弃草稿", "todo-discard-draft"
        )).firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.tap()
        XCTAssertTrue(app.buttons["todo-draft-save"].waitForNonExistence(timeout: 8))
    }
}
