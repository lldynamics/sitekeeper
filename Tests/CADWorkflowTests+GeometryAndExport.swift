import Darwin
import Foundation
import PDFKit
import SitekeeperCalc
import Testing
@testable import sitekeeper

extension CADWorkflowTests {

    private final class CADFixtureBundle {}

    @Test func sharedArchiveRetainsDrawingAndIssue() throws {
        let url = try #require(Bundle(for: CADFixtureBundle.self).url(forResource: "v3-cad", withExtension: "zip"))
        let preview = try BackupArchiveService.previewBackup(from: url)
        #expect(preview.allowsReplacement)
        let data = try BackupArchiveService.encodeMetadata(preview.snapshot)
        let snapshot = try BackupArchiveService.decodeJSONSnapshot(from: data)
        let drawing = try #require(snapshot.projectDrawings.first)
        #expect(drawing.cadWorkspace?.markups?.first?.points.last?.simd == SIMD2(3, 2))
        #expect(drawing.cadWorkspace?.scales?["Model"] == 1.25)
        let issue = try #require(snapshot.siteTodos.first)
        #expect(issue.cadAnchor?.drawingID == drawing.id)
        #expect(issue.cadAnchor?.x == 10000000.123456789)
        #expect(drawing.linkedTodoIDs == [issue.id])
    }

