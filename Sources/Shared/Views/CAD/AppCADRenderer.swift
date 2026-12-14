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
    var layerBitsBuffer: MTLBuffer?
    var layerBitCount: UInt32 = 0
    var baseTextAtlas: CADTextAtlasResources?
    var highResTextAtlas: CADTextAtlasResources?
    var highResCoveredWorldRect: CGRect?
    private var baseAtlasTask: Task<Void, Never>?
    private var highResAtlasTask: Task<Void, Never>?
    private var layoutRevision: UInt64 = 0
    var highlightBuffer: MTLBuffer?

    var viewportState: CADViewportState = .identity
    var isDarkBackground: Bool = true
    var lineWeightEnabled: Bool = true
    var isInteracting: Bool = false
    var onTextAtlasReady: (() -> Void)?
    var highlightedRect: CGRect? {
        didSet { rebuildHighlightBuffer() }
    }

    var lastRenderedChunkCount: Int = 0
    var lastRenderedLineCount: Int = 0

    init?(mtkView: MTKView) {
        guard let device = mtkView.device ?? MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue()
        else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue
        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.sampleCount = 1

        let library = try? AppCADShaderLibrary.makeLibrary(device: device)
        self.linePipeline = Self.makePipeline(
            device: device,
            library: library,
            vertexName: "cadLineVertex",
            fragmentName: "cadLineFragment",
            pixelFormat: mtkView.colorPixelFormat
        )
        self.triPipeline = Self.makePipeline(
            device: device,
            library: library,
            vertexName: "cadTriangleVertex",
            fragmentName: "cadTriangleFragment",
            pixelFormat: mtkView.colorPixelFormat
        )
        self.textPipeline = Self.makePipeline(
            device: device,
            library: library,
            vertexName: "cadTextVertex",
            fragmentName: "cadTextFragment",
            pixelFormat: mtkView.colorPixelFormat
        )
        super.init()
    }

    func setLayout(_ layout: CADLayoutSnapshot?, layerCount: Int, visibleLayers: Set<UInt16>) {
        layoutRevision &+= 1
        baseAtlasTask?.cancel()
        baseAtlasTask = nil
        highResAtlasTask?.cancel()
        highResAtlasTask = nil
        activeLayout = layout
        lineBuffer = nil
        triBuffer = nil
        baseTextAtlas = nil
        highResTextAtlas = nil
        highResCoveredWorldRect = nil

        guard let device, let layout else { return }

        if !layout.lineData.isEmpty {
            lineBuffer = layout.lineData.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return nil }
                return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
            }
        }
        if !layout.triData.isEmpty {
            triBuffer = layout.triData.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return nil }
                return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
            }
        }
        updateVisibleLayers(visibleLayers, totalLayers: layerCount)
        buildTextAtlasAsync(for: layout, device: device, revision: layoutRevision)
    }

    func updateVisibleLayers(_ visibleLayers: Set<UInt16>, totalLayers: Int) {
        guard let device else { return }
        let count = max(totalLayers, 1)
        let wordCount = max((count + 31) / 32, 1)
        var words = [UInt32](repeating: 0, count: wordCount)
        for idx in 0..<count where visibleLayers.contains(UInt16(idx)) {
            words[idx >> 5] |= UInt32(1) << UInt32(idx & 31)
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
        }
        layerBitCount = UInt32(count)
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

    private func buildTextAtlasAsync(for layout: CADLayoutSnapshot, device: MTLDevice, revision: UInt64) {
        let texts = layout.texts
        guard !texts.isEmpty else { return }
        baseAtlasTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                AppCADTextAtlasBuilder.build(device: device, texts: texts)
            }.value
            guard let self, !Task.isCancelled, self.layoutRevision == revision else { return }
            self.baseTextAtlas = built
            self.onTextAtlasReady?()
        }
    }

    private func scheduleHighResTextAtlasIfNeeded(viewSize: CGSize) {
        guard let device, let layout = activeLayout, !layout.texts.isEmpty else { return }
        let visibleWorld = viewportState.visibleWorldBounds(viewSize: viewSize)
        if let covered = highResCoveredWorldRect, covered.contains(visibleWorld), highResTextAtlas != nil {
            return
        }
        let scale = viewportState.pointsPerWorldUnit
        let maxVisibleTextPt = layout.texts.lazy
            .filter { $0.approximateWorldBounds().intersects(visibleWorld) }
            .map { Double($0.height) * scale }
            .max() ?? 0
        guard maxVisibleTextPt > 56.0 else {
            highResTextAtlas = nil
            highResCoveredWorldRect = nil
            return
        }
        let revision = layoutRevision
        let texts = layout.texts
        let expandedRect = visibleWorld.insetBy(dx: -visibleWorld.width * 0.25, dy: -visibleWorld.height * 0.25)
        highResAtlasTask?.cancel()
        highResAtlasTask = Task { [weak self] in
            let built = await Task.detached(priority: .utility) {
                AppCADTextAtlasBuilder.build(
                    device: device,
                    texts: texts,
                    fontSizePx: AppCADTextAtlasBuilder.highResFontSizePx,
                    visibleWorldFilter: expandedRect
                )
            }.value
            guard let self, !Task.isCancelled, self.layoutRevision == revision else { return }
            self.highResTextAtlas = built
            self.highResCoveredWorldRect = expandedRect
            self.onTextAtlasReady?()
        }
    }
}
