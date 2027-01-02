import Foundation
import PDFKit
import Testing
import UIKit
import SwiftUI
@testable import sitekeeper

extension AppPDFPreviewTests {
    @Test func blueprintClearKeepsPinsScaleAndOtherPagesAndMergesNewMarksOnUndo() throws {
        let points = [PDFNormalizedPoint(x: 0.1, y: 0.2), PDFNormalizedPoint(x: 0.5, y: 0.6)]
        let scale = PDFBlueprintPageScale(
            pageIndex: 1, pointA: points[0], pointB: points[1], realWorldMeters: 5,
            pageWidthPoints: 600, pageHeightPoints: 800
        )
        let pin = PDFBlueprintIssuePin(pageIndex: 1, point: points[0], todoID: UUID(), title: "Original")
        let other = PDFBlueprintStroke(pageIndex: 0, points: points)
        let stroke = PDFBlueprintStroke(pageIndex: 1, points: points)
        let distance = PDFBlueprintMeasurement(pageIndex: 1, kind: .distance, points: points)
        let area = PDFBlueprintMeasurement(pageIndex: 2, kind: .area, points: points + [.init(x: 0.5, y: 0.2)])
        var drawing = ProjectDrawing(projectId: UUID(), name: "Plan", fileName: "plan.pdf", fileType: "pdf")
        drawing.pdfWorkspace = PDFBlueprintWorkspace(
            pageScales: [scale], measurements: [distance, area], strokes: [stroke, other], issuePins: [pin]
        )
        let plan = try #require(PDFBlueprintPageClear(drawing: drawing, pageIndex: 1, epoch: 4))
        #expect(plan.strokes == [stroke])
        #expect(plan.measurements == [distance])
        var cleared = try #require(plan.result(in: drawing, pageIndex: 1, epoch: 4, undo: false))
        #expect(cleared.strokes == [other])
        #expect(cleared.measurements == [area])
        #expect(cleared.issuePins == [pin])
        #expect(cleared.pageScales == [scale])
        drawing.pdfWorkspace = cleared
        #expect(PDFBlueprintPageClear(drawing: drawing, pageIndex: 1, epoch: 4) == nil)

        let later = PDFBlueprintStroke(pageIndex: 1, points: points)
        let newer = PDFBlueprintMeasurement(pageIndex: 1, kind: .distance, points: points)
        cleared.strokes.append(later)
        cleared.measurements.append(newer)
        cleared.issuePins[0].title = "Updated"
        cleared.pageScales[0].realWorldMeters = 12
        drawing.pdfWorkspace = cleared
        let restored = try #require(plan.result(in: drawing, pageIndex: 1, epoch: 4, undo: true))
        #expect(restored.strokes == [stroke, other, later])
        #expect(restored.measurements == [distance, area, newer])
        #expect(restored.issuePins == cleared.issuePins)
        #expect(restored.pageScales == cleared.pageScales)
        drawing.pdfWorkspace = restored
        #expect(plan.result(in: drawing, pageIndex: 1, epoch: 4, undo: true) == nil)
    }

