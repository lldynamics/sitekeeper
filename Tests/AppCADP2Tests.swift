import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct AppCADP2Tests {
    @Test func tinyGlyphsRespectEntryLimitAndRecency() {
        let cache = CADGlyphSDFCache(maxBytes: 128, maxEntries: 4)
        let pixel = CADCachedGlyphSDF(width: 1, height: 1, offsetX: 0, offsetY: 0, pixels: [255])
        let keys = (0..<5).map {
            CADCachedGlyphSDFKey(fontName: "font", fontSizeTenths: 10, glyph: CGGlyph($0), padding: 0, spreadTenths: 1)
        }
        cache.storeBatch(keys.prefix(4).map { ($0, pixel) })
        #expect(cache.value(for: keys[0]) != nil)
        cache.store(pixel, for: keys[4])
        #expect(cache.value(for: keys[1]) == nil)
        #expect(cache.value(for: keys[0]) != nil)
        #expect(cache.value(for: keys[4]) != nil)
    }

    @Test func spatialCandidatesKeepFirstCellOrderAndAppendOverflowOnlyOnce() throws {
        var segments: [(Double, Double, Double, Double, UInt32)] = (0..<150).map { i in
            let x = Double(i % 10) * 250
            let y = Double(i / 10) * 120
            return (x, y, x + 70, y + 25, UInt32(i))
        }
        segments.append((-600, -600, 3500, 2500, 150))
        let index = try #require(CADSpatialIndex(layout: makeSyntheticLayout(segments: segments, entities: [])))
        let bounds = CGRect(x: -601, y: -601, width: 4102, height: 3102)
        let all = index.candidateLineIndices(in: bounds)
        #expect(all.count == segments.count)
        #expect(Set(all) == Set(segments.indices))
        #expect(all.last == 150)
        for limit in [0, 1, 63, 64, 65, 128, 150, 151, 500] {
            #expect(index.candidateLineIndices(in: bounds, limit: limit) == Array(all.prefix(limit)))
        }
        let point = CGRect(x: 1, y: 1, width: 0.001, height: 0.001)
        let single = index.candidateLineIndices(in: point)
        #expect(Set(single).count == single.count)
        #expect(single.contains(0))
        #expect(single.last == 150)
    }

    @Test func spatialIndexSupportsCenterPerpendicularAndPolarSnaps() throws {
        let (layout, arcCenter) = snapLayout()
        let index = try #require(CADSpatialIndex(layout: layout))
        #expect(index.centerAnchors.count == 2)

        // 1. Intersection snap at (500, 0)
        let inter = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2<Double>(504, 3),
            maxWorldDistance: 20,
            layout: layout,
            visibleLayers: [0],
            spatialIndex: index
        ))
        #expect(inter.kind == .intersection)
        #expect(simd_distance(inter.point, SIMD2<Double>(500, 0)) < 1e-3)

        // 2. Circle center snap at (2000, 1000)
        let circleSnap = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2<Double>(2005, 996),
            maxWorldDistance: 20,
            layout: layout,
            visibleLayers: [0],
            spatialIndex: index
        ))
        #expect(circleSnap.kind == .center)
        #expect(simd_distance(circleSnap.point, SIMD2<Double>(2000, 1000)) < 1e-3)

        // 3. Arc circumcenter snap at (3000, 1000)
        let arcSnap = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2<Double>(2996, 1004),
            maxWorldDistance: 20,
            layout: layout,
            visibleLayers: [0],
            spatialIndex: index
        ))
        #expect(arcSnap.kind == .center)
        #expect(simd_distance(arcSnap.point, arcCenter) < 0.5)

        try verifyGuidedSnaps(layout: layout, index: index)
    }

    private func snapLayout() -> (CADLayoutSnapshot, SIMD2<Double>) {
        // Horizontal wall (0,0)-(1000,0), vertical wall (500,-500)-(500,500),
        // plus a circle entity centered at (2000, 1000) r=250 and an arc centered at (3000, 1000) r=200.
        var segments: [(Double, Double, Double, Double, UInt32)] = [
            (0, 0, 1000, 0, 0),
            (500, -500, 500, 500, 1)
        ]
        // Arc segments belonging to entity 3 (quarter circle centered at (3000, 1000), r=200)
        let arcCenter = SIMD2<Double>(3000, 1000)
        let arcR = 200.0
        for step in 0..<8 {
            let a0 = Double(step) * (.pi * 0.5 / 8.0)
            let a1 = Double(step + 1) * (.pi * 0.5 / 8.0)
            segments.append((
                arcCenter.x + cos(a0) * arcR,
                arcCenter.y + sin(a0) * arcR,
                arcCenter.x + cos(a1) * arcR,
                arcCenter.y + sin(a1) * arcR,
                3
            ))
        }

        let entities = [
            CADEntityMeta(
                id: 0, kind: .line, layerIndex: 0, isClosed: false,
                totalLengthWorld: 1000, areaWorld: 0, radiusWorld: 0,
                minX: 0, minY: 0, maxX: 1000, maxY: 0, blockName: ""
            ),
            CADEntityMeta(
                id: 1, kind: .line, layerIndex: 0, isClosed: false,
                totalLengthWorld: 1000, areaWorld: 0, radiusWorld: 0,
                minX: 500, minY: -500, maxX: 500, maxY: 500, blockName: ""
            ),
            CADEntityMeta(
                id: 2, kind: .circle, layerIndex: 0, isClosed: true,
                totalLengthWorld: 2 * .pi * 250, areaWorld: .pi * 250 * 250, radiusWorld: 250,
                minX: 1750, minY: 750, maxX: 2250, maxY: 1250, blockName: ""
            ),
            CADEntityMeta(
                id: 3, kind: .arc, layerIndex: 0, isClosed: false,
                totalLengthWorld: .pi * 0.5 * 200, areaWorld: 0, radiusWorld: 200,
                minX: 3000, minY: 1000, maxX: 3200, maxY: 1200, blockName: ""
            )
        ]

        let layout = makeSyntheticLayout(segments: segments, entities: entities)
        return (layout, arcCenter)
    }

    private func verifyGuidedSnaps(layout: CADLayoutSnapshot, index: CADSpatialIndex) throws {
        // 4. Perpendicular foot snap from anchor (250, 300) onto horizontal wall y=0 -> foot (250, 0)
        let perpSnap = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2<Double>(254, 5),
            maxWorldDistance: 20,
            layout: layout,
            visibleLayers: [0],
            anchorPoint: SIMD2<Double>(250, 300),
            spatialIndex: index
        ))
        #expect(perpSnap.kind == .perpendicular)
        #expect(simd_distance(perpSnap.point, SIMD2<Double>(250, 0)) < 1e-3)
        #expect(perpSnap.guideOrigin == SIMD2<Double>(250, 300))

        // 5. Ortho/polar snap from anchor (0, 2000) toward (400, 2018) locks to horizontal (400, 2000)
        let polarSnap = try #require(AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2<Double>(400, 2018),
            maxWorldDistance: 20,
            layout: layout,
            visibleLayers: [0],
            anchorPoint: SIMD2<Double>(0, 2000),
            orthoEnabled: true,
            spatialIndex: index
        ))
        #expect(polarSnap.kind == .polar)
        #expect(abs(polarSnap.point.y - 2000.0) < 1e-3)
    }
}

