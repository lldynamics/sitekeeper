import CryptoKit
import Foundation
import Metal

enum CADShaderLibraryError: Error {
    case defaultLibraryUnavailable
    case pipelineCreationFailed
}

final class CADRenderPipelines: @unchecked Sendable {
    // Each renderer encodes its own command buffers. The device queue can be
    // shared, so a warm open does not allocate another queue on the main thread.
    let queue: MTLCommandQueue
    let line: MTLRenderPipelineState
    let triangle: MTLRenderPipelineState
    let text: MTLRenderPipelineState?

    init(queue: MTLCommandQueue, line: MTLRenderPipelineState, triangle: MTLRenderPipelineState, text: MTLRenderPipelineState?) {
        self.queue = queue
        self.line = line
        self.triangle = triangle
        self.text = text
    }
}

private final class CADShaderCacheStorage: @unchecked Sendable {
    struct PipelineKey: Hashable {
        let deviceID: ObjectIdentifier
        let pixelFormatRawValue: UInt
    }

    private let lock = NSLock()
    private var libraries: [ObjectIdentifier: MTLLibrary] = [:]
    private var pipelines: [PipelineKey: CADRenderPipelines] = [:]
    private var pending: [PipelineKey: Task<CADRenderPipelines?, Never>] = [:]

    func library(for deviceID: ObjectIdentifier) -> MTLLibrary? {
        lock.withLock { libraries[deviceID] }
    }

    func storeLibrary(_ library: MTLLibrary, for deviceID: ObjectIdentifier) {
        lock.withLock { libraries[deviceID] = library }
    }

    func pipelines(for key: PipelineKey) -> CADRenderPipelines? {
        lock.withLock { pipelines[key] }
    }

    func storePipelines(_ bundle: CADRenderPipelines, for key: PipelineKey) {
        lock.withLock { pipelines[key] = bundle }
    }

    func prepare(
        _ key: PipelineKey, build: @escaping @Sendable () throws -> CADRenderPipelines
    ) -> Task<CADRenderPipelines?, Never> {
        lock.withLock {
            if let ready = pipelines[key] { return Task { ready } }
            if let existing = pending[key] { return existing }
            // Only registration is locked. Compilation and archive IO run outside the lock.
            let job = Task.detached(priority: .userInitiated) { [self] () -> CADRenderPipelines? in
                defer { lock.withLock { pending[key] = nil } }
                return try? build()
            }
            pending[key] = job
            return job
        }
    }
}

enum AppCADShaderLibrary {
    private static let cache = CADShaderCacheStorage()

    static func makeLibrary(device: MTLDevice) throws -> MTLLibrary {
        let key = ObjectIdentifier(device)
        if let cached = cache.library(for: key) {
            return cached
        }
        let candidateBundles = [Bundle(for: AppCADRenderer.self), Bundle.main]
        for bundle in candidateBundles {
            if let library = try? device.makeDefaultLibrary(bundle: bundle),
               library.functionNames.contains("cadLineVertex") {
                cache.storeLibrary(library, for: key)
                return library
            }
        }
        if let defaultLib = device.makeDefaultLibrary(), defaultLib.functionNames.contains("cadLineVertex") {
            cache.storeLibrary(defaultLib, for: key)
            return defaultLib
        }
        let compiled = try device.makeLibrary(source: appCADMetalShaderSource, options: nil)
        cache.storeLibrary(compiled, for: key)
        return compiled
    }

    static func makePipelines(
        device: MTLDevice,
        pixelFormat: MTLPixelFormat,
        binaryCacheDirectory: URL? = nil
    ) throws -> CADRenderPipelines {
        let cacheKey = CADShaderCacheStorage.PipelineKey(
            deviceID: ObjectIdentifier(device),
            pixelFormatRawValue: pixelFormat.rawValue
        )
        if binaryCacheDirectory == nil, let cached = cache.pipelines(for: cacheKey) {
            return cached
        }
        let library = try makeLibrary(device: device)
        let archiveURL = binaryArchiveURL(
            for: device,
            pixelFormat: pixelFormat,
            customDirectory: binaryCacheDirectory
        )
        let (archive, loadedFromDisk) = openOrCreateBinaryArchive(device: device, url: archiveURL)
        let (lineDesc, triDesc, textDesc) = try descriptors(library: library, pixelFormat: pixelFormat, archive: archive)
        if let archive, !loadedFromDisk {
            try? archive.addRenderPipelineFunctions(descriptor: lineDesc)
            try? archive.addRenderPipelineFunctions(descriptor: triDesc)
            if let textDesc {
                try? archive.addRenderPipelineFunctions(descriptor: textDesc)
            }
            persistBinaryArchive(archive, to: archiveURL)
        }
        guard let queue = device.makeCommandQueue(),
              let line = try? device.makeRenderPipelineState(descriptor: lineDesc),
              let triangle = try? device.makeRenderPipelineState(descriptor: triDesc)
        else {
            throw CADShaderLibraryError.pipelineCreationFailed
        }
        let text = textDesc.flatMap { try? device.makeRenderPipelineState(descriptor: $0) }
        let bundle = CADRenderPipelines(queue: queue, line: line, triangle: triangle, text: text)
        if binaryCacheDirectory == nil {
            cache.storePipelines(bundle, for: cacheKey)
        }
        return bundle
    }

