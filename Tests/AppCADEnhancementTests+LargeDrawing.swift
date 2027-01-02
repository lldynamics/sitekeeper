import Foundation
import Metal
import MetalKit
import simd
import Testing
import UIKit
@testable import sitekeeper

extension AppCADEnhancementTests {
    @Test func glyphAtlasCacheAndMinimapHandleLargeArchitecturalScaleDrawing() async throws {
        let dir = try makeTempDirectory()
        let cacheDir = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: cacheDir)
        }
        let sourceURL = dir.appendingPathComponent("stress.dxf")
        try Data("STRESS".utf8).write(to: sourceURL)

        let lineCount = 100_000
        let (lineData, chunks) = stressGeometry(lineCount: lineCount)

        let uniqueLabels = stressLabels()
        let (layout, snapshot) = stressDocument(chunks: chunks, lineData: lineData, lineCount: lineCount, uniqueLabels: uniqueLabels)

        let writeStart = CFAbsoluteTimeGetCurrent()
        AppCADCache.write(snapshot, for: sourceURL, cacheDirectory: cacheDir)
        let writeMs = (CFAbsoluteTimeGetCurrent() - writeStart) * 1000
        let readStart = CFAbsoluteTimeGetCurrent()
        let restored = try #require(AppCADCache.read(for: sourceURL, cacheDirectory: cacheDir))
        let readMs = (CFAbsoluteTimeGetCurrent() - readStart) * 1000
        #expect(restored.layouts[0].lineCount == lineCount)
        #expect(restored.layouts[0].texts.count == uniqueLabels.count)

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let atlasStart = CFAbsoluteTimeGetCurrent()
        let built = await AppCADTextAtlasBuilder.build(device: device, texts: uniqueLabels)
        let atlas = try #require(built)
        let atlasMs = (CFAbsoluteTimeGetCurrent() - atlasStart) * 1000
        #expect(!atlas.didOverflow)
        #expect(atlas.textures.count <= 2)
        #expect(atlas.pageRanges.reduce(0) { $0 + $1.count } == atlas.quadCount)

        let mtkView = MTKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), device: device)
        let renderer = try #require(AppCADRenderer(mtkView: mtkView))
        renderer.setLayout(layout, layerCount: 1, visibleLayers: [0])
        renderer.viewportState = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: CGSize(width: 390, height: 844))
        let renderStart = CFAbsoluteTimeGetCurrent()
        let minimap: UIImage? = await withCheckedContinuation { cont in
            renderer.renderMinimapThumbnailAsync { image in
                cont.resume(returning: image)
            }
        }
        let minimapMs = (CFAbsoluteTimeGetCurrent() - renderStart) * 1000
        #expect(minimap != nil)
        print(String(
            format: "[CAD-STRESS] lines=%d labels=%d cacheWrite=%.1fms cacheRead=%.1fms glyphAtlas=%.1fms pages=%d quads=%d minimap=%.1fms",
            lineCount, uniqueLabels.count, writeMs, readMs, atlasMs, atlas.textures.count, atlas.quadCount, minimapMs
        ))
    }

    private func stressGeometry(lineCount: Int) -> (Data, [CADTileChunkMeta]) {
        let stride = CADLineLayout.stride
        var lineData = Data(count: lineCount * stride)
        var chunks: [CADTileChunkMeta] = []
        let chunkCount = 64
        let perChunk = lineCount / chunkCount
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for cIdx in 0..<chunkCount {
                let gx = Float(cIdx % 8) * 1000
                let gy = Float(cIdx / 8) * 1000
                let start = cIdx * perChunk
                for local in 0..<perChunk {
                    let i = start + local
                    let off = i * stride
                    let x0 = gx + Float(local % 40) * 20
                    let y0 = gy + Float(local / 40) * 20
                    base.storeBytes(of: x0.bitPattern, toByteOffset: off + 0, as: UInt32.self)
                    base.storeBytes(of: y0.bitPattern, toByteOffset: off + 4, as: UInt32.self)
                    base.storeBytes(of: (x0 + 18).bitPattern, toByteOffset: off + 8, as: UInt32.self)
                    base.storeBytes(of: (y0 + 10).bitPattern, toByteOffset: off + 12, as: UInt32.self)
                    base.storeBytes(of: UInt32(0xFFFF_FFFF), toByteOffset: off + 16, as: UInt32.self)
                    base.storeBytes(of: UInt32(0xFF00_0000), toByteOffset: off + 20, as: UInt32.self)
                    base.storeBytes(of: Float(20.5).bitPattern, toByteOffset: off + 24, as: UInt32.self)
                    base.storeBytes(of: UInt16(0), toByteOffset: off + 28, as: UInt16.self)
                    base.storeBytes(of: UInt16(0), toByteOffset: off + 30, as: UInt16.self)
                }
                chunks.append(CADTileChunkMeta(
                    minX: gx, minY: gy, maxX: gx + 1000, maxY: gy + 1000,
                    lineOffset: UInt32(start), lineCountLOD0: UInt32(perChunk),
                    lineCountLOD1: UInt32(perChunk / 3), lineCountLOD2: UInt32(perChunk / 8),
                    triOffset: 0, triCount: 0
                ))
            }
        }
        return (lineData, chunks)
    }

    private func stressLabels() -> [CADTextItem] {
        let prefixes = ["框架梁", "次梁", "柱配筋", "楼梯间", "剪力墙", "配电箱", "消防栓", "暗柱"]
        return (0..<1200).map { idx in
            CADTextItem(
                id: idx,
                posX: Float((idx % 40) * 200),
                posY: Float((idx / 40) * 200),
                height: 28,
                rotationRad: 0,
                widthFactor: 1.0,
                text: "\(prefixes[idx % prefixes.count])KL\(idx % 12)(\(idx % 5)) ⌀12@\(100 + idx % 200) ΦⅢ\(idx)",
                colorDarkRGBA: 0xFFFF_FFFF,
                colorLightRGBA: 0xFF00_0000,
                layerIndex: 0,
                hAlign: 0,
                vAlign: 0
            )
        }
    }

    private func stressDocument(chunks: [CADTileChunkMeta], lineData: Data, lineCount: Int, uniqueLabels: [CADTextItem]) -> (CADLayoutSnapshot, CADDocumentSnapshot) {
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 8000, maxY: 8000,
            chunks: chunks, lineData: lineData, lineCount: lineCount,
            triData: Data(), triCount: 0, texts: uniqueLabels
        )
        let snapshot = CADDocumentSnapshot(
            formatVersion: "AC1032",
            layers: [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)],
            layouts: [layout]
        )
        return (layout, snapshot)
    }
}