    @Test func spatialIndexCSRAndDiffTextToleranceWorkCorrectly() async throws {
        let stride = CADLineLayout.stride
        var lineData = Data(count: stride * 2)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            // Segment 0: (0,0)-(10,0), layer 0
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 4, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: 8, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 12, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: 24, as: UInt32.self)
            // Segment 1: (100,100)-(110,100), layer 0
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 0, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 4, as: UInt32.self)
            base.storeBytes(of: Float(110).bitPattern, toByteOffset: stride + 8, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 12, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: stride + 24, as: UInt32.self)
        }
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 110, maxY: 100, chunks: [], lineData: lineData,
            lineCount: 2, triData: Data(), triCount: 0, texts: []
        )
        let index = try #require(CADSpatialIndex(layout: layout))
        let hits = index.candidateLineIndices(in: CGRect(x: -1, y: -1, width: 12, height: 2))
        #expect(hits.contains(0))
        #expect(!hits.contains(1))

        let mark = CADMarkupItem(layoutName: "model", tool: .rectangle, color: .red, points: [.init([0, 0]), .init([1, 1])])
        let drawingID = UUID()
        let archive = CADInkArchive(drawingID: drawingID, version: "1", items: [mark])
        let validated = try archive.validated(for: drawingID, version: "1", layouts: [layout])
        #expect(validated.count == 1)

        // Verify skcad-cache-v10 binary roundtrip preserves entities and block inserts
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("cad-cache-v9-\(UUID().uuidString)")
        let sourceURL = cacheDir.appendingPathComponent("sample.dwg")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }
        try Data("v9".utf8).write(to: sourceURL)
        let semanticLayout = try verifySemanticCache(lineData: lineData, sourceURL: sourceURL, cacheDir: cacheDir)

        verifyVectorPDFScales(semanticLayout: semanticLayout)
    }

    private func verifySemanticCache(lineData: Data, sourceURL: URL, cacheDir: URL) throws -> CADLayoutSnapshot {
        let entity = CADEntityMeta(
            id: 0, kind: .polyline, layerIndex: 1, isClosed: true,
            totalLengthWorld: 123.45, areaWorld: 678.9, radiusWorld: 0,
            minX: 1, minY: 2, maxX: 30, maxY: 40, blockName: "DOOR_A"
        )
        let insert = CADBlockInsertItem(
            id: 0, name: "LED_PANEL", posX: 5, posY: 6, minX: 4, minY: 5, maxX: 6, maxY: 7, layerIndex: 2
        )
        let semanticLayout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 100, originY: 200,
            minX: 0, minY: 0, maxX: 110, maxY: 100, chunks: [], lineData: lineData,
            lineCount: 2, triData: Data(), triCount: 0, texts: [],
            entities: [entity], blockInserts: [insert]
        )
        let snapshot = CADDocumentSnapshot(
            formatVersion: "AC1032",
            layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)],
            layouts: [semanticLayout]
        )
        AppCADCache.write(snapshot, for: sourceURL, cacheDirectory: cacheDir)
        let loaded = try #require(AppCADCache.read(for: sourceURL, cacheDirectory: cacheDir))
        let loadedEntity = try #require(loaded.layouts.first?.entities.first)
        #expect(loadedEntity.kind == .polyline && loadedEntity.isClosed && loadedEntity.layerIndex == 1)
        #expect(loadedEntity.totalLengthWorld == 123.45 && loadedEntity.areaWorld == 678.9)
        #expect(loadedEntity.blockName == "DOOR_A")
        let loadedInsert = try #require(loaded.layouts.first?.blockInserts.first)
        #expect(loadedInsert.name == "LED_PANEL" && loadedInsert.layerIndex == 2 && loadedInsert.posX == 5)
        return semanticLayout
    }

    private func verifyVectorPDFScales(semanticLayout: CADLayoutSnapshot) {
        // Verify vector PDF exporter produces valid PDF for A3 fit and A1 1:50
        let pdfFit = AppCADVectorPDFExporter.buildPDF(
            layout: semanticLayout,
            options: .init(drawingTitle: "TestPlan", paper: .a3, plotScale: .fit, visibleLayers: [0])
        )
        #expect(pdfFit.count > 200)
        #expect(pdfFit.prefix(5) == Data("%PDF-".utf8))
        let pdfScaled = AppCADVectorPDFExporter.buildPDF(
            layout: semanticLayout,
            options: .init(drawingTitle: "TestPlan", paper: .a1, plotScale: .s50, insunits: 4, visibleLayers: [0])
        )
        #expect(pdfScaled.prefix(5) == Data("%PDF-".utf8))
        var unknown = AppCADVectorPDFExporter.Options(drawingTitle: "Test", plotScale: .s50, insunits: 0, visibleLayers: [0])
        #expect(AppCADVectorPDFExporter.buildPDF(layout: semanticLayout, options: unknown).isEmpty)
        unknown.scaleVerified = true
        #expect(AppCADVectorPDFExporter.plotWarning(layout: semanticLayout, options: unknown) == nil)
        unknown.insunits = 6
        #expect(AppCADVectorPDFExporter.buildPDF(layout: semanticLayout, options: unknown).isEmpty)
        unknown.plotScale = .fit
        #expect(AppCADVectorPDFExporter.plotWarning(layout: semanticLayout, options: unknown) == nil)
    }

    @Test func snapUnitsMarkupExportAndLayoutDiffWorkCorrectly() async throws {
        let stride = CADLineLayout.stride
        var lineData = Data(count: stride * 2)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 4, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: 8, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 12, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: 24, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 0, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 4, as: UInt32.self)
            base.storeBytes(of: Float(110).bitPattern, toByteOffset: stride + 8, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: stride + 12, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: stride + 24, as: UInt32.self)
        }
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("cad-snap-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }
        let semanticLayout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 100, originY: 200,
            minX: 0, minY: 0, maxX: 110, maxY: 100, chunks: [], lineData: lineData,
            lineCount: 2, triData: Data(), triCount: 0, texts: []
        )
        let layers = [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)]

        try verifySnapMask(semanticLayout: semanticLayout)

        // Verify imperial unit defaults and area formatting
        #expect(CADMeasurementUnit.defaultUnit(forInsunits: 1) == .inches)
        #expect(CADMeasurementUnit.defaultUnit(forInsunits: 2) == .feet)
        let feetState = CADMeasurementState(
            mode: .area,
            points: [[0, 0], [10, 0], [10, 5], [0, 5]],
            unit: .feet,
            insunits: 2
        )
        #expect(feetState.formattedPrimaryResult.contains("50.00 ft²"))

        await verifyMarkupExport(cacheDir: cacheDir)

        try verifyRenamedLayout(lineData: lineData, layers: layers, semanticLayout: semanticLayout)
    }

    private func verifySnapMask(semanticLayout: CADLayoutSnapshot) throws {
        // Verify OSNAP mask disables endpoint/nearest when excluded
        let semanticIndex = try #require(CADSpatialIndex(layout: semanticLayout))
        let snapOff = AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2(0.2, 0.1),
            maxWorldDistance: 2.0,
            layout: semanticLayout,
            visibleLayers: [0],
            spatialIndex: semanticIndex,
            snapMask: [.midpoint, .center]
        )
        #expect(snapOff == nil)
        let snapMid = AppCADGeometryQuery.findSnapTarget(
            worldPoint: SIMD2(5.1, 0.1),
            maxWorldDistance: 2.0,
            layout: semanticLayout,
            visibleLayers: [0],
            spatialIndex: semanticIndex,
            snapMask: [.midpoint]
        )
        #expect(snapMid?.kind == .midpoint)
    }

    private func verifyMarkupExport(cacheDir: URL) async {
        // Verify DXF markup write-back exports markups onto dedicated SITEKEEPER_MARKUP layer
        let srcDXF = cacheDir.appendingPathComponent("src-markup.dxf")
        let outDXF = cacheDir.appendingPathComponent("out-markup.dxf")
        #expect(AppCADLoader.writeSampleDXF(to: srcDXF))
        let exportItems = [
            CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init([0, 0]), .init([1500, 0])]),
            CADMarkupItem(layoutName: "Model", tool: .rectangle, color: .yellow, points: [.init([200, 200]), .init([900, 600])]),
            CADMarkupItem(layoutName: "Model", tool: .text, color: .green, points: [.init([500, 800])], text: "现场复核OK")
        ]
        #expect(AppCADLoader.exportDXFWithMarkups(
            sourceURL: srcDXF,
            outputURL: outDXF,
            markups: exportItems,
            layouts: [],
            defaultTextHeight: 250
        ))
        if case .loaded(let reopened) = await AppCADLoader.load(url: outDXF) {
            #expect(reopened.layers.contains { $0.name.uppercased() == "SITEKEEPER_MARKUP" })
            #expect(reopened.layouts.first?.texts.contains { $0.text.contains("现场复核OK") } == true)
        } else {
            Issue.record("Expected exported DXF with markups to reload cleanly")
        }
    }

    private func verifyRenamedLayout(lineData: Data, layers: [CADLayerInfo], semanticLayout: CADLayoutSnapshot) throws {
        // Verify manual different-name layout pairing and context fill preservation in diff builder
        var triData = Data(count: 60)
        triData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let pts: [(Float, Float)] = [(0, 0), (10, 0), (0, 10)]
            for (idx, pt) in pts.enumerated() {
                let off = idx * 20
                base.storeBytes(of: pt.0.bitPattern, toByteOffset: off + 0, as: UInt32.self)
                base.storeBytes(of: pt.1.bitPattern, toByteOffset: off + 4, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFFFF_FFFF), toByteOffset: off + 8, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFF00_0000), toByteOffset: off + 12, as: UInt32.self)
            }
        }
        let renamedLayout = CADLayoutSnapshot(
            id: 0, name: "A1-RevB", isModelSpace: true, originX: 100, originY: 200,
            minX: 0, minY: 0, maxX: 110, maxY: 100, chunks: [], lineData: lineData,
            lineCount: 2, triData: triData, triCount: 3, texts: []
        )
        let snapA = CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [renamedLayout])
        let snapB = CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [semanticLayout])
        #expect(CADGeometryDiffBuilder.build(current: snapA, baseline: snapB) == nil)
        let pairedDiff = try #require(CADGeometryDiffBuilder.build(
            current: snapA,
            baseline: snapB,
            preferredLayoutName: "A1-RevB",
            baselineLayoutName: "Model"
        ))
        #expect(pairedDiff.unchangedCount == 2)
        #expect(pairedDiff.snapshot.layouts.first?.triCount == 3)
    }

    @Test func takeoffDedupCloudAlignedAllocAndSDFWorkCorrectly() throws {
        let stride = CADLineLayout.stride
        let layers = [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)]
        let insert = CADBlockInsertItem(
            id: 0, name: "LED_PANEL", posX: 5, posY: 6, minX: 4, minY: 5, maxX: 6, maxY: 7, layerIndex: 2
        )

        // Verify quantized room contour closure tolerates tiny export drift
        let driftedLoop: [(SIMD2<Double>, SIMD2<Double>)] = [
            (SIMD2(0, 0), SIMD2(1000, 0)),
            (SIMD2(1000.002, 0.001), SIMD2(1000, 1000)),
            (SIMD2(1000, 1000.002), SIMD2(0, 1000)),
            (SIMD2(0, 999.999), SIMD2(0.001, 0.001))
        ]
        #expect(CADRoom.ordered(driftedLoop)?.count == 4)

        verifyDeduplication(stride: stride, insert: insert, layers: layers)

        // Verify cached revision cloud path translates identically across origins
        let cloudA = CADMarkupGeometry.revisionCloudPath(in: CGRect(x: 10, y: 20, width: 120, height: 80))
        let cloudB = CADMarkupGeometry.revisionCloudPath(in: CGRect(x: 210, y: 120, width: 120, height: 80))
        #expect(!cloudA.isEmpty && !cloudB.isEmpty)
        #expect(abs((cloudB.boundingBoxOfPath.minX - cloudA.boundingBoxOfPath.minX) - 200) < 1.0)
        #expect(abs((cloudB.boundingBoxOfPath.minY - cloudA.boundingBoxOfPath.minY) - 100) < 1.0)
        #expect(abs(cloudB.boundingBoxOfPath.width - cloudA.boundingBoxOfPath.width) < 1.0)
        #expect(abs(cloudB.boundingBoxOfPath.height - cloudA.boundingBoxOfPath.height) < 1.0)

        try verifyAlignedAllocation()

        // Verify CADTextSpatialGrid culls far-away annotations while preserving nearby labels
        let nearText = CADTextItem(
            id: 0, posX: 10, posY: 10, height: 4, rotationRad: 0, widthFactor: 1,
            text: "A", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let farText = CADTextItem(
            id: 1, posX: 9000, posY: 9000, height: 4, rotationRad: 0, widthFactor: 1,
            text: "B", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let textGrid = CADTextSpatialGrid(texts: [nearText, farText], fallbackBounds: CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        #expect(textGrid.candidateIndices(in: CGRect(x: 0, y: 0, width: 100, height: 100)) == [0])
        #expect(textGrid.candidateIndices(in: CGRect(x: 8900, y: 8900, width: 200, height: 200)) == [1])

        verifyTextDistanceField()
    }

    private func verifyDeduplication(stride: Int, insert: CADBlockInsertItem, layers: [CADLayerInfo]) {
        // Verify takeoff near-duplicate dedup and polygon zone filter
        var dupLineData = Data(count: stride * 2)
        dupLineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            // Line 0: (0,0)-(100,0)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 4, as: UInt32.self)
            base.storeBytes(of: Float(100).bitPattern, toByteOffset: 8, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 12, as: UInt32.self)
            // Line 1: reversed near-duplicate (100.0005,0)-(0,0.0005)
            base.storeBytes(of: Float(100.0005).bitPattern, toByteOffset: stride + 0, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: stride + 4, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: stride + 8, as: UInt32.self)
            base.storeBytes(of: Float(0.0005).bitPattern, toByteOffset: stride + 12, as: UInt32.self)
        }
        var lineEntityData = Data(count: 8)
        lineEntityData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            base.storeBytes(of: UInt32(0), toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: UInt32(1), toByteOffset: 4, as: UInt32.self)
        }
        let e0 = CADEntityMeta(id: 0, kind: .line, layerIndex: 0, isClosed: false, totalLengthWorld: 100, areaWorld: 0, radiusWorld: 0, minX: 0, minY: 0, maxX: 100, maxY: 0, blockName: "")
        let e1 = CADEntityMeta(id: 1, kind: .line, layerIndex: 0, isClosed: false, totalLengthWorld: 100, areaWorld: 0, radiusWorld: 0, minX: 0, minY: 0, maxX: 100, maxY: 0, blockName: "")
        let dupLayout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 200, maxY: 200, chunks: [], lineData: dupLineData,
            lineCount: 2, lineEntityData: lineEntityData, triData: Data(), triCount: 0,
            texts: [], entities: [e0, e1], blockInserts: [insert]
        )
        let takeoffFull = CADTakeoffBuilder.build(layout: dupLayout, layers: layers, visibleLayers: [0], insunits: 4, calibrationFactor: 1)
        #expect(takeoffFull.duplicateCount == 1)
        #expect(takeoffFull.totalEntityCount == 1)
        let takeoffOutside = CADTakeoffBuilder.build(
            layout: dupLayout, layers: layers, visibleLayers: [0], insunits: 4, calibrationFactor: 1,
            zonePolygon: [SIMD2(150, 150), SIMD2(200, 150), SIMD2(200, 200), SIMD2(150, 200)]
        )
        for x in [10.0, 40.0] {
            let sliced = CADTakeoffBuilder.build(layout: dupLayout, layers: layers, visibleLayers: [0],
                insunits: 6, calibrationFactor: 0.1,
                zonePolygon: [SIMD2(x, -5), SIMD2(x+20, -5), SIMD2(x+20, 5), SIMD2(x, 5)])
            #expect(abs(sliced.totalLengthMeters - 2) < 1e-8)
            #expect(sliced.totalEntityCount == 1 && sliced.excludedCount == 0)
        }
        #expect(takeoffOutside.isZoneFiltered)
        #expect(takeoffOutside.totalEntityCount == 0)
    }

    private func verifyAlignedAllocation() throws {
        // Verify page-aligned zero-copy allocation preserves exact bytes and alignment
        let samplePayload = (0..<8192).map { UInt8($0 & 0xFF) }
        let (alignedData, alignedAlloc) = samplePayload.withUnsafeBytes { raw in
            CADRawAlignedAllocation.copy(from: raw.baseAddress!, byteCount: raw.count)
        }
        let alloc = try #require(alignedAlloc)
        #expect(alignedData.count == samplePayload.count)
        let pageSize = CADRawAlignedAllocation.pageSize
        #expect(UInt(bitPattern: alloc.ptr) % UInt(pageSize) == 0)
        #expect(alloc.alignedLength % pageSize == 0)
        #expect(alignedData.elementsEqual(samplePayload))
    }

    private func verifyTextDistanceField() {
        // Verify signed distance field maps interior high, exterior low, and edge near 128
        var square = [UInt8](repeating: 0, count: 32 * 32)
        for y in 8..<24 {
            for x in 8..<24 {
                square[y * 32 + x] = 255
            }
        }
        let sdf = AppCADTextAtlasBuilder.computeSignedDistanceField(coverage: square, width: 32, height: 32, spread: 5.0)
        #expect(sdf.count == 32 * 32)
        #expect(sdf[16 * 32 + 16] > 200)
        #expect(sdf[0] < 40)
        #expect((100...165).contains(sdf[16 * 32 + 8]))
    }

    @Test func concaveZoneAndMeasuredAreaPreservePhysicalQuantities() throws {
        let zone = CADZoneClip([.init(0, 0), .init(4, 0), .init(4, 4), .init(3, 4),
                                .init(3, 1), .init(1, 1), .init(1, 4), .init(0, 4)])
        #expect(abs(zone.length(.init(-1, 2), .init(5, 2)) - 2) < 1e-8)
        #expect(abs(zone.length(.init(-1, 0), .init(5, 0)) - 4) < 1e-8)
        #expect(abs(zone.area([.init(-1, -1), .init(5, -1), .init(5, 5), .init(-1, 5)]) - 10) < 1e-8)
        #expect(!CADZoneClip([.init(0, 0), .init(2, 2), .init(0, 2), .init(2, 0)]).valid)
        let tile = try #require(EngineeringCalculations.tileEstimate(roomLengthMeters: 2.83,
            roomWidthMeters: 2.83, tileLengthMillimeters: 600, tileWidthMillimeters: 600,
            wastePercent: 8, piecesPerPackage: 4, measuredArea: 8))
        #expect(tile.floorArea == 8 && tile.pieceCount == 24 && tile.packageCount == 6)
    }
}
