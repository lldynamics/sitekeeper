import XCTest
import UIKit

extension SitekeeperUITests {
    func testDuoCompactRemindersExpandAndCollapse() throws {
        try requireDuoFoldSession()
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-uitest-skip-onboarding", "-languageCode", "zh-Hans",
                               "-AppleLanguages", "(zh-Hans)"]
        app.launchEnvironment["UITEST_REPOSITORY_FIXTURE"] = "1"
        // Seed overdue tasks and a missing attachment explicitly.
        // The paging fixture alone supplies neither of these risk categories.
        app.launchEnvironment["UITEST_RESET_STATE"] = "1"
        app.launchEnvironment["UITEST_DUO_SCROLL_FIXTURE"] = "1"
        app.launchEnvironment["UITEST_DUO_REMINDERS"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["primary-module-dashboard"].waitForExistence(timeout: 10),
                      "This check starts on the folded Duo.")
        let toggle = app.buttons["dashboard-risk-expansion-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "The isolated fixture must contain more than two alert categories.")
        // The header can exist below the fold before the lazy grid creates its
        // buttons. Leave room for both rows of the expanded grid on the outer screen.
        let dashboard = app.scrollViews.firstMatch
        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            if toggle.isHittable, toggle.frame.maxY <= dashboard.frame.midY { break }
            let start = dashboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
            let end = dashboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        waitForStableControl(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "已收起")
        let overdue = app.buttons["dashboard-risk-overdue"]
        XCTAssertTrue(overdue.waitForExistence(timeout: 10))
        XCTAssertTrue(overdue.isHittable)
        XCTAssertFalse(app.buttons["dashboard-risk-missingTodayLog"].exists)
        toggle.tap()
        XCTAssertTrue(app.buttons["dashboard-risk-missingTodayLog"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dashboard-risk-dataHealth"].waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "已展开")
        toggle.tap()
        XCTAssertTrue(app.buttons["dashboard-risk-missingTodayLog"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "已收起")
    }

    func testDuoCompactMaterialFiltersRemainAccessible() throws {
        try requireDuoFoldSession()
        let app = launchApp()
        XCTAssertTrue(app.buttons["primary-module-checklist"].waitForExistence(timeout: 10),
                      "This check starts on the folded Duo.")
        tapPrimaryModule(app, name: "工具箱")
        element(app, identifier: "材料中心", scrollingAttempts: 8).tap()
        let library = app.segmentedControls.buttons["材料库"]
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        library.tap()

        let price = app.buttons["material-library-price-filter"]
        let categoryManager = app.buttons["material-library-category-management"]
        XCTAssertTrue(price.waitForExistence(timeout: 8))
        XCTAssertTrue(price.isHittable)
        XCTAssertTrue(categoryManager.isHittable)
        XCTAssertTrue(app.buttons["material-library-add-custom-material"].isHittable)
        price.tap()
        app.buttons["未标价"].tap()
        XCTAssertEqual(price.value as? String, "未标价")
        let cable = app.buttons["电缆"]
        XCTAssertTrue(cable.waitForExistence(timeout: 5))
        cable.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "YJV 电力电缆")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cable.isSelected)
    }

    func testDuoCompactNavigationAtAccessibilityTextSize() throws {
        try requireDuoFoldSession()
        let app = launchApp(dynamicTypeSize: "accessibility5")
        let menu = app.descendants(matching: .any)["primary-module-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertTrue(menu.isHittable)
        tapPrimaryModule(app, name: "工具箱")
        XCTAssertTrue(app.staticTexts["工程工具箱"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(menu.value as? String, "工具箱")
    }

    func testDuoExpandedDarkProjectSidebarStaysClearWhileScrolling() throws {
        try requireDuoFoldSession()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires the native Duo phone workspace.")

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-uitest-skip-onboarding", "-languageCode", "zh-Hans",
                               "-AppleLanguages", "(zh-Hans)", "-appearanceMode", "dark",
                               "-uitest-dynamic-type-size", "large"]
        // This opt-in test runs on the dedicated simulator and adds synthetic
        // rows without resetting its existing data.
        app.launchEnvironment["UITEST_REPOSITORY_FIXTURE"] = "1"
        app.launch()
        tapPrimaryModule(app, name: "项目")

        let sidebar = app.collectionViews["边栏"].firstMatch
        let create = app.buttons["project-create-open"].firstMatch
        let firstFixture = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "分页工程 052")).firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertTrue(firstFixture.waitForExistence(timeout: 15))
        guard sidebar.exists, create.exists, firstFixture.isHittable else {
            attachScreenshot(app, named: "Duo project sidebar missing scroll fixture")
            XCTFail("The expanded project sidebar must show the synthetic long list.")
            return
        }

        let before = try duoUprightInnerDisplay()
        let sidebarFrame = sidebar.frame
        let toolbarBottom = create.frame.maxY
        sidebar.swipeUp()
        XCTAssertFalse(firstFixture.isHittable, "The fixture row must move out of view for the scroll check.")
        let after = try duoUprightInnerDisplay()

        let attachment = XCTAttachment(screenshot: after.screenshot)
        attachment.name = "Duo expanded dark project sidebar after scrolling"
        attachment.lifetime = .keepAlways
        add(attachment)

        // This empty part of the toolbar should remain unchanged when rows
        // scroll underneath. Sampling a grid also catches text leaking through.
        let left = sidebarFrame.minX + sidebarFrame.width * 0.22
        let right = sidebarFrame.minX + sidebarFrame.width * 0.42
        let top = max(8, create.frame.minY)
        let bottom = min(toolbarBottom, after.frame.height - 4)
        guard right > left, bottom > top else {
            XCTFail("The expanded sidebar and toolbar must have usable geometry.")
            return
        }
        try verifyScrolledSidebar(
            before: before, after: after, sidebarFrame: sidebarFrame,
            left: left, right: right, top: top, bottom: bottom
        )
    }

    private func verifyScrolledSidebar(
        before: (screenshot: XCUIScreenshot, image: CGImage, frame: CGRect),
        after: (screenshot: XCUIScreenshot, image: CGImage, frame: CGRect),
        sidebarFrame: CGRect, left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat
    ) throws {
        var changed = 0
        var count = 0
        for x in stride(from: left, through: right, by: 6) {
            for y in stride(from: top, through: bottom, by: 6) {
                let point = CGPoint(x: x, y: y)
                let a = try duoBackgroundSample(before.image, at: point, appFrame: before.frame)
                let b = try duoBackgroundSample(after.image, at: point, appFrame: after.frame)
                count += 1
                if a.distance(to: b) > 0.04 { changed += 1 }
            }
        }
        XCTAssertLessThan(Double(changed) / Double(count), 0.05,
                          "Scrolling must not change the background behind the project toolbar (\(changed)/\(count) patches changed).")

        let reference = try duoBackgroundSample(after.image,
                                                at: CGPoint(x: sidebarFrame.minX + 8, y: after.frame.midY),
                                                appFrame: after.frame)
        let topBackground = try duoBackgroundSample(after.image,
                                                    at: CGPoint(x: left, y: top), appFrame: after.frame)
        let bottomBackground = try duoBackgroundSample(after.image,
                                                       at: CGPoint(x: left, y: after.frame.maxY - 12),
                                                       appFrame: after.frame)
        XCTAssertGreaterThan(reference.brightness, 0.04, "The dark sidebar needs a painted background.")
        XCTAssertLessThan(reference.brightness, 0.25, "This regression must use dark appearance.")
        XCTAssertLessThan(topBackground.distance(to: reference), 0.025, "Toolbar and sidebar background should match.")
        XCTAssertLessThan(bottomBackground.distance(to: reference), 0.025, "Bottom safe area and sidebar background should match.")
    }

    func testDuoExpandedDarkToolboxBackgroundRemainsContinuous() throws {
        try requireDuoFoldSession()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires the native Duo phone workspace.")

        let app = XCUIApplication()
        // Launch overrides keep this visual check independent of saved appearance preferences.
        // Do not rotate or reset data: the native preflight must already have expanded Duo.
        app.launchArguments = ["-ui-testing", "-uitest-skip-onboarding", "-languageCode", "zh-Hans",
                               "-AppleLanguages", "(zh-Hans)", "-appearanceMode", "dark",
                               "-uitest-dynamic-type-size", "large"]
        app.launch()
        // XCUI reports coordinates in its own orientation, so its app width is
        // not the SwiftUI workspace width. Verify the two visible panes below.
        FileHandle.standardOutput.write(Data("DUO_TOOLBOX_APP_FRAME \(app.frame)\n".utf8))
        tapPrimaryModule(app, name: "工具箱")

        let catalog = app.descendants(matching: .any)["toolbox-phone-catalog"].firstMatch
        let detail = app.descendants(matching: .any)["toolbox-phone-detail"].firstMatch
        XCTAssertTrue(catalog.waitForExistence(timeout: 8))
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        let pane = catalog.frame
        FileHandle.standardOutput.write(Data("DUO_TOOLBOX_PANES catalog=\(pane) detail=\(detail.frame)\n".utf8))
        guard pane.width > 0 && detail.frame.width > 0
                && pane.maxX <= detail.frame.minX + 2 else {
            attachScreenshot(app, named: "Duo toolbox missing expanded panes")
            XCTFail("The verified expanded Duo must show separate catalog and detail panes.")
            return
        }

        let quickHeader = catalog.staticTexts["快捷工具"].firstMatch
        let practicalHeader = catalog.staticTexts["实用工具"].firstMatch
        let camera = catalog.staticTexts["水印相机"].firstMatch
        let materials = catalog.staticTexts["材料中心"].firstMatch
        for element in [quickHeader, practicalHeader, camera, materials] {
            guard element.waitForExistence(timeout: 5), element.isHittable else {
                attachScreenshot(app, named: "Duo toolbox missing visual sample anchor")
                XCTFail("The visual fixture must expose both headers and ordinary tool rows: \(element)")
                return
            }
        }

        // The Duo's outer primary display is dark while opened. Capture the
        // active inner display instead of XCUIApplication's primary screenshot.
        let screens = XCUIScreen.screens
        FileHandle.standardOutput.write(Data("DUO_TOOLBOX_SCREENS \(screens.count)\n".utf8))
        guard screens.count > 1 else {
            XCTFail("The opened Duo must expose its inner display to screenshot automation.")
            return
        }
        let image = try captureUprightToolbox(screens[screens.count - 1].screenshot())
        // All coordinates come from XCUI geometry. The trailing strip lies outside the
        // text/chevron insets but inside the pane, including the former black header notch.
        let points: [(String, CGPoint)] = [
            ("camera-row", CGPoint(x: pane.maxX - 6, y: camera.frame.midY)),
            ("materials-row", CGPoint(x: pane.maxX - 6, y: materials.frame.midY)),
            ("quick-header", CGPoint(x: pane.maxX - 6, y: quickHeader.frame.midY)),
            ("practical-header", CGPoint(x: pane.maxX - 6, y: practicalHeader.frame.midY)),
            ("practical-header-interior", CGPoint(x: pane.minX + pane.width * 0.60,
                                                   y: practicalHeader.frame.midY))
        ]
        try verifyToolboxSamples(points, image: image, app: app)
    }

    private func captureUprightToolbox(_ screenshot: XCUIScreenshot) throws -> CGImage {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Duo expanded dark toolbox sampled background"
        attachment.lifetime = .keepAlways
        add(attachment)
        // The inner-display UIImage can carry a rotation while its CGImage is
        // still portrait. Render it upright before mapping XCUI coordinates.
        let capturedImage = screenshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = capturedImage.scale
        format.opaque = true
        let uprightImage = UIGraphicsImageRenderer(size: capturedImage.size, format: format).image { _ in
            capturedImage.draw(at: .zero)
        }
        let image = try XCTUnwrap(uprightImage.cgImage)
        FileHandle.standardOutput.write(Data("DUO_TOOLBOX_IMAGE size=\(capturedImage.size) orientation=\(capturedImage.imageOrientation.rawValue) pixels=\(image.width)x\(image.height)\n".utf8))
        return image
    }

    private func verifyToolboxSamples(_ points: [(String, CGPoint)], image: CGImage, app: XCUIApplication) throws {
        let reportedFrame = app.frame
        let screenshotFrame = image.width > image.height && reportedFrame.width < reportedFrame.height
            ? CGRect(x: 0, y: 0, width: reportedFrame.height, height: reportedFrame.width)
            : reportedFrame
        let samples = try points.map { name, point in
            (name, point, try duoBackgroundSample(image, at: point, appFrame: screenshotFrame))
        }
        let evidence = XCTAttachment(string: samples.map { "\($0.0) at \($0.1): \($0.2)" }.joined(separator: "\n"))
        evidence.name = "Duo toolbox background sample coordinates and RGB"
        evidence.lifetime = .keepAlways
        add(evidence)

        let reference = samples[0].2
        // A black reference would let the original missing-background defect pass.
        // These broad bounds establish dark appearance without encoding a system color.
        XCTAssertGreaterThan(reference.brightness, 0.04, "Ordinary tool rows must have a painted background.")
        XCTAssertLessThan(reference.brightness, 0.25, "This regression must run in dark appearance.")
        for sample in samples.dropFirst() {
            XCTAssertLessThan(sample.2.distance(to: reference), 0.025,
                              "Background discontinuity at \(sample.0), \(sample.1): \(sample.2); row reference \(reference)")
        }
    }
}

private struct DuoBackgroundSample: CustomStringConvertible {
    let red: Double
    let green: Double
    let blue: Double

