import Foundation
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import sitekeeper

@MainActor
enum TestFixtures {
    // A window can own first responder before UIKit finishes appearing. Tearing
    // it down then can deliver appearance callbacks to the next test.
    final class WindowRoot: UIViewController {
        private(set) var hasAppeared = false

        func waitForAppearance(ready: () -> Bool = { true }) async throws {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(1))
            while clock.now < deadline, !hasAppeared || !ready() {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(hasAppeared)
            try #require(ready())
        }

        func embed(_ child: UIViewController) {
            addChild(child)
            child.view.frame = view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasAppeared = true
        }
    }

    final class HostingController<Content: View>: UIHostingController<Content> {
        private(set) var hasAppeared = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasAppeared = true
        }

        func descendant<T: UIViewController>(ofType type: T.Type) -> T? {
            func find(in parent: UIViewController) -> T? {
                if let child = parent as? T { return child }
                return parent.children.lazy.compactMap { find(in: $0) }.first
            }
            return find(in: self)
        }

        func visiblePreview() async throws -> AppPDFPreviewController {
            var loaded: AppPDFPreviewController?
            for _ in 0..<40 {
                loaded = descendant(ofType: AppPDFPreviewController.self)
                if hasAppeared, loaded?.pdfView.currentPage != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(hasAppeared)
            let controller = try #require(loaded)
            let page = try #require(controller.pdfView.currentPage)
            #expect(page.document === controller.document)
            try await TestFixtures.waitForRenderedText("Review page one", in: controller.pdfView)
            return controller
        }
    }

    final class PreviewDrawProbe: PDFPage {
        private(set) var drawCount = 0

        override func draw(with box: PDFDisplayBox, to context: CGContext) {
            drawCount += 1
        }
    }

    // PDFKit can publish currentPage before it paints a single tile. Sample only
    // the synthetic text bounds so a blank page cannot count as a loaded preview.
    static func waitForRenderedText(_ text: String, in view: PDFView) async throws {
        let page = try #require(view.currentPage)
        let selection = try #require(page.document?.findString(text, withOptions: []).first)
        let bounds = selection.bounds(for: page)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        repeat {
            let region = view.convert(bounds, from: page).intersection(view.bounds)
            if !region.isEmpty, hasTextContrast(in: region, of: view) { return }
            try await Task.sleep(for: .milliseconds(50))
        } while clock.now < deadline
        Issue.record("The PDF preview never rendered the expected text: \(text)")
    }

    private static func hasTextContrast(in region: CGRect, of view: UIView) -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: region.size, format: format).image { context in
            context.cgContext.translateBy(x: -region.minX, y: -region.minY)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        guard let drawing = image.cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 64 * 16)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 64, height: 16, bitsPerComponent: 8,
                                          bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(drawing, in: CGRect(x: 0, y: 0, width: 64, height: 16))
            return bytes.contains { $0 < 100 } && bytes.contains { $0 > 210 }
        }
    }

    static func makeJPEGData() throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let image = renderer.image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            throw FileStorageError.imageEncodingFailed
        }
        return data
    }

    static func projectSnapshot(projectName: String) -> BackupSnapshot {
        BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(name: projectName, location: "", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            templates: []
        )
    }
}
