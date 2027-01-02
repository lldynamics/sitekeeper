import CoreGraphics
import Foundation
import simd
import SwiftUI
import Testing
@testable import sitekeeper

extension ReleasePhase1HardeningTests {
    @Test func offlineDictationRequiresOnDeviceModelAndDeliversOnFinish() {
        #expect(QuickNoteSpeechAvailabilityStatus.evaluate(isAvailable: false, supportsOnDeviceRecognition: true) == .unavailable)
        #expect(QuickNoteSpeechAvailabilityStatus.evaluate(isAvailable: true, supportsOnDeviceRecognition: false) == .onDeviceModelRequired)
        #expect(QuickNoteSpeechAvailabilityStatus.evaluate(isAvailable: true, supportsOnDeviceRecognition: true) == .ready)

        var accumulator = QuickNoteSpeechTranscriptAccumulator()
        #expect(accumulator.record(text: "三层东侧配电箱已接线", isFinal: false) == nil)
        #expect(accumulator.flushPendingOnFinish() == "三层东侧配电箱已接线")
        #expect(accumulator.flushPendingOnFinish() == nil)

        accumulator.reset()
        #expect(accumulator.record(text: "二层线管复核完成", isFinal: true) == "二层线管复核完成")
        #expect(accumulator.flushPendingOnFinish() == nil)
    }

    @Test func cadSpatialIndexHandlesNaNOutliersAndShuffledArcSegments() throws {
        var segments: [(Float, Float, Float, Float, UInt32)] = [
            (.nan, 0, 100, 100, 0),
            (.infinity, -10, 50, 50, 0),
            (1e8, 1e8, 1e8 + 10, 1e8, 1)
        ]
        // 20 main-drawing segments around [0, 1000] so robust percentile bounds ignore the 1e8 outlier.
        for i in 0..<20 {
            let x = Float(i * 40)
            segments.append((x, 0, x + 20, 20, 2))
        }
        // Shuffled arc segments (entity 3) centered at (500, 500), radius 100.
        let arcCenter = SIMD2<Double>(500, 500)
        var arcSegs: [(Float, Float, Float, Float, UInt32)] = []
        for step in 0..<8 {
            let a0 = Double(step) * (.pi * 0.75 / 8.0)
            let a1 = Double(step + 1) * (.pi * 0.75 / 8.0)
            arcSegs.append((
                Float(arcCenter.x + cos(a0) * 100),
                Float(arcCenter.y + sin(a0) * 100),
                Float(arcCenter.x + cos(a1) * 100),
                Float(arcCenter.y + sin(a1) * 100),
                3
            ))
        }
        // Reverse & interleave to simulate Rust spatial bucket reordering.
        segments.append(contentsOf: [arcSegs[7], arcSegs[2], arcSegs[5], arcSegs[0], arcSegs[6], arcSegs[1], arcSegs[4], arcSegs[3]])

        let arcMeta = CADEntityMeta(
            id: 3, kind: .arc, layerIndex: 0, isClosed: false,
            totalLengthWorld: 235, areaWorld: 0, radiusWorld: 100,
            minX: 400, minY: 500, maxX: 600, maxY: 600, blockName: ""
        )
        let layout = makeHardeningLayout(segments: segments, entities: [arcMeta], texts: [])
        let index = try #require(CADSpatialIndex(layout: layout))

        #expect(index.candidateLineIndices(in: .null).isEmpty)
        #expect(index.candidateLineIndices(in: .infinite).isEmpty)
        #expect(index.candidateLineIndices(in: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)).isEmpty)
        let hits = index.candidateLineIndices(in: CGRect(x: 0, y: -10, width: 100, height: 40))
        #expect(!hits.isEmpty)

        let centerAnchor = try #require(index.centerAnchors.first(where: { $0.entityId == 3 }))
        #expect(simd_distance(centerAnchor.center, arcCenter) < 0.5)
    }