    var brightness: Double { (red + green + blue) / 3 }
    var description: String { String(format: "RGB(%.3f, %.3f, %.3f)", red, green, blue) }

    func distance(to other: Self) -> Double {
        max(abs(red - other.red), max(abs(green - other.green), abs(blue - other.blue)))
    }
}

private extension SitekeeperUITests {
    func duoUprightInnerDisplay() throws -> (screenshot: XCUIScreenshot, image: CGImage, frame: CGRect) {
        let screens = XCUIScreen.screens
        guard screens.count > 1 else {
            throw XCTSkip("The opened Duo inner display is unavailable to screenshot automation.")
        }
        let screenshot = screens[screens.count - 1].screenshot()
        let captured = screenshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = captured.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: captured.size, format: format).image { _ in
            captured.draw(at: .zero)
        }
        let image = try XCTUnwrap(upright.cgImage)
        let appFrame = XCUIApplication().frame
        let frame = image.width > image.height && appFrame.width < appFrame.height
            ? CGRect(x: 0, y: 0, width: appFrame.height, height: appFrame.width)
            : appFrame
        return (screenshot, image, frame)
    }

    func duoBackgroundSample(_ image: CGImage, at point: CGPoint, appFrame: CGRect) throws -> DuoBackgroundSample {
        let region = CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)
        XCTAssertTrue(appFrame.contains(region), "Sample must remain inside the screenshot: \(region)")
        let scaleX = CGFloat(image.width) / appFrame.width
        let scaleY = CGFloat(image.height) / appFrame.height
        let pixels = CGRect(x: (region.minX - appFrame.minX) * scaleX,
                            y: (region.minY - appFrame.minY) * scaleY,
                            width: region.width * scaleX, height: region.height * scaleY).integral
        let crop = try XCTUnwrap(image.cropping(to: pixels))
        var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: crop.width, height: crop.height,
                                          bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(crop.width), height: CGFloat(crop.height)))
            return true
        }
        XCTAssertTrue(rendered, "Screenshot pixels must be readable.")
        // Small patches and a median tolerate isolated antialiased text edges.
        func median(_ channel: Int) -> Double {
            let values = stride(from: channel, to: bytes.count, by: 4).map { bytes[$0] }.sorted()
            return Double(values[values.count / 2]) / 255
        }
        return DuoBackgroundSample(red: median(0), green: median(1), blue: median(2))
    }
}
