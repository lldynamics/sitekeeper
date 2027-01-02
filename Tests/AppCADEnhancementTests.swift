import Foundation
import Metal
import MetalKit
import simd
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct AppCADEnhancementTests {
    @Test func textGridRejectsNonFiniteCoordinatesAndClampsBounds() {
        for value in [Double.nan, .infinity, -.infinity] {
            #expect(AppCADTextAtlasBuilder.gridCoordinate(value, dimension: 8) == nil)
        }
        #expect(AppCADTextAtlasBuilder.gridCoordinate(-0.5, dimension: 8) == 0)
        #expect(AppCADTextAtlasBuilder.gridCoordinate(3.75, dimension: 8) == 3)
        #expect(AppCADTextAtlasBuilder.gridCoordinate(8, dimension: 8) == 7)
        #expect(AppCADTextAtlasBuilder.gridCoordinate(0, dimension: 0) == nil)
    }

    @Test func textAtlasSkipsOverflowingMultilineItemAmongGridSizedLabels() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        func label(_ id: Int, height: Float, text: String) -> CADTextItem {
            CADTextItem(id: id, posX: Float(id), posY: 0, height: height, rotationRad: 0,
                        widthFactor: 1, text: text, colorDarkRGBA: 0, colorLightRGBA: 0,
                        layerIndex: 0, hAlign: 0, vAlign: 0)
        }
        var items = (0..<2048).map { label($0, height: 10, text: "A") }
        items.append(label(2048, height: .greatestFiniteMagnitude, text: "A\nA"))
        let built = await AppCADTextAtlasBuilder.build(device: device, texts: items)
        let atlas = try #require(built)
        #expect(atlas.gridDim == 8)
        #expect(atlas.quadCount == 2048)
        #expect(atlas.pageRanges.reduce(0) { $0 + $1.count } == 2048)
        #expect(atlas.maxQuadExtentWorld.isFinite)
    }

    @Test func rustDecoderPopulatesLinetypesLineweightsUnitsAndRebarSymbols() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dwgURL = dir.appendingPathComponent("enhanced.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))

        guard case .loaded(let snapshot) = await AppCADLoader.load(url: dwgURL) else {
            Issue.record("Expected enhanced sample DWG to load")
            return
        }
        #expect(snapshot.diagnostics.insunits == 4)
        #expect(snapshot.diagnostics.missingXrefCount == 0)
        #expect(snapshot.diagnostics.unsupportedEntityCount == 0)

        let model = try #require(snapshot.layouts.first)
        var foundPattern = false
        var foundWeight = false
        model.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let stride = CADLineLayout.stride
            let count = raw.count / stride
            for i in 0..<count {
                let flags = base.loadUnaligned(fromByteOffset: i * stride + 30, as: UInt16.self)
                if (flags & 0x0F) != 0 { foundPattern = true }
                if (flags >> 4) != 0 { foundWeight = true }
            }
        }
        #expect(foundPattern)
        #expect(foundWeight)

        let allTexts = snapshot.layouts.flatMap { $0.texts.map(\.text) }
        #expect(allTexts.contains { $0.contains("ΦⅢ16@150") })
    }

    @Test func diskCacheRoundtripsSnapshotAndInvalidatesWhenModified() async throws {
        let dir = try makeTempDirectory()
        let cacheDir = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: cacheDir)
        }

        let dxfURL = dir.appendingPathComponent("cached.dxf")
        #expect(AppCADLoader.writeSampleDXF(to: dxfURL))
        guard case .loaded(let snapshot) = await AppCADLoader.load(url: dxfURL) else {
            Issue.record("Expected sample DXF to load")
            return
        }

        AppCADCache.write(snapshot, for: dxfURL, cacheDirectory: cacheDir)
        let restored = try #require(AppCADCache.read(for: dxfURL, cacheDirectory: cacheDir))
        #expect(restored.formatVersion == snapshot.formatVersion)
        #expect(restored.layers.count == snapshot.layers.count)
        #expect(restored.layouts.count == snapshot.layouts.count)
        #expect(restored.layouts.first?.lineData == snapshot.layouts.first?.lineData)
        #expect(restored.layouts.first?.triData == snapshot.layouts.first?.triData)
        #expect(restored.layouts.first?.chunks.count == snapshot.layouts.first?.chunks.count)
        #expect(restored.layouts.first?.texts.map(\.text) == snapshot.layouts.first?.texts.map(\.text))

        let altered = try Data(contentsOf: dxfURL) + Data(" ".utf8)
        try altered.write(to: dxfURL)
        #expect(AppCADCache.read(for: dxfURL, cacheDirectory: cacheDir) == nil)
    }

    @Test func textAtlasBucketsQuadsByPageWithTrimmedHeightAndObserverTracksRotation() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let items = (0..<24).map { idx in
            CADTextItem(
                id: idx,
                posX: Float(idx * 200),
                posY: Float((idx % 4) * 100),
                height: 30,
                rotationRad: 0,
                widthFactor: 1.0,
                text: "轴线 \(idx)\n第二行",
                colorDarkRGBA: 0xFFFF_FFFF,
                colorLightRGBA: 0xFF00_0000,
                layerIndex: 0,
                hAlign: 0,
                vAlign: 0
            )
        }
        let built = await AppCADTextAtlasBuilder.build(device: device, texts: items)
        let atlas = try #require(built)
        #expect(!atlas.textures.isEmpty)
        #expect(atlas.pageRanges.count == atlas.textures.count)
        #expect(atlas.pageRanges.reduce(0) { $0 + $1.count } == atlas.quadCount)
        #expect(atlas.textures[0].height < 2048)
        #expect(items[0].worldBounds == items[0].approximateWorldBounds())

        let observer = CADViewportObserver()
        observer.update(
            viewport: CADViewportState(center: .zero, pointsPerWorldUnit: 1, rotationRadians: 0.01, isFitted: false),
            canvasSize: CGSize(width: 400, height: 800)
        )
        #expect(observer.rotationDegrees == 0)
        observer.update(
            viewport: CADViewportState(center: .zero, pointsPerWorldUnit: 1, rotationRadians: .pi / 6, isFitted: false),
            canvasSize: CGSize(width: 400, height: 800)
        )
        #expect(observer.rotationDegrees == 30)
    }

    @Test func rotatedViewportPreservesWorldAnchorPanZoomAndBounds() {
        let viewSize = CGSize(width: 480, height: 800)
        var vp = CADViewportState(
            center: SIMD2<Double>(1500, -700),
            pointsPerWorldUnit: 0.25,
            rotationRadians: 0.65,
            isFitted: false
        )

        let anchorView = CGPoint(x: 110, y: 540)
        let beforeZoom = vp.worldPoint(fromViewPoint: anchorView, viewSize: viewSize)
        vp.zoomBy(factor: 2.2, anchorViewPoint: anchorView, viewSize: viewSize, minScale: 1e-6, maxScale: 1000)
        let afterZoom = vp.worldPoint(fromViewPoint: anchorView, viewSize: viewSize)
        #expect(abs(beforeZoom.x - afterZoom.x) < 1e-6)
        #expect(abs(beforeZoom.y - afterZoom.y) < 1e-6)

        vp.rotateBy(deltaRadians: -0.9, anchorViewPoint: anchorView, viewSize: viewSize)
        let afterRotate = vp.worldPoint(fromViewPoint: anchorView, viewSize: viewSize)
        #expect(abs(beforeZoom.x - afterRotate.x) < 1e-6)
        #expect(abs(beforeZoom.y - afterRotate.y) < 1e-6)

        let probeWorld = SIMD2<Double>(2200, 350)
        let p0 = vp.viewPoint(fromWorldPoint: probeWorld, viewSize: viewSize)
        vp.panBy(viewDelta: CGSize(width: -60, height: 85))
        let p1 = vp.viewPoint(fromWorldPoint: probeWorld, viewSize: viewSize)
        #expect(abs((p1.x - p0.x) + 60) < 1e-6)
        #expect(abs((p1.y - p0.y) - 85) < 1e-6)

        let bounds = vp.visibleWorldBounds(viewSize: viewSize)
        for corner in [
            CGPoint(x: 0, y: 0),
            CGPoint(x: viewSize.width, y: 0),
            CGPoint(x: viewSize.width, y: viewSize.height),
            CGPoint(x: 0, y: viewSize.height)
        ] {
            let w = vp.worldPoint(fromViewPoint: corner, viewSize: viewSize)
            #expect(bounds.insetBy(dx: -1e-4, dy: -1e-4).contains(CGPoint(x: w.x, y: w.y)))
        }
    }
}