// MARK: - Measurement, markups and takeoff

extension AppCADP2Tests {
    @Test func angleMeasurementComputesDegreesAndPreviewReadout() throws {
        var meas = CADMeasurementState()
        meas.mode = .angle
        meas.insunits = 4
        meas.appendPoint(SIMD2<Double>(1000, 0))
        meas.appendPoint(SIMD2<Double>(0, 0))
        meas.previewPoint = SIMD2<Double>(0, 1000)
        #expect(meas.livePreviewReadout == "90.0°")

        meas.appendPoint(SIMD2<Double>(1000, 1000))
        let deg = try #require(meas.angleDegrees)
        #expect(abs(deg - 45.0) < 0.05)
        #expect(meas.formattedPrimaryResult == "45.0°")

        // 4th point resets angle measurement cleanly
        meas.appendPoint(SIMD2<Double>(50, 50))
        #expect(meas.points.count == 1)
    }

    @Test func markupStoreRoundtripAndCompositing() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dwgURL = dir.appendingPathComponent("site.dwg")
        let storeURL = dir.appendingPathComponent("markups.json")

        let items = compositingMarkups()

        AppCADMarkupStore.save(items, for: dwgURL, storeURL: storeURL)
        let loaded = AppCADMarkupStore.load(for: dwgURL, storeURL: storeURL)
        #expect(loaded.count == 3)
        #expect(loaded[2].text == "Shift 200mm")