    @Test func blueprintClearRejectsStalePageSourceOrChangesUnderConfirmation() throws {
        let points = [PDFNormalizedPoint(x: 0.1, y: 0.2), PDFNormalizedPoint(x: 0.5, y: 0.6)]
        let stroke = PDFBlueprintStroke(pageIndex: 0, points: points)
        var drawing = ProjectDrawing(projectId: UUID(), name: "Plan", fileName: "plan.pdf", fileType: "pdf")
        drawing.pdfWorkspace = PDFBlueprintWorkspace(strokes: [stroke])
        let plan = try #require(PDFBlueprintPageClear(drawing: drawing, pageIndex: 0, epoch: 1))
        var updated = drawing
        updated.pdfWorkspace?.strokes[0].note = "Edited while confirming"
        #expect(plan.result(in: updated, pageIndex: 0, epoch: 1, undo: false) == nil)
        #expect(plan.result(in: updated, pageIndex: 0, epoch: 1, undo: true) == nil)
        let cleared = try #require(plan.result(in: drawing, pageIndex: 0, epoch: 1, undo: false))
        #expect(cleared.normalizedForStorage() == nil)
        for undo in [false, true] {
            var source = drawing
            if undo { source.pdfWorkspace = nil }
            #expect(plan.result(in: source, pageIndex: 1, epoch: 1, undo: undo) == nil)
            #expect(plan.result(in: source, pageIndex: 0, epoch: 2, undo: undo) == nil)
            var replacement = source
            replacement.id = UUID()
            #expect(plan.result(in: replacement, pageIndex: 0, epoch: 1, undo: undo) == nil)
            replacement = source
            replacement.projectId = UUID()
            #expect(plan.result(in: replacement, pageIndex: 0, epoch: 1, undo: undo) == nil)
            replacement = source
            replacement.fileName = "replacement.pdf"
            #expect(plan.result(in: replacement, pageIndex: 0, epoch: 1, undo: undo) == nil)
            replacement = source
            replacement.version = "V2"
            #expect(plan.result(in: replacement, pageIndex: 0, epoch: 1, undo: undo) == nil)
        }
        drawing.pdfWorkspace = nil
        let restored = try #require(plan.result(in: drawing, pageIndex: 0, epoch: 1, undo: true))
        #expect(restored.strokes == [stroke])
    }
}

extension AppPDFPreviewTests {
    @Test func ignoresPendingPageDrawAfterDocumentRelease() throws {
        let view = AppLayoutPDFView()
        let page = TestFixtures.PreviewDrawProbe()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        try autoreleasepool {
            let document = PDFDocument()
            document.insert(page, at: 0)
            _ = renderer.image { view.draw(page, to: $0.cgContext) }
            try #require(page.document === document)
            #expect(page.drawCount == 1)
        }
        try #require(page.document == nil)
        _ = renderer.image { view.draw(page, to: $0.cgContext) }
        #expect(page.drawCount == 1, "A pending tile must not render a page whose document has gone away.")
    }

