import CoreGraphics
import Foundation
import Observation
import simd
import SwiftUI

struct CADDocumentDiagnostics: Codable, Equatable, Sendable {
    let missingXrefCount: Int
    let resolvedXrefCount: Int
    let compatibility: String
    let unsupportedEntityCount: Int
    let insunits: Int16

    static let empty = CADDocumentDiagnostics(
        missingXrefCount: 0,
        resolvedXrefCount: 0,
        unsupportedEntityCount: 0,
        insunits: 0
    )

    init(
        missingXrefCount: Int,
        resolvedXrefCount: Int = 0,
        unsupportedEntityCount: Int,
        compatibility: String = "",
        insunits: Int16
    ) {
        self.missingXrefCount = missingXrefCount
        self.resolvedXrefCount = resolvedXrefCount
        self.compatibility = compatibility
        self.unsupportedEntityCount = unsupportedEntityCount
        self.insunits = insunits
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        missingXrefCount = try c.decodeIfPresent(Int.self, forKey: .missingXrefCount) ?? 0
        resolvedXrefCount = try c.decodeIfPresent(Int.self, forKey: .resolvedXrefCount) ?? 0
        compatibility = try c.decodeIfPresent(String.self, forKey: .compatibility) ?? ""
        unsupportedEntityCount = try c.decodeIfPresent(Int.self, forKey: .unsupportedEntityCount) ?? 0
        insunits = try c.decodeIfPresent(Int16.self, forKey: .insunits) ?? 0
    }

    var hasWarnings: Bool {
        missingXrefCount > 0 || unsupportedEntityCount > 0
    }
}

struct CADLayoutSnapshot: Identifiable, Sendable {
    let id: Int
    let name: String
    let isModelSpace: Bool
    let originX: Double
    let originY: Double
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float
    let chunks: [CADTileChunkMeta]
    let lineData: Data
    let lineCount: Int
    let lineEntityData: Data
    let triData: Data
    let triCount: Int
    let texts: [CADTextItem]
    let entities: [CADEntityMeta]
    let blockInserts: [CADBlockInsertItem]
    let lineAllocation: CADRawAlignedAllocation?
    let triAllocation: CADRawAlignedAllocation?
    let hasWipeoutTriangles: Bool
    let precomputedTextSpatialGrid: CADTextSpatialGrid?

    static func detectWipeoutTriangles(in triData: Data) -> Bool {
        let triStride = 20
        let vCount = triData.count / triStride
        guard vCount > 0 else { return false }
        return triData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var idx = 0
            while idx < vCount {
                let flags = UInt16(littleEndian: base.loadUnaligned(fromByteOffset: idx * triStride + 18, as: UInt16.self))
                if (flags & 1) != 0 { return true }
                idx += 3
            }
            return false
        }
    }

    init(
        id: Int,
        name: String,
        isModelSpace: Bool,
        originX: Double,
        originY: Double,
        minX: Float,
        minY: Float,
        maxX: Float,
        maxY: Float,
        chunks: [CADTileChunkMeta],
        lineData: Data,
        lineCount: Int,
        lineEntityData: Data = Data(),
        triData: Data,
        triCount: Int,
        texts: [CADTextItem],
        entities: [CADEntityMeta] = [],
        blockInserts: [CADBlockInsertItem] = [],
        lineAllocation: CADRawAlignedAllocation? = nil,
        triAllocation: CADRawAlignedAllocation? = nil,
        hasWipeoutTriangles: Bool? = nil,
        precomputedTextSpatialGrid: CADTextSpatialGrid? = nil
    ) {
        self.id = id
        self.name = name
        self.isModelSpace = isModelSpace
        self.originX = originX
        self.originY = originY
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
        self.chunks = chunks
        self.lineData = lineData
        self.lineCount = lineCount
        self.lineEntityData = lineEntityData
        self.triData = triData
        self.triCount = triCount
        self.texts = texts
        self.entities = entities
        self.blockInserts = blockInserts
        self.lineAllocation = lineAllocation
        self.triAllocation = triAllocation
        self.hasWipeoutTriangles = hasWipeoutTriangles ?? Self.detectWipeoutTriangles(in: triData)
        self.precomputedTextSpatialGrid = precomputedTextSpatialGrid
    }

    func entityMeta(forLineAt lineIndex: Int) -> CADEntityMeta? {
        let byteOffset = lineIndex * MemoryLayout<UInt32>.stride
        guard byteOffset >= 0, byteOffset + 4 <= lineEntityData.count else { return nil }
        let rawIndex = lineEntityData.withUnsafeBytes { raw -> UInt32 in
            guard let base = raw.baseAddress else { return UInt32.max }
            return UInt32(littleEndian: base.loadUnaligned(fromByteOffset: byteOffset, as: UInt32.self))
        }
        guard rawIndex != UInt32.max else { return nil }
        let idx = Int(rawIndex)
        guard entities.indices.contains(idx) else { return nil }
        return entities[idx]
    }

    var boundsRect: CGRect {
        let width = max(Double(maxX - minX), 1.0)
        let height = max(Double(maxY - minY), 1.0)
        return CGRect(x: Double(minX), y: Double(minY), width: width, height: height)
    }

    var span: Double {
        hypot(boundsRect.width, boundsRect.height)
    }
}

