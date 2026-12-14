import Foundation
import Metal
import MetalKit
import simd
import UIKit

extension AppCADRenderer {
    func encodeGeometry(
        encoder: MTLRenderCommandEncoder,
        viewSize: CGSize,
        drawableSize: CGSize,
        contentScale: Float,
        layout: CADLayoutSnapshot
    ) {
        var uniforms = CADFrameUniformsGPU(
            worldToClip: viewportState.cameraRelativeClipMatrix(viewSize: viewSize),
            viewportSizePx: SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height)),
            cameraCenter: SIMD2<Float>(Float(viewportState.center.x), Float(viewportState.center.y)),
            pixelsPerWorldUnit: Float(viewportState.pointsPerWorldUnit) * contentScale,
            isDarkBackground: isDarkBackground ? 1 : 0,
            contentScale: contentScale,
            lineWidthPx: 1.35 * contentScale,
            lineWeightEnabled: lineWeightEnabled ? 1 : 0
        )

        let visibleWorld = viewportState.visibleWorldBounds(viewSize: viewSize)
        let visibleChunks = layout.chunks.filter { chunkIntersects($0, rect: visibleWorld) }
        let lodLevel = selectedLOD(for: visibleChunks, layout: layout, viewSize: viewSize)

        var bitCount = layerBitCount
        guard let layerBitsBuffer else { return }

        encodeTriangles(
            encoder: encoder,
            chunks: visibleChunks,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount
        )
        encodeLines(
            encoder: encoder,
            chunks: visibleChunks,
            lodLevel: lodLevel,
            uniforms: &uniforms,
            layerBitsBuffer: layerBitsBuffer,
            bitCount: &bitCount
        )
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

    func renderSnapshot(viewSize: CGSize, scale: CGFloat = 2.0) -> UIImage? {
        guard let device,
              let commandQueue,
              let layout = activeLayout,
              viewSize.width > 1,
              viewSize.height > 1
        else {
            return nil
        }
        let effScale = max(min(scale, 3.0), 1.0)
        let pxW = max(Int((viewSize.width * effScale).rounded()), 2)
        let pxH = max(Int((viewSize.height * effScale).rounded()), 2)

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].clearColor = isDarkBackground
            ? MTLClearColor(red: 0.067, green: 0.086, blue: 0.114, alpha: 1.0)
            : MTLClearColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1.0)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        else {
            return nil
        }
        encodeGeometry(
            encoder: encoder,
            viewSize: viewSize,
            drawableSize: CGSize(width: pxW, height: pxH),
            contentScale: Float(effScale),
            layout: layout
        )
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return makeSnapshotImage(from: texture, width: pxW, height: pxH, scale: effScale)
    }

    private func makeSnapshotImage(
        from texture: MTLTexture,
        width pxW: Int,
        height pxH: Int,
        scale effScale: CGFloat
    ) -> UIImage? {
        let bytesPerRow = pxW * 4
        var rawBytes = [UInt8](repeating: 0, count: bytesPerRow * pxH)
        texture.getBytes(
            &rawBytes,
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, pxW, pxH),
            mipmapLevel: 0
        )
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(rawBytes) as CFData),
              let cgImage = CGImage(
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: effScale, orientation: .up)
    }

    func encodeTriangles(
        encoder: MTLRenderCommandEncoder,
        chunks: [CADTileChunkMeta],
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32
    ) {
        guard let triPipeline, let triBuffer else { return }
        encoder.setRenderPipelineState(triPipeline)
        encoder.setVertexBuffer(triBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&bitCount, length: MemoryLayout<UInt32>.stride, index: 3)
        for chunk in chunks where chunk.triCount > 0 {
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: Int(chunk.triOffset),
                vertexCount: Int(chunk.triCount)
            )
        }
    }

    func encodeLines(
        encoder: MTLRenderCommandEncoder,
        chunks: [CADTileChunkMeta],
        lodLevel: Int,
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32
    ) {
        guard let linePipeline, let lineBuffer else {
            lastRenderedChunkCount = 0
            lastRenderedLineCount = 0
            return
        }
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lineBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&bitCount, length: MemoryLayout<UInt32>.stride, index: 3)

        var drawnLines = 0
        for chunk in chunks {
            let count: UInt32
            switch lodLevel {
            case 2: count = chunk.lineCountLOD2
            case 1: count = chunk.lineCountLOD1
            default: count = chunk.lineCountLOD0
            }
            guard count > 0 else { continue }
            drawnLines += Int(count)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: Int(count),
                baseInstance: Int(chunk.lineOffset)
            )
        }
        lastRenderedChunkCount = chunks.count
        lastRenderedLineCount = drawnLines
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
            var pageIdx = UInt32(index)
            encoder.setVertexBytes(&pageIdx, length: MemoryLayout<UInt32>.stride, index: 4)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: atlas.quadCount
            )
        }
    }

    func encodeHighlight(
        encoder: MTLRenderCommandEncoder,
        uniforms: inout CADFrameUniformsGPU,
        layerBitsBuffer: MTLBuffer,
        bitCount: inout UInt32
    ) {
        guard let linePipeline, let highlightBuffer else { return }
        var highlightUniforms = uniforms
        highlightUniforms.lineWidthPx = 2.6 * uniforms.contentScale
        var allVisibleBitCount: UInt32 = 0
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(highlightBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&highlightUniforms, length: MemoryLayout<CADFrameUniformsGPU>.stride, index: 1)
        encoder.setVertexBuffer(layerBitsBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&allVisibleBitCount, length: MemoryLayout<UInt32>.stride, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 4)
    }

    func rebuildHighlightBuffer() {
        guard let device, let rect = highlightedRect else {
            highlightBuffer = nil
            return
        }
        let minX = Float(rect.minX)
        let minY = Float(rect.minY)
        let maxX = Float(rect.maxX)
        let maxY = Float(rect.maxY)
        let darkColor: UInt32 = 0xFF33B3FF
        let lightColor: UInt32 = 0xFF0055E6
        var instances: [HighlightLineGPU] = [
            HighlightLineGPU(p0x: minX, p0y: minY, p1x: maxX, p1y: minY, colorDark: darkColor, colorLight: lightColor),
            HighlightLineGPU(p0x: maxX, p0y: minY, p1x: maxX, p1y: maxY, colorDark: darkColor, colorLight: lightColor),
            HighlightLineGPU(p0x: maxX, p0y: maxY, p1x: minX, p1y: maxY, colorDark: darkColor, colorLight: lightColor),
            HighlightLineGPU(p0x: minX, p0y: maxY, p1x: minX, p1y: minY, colorDark: darkColor, colorLight: lightColor)
        ]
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
        if totalVisibleLOD0 < 35_000 { return 0 }
        let spanPx = layout.span * viewportState.pointsPerWorldUnit
        let viewDiag = hypot(Double(viewSize.width), Double(viewSize.height))
        let ratio = spanPx / max(viewDiag, 1.0)
        if ratio < 0.85 {
            return isInteracting ? 2 : 1
        }
        if isInteracting && totalVisibleLOD0 > 180_000 {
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
}
