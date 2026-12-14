import XCTest
import UIKit

extension SitekeeperUITests {
    func testWatermarkDraftsRestoreAndBatchLogKeepsPhotos() {
        let app = launchWatermarkApp(seed: true)
        openWatermark(app)
        XCTAssertTrue(app.staticTexts["watermark-draft-status"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["watermark-draft-status"].label.contains("已暂存"))
        selectAllWatermarkDrafts(app)
        XCTAssertTrue(app.staticTexts["已选 2 / 2 张"].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Watermark draft gallery")
        app.terminate()
        let restored = launchWatermarkApp(seed: false)
        openWatermark(restored)
        XCTAssertTrue(restored.staticTexts["watermark-draft-status"].waitForExistence(timeout: 15))
        selectAllWatermarkDrafts(restored)
        XCTAssertTrue(restored.staticTexts["已选 2 / 2 张"].waitForExistence(timeout: 5))
        watermarkControl(restored, identifier: "watermark-batch-log").tap()
        XCTAssertTrue(restored.navigationBars["施工日志"].waitForExistence(timeout: 10) || restored.navigationBars["新增日志"].waitForExistence(timeout: 10))
        attachScreenshot(restored, named: "Watermark batch log draft")
    }

    func testWatermarkAnnotationPreservesSourceAndCreatesThirdDraft() {
        let app = launchWatermarkApp(seed: true)
        openWatermark(app)
        XCTAssertTrue(app.staticTexts["watermark-draft-status"].waitForExistence(timeout: 15))
        watermarkControl(app, identifier: "watermark-photo-actions").tap()
        let annotation = app.buttons["watermark-annotate-copy"]
        XCTAssertTrue(annotation.waitForExistence(timeout: 5))
        annotation.tap()
        XCTAssertTrue(app.navigationBars["照片标注"].waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Watermark annotation editor")
        app.buttons["添加箭头"].tap()
        app.buttons["保存副本"].tap()
        XCTAssertTrue(app.navigationBars["照片标注"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["watermark-draft-status"].waitForExistence(timeout: 10))
        selectAllWatermarkDrafts(app)
        XCTAssertTrue(app.staticTexts["已选 3 / 3 张"].waitForExistence(timeout: 10))
    }

    private func selectAllWatermarkDrafts(_ app: XCUIApplication) {
        let toggle = watermarkControl(app, identifier: "watermark-multi-select")
        if toggle.value as? String != "1" {
            // The switch keeps its width when the form row expands on iPad.
            if UIDevice.current.userInterfaceIdiom == .pad {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                    .withOffset(CGVector(dx: -24, dy: 0))
                    .tap()
            } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            }
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
        watermarkControl(app, identifier: "watermark-select-all").tap()
    }

    private func watermarkControl(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        let form = app.collectionViews["watermark-camera-form"].firstMatch
        let control = form.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        let formFrame = form.frame
        let top = max(formFrame.minY, app.navigationBars["水印相机"].frame.maxY) + 8
        let bottom = min(formFrame.maxY, app.frame.maxY) - 8
        let height = bottom - top
        XCTAssertGreaterThan(height, 40)
        let start = form.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: formFrame.width / 2,
            dy: (top + bottom) / 2 - formFrame.minY
        ))

        for _ in 0..<8 {
            // XCTest can report controls behind the navigation bar as hittable.
            let frame = control.exists ? control.frame : .null
            if frame.minY >= top, frame.maxY <= bottom, control.isHittable {
                return control
            }
            let distance = height / 3
            let direction: CGFloat = frame.minY < top ? 1 : -1
            let end = start.withOffset(CGVector(dx: 0, dy: direction * distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }

        XCTFail("Watermark control is not visible: \(identifier)")
        return control
    }

    private func launchWatermarkApp(seed: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-skip-onboarding", "-AppleLanguages", "(zh-Hans)", "-languageCode", "zh-Hans"]
        if seed { app.launchArguments += ["-uitest-reset-state", "-uitest-review-regression-fixture", "-uitest-watermark-fixture"] }
        app.launchEnvironment["UITEST_REVIEW_REGRESSION_FIXTURE"] = seed ? "1" : "0"
        app.launch()
        return app
    }

    private func openWatermark(_ app: XCUIApplication) {
        tapPrimaryModule(app, name: "工具箱")
        let camera = app.staticTexts["水印相机"].firstMatch
        XCTAssertTrue(camera.waitForExistence(timeout: 10))
        camera.tap()
    }
}