        let baseSize = CGSize(width: 400, height: 300)
        let baseImg = UIGraphicsImageRenderer(size: baseSize).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: baseSize))
        }
        let vp = CADViewportState.fitted(bounds: CGRect(x: 0, y: 0, width: 1000, height: 800), viewSize: baseSize)
        let composited = AppCADSnapshotCompositor.composite(
            baseImage: baseImg,
            options: .init(
                viewport: vp,
                activeLayoutName: "Model",
                layoutOrigin: .zero,
                measurement: nil,
                markups: loaded,
                issuePins: [],
                highlightedPinID: nil,
                watermarkTitle: nil
            )
        )
        #expect(composited.pngData() != baseImg.pngData())

        AppCADMarkupStore.clearAll(storeURL: storeURL)
        #expect(AppCADMarkupStore.load(for: dwgURL, storeURL: storeURL).isEmpty)
    }

    private func compositingMarkups() -> [CADMarkupItem] {
        return [
            CADMarkupItem(
                layoutName: "Model",
                tool: .arrow,
                color: .red,
                points: [CADMarkupPoint(SIMD2<Double>(100, 100)), CADMarkupPoint(SIMD2<Double>(800, 600))]
            ),
            CADMarkupItem(
                layoutName: "Model",
                tool: .cloud,
                color: .orange,
                points: [CADMarkupPoint(SIMD2<Double>(200, 200)), CADMarkupPoint(SIMD2<Double>(600, 500))]
            ),
            CADMarkupItem(
                layoutName: "Model",
                tool: .text,
                color: .blue,
                points: [CADMarkupPoint(SIMD2<Double>(450, 350))],
                text: "Shift 200mm"
            )
        ]
    }

    @Test func takeoffBuilderAggregatesVisibleLayersAndSanitizesCSV() throws {
        let layers = [
            CADLayerInfo(id: 0, name: "=WALL-MAIN", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true),
            CADLayerInfo(id: 1, name: "MEP,LIGHT", colorDarkRGBA: 0xFF00_FF00, colorLightRGBA: 0xFF00_8000, defaultVisible: true)
        ]
        let entities = [
            CADEntityMeta(
                id: 0, kind: .polyline, layerIndex: 0, isClosed: true,
                totalLengthWorld: 20_000, areaWorld: 24_000_000, radiusWorld: 0,
                minX: 0, minY: 0, maxX: 6000, maxY: 4000, blockName: ""
            ),
            CADEntityMeta(
                id: 1, kind: .line, layerIndex: 1, isClosed: false,
                totalLengthWorld: 5_000, areaWorld: 0, radiusWorld: 0,
                minX: 0, minY: 0, maxX: 5000, maxY: 0, blockName: ""
            )
        ]
        let inserts = [
            CADBlockInsertItem(id: 0, name: "+LED_A", posX: 100, posY: 100, minX: 90, minY: 90, maxX: 110, maxY: 110, layerIndex: 1),
            CADBlockInsertItem(id: 1, name: "+LED_A", posX: 200, posY: 100, minX: 190, minY: 90, maxX: 210, maxY: 110, layerIndex: 1)
        ]
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 6000, maxY: 4000,
            chunks: [], lineData: Data(), lineCount: 0, lineEntityData: Data(),
            triData: Data(), triCount: 0, texts: [],
            entities: entities, blockInserts: inserts
        )

        let report = CADTakeoffBuilder.build(
            layout: layout,
            layers: layers,
            visibleLayers: [0, 1],
            insunits: 4,
            calibrationFactor: 1.0
        )
        #expect(report.layerSummaries.count == 2)
        #expect(abs(report.totalLengthMeters - 25.0) < 0.01)
        #expect(abs(report.totalAreaSquareMeters - 24.0) < 0.01)
        #expect(report.totalBlockInstances == 2)

        let csv = CADTakeoffBuilder.buildCSV(
            report: report,
            drawingName: "1F-Plan",
            layoutName: "Model",
            calibrationFactor: 1.0
        )
        #expect(csv.hasPrefix("\u{FEFF}"))
        #expect(csv.contains("'=WALL-MAIN"))
        #expect(csv.contains("\"MEP,LIGHT\""))
        #expect(csv.contains("'+LED_A,2"))
    }

    private func makeSyntheticLayout(
        segments: [(Double, Double, Double, Double, UInt32)],
        entities: [CADEntityMeta]
    ) -> CADLayoutSnapshot {
        let stride = CADLineLayout.stride
        var lineData = Data(count: segments.count * stride)
        var lineEntityData = Data(count: segments.count * 4)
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
        lineEntityData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (idx, s) in segments.enumerated() {
                base.storeBytes(of: s.4, toByteOffset: idx * 4, as: UInt32.self)
            }
        }
        let chunk = CADTileChunkMeta(
            minX: -600, minY: -600, maxX: 3500, maxY: 2500,
            lineOffset: 0, lineCountLOD0: UInt32(segments.count),
            lineCountLOD1: UInt32(segments.count), lineCountLOD2: UInt32(segments.count),
            triOffset: 0, triCount: 0
        )
        return CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: -600, minY: -600, maxX: 3500, maxY: 2500,
            chunks: [chunk], lineData: lineData, lineCount: segments.count,
            lineEntityData: lineEntityData, triData: Data(), triCount: 0, texts: [],
            entities: entities, blockInserts: []
        )
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-p2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
