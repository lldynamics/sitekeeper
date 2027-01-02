import Foundation
import Metal
import MetalKit
import simd
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct AppCADP0P1Tests {
    @Test func entitySemanticsAndBlockSummaryRoundtripThroughLoaderAndCache() async throws {
        let dir = try makeTempDirectory()
        let cacheDir = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: cacheDir)
        }

        let dwgURL = dir.appendingPathComponent("takeoff.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))

        guard case .loaded(let snapshot) = await AppCADLoader.load(url: dwgURL) else {
            Issue.record("Expected sample DWG to load")
            return
        }
        let modelOpt = snapshot.layouts.first { $0.isModelSpace }
        let model = try #require(modelOpt)
        #expect(!model.entities.isEmpty)
        #expect(model.lineEntityData.count == model.lineCount * 4)

        let closedPolyline = model.entities.first { $0.kind == .polyline && $0.isClosed }
        #expect(closedPolyline != nil)
        if let poly = closedPolyline {
            #expect(abs(poly.totalLengthWorld - 40_000.0) < 20.0)
            let areaSqm = poly.areaSquareMeters(insunits: snapshot.diagnostics.insunits, calibrationFactor: 1.0)
            #expect(abs(areaSqm - 96.0) < 0.2)
        }

        let circle = model.entities.first { $0.kind == .circle }
        #expect(circle != nil)
        if let circle {
            #expect(abs(circle.radiusWorld - 1200.0) < 2.0)
        }

        let summaries = CADBlockSummaryGroup.summarize(model.blockInserts)
        let ledGroupOpt = summaries.first { $0.name == "LED_PANEL" }
        let ledGroup = try #require(ledGroupOpt)
        #expect(ledGroup.count == 3)

        // Cache v5 roundtrip must preserve lineEntityData, entities, and blockInserts.
        AppCADCache.write(snapshot, for: dwgURL, cacheDirectory: cacheDir)
        let restored = try #require(AppCADCache.read(for: dwgURL, cacheDirectory: cacheDir))
        let restoredModelOpt = restored.layouts.first { $0.isModelSpace }
        let restoredModel = try #require(restoredModelOpt)
        #expect(restoredModel.entities.count == model.entities.count)
        #expect(restoredModel.blockInserts.count == model.blockInserts.count)
        #expect(restoredModel.lineEntityData == model.lineEntityData)
    }

    @Test func geometryDiffTracksTextChangesAndHotspotClusters() throws {
        let baseText1 = CADTextItem(
            id: 0, posX: 0, posY: 0, height: 100, rotationRad: 0, widthFactor: 1,
            text: "KL1 2Φ20", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let baseText2 = CADTextItem(
            id: 1, posX: 500, posY: 0, height: 100, rotationRad: 0, widthFactor: 1,
            text: "OLD NOTE", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let curText1 = CADTextItem(
            id: 0, posX: 0, posY: 0, height: 100, rotationRad: 0, widthFactor: 1,
            text: "KL1 2Φ25", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let curText2 = CADTextItem(
            id: 1, posX: 900, posY: 200, height: 100, rotationRad: 0, widthFactor: 1,
            text: "NEW NOTE", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )

        let baseline = makeSyntheticSnapshot(
            segments: [(0, 0, 1000, 0), (0, 0, 0, 500)],
            texts: [baseText1, baseText2]
        )
        let current = makeSyntheticSnapshot(
            segments: [(0, 0, 1000, 0), (1000, 0, 1000, 500)],
            texts: [curText1, curText2]
        )

        let diff = try #require(CADGeometryDiffBuilder.build(current: current, baseline: baseline))
        #expect(diff.snapshot.layers.count == 3)
        #expect(diff.addedCount == 1)
        #expect(diff.removedCount == 1)
        #expect(diff.unchangedCount == 1)
        #expect(diff.textDiffs.contains { $0.kind == .modified && $0.baselineText == "KL1 2Φ20" && $0.currentText == "KL1 2Φ25" })
        #expect(diff.textDiffs.contains { $0.kind == .added && $0.currentText == "NEW NOTE" })
        #expect(diff.textDiffs.contains { $0.kind == .removed && $0.baselineText == "OLD NOTE" })
        #expect(!diff.changeClusters.isEmpty)
        #expect(!diff.snapshot.layouts[0].texts.isEmpty)
    }

    @Test func measurementPrefillInfersRectangularDimensionsAndPolylineMeters() {
        var areaState = CADMeasurementState()
        areaState.mode = .area
        areaState.insunits = 4 // mm
        areaState.unit = .meters
        areaState.points = [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(6000, 0),
            SIMD2<Double>(6000, 4000),
            SIMD2<Double>(0, 4000)
        ]
        let areaPrefill = areaState.makeCalculatorPrefill()
        #expect(abs((areaPrefill.areaSquareMeters ?? 0) - 24.0) < 0.01)
        #expect(abs((areaPrefill.lengthMeters ?? 0) - 6.0) < 0.01)
        #expect(abs((areaPrefill.widthMeters ?? 0) - 4.0) < 0.01)
        #expect(abs((areaPrefill.perimeterMeters ?? 0) - 20.0) < 0.01)

        var lineState = CADMeasurementState()
        lineState.mode = .polyline
        lineState.insunits = 4
        lineState.unit = .millimeters
        lineState.points = [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(3000, 0),
            SIMD2<Double>(3000, 2000)
        ]
        let linePrefill = lineState.makeCalculatorPrefill()
        #expect(abs((linePrefill.lengthMeters ?? 0) - 5.0) < 0.01)
        #expect(linePrefill.areaSquareMeters == nil)
    }

    @Test func snapshotCompositorAndIssuePDFProduceValidOutputs() async {
        let baseSize = CGSize(width: 400, height: 300)
        let renderer = UIGraphicsImageRenderer(size: baseSize)
        let baseImage = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: baseSize))
        }
        let vp = CADViewportState.fitted(bounds: CGRect(x: 0, y: 0, width: 1000, height: 800), viewSize: baseSize)
        var meas = CADMeasurementState()
        meas.mode = .distance
        meas.insunits = 4
        meas.points = [SIMD2<Double>(100, 100), SIMD2<Double>(900, 700)]
        let pin = CADIssuePin(
            id: UUID(),
            title: "配电箱高度偏差",
            layoutName: "Model",
            worldX: 500,
            worldY: 400,
            layerName: "MEP",
            isDone: false,
            owner: "张工",
            dueDateText: "2026-12-30",
            priorityText: "高",
            measurementText: "1000.0 mm"
        )

        let composited = AppCADSnapshotCompositor.composite(
            baseImage: baseImage,
            options: .init(
                viewport: vp,
                activeLayoutName: "Model",
                layoutOrigin: .zero,
                measurement: meas,
                issuePins: [pin],
                highlightedPinID: pin.id,
                watermarkTitle: "1F-MEP · Model"
            )
        )
        #expect(composited.size == baseSize)
        #expect(composited.pngData() != baseImage.pngData())

        let pdfData = await AppCADIssuePDFBuilder.build(
            fileName: "1F-MEP.dwg",
            activeLayoutName: "Model",
            layoutOrigin: .zero,
            issuePins: [pin],
            controller: nil
        )
        #expect(pdfData.count > 400)
        #expect(String(data: pdfData.prefix(5), encoding: .ascii) == "%PDF-")
    }

    @Test func rendererLayerFadeAndMultiRectHighlightRenderCleanly() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let mtkView = MTKView(frame: CGRect(x: 0, y: 0, width: 240, height: 180), device: device)
        let renderer = try #require(AppCADRenderer(mtkView: mtkView))
        let snap = makeSyntheticSnapshot(segments: [(0, 0, 500, 0), (0, 200, 500, 200)], texts: [])
        let layout = snap.layouts[0]
        renderer.setLayout(layout, layerCount: 1, visibleLayers: [0], fadedLayers: [])
        renderer.viewportState = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: CGSize(width: 240, height: 180))
        let normalImgResult = await renderer.renderSnapshot(viewSize: CGSize(width: 240, height: 180), scale: 1.0)
        let normalImg = try #require(normalImgResult)

        renderer.updateVisibleLayers([0], fadedLayers: [0], totalLayers: 1)
        let fadedImgResult = await renderer.renderSnapshot(viewSize: CGSize(width: 240, height: 180), scale: 1.0)
        let fadedImg = try #require(fadedImgResult)
        #expect(normalImg.pngData() != fadedImg.pngData())

        renderer.highlightedRects = [
            CGRect(x: 0, y: 0, width: 100, height: 100),
            CGRect(x: 200, y: 0, width: 100, height: 100)
        ]
        #expect(renderer.highlightInstanceCount == 8)
    }

    private func makeSyntheticSnapshot(
        segments: [(Double, Double, Double, Double)],
        texts: [CADTextItem]
    ) -> CADDocumentSnapshot {
        let stride = CADLineLayout.stride
        var lineData = Data(count: segments.count * stride)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (idx, s) in segments.enumerated() {
                let off = idx * stride
                let x0 = Float(s.0), y0 = Float(s.1), x1 = Float(s.2), y1 = Float(s.3)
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
            minX: -100, minY: -100, maxX: 1200, maxY: 1000,
            lineOffset: 0, lineCountLOD0: UInt32(segments.count),
            lineCountLOD1: UInt32(segments.count), lineCountLOD2: UInt32(segments.count),
            triOffset: 0, triCount: 0
        )
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: -100, minY: -100, maxX: 1200, maxY: 1000,
            chunks: [chunk], lineData: lineData, lineCount: segments.count,
            triData: Data(), triCount: 0, texts: texts
        )
        return CADDocumentSnapshot(
            formatVersion: "AC1032",
            layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)],
            layouts: [layout]
        )
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-p0p1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
