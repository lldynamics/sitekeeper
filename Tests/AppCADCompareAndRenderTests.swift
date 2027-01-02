import Foundation
import Metal
import MetalKit
import simd
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct AppCADCompareAndRenderTests {
    @Test func geometryDiffDetectsAddedRemovedAndUnchangedAcrossDifferentOrigins() throws {
        // Same wall segment expressed with reversed endpoints and shifted local origin.
        let baseline = makeTestSegmentSnapshot(originX: 1000, originY: 2000, segments: [
            (0, 0, 1000, 0),
            (0, 0, 0, 500)
        ])
        let current = makeTestSegmentSnapshot(originX: 1200, originY: 2150, segments: [
            (1000, 0, 0, 0),
            (500, 0, 500, 500)
        ])

        let diff = try #require(CADGeometryDiffBuilder.build(current: current, baseline: baseline))
        #expect(diff.unchangedCount == 1)
        #expect(diff.addedCount == 1)
        #expect(diff.removedCount == 1)
        #expect(!diff.wasTruncated)
        #expect(diff.snapshot.layers.count == 3)
        #expect(diff.snapshot.layouts[0].lineCount == 3)
    }

    @Test func compareSyncCoordinatorAlignsByWCSAndPreservesManualOffset() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urlA = dir.appendingPathComponent("a.dxf")
        let urlB = dir.appendingPathComponent("b.dxf")
        try Data("A".utf8).write(to: urlA)
        try Data("B".utf8).write(to: urlB)

        func makeEmptySnap(originX: Double, originY: Double) -> CADDocumentSnapshot {
            let layout = CADLayoutSnapshot(
                id: 0, name: "Model", isModelSpace: true, originX: originX, originY: originY,
                minX: -500, minY: -500, maxX: 500, maxY: 500,
                chunks: [], lineData: Data(), lineCount: 0, triData: Data(), triCount: 0, texts: []
            )
            return CADDocumentSnapshot(
                formatVersion: "AC1032",
                layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)],
                layouts: [layout]
            )
        }

        let ctrlA = AppCADCanvasController(url: urlA, preloadedSnapshot: makeEmptySnap(originX: 1000, originY: 2000))
        let ctrlB = AppCADCanvasController(url: urlB, preloadedSnapshot: makeEmptySnap(originX: 1200, originY: 1900))
        ctrlA.loadedSnapshot = ctrlA.preloadedSnapshot
        ctrlB.loadedSnapshot = ctrlB.preloadedSnapshot

        let coordinator = CADCompareSyncCoordinator()
        coordinator.attachPrimary(ctrlA)
        coordinator.attachSecondary(ctrlB)

        ctrlA.viewportState = CADViewportState(center: SIMD2<Double>(100, 50), pointsPerWorldUnit: 2.0, rotationRadians: 0.2, isFitted: false)
        // WCS center = (1100, 2050) -> local in B = (-100, 150)
        #expect(abs(ctrlB.viewportState.center.x - (-100)) < 1e-6)
        #expect(abs(ctrlB.viewportState.center.y - 150) < 1e-6)
        #expect(abs(ctrlB.viewportState.pointsPerWorldUnit - 2.0) < 1e-6)

        // Unlock, shift B manually by +50 in X, re-lock, then pan A by +20 in X.
        coordinator.setSyncEnabled(false)
        ctrlB.viewportState = CADViewportState(center: SIMD2<Double>(-50, 150), pointsPerWorldUnit: 2.0, rotationRadians: 0.2, isFitted: false)
        coordinator.setSyncEnabled(true)
        ctrlA.viewportState = CADViewportState(center: SIMD2<Double>(120, 50), pointsPerWorldUnit: 2.5, rotationRadians: 0.2, isFitted: false)
        #expect(abs(ctrlB.viewportState.center.x - (-30)) < 1e-6)
        #expect(abs(ctrlB.viewportState.center.y - 150) < 1e-6)
        #expect(abs(ctrlB.viewportState.pointsPerWorldUnit - 2.5) < 1e-6)
    }
}

