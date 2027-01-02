import Foundation
import Metal
import MetalKit
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct AppCADPreviewTests {
    @Test func dashboardOpensLocalDrawingsWithoutAProject() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let dwg = directory.appendingPathComponent("施工图.DWG")
        let dxf = directory.appendingPathComponent("施工图.DxF")
        #expect(AppCADLoader.writeSampleDWG(to: dwg))
        #expect(AppCADLoader.writeSampleDXF(to: dxf))
        for url in [dwg, dxf] {
            let selected = try #require(DashboardCADFile(url: url))
            #expect(selected.url == url)
            guard case .loaded(let snapshot) = await AppCADLoader.load(url: selected.url) else {
                Issue.record("Expected the dashboard drawing to load")
                continue
            }
            #expect(!snapshot.layouts.isEmpty)
        }

        #expect(DashboardCADFile(url: directory.appendingPathComponent("图纸.pdf")) == nil)
        #expect(DashboardCADFile(url: directory.appendingPathComponent("folder.dwg", isDirectory: true)) == nil)
        let remote = try #require(URL(string: "https://example.com/sample.dxf"))
        #expect(DashboardCADFile(url: remote) == nil)
    }

    @Test func sampleDWGAndDXFLoadWithLayersLayoutsChunksAndCleanedTexts() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let dwgURL = directory.appendingPathComponent("sample.dwg")
        let dxfURL = directory.appendingPathComponent("sample.dxf")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))
        #expect(AppCADLoader.writeSampleDXF(to: dxfURL))

        for url in [dwgURL, dxfURL] {
            let outcome = await AppCADLoader.load(url: url)
            guard case .loaded(let snapshot) = outcome else {
                Issue.record("Expected loaded CAD snapshot for \(url.lastPathComponent)")
                continue
            }
            #expect(snapshot.layers.count >= 3)
            #expect(snapshot.layouts.count >= 2)
            let modelLayout = try #require(snapshot.layouts.first)
            #expect(modelLayout.isModelSpace)
            #expect(!modelLayout.chunks.isEmpty)
            for chunk in modelLayout.chunks {
                #expect(chunk.lineCountLOD0 >= chunk.lineCountLOD1)
                #expect(chunk.lineCountLOD1 >= chunk.lineCountLOD2)
            }
            let allTexts = snapshot.layouts.flatMap { $0.texts.map(\.text) }
            #expect(allTexts.contains { $0.contains("轴网 A-1") })
            #expect(allTexts.contains { $0.contains("配电箱 AL1") })
            #expect(allTexts.contains { $0.contains("⌀12@200") })
        }
    }

    @Test func viewportFocalZoomPreservesWorldPointAndPanTranslatesAccurately() {
        let bounds = CGRect(x: -5000, y: -3000, width: 10000, height: 6000)
        let viewSize = CGSize(width: 400, height: 800)
        var viewport = CADViewportState.fitted(bounds: bounds, viewSize: viewSize)

        let anchorView = CGPoint(x: 140, y: 270)
        let worldBefore = viewport.worldPoint(fromViewPoint: anchorView, viewSize: viewSize)
        viewport.zoomBy(factor: 2.75, anchorViewPoint: anchorView, viewSize: viewSize, minScale: 1e-6, maxScale: 1000)
        let worldAfter = viewport.worldPoint(fromViewPoint: anchorView, viewSize: viewSize)
        #expect(abs(worldBefore.x - worldAfter.x) < 1e-6)
        #expect(abs(worldBefore.y - worldAfter.y) < 1e-6)

        let testWorld = SIMD2<Double>(1200, -800)
        let beforePanView = viewport.viewPoint(fromWorldPoint: testWorld, viewSize: viewSize)
        viewport.panBy(viewDelta: CGSize(width: 45, height: -60))
        let afterPanView = viewport.viewPoint(fromWorldPoint: testWorld, viewSize: viewSize)
        #expect(abs((afterPanView.x - beforePanView.x) - 45) < 1e-6)
        #expect(abs((afterPanView.y - beforePanView.y) + 60) < 1e-6)
    }

    @Test func cancelledLoadReturnsWithoutCachingGeometry() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cancelled.dxf")
        try #require(AppCADLoader.writeSampleDXF(to: url))

        let load = Task { await AppCADLoader.load(url: url) }
        load.cancel()

        guard case .cancelled = await load.value else {
            Issue.record("Expected a cancelled CAD load")
            return
        }
        #expect(AppCADCache.read(for: url) == nil)
    }

    @Test func hidingAndDismissingCancelPendingLoadsAndReopeningCanLoad() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("reopen.dwg")
        try #require(AppCADLoader.writeSampleDWG(to: url))

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = AppCADCanvasController(url: url)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // Finish UIKit's initial window presentation before simulating a dismissal.
        try await waitForSnapshot(controller: controller, window: window)
        controller.loadDocument()
        let hiddenLoad = try #require(controller.loadTask)
        controller.setPreviewVisible(false)
        controller.loadDocumentIfReady()
        #expect(hiddenLoad.isCancelled)
        #expect(controller.loadTask == nil)

        controller.setPreviewVisible(true)
        controller.loadDocument()
        let dismissedLoad = try #require(controller.loadTask)
        controller.beginAppearanceTransition(false, animated: false)
        controller.endAppearanceTransition()
        controller.loadDocumentIfReady()
        #expect(dismissedLoad.isCancelled)
        #expect(controller.loadTask == nil)
        #expect(controller.loadedURL == nil)

        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        let reopenedLoad = try #require(controller.loadTask)
        await reopenedLoad.value
        try await waitForSnapshot(controller: controller, window: window)
        guard case .ready = controller.uiState.phase else {
            Issue.record("Reopened drawing did not return to the ready state")
            return
        }
        #expect(controller.loadedURL == url)
        #expect(controller.loadTask == nil)
    }

    @Test func canvasControllerSwitchesLayoutsTogglesLayersSearchesAndRecovers() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dwgURL = directory.appendingPathComponent("site.dwg")
        let corruptURL = directory.appendingPathComponent("corrupt.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))
        try Data("NOT A DWG".utf8).write(to: corruptURL)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        let controller = AppCADCanvasController(url: dwgURL, isDarkBackground: true)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        try await waitForSnapshot(controller: controller, window: window)
        let snapshot = try #require(controller.loadedSnapshot)
        #expect(snapshot.layouts.count >= 2)
        #expect(controller.currentLayoutIndex == 0)

        controller.selectLayout(at: 1)
        #expect(controller.currentLayoutIndex == 1)
        controller.selectLayout(at: 0)
        #expect(controller.currentLayoutIndex == 0)

        let firstLayerID = try #require(snapshot.layers.first?.id)
        controller.setLayerVisible(firstLayerID, isVisible: false)
        #expect(!controller.visibleLayerIndices.contains(firstLayerID))
        controller.setAllLayersVisible(true)
        #expect(controller.visibleLayerIndices.count == snapshot.layers.count)

        controller.search(text: "AL1")
        #expect(!controller.searchMatches.isEmpty)
        let initialIndex = controller.selectedMatchIndex
        controller.selectNextMatch()
        #expect(controller.selectedMatchIndex == (initialIndex + 1) % controller.searchMatches.count)
        #expect(controller.uiState.selectedMatchIndex == controller.selectedMatchIndex)
        controller.selectPreviousMatch()
        #expect(controller.selectedMatchIndex == initialIndex)
        #expect(controller.uiState.selectedMatchIndex == initialIndex)

        controller.update(url: corruptURL, isDarkBackground: false)
        for _ in 0..<40 {
            if case .failed = controller.uiState.phase { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard case .failed = controller.uiState.phase else {
            Issue.record("Expected corrupt DWG to report failed phase")
            return
        }

        controller.update(url: dwgURL, isDarkBackground: true)
        try await waitForSnapshot(controller: controller, window: window)
        #expect(controller.loadedSnapshot != nil)
    }
}

// MARK: - Search, resizing and cached previews

extension AppCADPreviewTests {
    @Test func textSearchKeepsMultilineLabelReadableAndInsideRotatedCanvas() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("search.dxf")
        #expect(AppCADLoader.writeSampleDXF(to: url))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = AppCADCanvasController(url: url)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await waitForSnapshot(controller: controller, window: window)
        controller.search(text: "AL1")
        let match = try #require(controller.searchMatches.first)
        let item = try #require(controller.activeLayout?.texts.first { $0.id == match.textIndex })
        #expect(item.text.contains("配电箱 AL1"))
        for (size, angle) in [(CGSize(width: 390, height: 600), 0.0),
                              (CGSize(width: 700, height: 360), Double.pi / 2)] {
            controller.view.frame.size = size
            controller.view.layoutIfNeeded()
            controller.viewportState.rotationRadians = angle
            controller.focusCurrentSearchMatch(animated: false)
            let viewport = controller.viewportState
            #expect(viewport.center == match.worldCenter)
            #expect(viewport.rotationRadians == angle)
            let lineHeight = Double(item.height) * viewport.pointsPerWorldUnit
            #expect(lineHeight >= 18)
            #expect(lineHeight <= 36)
            let canvas = CGRect(origin: .zero, size: controller.effectiveViewSize).insetBy(dx: 8, dy: 8)
            for x in [match.focusRect.minX, match.focusRect.maxX] {
                for y in [match.focusRect.minY, match.focusRect.maxY] {
                    let point = viewport.viewPoint(fromWorldPoint: SIMD2(Double(x), Double(y)), viewSize: controller.effectiveViewSize)
                    #expect(canvas.contains(point))
                }
            }
        }
    }

    @Test func resizingPreservesManualZoomWithoutStealingAdjacentKeyboard() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dwgURL = directory.appendingPathComponent("resize.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        let controller = AppCADCanvasController(url: dwgURL)
        let editor = UITextField(frame: CGRect(x: 20, y: 20, width: 300, height: 44))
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
        try await waitForSnapshot(controller: controller, window: window)

        var customViewport = controller.viewportState
        customViewport.zoomBy(
            factor: 2.5,
            anchorViewPoint: CGPoint(x: 195, y: 250),
            viewSize: controller.effectiveViewSize,
            minScale: 1e-6,
            maxScale: 1000
        )
        controller.viewportState = customViewport
        let savedCenter = controller.viewportState.center
        let savedScale = controller.viewportState.pointsPerWorldUnit

        try #require(editor.becomeFirstResponder())
        for size in [CGSize(width: 780, height: 350), CGSize(width: 390, height: 500)] {
            controller.view.frame.size = size
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            #expect(abs(controller.viewportState.center.x - savedCenter.x) < 1e-6)
            #expect(abs(controller.viewportState.center.y - savedCenter.y) < 1e-6)
            #expect(abs(controller.viewportState.pointsPerWorldUnit - savedScale) < 1e-6)
            #expect(editor.isFirstResponder)
        }
    }

    @Test func openingCacheUsesOriginalFileIdentityAndHonorsCancellation() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("replaced.dxf")
        try #require(AppCADLoader.writeSampleDXF(to: url))
        let original = try #require(AppCADCache.cacheFileURL(for: url, cacheDirectory: directory))
        guard case .loaded(let snapshot) = await AppCADLoader.load(url: url) else {
            Issue.record("Expected a readable DXF")
            return
        }
        try Data("replacement".utf8).write(to: url, options: .atomic)
        AppCADCache.write(snapshot, to: original)
        #expect(AppCADCache.read(at: original, isCancelled: { true }) == nil)
        let restored = try #require(AppCADCache.read(at: original, isCancelled: { false }))
        #expect(restored.layouts.first?.lineData == snapshot.layouts.first?.lineData)
        #expect(AppCADCache.read(for: url, cacheDirectory: directory) == nil)
        let warm = try #require(AppCADCache.read(at: original, isCancelled: { false }))
        #expect(warm.layouts.first?.lineData == restored.layouts.first?.lineData)
        #expect(AppCADCache.read(at: original, isCancelled: { true }) == nil)
        var damaged = try Data(contentsOf: original)
        damaged.replaceSubrange(4..<8, with: [UInt8](repeating: 0, count: 4))
        try damaged.write(to: original, options: .atomic)
        #expect(AppCADCache.read(at: original, isCancelled: { false }) == nil)
    }

    @Test func concurrentCanvasRequestsSharePreparedPipelines() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let requests = (0..<8).map { _ in
            AppCADShaderLibrary.preparePipelines(device: device, pixelFormat: .bgra8Unorm_srgb)
        }
        let first = await requests[0].value
        let pipelines = try #require(first)
        for request in requests.dropFirst() {
            let next = await request.value
            #expect(next === pipelines)
        }
    }

    @Test func preloadedCanvasWaitsForRenderingAndNeverReopensItsFile() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.dxf")
        try #require(AppCADLoader.writeSampleDXF(to: url))
        guard case .loaded(let snapshot) = await AppCADLoader.load(url: url) else {
            Issue.record("Expected a readable DXF")
            return
        }
        let missingURL = directory.appendingPathComponent("preloaded-only.dxf")
        let canvas = AppCADCanvasController(url: missingURL, preloadedSnapshot: snapshot)
        defer { canvas.endPreviewPresentation() }
        canvas.loadViewIfNeeded()
        canvas.view.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        canvas.view.layoutIfNeeded()
        canvas.loadDocumentIfReady()
        await canvas.loadTask?.value
        #expect(canvas.loadedSnapshot?.layouts.count == snapshot.layouts.count)
        #expect(canvas.renderer != nil)
        #expect(canvas.loadedURL == missingURL)
    }

    @Test func metalShadersCompileAndBuildRenderPipelines() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "Metal device required for pipeline validation")
        let library = try AppCADShaderLibrary.makeLibrary(device: device)
        let functionNames = [
            "cadLineVertex",
            "cadLineFragment",
            "cadTriangleVertex",
            "cadTriangleFragment",
            "cadTextVertex",
            "cadTextFragment"
        ]
        for name in functionNames {
            #expect(library.makeFunction(name: name) != nil)
        }

        let mtkView = MTKView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), device: device)
        let renderer = try #require(AppCADRenderer(mtkView: mtkView))
        #expect(renderer.linePipeline != nil)
        #expect(renderer.triPipeline != nil)
        #expect(renderer.textPipeline != nil)

        let secondRenderer = try #require(AppCADRenderer(mtkView: mtkView))
        #expect(renderer.commandQueue != nil)
        #expect(secondRenderer.commandQueue === renderer.commandQueue)
        #expect(secondRenderer.linePipeline === renderer.linePipeline)
        #expect(secondRenderer.triPipeline === renderer.triPipeline)
    }

    func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-preview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func waitForSnapshot(controller: AppCADCanvasController, window: UIWindow) async throws {
        for _ in 0..<60 where controller.loadedSnapshot == nil {
            window.layoutIfNeeded()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(controller.loadedSnapshot != nil)
    }
}
