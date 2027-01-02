import Foundation
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct CADAuditRegressionTests {
    @Test(arguments: [90, 270])
    func rotatedCropUsesOneDisplaySpaceForPreviewAndExport(rotation: Int) async throws {
        let media = CGRect(x: 0, y: 0, width: 1200, height: 1800)
        let crop = CGRect(x: 50, y: 200, width: 700, height: 1400)
        let bytes = UIGraphicsPDFRenderer(bounds: media).pdfData { ctx in
            ctx.beginPage()
            ctx.cgContext.setFillColor(UIColor.red.cgColor)
            ctx.cgContext.fill(CGRect(x: 80, y: 260, width: 120, height: 150))
        }
        let document = try #require(PDFDocument(data: bytes))
        let page = try #require(document.page(at: 0))
        page.setBounds(crop, for: .cropBox)
        page.rotation = rotation
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: source) }
        try #require(document.dataRepresentation()).write(to: source)
        let preview = await PDFBlueprintPreviewRenderer.shared.render(url: source, pageIndex: 0)
        let rendered = try #require(preview)
        #expect(rendered.pageSize == CGSize(width: 1400, height: 700))
        #expect(rendered.image.scale == 1)
        #expect(rendered.image.cgImage?.width == 2000)
        #expect(rendered.image.cgImage?.height == 1000)
        let result = try #require(PDFBlueprintRenderer.exportAnnotatedPDF(sourceURL: source, workspace: .init()))
        let output = try #require(PDFDocument(data: result))
        #expect(output.pageCount == 1)
        #expect(output.page(at: 0)?.bounds(for: .mediaBox).size == rendered.pageSize)
    }

    @Test func scaleMustBeFiniteAndDefinedByDistinctPoints() {
        let origin = PDFNormalizedPoint(x: 0, y: 0)
        var scale = PDFBlueprintPageScale(pageIndex: 0, pointA: origin, pointB: origin, realWorldMeters: 10,
                                          pageWidthPoints: 500, pageHeightPoints: 1000)
        #expect(scale.metersPerPoint == nil)
        scale.pointB.x = 0.5
        #expect(scale.metersPerPoint == 0.04)
        scale.realWorldMeters = .infinity
        #expect(scale.metersPerPoint == nil)
        scale.realWorldMeters = 10
        scale.pageWidthPoints = .nan
        #expect(scale.metersPerPoint == nil)
    }

    @Test func areaCalibrationUsesLastDrawnEdgeAndKeepsClosureForPerimeter() {
        var state = CADMeasurementState(mode: .area, points: [[0, 0], [3, 0], [3, 4]])
        #expect(state.segmentWorldLengths == [3, 4, 5])
        let applied = state.applyKnownLength("8")
        #expect(applied)
        #expect(state.calibrationFactor == 2)
        #expect(state.totalDisplayLength == 24)
        state.points.append([3, 4])
        let rejected = state.applyKnownLength("9")
        #expect(!rejected)
        #expect(state.calibrationFactor == 2)
    }

    @Test func closedFreehandIsDistinctFromZeroLengthMark() {
        var stroke = CADMarkupItem(layoutName: "Model", tool: .freehand, color: .red,
                                   points: [.init(.zero), .init([4, 1]), .init(.zero)])
        #expect(stroke.hasStrokeExtent)
        stroke.tool = .arrow
        #expect(!stroke.hasStrokeExtent)
        stroke.tool = .freehand
        stroke.points[1] = .init(.zero)
        #expect(!stroke.hasStrokeExtent)
    }

    @Test func cancelledIndexCannotPublishPartialBuckets() async {
        let layout = makeLayout()
        let task = Task { () -> CADSpatialIndex? in
            withUnsafeCurrentTask { $0?.cancel() }
            return CADSpatialIndex(layout: layout)
        }
        let cancelled = await task.value
        #expect(cancelled == nil)
        #expect(CADSpatialIndex(layout: layout) != nil)
    }

    @Test func denseDrawingSearchKeepsLocalRoomAndSparseLayerIDs() throws {
        let layout = makeLayout()
        let index = try #require(CADSpatialIndex(layout: layout))
        let polygon = try #require(CADRoom.traceClosedLineBoundary(at: .zero, layout: layout, visible: [0], spatialIndex: index))
        #expect(polygon.count == 4)
        let layer = CADLayerInfo(id: .max, name: "Sparse", colorDarkRGBA: 0, colorLightRGBA: 0, defaultVisible: true)
        let snapshot = CADDocumentSnapshot(formatVersion: "test", layers: [layer], layouts: [layout])
        #expect(snapshot.layerBitCount == 65_536)
    }

    @Test func removedTextUsesTheBaselinesAlignmentAndScale() throws {
        let text = CADTextItem(id: 1, posX: 10, posY: 10, height: 3, rotationRad: 0, widthFactor: 1,
                               text: "Removed", colorDarkRGBA: 0, colorLightRGBA: 0, layerIndex: 0, hAlign: 0, vAlign: 0)
        let current = CADDocumentSnapshot(formatVersion: "test", layers: [], layouts: [makeLayout()])
        let baseline = CADDocumentSnapshot(formatVersion: "test", layers: [], layouts: [makeLayout(texts: [text])])
        let options = CADDiffOptions(alignment: CADAlignment(a: 0, b: 2))
        let diff = try #require(CADGeometryDiffBuilder.build(current: current, baseline: baseline, options: options))
        let removed = try #require(diff.snapshot.layouts.first?.texts.first)
        #expect(removed.height == 6)
        #expect(abs(removed.rotationRad - Float.pi / 2) < 0.0001)
    }

    @Test func blockProcurementUsesCanonicalID() {
        let group = CADBlockSummaryGroup(id: "LAMP", name: "Lamp", items: [])
        let requirement = CADRequirement.block(group)
        #expect(requirement.id == "block/LAMP")
        #expect(requirement.title == "Lamp")
        #expect(requirement.unit == AppLocalization.string("cad_block_default_unit"))
    }

    private func makeLayout(texts: [CADTextItem] = []) -> CADLayoutSnapshot {
        var segments: [SIMD4<Float>] = [[-4, -4, 4, -4], [4, -4, 4, 4], [4, 4, -4, 4], [-4, 4, -4, -4]]
        for index in 0..<550 {
            let x = 50 + Float(index) * 0.1
            segments.append([x, 30, x, 40])
        }
        var bytes = Data(count: segments.count * CADLineLayout.stride)
        bytes.withUnsafeMutableBytes { raw in
            for (i, segment) in segments.enumerated() {
                raw.storeBytes(of: segment, toByteOffset: i * CADLineLayout.stride, as: SIMD4<Float>.self)
            }
        }
        return CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: -500, minY: -500, maxX: 500, maxY: 500, chunks: [], lineData: bytes, lineCount: segments.count,
            triData: Data(), triCount: 0, texts: texts
        )
    }
}