    @Test func restoringAReferencedPageDoesNotStealTheAdjacentEditorsKeyboard() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("adjacent-editor.pdf")
        try makePDF().write(to: url)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        let controller = AppPDFPreviewController(url: url)
        let editor = UITextField(frame: CGRect(x: 20, y: 20, width: 300, height: 44))
        editor.text = "Issue draft"
        window.rootViewController = root
        root.addChild(controller)
        root.view.addSubview(controller.view)
        controller.didMove(toParent: root)
        root.view.addSubview(editor)
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }
        controller.view.frame = CGRect(x: 0, y: 80, width: 390, height: 500)
        controller.view.layoutIfNeeded()
        let secondPage = try #require(controller.document?.page(at: 1))
        controller.pdfView.go(to: secondPage)
        let originalDocument = controller.document
        controller.setPreviewVisible(false)
        #expect(controller.view.isHidden)
        #expect(!controller.view.isUserInteractionEnabled)
        #expect(controller.pdfView.documentView?.isFirstResponder == false)
        try #require(editor.becomeFirstResponder())
        editor.selectedTextRange = editor.textRange(from: editor.endOfDocument, to: editor.endOfDocument)

        try await resizeWithActiveEditor(controller, editor: editor, secondPage: secondPage)
        controller.setPreviewVisible(true)
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!controller.view.isHidden)
        #expect(controller.document === originalDocument)
        #expect(controller.pdfView.currentPage === secondPage)
        #expect(editor.isFirstResponder)
        editor.insertText(" retained")
        #expect(editor.text == "Issue draft retained")
    }

    private func resizeWithActiveEditor(_ controller: AppPDFPreviewController, editor: UITextField, secondPage: PDFPage) async throws {
        for size in [CGSize(width: 780, height: 350), CGSize(width: 390, height: 500)] {
            controller.view.frame.size = size
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            #expect(controller.pdfView.currentPage === secondPage)
            #expect(editor.isFirstResponder, "Restoring the referenced PDF page must not take the editor's focus.")
        }
    }

    @Test func firstPageSurvivesShortViewportAndRestoresReadingPosition() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("first-page-resize.pdf")
        try makePDF().write(to: url)
        let controller = AppPDFPreviewController(url: url)
        layout(controller)
        let document = try #require(controller.document)
        controller.searchButton.sendActions(for: .touchUpInside)
        controller.searchBar.text = "page one"
        controller.search(text: "page one")
        #expect(controller.pdfView.currentPage === document.page(at: 0))
        for size in [CGSize(width: 466, height: 380), CGSize(width: 660, height: 220),
                     CGSize(width: 466, height: 380)] {
            controller.view.frame.size = size
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            #expect(controller.document === document)
            #expect(controller.searchBar.text == "page one")
            #expect(controller.searchMatches.count == 1)
            #expect(controller.pdfView.currentPage === document.page(at: 0))
            #expect(controller.pageLabel.text == "1 / 2")
        }
    }

    @Test func searchControlsRemainVisibleAboveAShortLandscapeKeyboardAndReturnToMultipleRows() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("landscape-search.pdf")
        try makePDF().write(to: url)
        let controller = AppPDFPreviewController(url: url)
        layout(controller)
        controller.searchButton.sendActions(for: .touchUpInside)
        let input = controller.searchBar.searchTextField
        controller.searchBar.text = "page one"
        controller.search(text: "page one")
        // Simulate the space left by a landscape keyboard, then dismissal and portrait at a larger type size.
        for size in [CGSize(width: 844, height: 112), CGSize(width: 844, height: 320), CGSize(width: 390, height: 610)] {
            if size.width == 390 {
                controller.view.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            }
            controller.view.frame.size = size
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            controller.viewDidLayoutSubviews()
            controller.view.layoutIfNeeded()
            let page = controller.pageLabel.convert(controller.pageLabel.bounds, to: controller.view)
            let query = input.convert(input.bounds, to: controller.view)
            let result = controller.searchResultLabel.convert(controller.searchResultLabel.bounds, to: controller.view)
            let visible = controller.view.bounds.insetBy(dx: -1, dy: -1)
            for frame in [page, query, result] {
                #expect(!frame.isEmpty && visible.contains(frame))
            }
            #expect(controller.searchBar.bounds.height >= 44)
            #expect(query.width >= 80)
            #expect(controller.searchBar.searchTextField === input)
            #expect(input.text == "page one")
            #expect(controller.pageLabel.text == "1 / 2")
            #expect(controller.searchResultLabel.text == "1 / 1")
            if size.height == 112 {
                #expect(page.maxX <= query.minX && query.maxX <= result.minX)
            } else {
                #expect(page.maxY <= query.minY && query.maxY <= result.minY)
            }
        }
    }

    @Test func resizingKeepsManualZoomAndReadingPageWithoutReplacingTheDocument() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("zoom-resize.pdf")
        try makePDF().write(to: url)
        let controller = AppPDFPreviewController(url: url)
        layout(controller)
        let document = try #require(controller.document)
        controller.pdfView.go(to: try #require(document.page(at: 1)))
        controller.pdfView.autoScales = false
        controller.pdfView.scaleFactor = 1.8
        let page = try #require(document.page(at: 1))
        let readingTop = controller.pdfView.convert(controller.pdfView.bounds.origin, to: page).y
        for width: CGFloat in [390, 900, 390] {
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 600)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            #expect(controller.document === document)
            #expect(controller.pdfView.currentPage === document.page(at: 1))
            #expect(abs(controller.pdfView.scaleFactor - 1.8) < 0.01)
            let restoredTop = controller.pdfView.convert(controller.pdfView.bounds.origin, to: page).y
            #expect(abs(restoredTop - readingTop) < 1)
        }
    }
}