extension AppCADCompareAndRenderTests {
    @Test func renderedGlyphsMinimapAndDiffOverlayProduceExpectedPixels() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dwgURL = dir.appendingPathComponent("visual.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))
        guard case .loaded(let snapshot) = await AppCADLoader.load(url: dwgURL),
              let model = snapshot.layouts.first
        else {
            Issue.record("Expected sample DWG to load for pixel verification")
            return
        }

        let dumpDir = ProcessInfo.processInfo.environment["SK_CAD_DUMP_DIR"].map { URL(fileURLWithPath: $0) }
        if let dumpDir {
            try? FileManager.default.createDirectory(at: dumpDir, withIntermediateDirectories: true)
        }

        let viewSize = CGSize(width: 600, height: 420)
        let mtkView = MTKView(frame: CGRect(origin: .zero, size: viewSize), device: device)
        let renderer = try #require(AppCADRenderer(mtkView: mtkView))
        renderer.isDarkBackground = true
        renderer.setLayout(model, layerCount: snapshot.layers.count, visibleLayers: Set(snapshot.layers.map(\.id)))
        renderer.viewportState = CADViewportState.fitted(bounds: model.boundsRect, viewSize: viewSize)
        for _ in 0..<40 where renderer.baseTextAtlas == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.baseTextAtlas != nil)

        let darkImgResult = await renderer.renderSnapshot(viewSize: viewSize, scale: 2.0)
        let darkImg = try #require(darkImgResult)
        #expect(countNonBackgroundPixels(in: darkImg, darkBackground: true) > 1_000)

        renderer.isDarkBackground = false
        let lightImgResult = await renderer.renderSnapshot(viewSize: viewSize, scale: 2.0)
        let lightImg = try #require(lightImgResult)
        #expect(countNonBackgroundPixels(in: lightImg, darkBackground: false) > 1_000)

        let glyphImg = try await renderAndVerifyGlyphs(renderer: renderer, viewSize: viewSize)

        let diffImg = try await renderAndVerifyDiff(renderer: renderer, viewSize: viewSize)

        renderer.setLayout(model, layerCount: snapshot.layers.count, visibleLayers: Set(snapshot.layers.map(\.id)))
        let minimapImg: UIImage? = await withCheckedContinuation { cont in
            renderer.renderMinimapThumbnailAsync { cont.resume(returning: $0) }
        }
        let unwrappedMinimap = try #require(minimapImg)
        #expect(countNonBackgroundPixels(in: unwrappedMinimap, darkBackground: true) > 50)