struct CADDocumentSnapshot: Sendable {
    let formatVersion: String
    let layers: [CADLayerInfo]
    let layerBitCount: Int
    let layouts: [CADLayoutSnapshot]
    let diagnostics: CADDocumentDiagnostics

    init(
        formatVersion: String,
        layers: [CADLayerInfo],
        layouts: [CADLayoutSnapshot],
        diagnostics: CADDocumentDiagnostics = .empty
    ) {
        self.formatVersion = formatVersion
        self.layers = layers
        layerBitCount = layers.lazy.map { Int($0.id) + 1 }.max() ?? 0
        self.layouts = layouts
        self.diagnostics = diagnostics
    }
}

struct CADSearchMatch: Identifiable, Equatable, Sendable {
    let id: Int
    var layoutIndex: Int = 0
    let textIndex: Int
    let text: String
    let lineHeight: Double
    let worldCenter: SIMD2<Double>
    let focusRect: CGRect
}

enum CADDocumentLoadOutcome: Sendable {
    case loaded(CADDocumentSnapshot)
    case cancelled
    case previewImageOnly(Data, formatInfo: String, reason: String)
    case passwordRequired(previewData: Data?, formatInfo: String)
    case failed(String)
}

enum CADMarkupExportOutcome: Equatable, Sendable {
    case exported(writtenCount: Int, skippedCount: Int)
    case cancelled
    case failed(String)
}

@MainActor
@Observable
final class CADViewportObserver {
    var viewportState: CADViewportState = .identity
    var canvasSize: CGSize = .zero
    var rotationDegrees: Int = 0

    func update(viewport: CADViewportState, canvasSize newSize: CGSize) {
        if viewportState != viewport {
            viewportState = viewport
        }
        if canvasSize != newSize {
            canvasSize = newSize
        }
        let nextDegrees = abs(viewport.rotationRadians) > 0.02
            ? Int((viewport.rotationRadians * 180.0 / .pi).rounded())
            : 0
        if rotationDegrees != nextDegrees {
            rotationDegrees = nextDegrees
        }
    }
}

struct CADViewportState: Equatable, Sendable {
    var center: SIMD2<Double>
    var pointsPerWorldUnit: Double
    var rotationRadians: Double
    var isFitted: Bool

    init(
        center: SIMD2<Double>,
        pointsPerWorldUnit: Double,
        rotationRadians: Double = 0.0,
        isFitted: Bool
    ) {
        self.center = center
        self.pointsPerWorldUnit = pointsPerWorldUnit
        self.rotationRadians = rotationRadians
        self.isFitted = isFitted
    }

    static let identity = CADViewportState(center: .zero, pointsPerWorldUnit: 1.0, rotationRadians: 0.0, isFitted: true)

    static func fitted(bounds: CGRect, viewSize: CGSize) -> CADViewportState {
        let vw = max(Double(viewSize.width), 1.0)
        let vh = max(Double(viewSize.height), 1.0)
        let bw = max(Double(bounds.width), 1e-4)
        let bh = max(Double(bounds.height), 1e-4)
        let paddedW = vw * 0.90
        let paddedH = vh * 0.90
        let scale = max(min(paddedW / bw, paddedH / bh), 1e-6)
        let center = SIMD2<Double>(Double(bounds.midX), Double(bounds.midY))
        return CADViewportState(center: center, pointsPerWorldUnit: scale, rotationRadians: 0.0, isFitted: true)
    }

    func worldPoint(fromViewPoint point: CGPoint, viewSize: CGSize) -> SIMD2<Double> {
        let scale = max(pointsPerWorldUnit, 1e-9)
        let u = (Double(point.x) - Double(viewSize.width) * 0.5) / scale
        let v = (Double(viewSize.height) * 0.5 - Double(point.y)) / scale
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        return SIMD2<Double>(
            center.x + (c * u - s * v),
            center.y + (s * u + c * v)
        )
    }

    func viewPoint(fromWorldPoint world: SIMD2<Double>, viewSize: CGSize) -> CGPoint {
        let dx = world.x - center.x
        let dy = world.y - center.y
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        let uRight = pointsPerWorldUnit * (c * dx + s * dy)
        let vUp = pointsPerWorldUnit * (-s * dx + c * dy)
        return CGPoint(
            x: Double(viewSize.width) * 0.5 + uRight,
            y: Double(viewSize.height) * 0.5 - vUp
        )
    }