    @Test func cadRevisionCloudCompareNaNAndCSVSecurityHoldUnderEdgeCases() {
        // Extreme zoom revision cloud stays bounded and never overflows Int.
        let hugeCloud = CADMarkupGeometry.revisionCloudPath(in: CGRect(x: 0, y: 0, width: 500_000, height: 400_000))
        var elementCount = 0
        hugeCloud.applyWithBlock { _ in elementCount += 1 }
        #expect(elementCount > 0 && elementCount <= 220)
        #expect(CADMarkupGeometry.revisionCloudPath(in: .null).isEmpty)
        #expect(CADMarkupGeometry.revisionCloudPath(in: .infinite).isEmpty)

        // Geometry diff survives NaN text coordinates & NaN text height.
        let badText = CADTextItem(
            id: 1, posX: .nan, posY: .infinity, height: .nan,
            rotationRad: 0, widthFactor: 1, text: "BAD",
            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let goodText = CADTextItem(
            id: 2, posX: 10, posY: 20, height: 12,
            rotationRad: 0, widthFactor: 1, text: "OK",
            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let curLayout = makeHardeningLayout(segments: [(0, 0, 100, 0, 0)], entities: [], texts: [badText, goodText])
        let baseLayout = makeHardeningLayout(segments: [(0, 0, 100, 0, 0)], entities: [], texts: [badText])
        let layers = [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)]
        let diag = CADDocumentDiagnostics(missingXrefCount: 0, unsupportedEntityCount: 0, insunits: 4)
        let diff = CADGeometryDiffBuilder.build(
            current: CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [curLayout], diagnostics: diag),
            baseline: CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [baseLayout], diagnostics: diag)
        )
        #expect(diff != nil)
        #expect(diff?.textDiffs.count == 1)

        // CSV formula injection & filename sanitization.
        #expect(CADTakeoffBuilder.escapeCSVCell("\n=CMD|' /C calc'!A0").hasPrefix("\"'"))
        #expect(CADTakeoffBuilder.escapeCSVCell("\u{3000}=SUM(A1:A2)").hasPrefix("'"))
        #expect(CADTakeoffBuilder.escapeCSVCell("|calc").hasPrefix("'"))
        #expect(CADTakeoffBuilder.escapeCSVCell("a;b") == "\"a;b\"")
        let safeStem = CADTakeoffBuilder.sanitizedExportFileStem("1/2层平面图..A\\B")
        #expect(!safeStem.contains("/"))
        #expect(!safeStem.contains("\\"))
        #expect(!safeStem.contains(".."))
        #expect(!safeStem.isEmpty)
    }

    private func makeHardeningLayout(
        segments: [(Float, Float, Float, Float, UInt32)],
        entities: [CADEntityMeta],
        texts: [CADTextItem]
    ) -> CADLayoutSnapshot {
        let stride = CADLineLayout.stride
        var lineData = Data(count: segments.count * stride)
        var lineEntityData = Data(count: segments.count * 4)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (idx, seg) in segments.enumerated() {
                let off = idx * stride
                base.storeBytes(of: seg.0.bitPattern, toByteOffset: off + 0, as: UInt32.self)
                base.storeBytes(of: seg.1.bitPattern, toByteOffset: off + 4, as: UInt32.self)
                base.storeBytes(of: seg.2.bitPattern, toByteOffset: off + 8, as: UInt32.self)
                base.storeBytes(of: seg.3.bitPattern, toByteOffset: off + 12, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFFFF_FFFF), toByteOffset: off + 16, as: UInt32.self)
                base.storeBytes(of: UInt32(0xFF00_0000), toByteOffset: off + 20, as: UInt32.self)
                base.storeBytes(of: Float(10).bitPattern, toByteOffset: off + 24, as: UInt32.self)
                base.storeBytes(of: UInt16(0), toByteOffset: off + 28, as: UInt16.self)
                base.storeBytes(of: UInt16(0), toByteOffset: off + 30, as: UInt16.self)
            }
        }
        lineEntityData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (idx, seg) in segments.enumerated() {
                base.storeBytes(of: seg.4, toByteOffset: idx * 4, as: UInt32.self)
            }
        }
        let chunk = CADTileChunkMeta(
            minX: 0, minY: 0, maxX: 1000, maxY: 1000,
            lineOffset: 0, lineCountLOD0: UInt32(segments.count),
            lineCountLOD1: UInt32(segments.count), lineCountLOD2: UInt32(segments.count),
            triOffset: 0, triCount: 0
        )
        return CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 1e8, maxY: 1e8,
            chunks: [chunk], lineData: lineData, lineCount: segments.count,
            lineEntityData: lineEntityData, triData: Data(), triCount: 0, texts: texts,
            entities: entities, blockInserts: []
        )
    }
}