        if let dumpDir {
            try darkImg.pngData()?.write(to: dumpDir.appendingPathComponent("sample_dark.png"))
            try lightImg.pngData()?.write(to: dumpDir.appendingPathComponent("sample_light.png"))
            try glyphImg.pngData()?.write(to: dumpDir.appendingPathComponent("glyph_closeup_dark.png"))
            try diffImg.pngData()?.write(to: dumpDir.appendingPathComponent("diff_overlay_dark.png"))
            try unwrappedMinimap.pngData()?.write(to: dumpDir.appendingPathComponent("minimap_dark.png"))
        }
    }

    private func renderAndVerifyGlyphs(renderer: AppCADRenderer, viewSize: CGSize) async throws -> UIImage {
        renderer.isDarkBackground = true
        let textLayout = CADLayoutSnapshot(
            id: 0, name: "TextOnly", isModelSpace: true, originX: 0, originY: 0,
            minX: -100, minY: -100, maxX: 900, maxY: 500,
            chunks: [], lineData: Data(), lineCount: 0, triData: Data(), triCount: 0,
            texts: [
                CADTextItem(id: 0, posX: 0, posY: 280, height: 60, rotationRad: 0, widthFactor: 1.0,
                            text: "轴网 A-1 配电箱 AL1\n⌀12@200 ΦⅢ16@150",
                            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, layerIndex: 0, hAlign: 0, vAlign: 0),
                CADTextItem(id: 1, posX: 80, posY: 40, height: 48, rotationRad: 0.35, widthFactor: 1.0,
                            text: "旋转标注 KL1(2) 250×500",
                            colorDarkRGBA: 0xFF33_D6FF, colorLightRGBA: 0xFF00_55E6, layerIndex: 0, hAlign: 0, vAlign: 0)
            ]
        )
        renderer.setLayout(textLayout, layerCount: 1, visibleLayers: [0])
        renderer.viewportState = CADViewportState.fitted(bounds: textLayout.boundsRect, viewSize: viewSize)
        for _ in 0..<40 where renderer.baseTextAtlas == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let glyphImgResult = await renderer.renderSnapshot(viewSize: viewSize, scale: 2.0)
        let glyphImg = try #require(glyphImgResult)
        #expect(countNonBackgroundPixels(in: glyphImg, darkBackground: true) > 2_000)
        return glyphImg
    }

    private func renderAndVerifyDiff(renderer: AppCADRenderer, viewSize: CGSize) async throws -> UIImage {
        let baseSnap = makeTestSegmentSnapshot(originX: 0, originY: 0, segments: [(0, 0, 1000, 0), (0, 0, 0, 800)])
        let curSnap = makeTestSegmentSnapshot(originX: 0, originY: 0, segments: [(0, 0, 1000, 0), (1000, 0, 1000, 800)])
        let diff = try #require(CADGeometryDiffBuilder.build(current: curSnap, baseline: baseSnap))
        renderer.setLayout(diff.snapshot.layouts[0], layerCount: 3, visibleLayers: [0, 1, 2])
        renderer.viewportState = CADViewportState.fitted(bounds: diff.snapshot.layouts[0].boundsRect, viewSize: viewSize)
        let diffImgResult = await renderer.renderSnapshot(viewSize: viewSize, scale: 2.0)
        let diffImg = try #require(diffImgResult)
        let colorCounts = countDiffColors(in: diffImg)
        #expect(colorCounts.added > 100)
        #expect(colorCounts.removed > 100)
        #expect(colorCounts.unchanged > 100)
        return diffImg
    }

    private func makeTestSegmentSnapshot(originX: Double, originY: Double, segments: [(Double, Double, Double, Double)]) -> CADDocumentSnapshot {
        let stride = CADLineLayout.stride
        var lineData = Data(count: segments.count * stride)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (i, s) in segments.enumerated() {
                let off = i * stride
                let x0 = Float(s.0 - originX), y0 = Float(s.1 - originY)
                let x1 = Float(s.2 - originX), y1 = Float(s.3 - originY)
                base.storeBytes(of: x0.bitPattern, toByteOffset: off + 0, as: UInt32.self)
                base.storeBytes(of: y0.bitPattern, toByteOffset: off + 4, as: UInt32.self)
                base.storeBytes(of: x1.bitPattern, toByteOffset: off + 8, as: UInt32.self)
                base.storeBytes(of: y1.bitPattern, toByteOffset: off + 12, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFFFF_FFFF), toByteOffset: off + 16, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFF00_0000), toByteOffset: off + 20, as: UInt32.self)
                base.storeBytes(of: Float(hypot(x1 - x0, y1 - y0)).bitPattern, toByteOffset: off + 24, as: UInt32.self)
                base.storeBytes(of: UInt16(0), toByteOffset: off + 28, as: UInt16.self)
                base.storeBytes(of: UInt16(0), toByteOffset: off + 30, as: UInt16.self)
            }
        }
        let chunk = CADTileChunkMeta(
            minX: -1000, minY: -1000, maxX: 1000, maxY: 1000,
            lineOffset: 0, lineCountLOD0: UInt32(segments.count),
            lineCountLOD1: UInt32(segments.count), lineCountLOD2: UInt32(segments.count),
            triOffset: 0, triCount: 0
        )
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: originX, originY: originY,
            minX: -1000, minY: -1000, maxX: 1000, maxY: 1000,
            chunks: [chunk], lineData: lineData, lineCount: segments.count,
            triData: Data(), triCount: 0, texts: []
        )
        return CADDocumentSnapshot(
            formatVersion: "AC1032",
            layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)],
            layouts: [layout]
        )
    }

    private func countNonBackgroundPixels(in image: UIImage, darkBackground: Bool) -> Int {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return 0 }
        let bgR = darkBackground ? 17 : 247, bgG = darkBackground ? 22 : 249, bgB = darkBackground ? 29 : 252
        let bpr = cg.bytesPerRow, total = cg.height * bpr
        var count = 0
        for y in 0..<cg.height {
            let row = y * bpr
            for x in 0..<cg.width {
                let off = row + x * 4
                guard off + 2 < total else { continue }
                let b = Int(ptr[off]), g = Int(ptr[off + 1]), r = Int(ptr[off + 2])
                if abs(r - bgR) + abs(g - bgG) + abs(b - bgB) > 45 { count += 1 }
            }
        }
        return count
    }

    private func countDiffColors(in image: UIImage) -> (added: Int, removed: Int, unchanged: Int) {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let bpr = cg.bytesPerRow, total = cg.height * bpr
        var added = 0, removed = 0, unchanged = 0
        for y in 0..<cg.height {
            let row = y * bpr
            for x in 0..<cg.width {
                let off = row + x * 4
                guard off + 2 < total else { continue }
                let b = Int(ptr[off]), g = Int(ptr[off + 1]), r = Int(ptr[off + 2])
                if g > r + 40 && g > b + 20 { added += 1 } else if r > g + 40 && r > b + 40 { removed += 1 } else if abs(r - 17) + abs(g - 22) + abs(b - 29) > 35 && abs(r - g) < 25 && abs(g - b) < 25 { unchanged += 1 }
            }
        }
        return (added, removed, unchanged)
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-enh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
