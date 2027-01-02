import Foundation
import Metal
import MetalKit
import simd

struct CADFrameUniformsGPU {
    var worldToClip: simd_float4x4
    var viewportSizePx: SIMD2<Float>
    var cameraCenter: SIMD2<Float>
    var pixelsPerWorldUnit: Float
    var isDarkBackground: UInt32
    var contentScale: Float
    var lineWidthPx: Float
    var lineWeightEnabled: UInt32
    var pad1: Float = 0
    var pad2: Float = 0
    var pad3: Float = 0
}

@MainActor
final class AppCADRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let linePipeline: MTLRenderPipelineState?
    let triPipeline: MTLRenderPipelineState?
    let textPipeline: MTLRenderPipelineState?

    var activeLayout: CADLayoutSnapshot?
    var lineBuffer: MTLBuffer?
    var triBuffer: MTLBuffer?
    var hasWipeoutTriangles = false
    var layerBitsBuffer: MTLBuffer?
    var layerBitCount: UInt32 = 0
    var fallbackFont = CADFontChoice.standard
    var baseTextAtlas: CADTextAtlasResources?
    var highResTextAtlas: CADTextAtlasResources?
    var highResCoveredWorldRect: CGRect?
    private var textSpatialGrid: CADTextSpatialGrid?
    private var baseAtlasTask: Task<Void, Never>?
    private var highResAtlasTask: Task<Void, Never>?
    private var highResRequestedWorldRect: CGRect?
    private var highResRequestedFontSizePx: CGFloat = 0
    private var lastHighResCheckViewport: CADViewportState?
    private var lastHighResCheckViewSize: CGSize = .zero
    private var layoutRevision: UInt64 = 0
    var highlightBuffer: MTLBuffer?
    var highlightInstanceCount: Int = 0

    var viewportState: CADViewportState = .identity
    var isDarkBackground: Bool = true
    var lineWeightEnabled: Bool = true
    var isInteracting: Bool = false
    var onTextAtlasReady: (() -> Void)?
    var highlightedRects: [CGRect] = [] {
        didSet { rebuildHighlightBuffer() }
    }
    var highlightedRect: CGRect? {
        get { highlightedRects.first }
        set { highlightedRects = newValue.map { [$0] } ?? [] }
    }

    var lastRenderedChunkCount: Int = 0
    var lastRenderedLineCount: Int = 0

    convenience init?(mtkView: MTKView) {
        guard let device = mtkView.device ?? MTLCreateSystemDefaultDevice(),
              let pipelines = try? AppCADShaderLibrary.makePipelines(device: device, pixelFormat: .bgra8Unorm)
        else { return nil }
        mtkView.device = device
        self.init(mtkView: mtkView, pipelines: pipelines)
    }

    init?(mtkView: MTKView, pipelines: CADRenderPipelines) {
        let device = pipelines.queue.device
        if let current = mtkView.device, current !== device { return nil }
        self.device = device
        self.commandQueue = pipelines.queue
        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.sampleCount = 1

        self.linePipeline = pipelines.line
        self.triPipeline = pipelines.triangle
        self.textPipeline = pipelines.text
        super.init()
    }

    func resumeTextIfNeeded() {
        guard baseAtlasTask == nil, baseTextAtlas == nil, let device, let layout = activeLayout else { return }
        buildTextAtlasAsync(for: layout, device: device, revision: layoutRevision)
    }

    func cancelPendingWork() {
        lastHighResCheckViewport = nil
        baseAtlasTask?.cancel()
        baseAtlasTask = nil
        highResAtlasTask?.cancel()
        highResAtlasTask = nil
        highResRequestedWorldRect = nil
    }

    func setLayout(
        _ layout: CADLayoutSnapshot?,
        layerCount: Int,
        visibleLayers: Set<UInt16>,
        fadedLayers: Set<UInt16> = []
    ) {
        layoutRevision &+= 1
        cancelPendingWork()
        activeLayout = layout
        lineBuffer = nil
        triBuffer = nil
        hasWipeoutTriangles = false
        baseTextAtlas = nil
        highResTextAtlas = nil
        highResCoveredWorldRect = nil
        highResRequestedFontSizePx = 0
        textSpatialGrid = nil
        lastHighResCheckViewport = nil
        lastHighResCheckViewSize = .zero

        guard let device, let layout else { return }

        if !layout.lineData.isEmpty {
            lineBuffer = Self.makeSharedBuffer(device: device, allocation: layout.lineAllocation, data: layout.lineData)
        }
        if !layout.triData.isEmpty {
            triBuffer = Self.makeSharedBuffer(device: device, allocation: layout.triAllocation, data: layout.triData)
            hasWipeoutTriangles = layout.hasWipeoutTriangles
        }
        if let precomputed = layout.precomputedTextSpatialGrid {
            textSpatialGrid = precomputed
        } else if layout.texts.count >= 64 {
            textSpatialGrid = CADTextSpatialGrid(texts: layout.texts, fallbackBounds: layout.boundsRect)
        }
        updateVisibleLayers(visibleLayers, fadedLayers: fadedLayers, totalLayers: layerCount)
        buildTextAtlasAsync(for: layout, device: device, revision: layoutRevision)
    }

    private static func makeSharedBuffer(
        device: MTLDevice,
        allocation: CADRawAlignedAllocation?,
        data: Data
    ) -> MTLBuffer? {
        if let allocation, allocation.byteCount == data.count,
           let zeroCopy = device.makeBuffer(
               bytesNoCopy: allocation.ptr,
               length: allocation.alignedLength,
               options: .storageModeShared,
               deallocator: { _, _ in _ = allocation }
           ) {
            return zeroCopy
        }
        return data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
    }

    func updateVisibleLayers(
        _ visibleLayers: Set<UInt16>,
        fadedLayers: Set<UInt16> = [],
        totalLayers: Int
    ) {
        guard let device else { return }
        let lastVisible = visibleLayers.max().map { Int($0) + 1 } ?? 0
        let count = min(max(totalLayers, lastVisible, 1), Int(UInt16.max) + 1)
        let wordCount = (count * 2 + 31) / 32
        var words = [UInt32](repeating: 0, count: wordCount)
        for layerID in visibleLayers {
            let state: UInt32 = fadedLayers.contains(layerID) ? 1 : 2
            let bitPos = Int(layerID) * 2
            words[bitPos >> 5] |= state << UInt32(bitPos & 31)
        }
        let byteLength = max(wordCount * MemoryLayout<UInt32>.stride, 32)
        // Allocate a fresh buffer so in-flight GPU command buffers never race with CPU writes.
        if let buffer = device.makeBuffer(length: byteLength, options: .storageModeShared) {
            words.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    buffer.contents().copyMemory(from: src, byteCount: raw.count)
                }
            }
            layerBitsBuffer = buffer
            layerBitCount = UInt32(count)
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        guard let commandQueue,
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable
        else {
            return
        }

        let clearColor = isDarkBackground
            ? MTLClearColor(red: 0.067, green: 0.086, blue: 0.114, alpha: 1.0)
            : MTLClearColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1.0)
        descriptor.colorAttachments[0].clearColor = clearColor
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else {
            return
        }

        if let layout = activeLayout, view.bounds.width > 1, view.bounds.height > 1 {
            encodeGeometry(
                encoder: encoder,
                viewSize: view.bounds.size,
                drawableSize: view.drawableSize,
                contentScale: max(Float(view.contentScaleFactor), 1.0),
                layout: layout
            )
            if !isInteracting {
                scheduleHighResTextAtlasIfNeeded(viewSize: view.bounds.size)
            }
        } else {
            lastRenderedChunkCount = 0
            lastRenderedLineCount = 0
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

extension AppCADRenderer {
    private func buildTextAtlasAsync(for layout: CADLayoutSnapshot, device: MTLDevice, revision: UInt64) {
        let font = fallbackFont
        let texts = layout.texts
        let queue = commandQueue
        guard !texts.isEmpty else { return }
        baseAtlasTask = Task.detached(priority: .userInitiated) { [weak self] in
            let built = await AppCADTextAtlasBuilder.build(
                device: device,
                texts: texts,
                fontName: font,
                commandQueue: queue
            )
            guard !Task.isCancelled, let renderer = self else { return }
            await MainActor.run {
                guard !Task.isCancelled, renderer.layoutRevision == revision else { return }
                renderer.baseAtlasTask = nil
                guard let built else { return }
                renderer.baseTextAtlas = built
                if built.didOverflow {
                    renderer.lastHighResCheckViewport = nil
                }
                renderer.onTextAtlasReady?()
            }
        }
    }

    private func scheduleHighResTextAtlasIfNeeded(viewSize: CGSize) {
        guard let device, let layout = activeLayout, !layout.texts.isEmpty else { return }
        if lastHighResCheckViewport == viewportState && lastHighResCheckViewSize == viewSize {
            return
        }
        lastHighResCheckViewport = viewportState
        lastHighResCheckViewSize = viewSize
        let baseOverflowed = baseTextAtlas?.didOverflow == true
        // SDF glyphs stay crisp at arbitrary magnification; viewport rebuilds are only needed on atlas overflow.
        guard baseOverflowed else {
            highResAtlasTask?.cancel()
            highResAtlasTask = nil
            highResRequestedWorldRect = nil
            highResRequestedFontSizePx = 0
            highResTextAtlas = nil
            highResCoveredWorldRect = nil
            return
        }
        let visibleWorld = viewportState.visibleWorldBounds(viewSize: viewSize)
        let targetFontSizePx = AppCADTextAtlasBuilder.defaultFontSizePx
        if let highRes = highResTextAtlas, !highRes.didOverflow,
           let covered = highResCoveredWorldRect,
           covered.contains(visibleWorld),
           highRes.rasterFontSizePx >= targetFontSizePx {
            return
        }
        if highResAtlasTask != nil,
           let requested = highResRequestedWorldRect,
           requested == visibleWorld.insetBy(dx: -visibleWorld.width * 0.35, dy: -visibleWorld.height * 0.35),
           highResRequestedFontSizePx >= targetFontSizePx {
            return
        }
        buildHighResolutionAtlas(layout: layout, device: device, visibleWorld: visibleWorld, targetFontSizePx: targetFontSizePx)
    }

    private func buildHighResolutionAtlas(
        layout: CADLayoutSnapshot, device: MTLDevice, visibleWorld: CGRect, targetFontSizePx: CGFloat
    ) {
        let revision = layoutRevision
        let font = fallbackFont
        let texts = layout.texts
        let queue = commandQueue
        let expandedRect = visibleWorld.insetBy(dx: -visibleWorld.width * 0.35, dy: -visibleWorld.height * 0.35)
        let candidateIndices = textSpatialGrid?.candidateIndices(in: expandedRect)
        highResAtlasTask?.cancel()
        highResRequestedWorldRect = expandedRect
        highResRequestedFontSizePx = targetFontSizePx
        highResAtlasTask = Task.detached(priority: .utility) { [weak self] in
            let built = await AppCADTextAtlasBuilder.build(
                device: device,
                texts: texts,
                fontSizePx: targetFontSizePx,
                visibleWorldFilter: expandedRect,
                candidateIndices: candidateIndices,
                fontName: font,
                commandQueue: queue
            )
            guard let renderer = self else { return }
            await MainActor.run {
                guard !Task.isCancelled, renderer.layoutRevision == revision else { return }
                if renderer.highResRequestedWorldRect == expandedRect {
                    renderer.highResAtlasTask = nil
                    renderer.highResRequestedWorldRect = nil
                    renderer.highResRequestedFontSizePx = 0
                }
                guard let built, !Task.isCancelled else { return }
                guard !built.didOverflow else { return }
                renderer.highResTextAtlas = built
                renderer.highResCoveredWorldRect = expandedRect
                renderer.onTextAtlasReady?()
            }
        }
    }
}
