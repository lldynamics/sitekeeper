import CAcadRustBridge
import Foundation
import Metal
import MetalKit
import simd
import UIKit

extension AppCADRenderer {
    private func frameUniforms(
        for activeViewport: CADViewportState, viewSize: CGSize, drawableSize: CGSize,
        contentScale: Float, includeTextAndHighlight: Bool
    ) -> CADFrameUniformsGPU {
        return CADFrameUniformsGPU(
            worldToClip: activeViewport.cameraRelativeClipMatrix(viewSize: viewSize),
            viewportSizePx: SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height)),
            cameraCenter: SIMD2<Float>(Float(activeViewport.center.x), Float(activeViewport.center.y)),
            pixelsPerWorldUnit: Float(activeViewport.pointsPerWorldUnit) * contentScale,
            isDarkBackground: isDarkBackground ? 1 : 0,
            contentScale: contentScale,
            lineWidthPx: (includeTextAndHighlight ? 1.35 : 0.9) * contentScale,
            lineWeightEnabled: (includeTextAndHighlight && lineWeightEnabled) ? 1 : 0
        )
    }

    func encodeGeometry(
        encoder: MTLRenderCommandEncoder,
        viewSize: CGSize,
        drawableSize: CGSize,
        contentScale: Float,
        layout: CADLayoutSnapshot,
        viewportOverride: CADViewportState? = nil,
        includeTextAndHighlight: Bool = true,
        forcedLOD: Int? = nil
    ) {
        let activeViewport = viewportOverride ?? viewportState
        var uniforms = frameUniforms(for: activeViewport, viewSize: viewSize, drawableSize: drawableSize,
                                     contentScale: contentScale, includeTextAndHighlight: includeTextAndHighlight)

        let visibleWorld = activeViewport.visibleWorldBounds(viewSize: viewSize)
        let visibleChunks = layout.chunks.filter { chunkIntersects($0, rect: visibleWorld) }
        let lodLevel = forcedLOD ?? selectedLOD(for: visibleChunks, layout: layout, viewSize: viewSize)

        var bitCount = layerBitCount
        guard let layerBitsBuffer else { return }

        encodeTriangles(
            encoder: encoder,
            chunks: visibleChunks,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount,
            passMode: 0
        )
        encodeLines(
            encoder: encoder,
            chunks: visibleChunks,
            lodLevel: lodLevel,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount,
            recordStats: includeTextAndHighlight
        )
        if hasWipeoutTriangles {
            encodeTriangles(
                encoder: encoder,
                chunks: visibleChunks,
                uniforms: &uniforms,
                layerBitsBuffer: layerBitsBuffer,
                bitCount: &bitCount,
                passMode: 1
            )
        }
        guard includeTextAndHighlight else { return }
        encodeTextQuads(
            encoder: encoder,
            visibleWorld: visibleWorld,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount
        )
        encodeHighlight(
            encoder: encoder,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount
        )
    }

    func encodeTriangles(
        encoder: MTLRenderCommandEncoder,
        chunks: [CADTileChunkMeta],
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32,
        passMode: UInt32 = 0
    ) {
        guard let triPipeline, let triBuffer else { return }
        var mode = passMode
        encoder.setRenderPipelineState(triPipeline)
        encoder.setVertexBuffer(triBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&bitCount, length: MemoryLayout<UInt32>.stride, index: 3)
        encoder.setVertexBytes(&mode, length: MemoryLayout<UInt32>.stride, index: 4)
        let maxVertices = triBuffer.length / MemoryLayout<SkCadTriangleVertex>.stride
        var pendingRange: Range<Int>?
        for chunk in chunks where chunk.triCount > 0 {
            guard let start = Int(exactly: chunk.triOffset),
                  let count = Int(exactly: chunk.triCount),
                  start >= 0,
                  count > 0, count <= maxVertices,
                  start <= maxVertices - count
            else { continue }
            let range = start..<(start + count)
            if let current = pendingRange, current.upperBound == range.lowerBound {
                pendingRange = current.lowerBound..<range.upperBound
            } else {
                if let current = pendingRange {
                    encoder.drawPrimitives(
                        type: .triangle,
                        vertexStart: current.lowerBound,
                        vertexCount: current.count
                    )
                }
                pendingRange = range
            }
        }
        if let current = pendingRange {
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: current.lowerBound,
                vertexCount: current.count
            )
        }
    }

    private func instances(in chunk: CADTileChunkMeta, lodLevel: Int, maxLines: Int) -> Range<Int>? {
        let count: UInt32
        switch lodLevel {
        case 2: count = chunk.lineCountLOD2
        case 1: count = chunk.lineCountLOD1
        default: count = chunk.lineCountLOD0
        }
        guard let base = Int(exactly: chunk.lineOffset),
              let instCount = Int(exactly: count),
              base >= 0,
              instCount > 0, instCount <= maxLines,
              base <= maxLines - instCount
        else { return nil }
        return base..<(base + instCount)
    }

    private func drawInstances(_ range: Range<Int>, encoder: MTLRenderCommandEncoder) {
        encoder.drawPrimitives(
            type: .triangleStrip,
            vertexStart: 0,
            vertexCount: 4,
            instanceCount: range.count,
            baseInstance: range.lowerBound
        )
    }

    func encodeLines(
        encoder: MTLRenderCommandEncoder,
        chunks: [CADTileChunkMeta],
        lodLevel: Int,
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32,
        recordStats: Bool = true
    ) {
        guard let linePipeline, let lineBuffer else {
            if recordStats {
                lastRenderedChunkCount = 0
                lastRenderedLineCount = 0
            }
            return
        }
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lineBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&bitCount, length: MemoryLayout<UInt32>.stride, index: 3)

        let maxLines = lineBuffer.length / MemoryLayout<SkCadLineInstance>.stride
        var drawnLines = 0
        var pendingRange: Range<Int>?
        for chunk in chunks {
            guard let range = instances(in: chunk, lodLevel: lodLevel, maxLines: maxLines) else { continue }
            drawnLines += range.count
            if let current = pendingRange, current.upperBound == range.lowerBound {
                pendingRange = current.lowerBound..<range.upperBound
            } else {
                if let current = pendingRange {
                    drawInstances(current, encoder: encoder)
                }
                pendingRange = range
            }
        }
        if let current = pendingRange {
            drawInstances(current, encoder: encoder)
        }
        if recordStats {
            lastRenderedChunkCount = chunks.count
            lastRenderedLineCount = drawnLines
        }
    }

    private func drawVisibleText(
        atlas: CADTextAtlasResources, page index: Int, visibleWorld: CGRect, encoder: MTLRenderCommandEncoder
    ) {
        let pad = Double(max(atlas.maxQuadExtentWorld, 0))
        let query = visibleWorld.insetBy(dx: -pad, dy: -pad)
        let dim = atlas.gridDim
        let invW = Double(dim) / max(atlas.gridBounds.width, 1.0)
        let invH = Double(dim) / max(atlas.gridBounds.height, 1.0)
        let gx0 = Int(min(max(floor((query.minX - atlas.gridBounds.minX) * invW), 0), Double(dim - 1)))
        let gx1 = Int(min(max(floor((query.maxX - atlas.gridBounds.minX) * invW), 0), Double(dim - 1)))
        let gy0 = Int(min(max(floor((query.minY - atlas.gridBounds.minY) * invH), 0), Double(dim - 1)))
        let gy1 = Int(min(max(floor((query.maxY - atlas.gridBounds.minY) * invH), 0), Double(dim - 1)))
        var pendingRange: Range<Int>?
        for slice in atlas.pageCellSlices[index] {
            guard slice.cellX >= gx0, slice.cellX <= gx1,
                  slice.cellY >= gy0, slice.cellY <= gy1,
                  !slice.range.isEmpty
            else { continue }
            if let current = pendingRange, current.upperBound == slice.range.lowerBound {
                pendingRange = current.lowerBound..<slice.range.upperBound
            } else {
                if let current = pendingRange {
                    drawInstances(current, encoder: encoder)
                }
                pendingRange = slice.range
            }
        }
        if let current = pendingRange {
            drawInstances(current, encoder: encoder)
        }
    }

    func encodeTextQuads(
        encoder: MTLRenderCommandEncoder,
        visibleWorld: CGRect,
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32
    ) {
        let activeAtlas: CADTextAtlasResources?
        if let highRes = highResTextAtlas,
           let covered = highResCoveredWorldRect,
           covered.contains(visibleWorld),
           !highRes.didOverflow,
           highRes.quadCount > 0 {
            activeAtlas = highRes
        } else {
            activeAtlas = baseTextAtlas
        }
        guard let textPipeline,
              let atlas = activeAtlas,
              let quadBuffer = atlas.quadBuffer,
              atlas.quadCount > 0,
              !atlas.textures.isEmpty
        else {
            return
        }
        encoder.setRenderPipelineState(textPipeline)
        encoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&bitCount, length: MemoryLayout<UInt32>.stride, index: 3)

        for (index, texture) in atlas.textures.enumerated() {
            guard atlas.pageRanges.indices.contains(index) else { continue }
            let range = atlas.pageRanges[index]
            guard !range.isEmpty else { continue }
            var pageIdx = UInt32(index)
            encoder.setVertexBytes(&pageIdx, length: MemoryLayout<UInt32>.stride, index: 4)
            encoder.setFragmentTexture(texture, index: 0)
            if atlas.gridDim > 0,
               atlas.pageCellSlices.indices.contains(index),
               !atlas.pageCellSlices[index].isEmpty,
               !atlas.gridBounds.isNull {
                drawVisibleText(atlas: atlas, page: index, visibleWorld: visibleWorld, encoder: encoder)
            } else {
                drawInstances(range, encoder: encoder)
            }
        }
    }

    func encodeHighlight(
        encoder: MTLRenderCommandEncoder,
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32
    ) {
        guard let linePipeline, let highlightBuffer, highlightInstanceCount > 0 else { return }
        var highlightUniforms = uniforms
        highlightUniforms.lineWidthPx = 2.6 * uniforms.contentScale
        var allVisibleBitCount: UInt32 = 0
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(highlightBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&highlightUniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&allVisibleBitCount, length: MemoryLayout<UInt32>.stride, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: highlightInstanceCount)
    }

    func rebuildHighlightBuffer() {
        guard let device, !highlightedRects.isEmpty else {
            highlightBuffer = nil
            highlightInstanceCount = 0
            return
        }
        let darkColor: UInt32 = 0xFF33B3FF
        let lightColor: UInt32 = 0xFF0055E6
        let capped = highlightedRects.prefix(2_048)
        var instances: [HighlightLineGPU] = []
        instances.reserveCapacity(capped.count * 4)
        for rect in capped {
            let minX = Float(rect.minX)
            let minY = Float(rect.minY)
            let maxX = Float(rect.maxX)
            let maxY = Float(rect.maxY)
            instances.append(HighlightLineGPU(p0x: minX, p0y: minY, p1x: maxX, p1y: minY, colorDark: darkColor, colorLight: lightColor))
            instances.append(HighlightLineGPU(p0x: maxX, p0y: minY, p1x: maxX, p1y: maxY, colorDark: darkColor, colorLight: lightColor))
            instances.append(HighlightLineGPU(p0x: maxX, p0y: maxY, p1x: minX, p1y: maxY, colorDark: darkColor, colorLight: lightColor))
            instances.append(HighlightLineGPU(p0x: minX, p0y: maxY, p1x: minX, p1y: minY, colorDark: darkColor, colorLight: lightColor))
        }
        highlightInstanceCount = instances.count
        highlightBuffer = instances.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
    }

    func chunkIntersects(_ chunk: CADTileChunkMeta, rect: CGRect) -> Bool {
        Double(chunk.maxX) >= rect.minX
            && Double(chunk.minX) <= rect.maxX
            && Double(chunk.maxY) >= rect.minY
            && Double(chunk.minY) <= rect.maxY
    }

    func selectedLOD(for chunks: [CADTileChunkMeta], layout: CADLayoutSnapshot, viewSize: CGSize) -> Int {
        let totalVisibleLOD0 = chunks.reduce(0) { $0 + Int($1.lineCountLOD0) }
        if totalVisibleLOD0 < 30_000 { return 0 }
        let spanPx = layout.span * viewportState.pointsPerWorldUnit
        let viewDiag = hypot(Double(viewSize.width), Double(viewSize.height))
        let ratio = spanPx / max(viewDiag, 1.0)
        if isInteracting {
            if totalVisibleLOD0 > 200_000 {
                return ratio < 1.1 ? 2 : 1
            }
            if totalVisibleLOD0 > 75_000 {
                return ratio < 0.85 ? 2 : 1
            }
            return ratio < 0.85 ? 1 : 0
        }
        if ratio < 0.70 && totalVisibleLOD0 > 100_000 {
            return 1
        }
        return 0
    }

    static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary?,
        vertexName: String,
        fragmentName: String,
        pixelFormat: MTLPixelFormat
    ) -> MTLRenderPipelineState? {
        guard let library,
              let vertexFunc = library.makeFunction(name: vertexName),
              let fragmentFunc = library.makeFunction(name: fragmentName)
        else {
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFunc
        desc.fragmentFunction = fragmentFunc
        desc.colorAttachments[0].pixelFormat = pixelFormat
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? device.makeRenderPipelineState(descriptor: desc)
    }
}

private struct HighlightLineGPU {
    var p0x: Float
    var p0y: Float
    var p1x: Float
    var p1y: Float
    var colorDark: UInt32
    var colorLight: UInt32
    var lengthWorld: Float = 1.0
    var layerIndex: UInt16 = 0
    var flags: UInt16 = 0
    var dashOffsetWorld: Float = 0.0
    var dashPeriodWorld: Float = 0.0
}