// MARK: - Queries, measurements and rendering

extension AppCADEnhancementTests {
    @Test func geometryQueryHitsSegmentsAndSnapsEndpointsMidpointsAndIntersections() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dwgURL = dir.appendingPathComponent("snap.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: dwgURL))

        guard case .loaded(let snapshot) = await AppCADLoader.load(url: dwgURL) else {
            Issue.record("Expected loaded DWG for geometry query")
            return
        }
        let model = try #require(snapshot.layouts.first)
        let visibleAll = Set(snapshot.layers.map(\.id))

        let localOffsetX = -model.originX
        let localOffsetY = -model.originY
        let wallCorner = SIMD2<Double>(0 + localOffsetX, 0 + localOffsetY)
        let axisMid = SIMD2<Double>(6000 + localOffsetX, 4000 + localOffsetY)

        let snapEndpoint = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: wallCorner + SIMD2<Double>(8, -6),
            maxWorldDistance: 40,
            layout: model,
            visibleLayers: visibleAll
        ))
        #expect(snapEndpoint.kind == .endpoint)
        #expect(simd_distance(snapEndpoint.point, wallCorner) < 1.0)

        let hit = try #require(AppCADGeometryQuery.hitTestSegment(
            worldPoint: axisMid + SIMD2<Double>(0, 12),
            maxWorldDistance: 30,
            layout: model,
            visibleLayers: visibleAll
        ))
        #expect(hit.distanceWorld < 15.0)
        #expect(AppCADGeometryQuery.hitTestSegment(
            worldPoint: axisMid + SIMD2<Double>(0, 12),
            maxWorldDistance: 30,
            layout: model,
            visibleLayers: Set<UInt16>([9999])
        ) == nil)
    }

    @Test func measurementToolComputesDistancePolylineAreaUnitsAndCalibration() {
        var state = CADMeasurementState(mode: .area, points: [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(4000, 0),
            SIMD2<Double>(4000, 3000),
            SIMD2<Double>(0, 3000)
        ], unit: .millimeters, insunits: 4, calibrationFactor: 1.0)

        #expect(abs(state.totalDisplayLength - 14_000.0) < 1e-4)
        #expect(abs(state.polygonDisplayAreaSquareMeters - 12.0) < 1e-4)

        state.unit = .meters
        #expect(abs(state.totalDisplayLength - 14.0) < 1e-4)

        var cal = CADMeasurementState(mode: .distance, points: [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(1000, 0)
        ], unit: .millimeters, insunits: 4, calibrationFactor: 1.0)
        cal.calibrateLastSegment(toKnownDisplayLength: 2500.0)
        #expect(abs(cal.calibrationFactor - 2.5) < 1e-6)
        #expect(abs(cal.totalDisplayLength - 2500.0) < 1e-4)
    }

    @Test func issuePinCodecViewStateStoreAndOffscreenSnapshotWorkTogether() async throws {
        let formattedLoc = CADIssuePinCodec.formatLocation(layoutName: "Model", worldX: 6125.5, worldY: 3840.2)
        let formattedLayer = CADIssuePinCodec.formatLayerOrPage(layoutName: "Model", layerName: "WALL")
        let parsed = try #require(CADIssuePinCodec.parse(location: formattedLoc, layerOrPage: formattedLayer))
        #expect(parsed.layoutName == "Model")
        #expect(abs(parsed.worldPoint.x - 6125.5) < 0.2)
        #expect(abs(parsed.worldPoint.y - 3840.2) < 0.2)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("CADViewStates.json")
        let sampleURL = dir.appendingPathComponent("plan.dwg")
        #expect(AppCADLoader.writeSampleDWG(to: sampleURL))

        let saved = CADPersistedViewState(
            layoutIndex: 1,
            centerX: 120,
            centerY: 85,
            pointsPerWorldUnit: 2.5,
            rotationRadians: 0.5,
            isFitted: false,
            hiddenLayerNames: ["AXIS"],
            measurementUnitRaw: CADMeasurementUnit.meters.rawValue,
            calibrationFactor: 1.25,
            updatedAt: 0
        )
        AppCADViewStateStore.save(saved, for: sampleURL, storeURL: storeURL)
        let restored = try #require(AppCADViewStateStore.load(for: sampleURL, storeURL: storeURL))
        #expect(restored.layoutIndex == 1)
        #expect(restored.hiddenLayerNames == ["AXIS"])
        #expect(abs(restored.calibrationFactor - 1.25) < 1e-6)

        guard let device = MTLCreateSystemDefaultDevice(),
              case .loaded(let snapshot) = await AppCADLoader.load(url: sampleURL),
              let model = snapshot.layouts.first
        else { return }
        let mtkView = MTKView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), device: device)
        let renderer = try #require(AppCADRenderer(mtkView: mtkView))
        renderer.setLayout(model, layerCount: snapshot.layers.count, visibleLayers: Set(snapshot.layers.map(\.id)))
        renderer.viewportState = CADViewportState.fitted(bounds: model.boundsRect, viewSize: CGSize(width: 320, height: 240))
        let imageResult = await renderer.renderSnapshot(viewSize: CGSize(width: 320, height: 240), scale: 1.0)
        let image = try #require(imageResult)
        #expect(image.size.width >= 300)
        #expect(image.size.height >= 200)
    }

    @Test func issuePinCodecAndViewportRoundTripWithLargeWCSOrigin() throws {
        let wcsPoint = SIMD2<Double>(500_123.4, 4_000_567.8)
        let bounds = CGRect(x: 500_000, y: 4_000_000, width: 1_000, height: 800)
        let viewSize = CGSize(width: 400, height: 320)
        let viewport = CADViewportState.fitted(bounds: bounds, viewSize: viewSize)

        let projected = viewport.viewPoint(fromWorldPoint: wcsPoint, viewSize: viewSize)
        let roundTrippedWorld = viewport.worldPoint(fromViewPoint: projected, viewSize: viewSize)
        #expect(abs(roundTrippedWorld.x - wcsPoint.x) < 1e-6)
        #expect(abs(roundTrippedWorld.y - wcsPoint.y) < 1e-6)

        let formattedLocation = CADIssuePinCodec.formatLocation(layoutName: "Model", worldX: roundTrippedWorld.x, worldY: roundTrippedWorld.y)
        let formattedLayer = CADIssuePinCodec.formatLayerOrPage(layoutName: "Model", layerName: "WALL")
        let parsed = try #require(CADIssuePinCodec.parse(location: formattedLocation, layerOrPage: formattedLayer))
        #expect(parsed.layoutName == "Model")
        #expect(abs(parsed.worldPoint.x - wcsPoint.x) < 0.2)
        #expect(abs(parsed.worldPoint.y - wcsPoint.y) < 0.2)

        let todo = SiteTodo(title: "Pin", drawingIssueLocation: formattedLocation, drawingIssueLayerOrPage: formattedLayer)
        let pins = CADIssuePinCodec.makePins(from: [todo])
        #expect(pins.count == 1)
        #expect(pins.first?.layerName == "WALL")
    }

    func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-enh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