    func visibleWorldBounds(viewSize: CGSize) -> CGRect {
        let corners = [
            worldPoint(fromViewPoint: CGPoint(x: 0, y: 0), viewSize: viewSize),
            worldPoint(fromViewPoint: CGPoint(x: viewSize.width, y: 0), viewSize: viewSize),
            worldPoint(fromViewPoint: CGPoint(x: viewSize.width, y: viewSize.height), viewSize: viewSize),
            worldPoint(fromViewPoint: CGPoint(x: 0, y: viewSize.height), viewSize: viewSize)
        ]
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for corner in corners {
            minX = min(minX, corner.x)
            minY = min(minY, corner.y)
            maxX = max(maxX, corner.x)
            maxY = max(maxY, corner.y)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1e-6), height: max(maxY - minY, 1e-6))
    }

    mutating func panBy(viewDelta: CGSize) {
        let scale = max(pointsPerWorldUnit, 1e-9)
        let u = -Double(viewDelta.width) / scale
        let v = Double(viewDelta.height) / scale
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        center.x += c * u - s * v
        center.y += s * u + c * v
        isFitted = false
    }

    mutating func zoomBy(
        factor: Double,
        anchorViewPoint: CGPoint,
        viewSize: CGSize,
        minScale: Double,
        maxScale: Double
    ) {
        guard factor.isFinite, factor > 0 else { return }
        let anchorWorld = worldPoint(fromViewPoint: anchorViewPoint, viewSize: viewSize)
        let nextScale = min(max(pointsPerWorldUnit * factor, minScale), maxScale)
        pointsPerWorldUnit = nextScale
        recenter(anchorWorld: anchorWorld, atViewPoint: anchorViewPoint, viewSize: viewSize)
        isFitted = false
    }

    mutating func rotateBy(
        deltaRadians: Double,
        anchorViewPoint: CGPoint,
        viewSize: CGSize
    ) {
        guard deltaRadians.isFinite else { return }
        let anchorWorld = worldPoint(fromViewPoint: anchorViewPoint, viewSize: viewSize)
        rotationRadians = Self.normalizedAngle(rotationRadians + deltaRadians)
        recenter(anchorWorld: anchorWorld, atViewPoint: anchorViewPoint, viewSize: viewSize)
        isFitted = false
    }

    private mutating func recenter(
        anchorWorld: SIMD2<Double>,
        atViewPoint anchorViewPoint: CGPoint,
        viewSize: CGSize
    ) {
        let scale = max(pointsPerWorldUnit, 1e-9)
        let u = (Double(anchorViewPoint.x) - Double(viewSize.width) * 0.5) / scale
        let v = (Double(viewSize.height) * 0.5 - Double(anchorViewPoint.y)) / scale
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        center.x = anchorWorld.x - (c * u - s * v)
        center.y = anchorWorld.y - (s * u + c * v)
    }

    static func normalizedAngle(_ radians: Double) -> Double {
        var r = radians.truncatingRemainder(dividingBy: .pi * 2.0)
        if r > .pi { r -= .pi * 2.0 }
        if r <= -.pi { r += .pi * 2.0 }
        return r
    }

    func worldToClipMatrix(viewSize: CGSize) -> simd_float4x4 {
        let halfW = max(Double(viewSize.width) * 0.5, 0.5)
        let halfH = max(Double(viewSize.height) * 0.5, 0.5)
        let sx = pointsPerWorldUnit / halfW
        let sy = pointsPerWorldUnit / halfH
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        let tx = Float(sx * -(c * center.x + s * center.y))
        let ty = Float(sy * -(-s * center.x + c * center.y))
        return simd_float4x4(
            SIMD4<Float>(Float(sx * c), Float(sy * -s), 0, 0),
            SIMD4<Float>(Float(sx * s), Float(sy * c), 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(tx, ty, 0, 1)
        )
    }

    func cameraRelativeClipMatrix(viewSize: CGSize) -> simd_float4x4 {
        let halfW = max(Double(viewSize.width) * 0.5, 0.5)
        let halfH = max(Double(viewSize.height) * 0.5, 0.5)
        let sx = pointsPerWorldUnit / halfW
        let sy = pointsPerWorldUnit / halfH
        let c = cos(rotationRadians)
        let s = sin(rotationRadians)
        return simd_float4x4(
            SIMD4<Float>(Float(sx * c), Float(sy * -s), 0, 0),
            SIMD4<Float>(Float(sx * s), Float(sy * c), 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(0, 0, 0, 1)
        )
    }
}