    private static func descriptors(
        library: MTLLibrary, pixelFormat: MTLPixelFormat, archive: MTLBinaryArchive?
    ) throws -> (MTLRenderPipelineDescriptor, MTLRenderPipelineDescriptor, MTLRenderPipelineDescriptor?) {
        guard let lineDesc = makePipelineDescriptor(
            library: library,
            vertexName: "cadLineVertex",
            fragmentName: "cadLineFragment",
            pixelFormat: pixelFormat,
            binaryArchive: archive
        ),
            let triDesc = makePipelineDescriptor(
                library: library,
                vertexName: "cadTriangleVertex",
                fragmentName: "cadTriangleFragment",
                pixelFormat: pixelFormat,
                binaryArchive: archive
            )
        else {
            throw CADShaderLibraryError.pipelineCreationFailed
        }
        let textDesc = makePipelineDescriptor(
            library: library,
            vertexName: "cadTextVertex",
            fragmentName: "cadTextFragment",
            pixelFormat: pixelFormat,
            binaryArchive: archive
        )
        return (lineDesc, triDesc, textDesc)
    }

    static func binaryArchiveURL(
        for device: MTLDevice,
        pixelFormat: MTLPixelFormat,
        customDirectory: URL? = nil
    ) -> URL? {
        let dir: URL?
        if let customDirectory {
            dir = customDirectory
        } else {
            dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("CADShaderCache", isDirectory: true)
        }
        guard let dir else { return nil }
        let key = "skcad-bin-v1|\(device.name)|\(pixelFormat.rawValue)|\(appCADMetalShaderSource)"
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hash).metalbin")
    }

    private static func openOrCreateBinaryArchive(
        device: MTLDevice,
        url: URL?
    ) -> (archive: MTLBinaryArchive?, loadedFromDisk: Bool) {
#if targetEnvironment(simulator)
        // The simulator can create an archive but MTLLoader aborts when serializing
        // it without a target GPU architecture. Use in-memory pipelines there.
        return (nil, false)
#else
        if let url, FileManager.default.fileExists(atPath: url.path) {
            let existingDesc = MTLBinaryArchiveDescriptor()
            existingDesc.url = url
            if let loaded = try? device.makeBinaryArchive(descriptor: existingDesc) {
                return (loaded, true)
            }
        }
        let freshDesc = MTLBinaryArchiveDescriptor()
        freshDesc.url = nil
        return (try? device.makeBinaryArchive(descriptor: freshDesc), false)
#endif
    }

    private static func persistBinaryArchive(_ archive: MTLBinaryArchive, to url: URL?) {
        guard let url else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempURL = dir.appendingPathComponent("\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try archive.serialize(to: tempURL)
            _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    private static func makePipelineDescriptor(
        library: MTLLibrary,
        vertexName: String,
        fragmentName: String,
        pixelFormat: MTLPixelFormat,
        binaryArchive: MTLBinaryArchive?
    ) -> MTLRenderPipelineDescriptor? {
        guard let vertexFunc = library.makeFunction(name: vertexName),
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
        if let binaryArchive {
            desc.binaryArchives = [binaryArchive]
        }
        return desc
    }

    /// Compiles and caches the Metal shader library and render pipelines off the main thread
    /// so opening a CAD view overlaps shader warm-up with document loading.
    static func prewarmAsync(pixelFormat: MTLPixelFormat = .bgra8Unorm) {
        guard let device = MTLCreateSystemDefaultDevice(),
              cachedPipelines(device: device, pixelFormat: pixelFormat) == nil else { return }
        _ = preparePipelines(device: device, pixelFormat: pixelFormat)
    }

    static func cachedPipelines(device: MTLDevice, pixelFormat: MTLPixelFormat) -> CADRenderPipelines? {
        cache.pipelines(for: .init(deviceID: ObjectIdentifier(device), pixelFormatRawValue: pixelFormat.rawValue))
    }

    static func preparePipelines(
        device: MTLDevice, pixelFormat: MTLPixelFormat
    ) -> Task<CADRenderPipelines?, Never> {
        let cacheKey = CADShaderCacheStorage.PipelineKey(
            deviceID: ObjectIdentifier(device),
            pixelFormatRawValue: pixelFormat.rawValue
        )
        let deviceBox = CADMetalDeviceBox(device)
        return cache.prepare(cacheKey) {
            try makePipelines(device: deviceBox.device, pixelFormat: pixelFormat)
        }
    }

    static func makeRenderPipeline(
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

private final class CADMetalDeviceBox: @unchecked Sendable {
    let device: MTLDevice
    init(_ device: MTLDevice) { self.device = device }
}
