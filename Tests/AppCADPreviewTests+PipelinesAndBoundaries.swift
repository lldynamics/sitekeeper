import Foundation
import Metal
import MetalKit
import Testing
import UIKit
@testable import sitekeeper

extension AppCADPreviewTests {
    @Test func metalBinaryArchivePersistsAndReloadsCADPipelines() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = try AppCADShaderLibrary.makePipelines(
            device: device,
            pixelFormat: .bgra8Unorm,
            binaryCacheDirectory: dir
        )
        #expect(first.text != nil)
        let archiveURL = try #require(
            AppCADShaderLibrary.binaryArchiveURL(for: device, pixelFormat: .bgra8Unorm, customDirectory: dir)
        )
        let second = try AppCADShaderLibrary.makePipelines(
            device: device,
            pixelFormat: .bgra8Unorm,
            binaryCacheDirectory: dir
        )
        #expect(second.text != nil)
#if targetEnvironment(simulator)
        #expect(!FileManager.default.fileExists(atPath: archiveURL.path))
#endif
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            let size = try FileManager.default.attributesOfItem(atPath: archiveURL.path)[.size] as? Int ?? 0
            #expect(size > 0)
        }
    }

    @Test func cacheRoundTripPreservesAlignedBuffersAndWipeoutFlag() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sourceFile = dir.appendingPathComponent("sample.dxf")
        try Data("0\nEOF\n".utf8).write(to: sourceFile)

        let lineCount = 200
        var lineBytes = Data(count: lineCount * CADLineLayout.stride)
        lineBytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for idx in 0..<lineCount {
                let p = base.advanced(by: idx * CADLineLayout.stride)
                p.storeBytes(of: Float(idx), toByteOffset: 0, as: Float.self)
                p.storeBytes(of: Float(idx + 1), toByteOffset: 8, as: Float.self)
            }
        }
        var triBytes = Data(count: 3 * 20)
        triBytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            base.storeBytes(of: UInt16(1).littleEndian, toByteOffset: 18, as: UInt16.self)
        }
        let texts = (0..<70).map { idx in
            CADTextItem(
                id: idx, posX: Float(idx * 10), posY: 0, height: 12,
                rotationRad: 0, widthFactor: 1, text: "轴\(idx)",
                colorDarkRGBA: 0xFFFFFFFF, colorLightRGBA: 0xFF000000,
                layerIndex: 0, hAlign: 0, vAlign: 0
            )
        }
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 1000, maxY: 1000, chunks: [],
            lineData: lineBytes, lineCount: lineCount,
            triData: triBytes, triCount: 3, texts: texts
        )
        let snapshot = CADDocumentSnapshot(
            formatVersion: "DXF",
            layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFFFFFF, colorLightRGBA: 0xFF000000, defaultVisible: true)],
            layouts: [layout]
        )
        AppCADCache.write(snapshot, for: sourceFile, cacheDirectory: dir)
        let cached = try #require(AppCADCache.read(for: sourceFile, cacheDirectory: dir))
        let restored = try #require(cached.layouts.first)
        #expect(restored.lineAllocation != nil)
        #expect(restored.hasWipeoutTriangles)
        #expect(restored.precomputedTextSpatialGrid != nil)
    }

    @Test(arguments: [257, 512, 513])
    func roomBoundaryTraversalHonorsTheSameSegmentBudget(count: Int) {
        var bytes = Data(count: count * CADLineLayout.stride)
        let angle = 2.0 * Double.pi / Double(count)
        bytes.withUnsafeMutableBytes { raw in
            for index in 0..<count {
                let start = (Double(index) + 0.5) * angle
                let end = start + angle
                let offset = index * CADLineLayout.stride
                for (i, coordinate) in [cos(start), sin(start), cos(end), sin(end)].enumerated() {
                    raw.storeBytes(of: Float(10 * coordinate), toByteOffset: offset + i * 4, as: Float.self)
                }
            }
        }
        let layout = CADLayoutSnapshot(
            id: 0, name: "Circle", isModelSpace: true, originX: 0, originY: 0,
            minX: -10, minY: -10, maxX: 10, maxY: 10, chunks: [], lineData: bytes, lineCount: count,
            triData: Data(), triCount: 0, texts: []
        )
        let polygon = CADRoom.traceClosedLineBoundary(at: .zero, layout: layout, visible: [0])
        if count > 512 {
            #expect(polygon == nil)
        } else {
            #expect(polygon?.count == count)
        }
    }

    @Test func roomBoundaryTracerFindsCycleFromIndependentIntersectingLines() throws {
        // Four walls extending past corners (X-crossings) with no closed polyline entity.
        let walls: [(Float, Float, Float, Float)] = [
            (-1, 0, 11, 0),
            (10, -1, 10, 7),
            (11, 6, -1, 6),
            (0, 7, 0, -1)
        ]
        var lineData = Data(count: walls.count * CADLineLayout.stride)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for (idx, w) in walls.enumerated() {
                let p = base.advanced(by: idx * CADLineLayout.stride)
                p.storeBytes(of: w.0, toByteOffset: 0, as: Float.self)
                p.storeBytes(of: w.1, toByteOffset: 4, as: Float.self)
                p.storeBytes(of: w.2, toByteOffset: 8, as: Float.self)
                p.storeBytes(of: w.3, toByteOffset: 12, as: Float.self)
                p.storeBytes(of: UInt16(0).littleEndian, toByteOffset: 28, as: UInt16.self)
            }
        }
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: -1, minY: -1, maxX: 11, maxY: 7, chunks: [],
            lineData: lineData, lineCount: walls.count,
            triData: Data(), triCount: 0, texts: []
        )
        let index = try #require(CADSpatialIndex(layout: layout))
        let polygon = try #require(CADRoom.contour(at: SIMD2(5, 3), layout: layout, visible: [0], spatialIndex: index))
        #expect(polygon.count == 4)
        #expect(CADRoom.contains(SIMD2(5, 3), polygon: polygon))
        var twiceArea = 0.0
        for i in polygon.indices {
            let a = polygon[i]
            let b = polygon[(i + 1) % polygon.count]
            twiceArea += a.x * b.y - b.x * a.y
        }
        #expect(abs(abs(twiceArea) * 0.5 - 60.0) < 0.05)
    }
}
