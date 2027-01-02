import XCTest
import UIKit

private enum DuoFoldTransitionError: Error {
    case invalidInitialWidth(stage: String)
    case resizeNotObserved(stage: String)
    case targetNotHittable(stage: String)
    case unverifiedDevice
}

extension SitekeeperUITests {
    func testProjectWorkspaceSelectionAndEditorSurviveRotation() {
        let app = launchApp(resetState: true)
        let first = "Split Project Alpha"
        let second = "Split Project Beta"
        createBusinessDraftTestProject(app, named: first)
        createBusinessDraftTestProject(app, named: second)
        app.staticTexts[first].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[first].waitForExistence(timeout: 5))
        let more = app.buttons["project-detail-more-menu"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        app.buttons["编辑项目资料"].tap()
        let name = app.textFields["工程名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" draft")
        XCTAssertEqual(name.value as? String, first + " draft")
        let originalOrientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = originalOrientation }
        // This covers rotation only. Native Duo folding has a separate preflight and case.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, first + " draft")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        attachScreenshot(app, named: "Project split editor after rotation")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(name.value as? String, first + " draft")
        app.navigationBars["编辑资料"].buttons["取消"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars[first].exists)

        let secondRow = app.staticTexts[second].firstMatch
        if !secondRow.isHittable {
            // Duo may place the system back control in its side toolbar.
            let back = app.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 3))
            back.tap()
        }
        XCTAssertTrue(secondRow.waitForExistence(timeout: 5))
        XCTAssertTrue(secondRow.isHittable)
        secondRow.tap()
        XCTAssertTrue(app.navigationBars[second].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Project split changed selection after editor cancellation")
    }

    func testDuoProjectWorkspaceEditorSurvivesNativeFoldCycle() throws {
        try requireDuoFoldSession()
        let app = launchApp(resetState: true)
        let project = "Duo Split Project"
        let otherProject = "Duo Other Project"
        createBusinessDraftTestProject(app, named: project)
        createBusinessDraftTestProject(app, named: otherProject)
        app.staticTexts[project].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[project].waitForExistence(timeout: 5))
        app.buttons["project-detail-more-menu"].tap()
        app.buttons["编辑项目资料"].tap()
        let name = app.textFields["工程名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" draft")
        XCTAssertEqual(name.value as? String, project + " draft")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        attachScreenshot(app, named: "Project editor draft before native fold cycle")
        let foldedWidth = app.frame.width
        // Scene geometry supplements the native controller receipt; field width alone is insufficient.
        try waitForDuoResize(app, app: app, stage: "project-editor-expand")
        // The window can finish resizing before the editing sheet and the
        // keyboard have moved to the new display. Do not fold mid-handoff.
        waitForStableControl(name, in: app, forInput: true)
        XCTAssertEqual(name.value as? String, project + " draft")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.typeText(" retained")
        try waitForDuoResize(app, app: app, stage: "project-editor-fold", returningToWidth: foldedWidth)
        waitForStableControl(name, in: app, forInput: true)
        XCTAssertEqual(name.value as? String, project + " draft retained")
        let done = app.buttons["keyboard-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, project + " draft retained")
        attachScreenshot(app, named: "Project editor retained through native fold cycle")
        app.navigationBars["编辑资料"].buttons["取消"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars[project].exists)

        // Cancelling the retained editor must return to the same selected project.
        app.buttons["project-detail-more-menu"].tap()
        app.buttons["编辑项目资料"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, project)
        app.navigationBars["编辑资料"].buttons["取消"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))

        verifyOtherProjectAfterFold(app, otherProject: otherProject)
    }

    private func verifyOtherProjectAfterFold(_ app: XCUIApplication, otherProject: String) {
        // A stale split selection must not prevent opening another project after folding.
        let otherProjectRow = app.staticTexts[otherProject].firstMatch
        if !otherProjectRow.exists || !otherProjectRow.isHittable {
            let back = app.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 10))
            waitForStableControl(back, in: app)
            XCTAssertTrue(back.isHittable)
            back.tap()
        }
        XCTAssertTrue(otherProjectRow.waitForExistence(timeout: 5))
        XCTAssertTrue(otherProjectRow.isHittable)
        otherProjectRow.tap()
        XCTAssertTrue(app.navigationBars[otherProject].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Duo project selection usable after native fold and editor cancellation")
    }
}

extension SitekeeperUITests {
    func requireDuoFoldSession() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["SITEKEEPER_DUO_INTERACTIVE"] == "1" else {
            throw XCTSkip("Requires the dedicated Duo device and native Device Hub fold controls.")
        }
        try XCTSkipUnless(
            environment["SITEKEEPER_DUO_POSTURE_VERIFIED"] == "1",
            "Requires a successful native posture-control preflight for this device session."
        )
        let session = environment["SITEKEEPER_DUO_PREFLIGHT_SESSION"] ?? ""
        try XCTSkipUnless(UUID(uuidString: session) != nil, "Requires this run's native preflight receipt UUID.")
        guard let expected = UUID(uuidString: environment["SITEKEEPER_DUO_EXPECTED_UDID"] ?? ""),
              let actual = UUID(uuidString: environment["SIMULATOR_UDID"] ?? ""), expected == actual else {
            throw DuoFoldTransitionError.unverifiedDevice
        }
        FileHandle.standardOutput.write(Data("DUO_SESSION \(session) device=\(actual.uuidString)\n".utf8))
    }

    func waitForDuoResize(
        _ element: XCUIElement, app: XCUIApplication, stage: String, returningToWidth: CGFloat? = nil
    ) throws {
        // Measure the scene: a capped form or PDF search field need not widen when it does.
        // Geometry alone is not native-fold evidence; requireDuoFoldSession gates the session.
        let width = app.frame.width
        guard width > 0 else { throw DuoFoldTransitionError.invalidInitialWidth(stage: stage) }
        FileHandle.standardOutput.write(Data("DUO_READY \(stage) width=\(width)\n".utf8))
        let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard element.exists, abs(app.frame.width - width) > 60 else { return false }
            return returningToWidth.map { abs(app.frame.width - $0) <= 8 } ?? true
        }, object: nil)
        guard XCTWaiter.wait(for: [resized], timeout: 90) == .completed else {
            throw DuoFoldTransitionError.resizeNotObserved(stage: stage)
        }
        // Native display handoff updates scene bounds before UIKit finishes its
        // keyboard, sheet and hit-test layout. Require the target to settle too.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [hittable], timeout: 20) == .completed else {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Native transition target unavailable \(stage)"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            attachScreenshot(app, named: "Native transition target unavailable \(stage)")
            throw DuoFoldTransitionError.targetNotHittable(stage: stage)
        }
        attachScreenshot(app, named: "Duo native transition \(stage)")
        FileHandle.standardOutput.write(Data("DUO_RESIZED \(stage) width=\(app.frame.width)\n".utf8))
    }
}
