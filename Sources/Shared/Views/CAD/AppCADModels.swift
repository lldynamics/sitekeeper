import CoreGraphics
import Foundation
import simd
import SwiftUI

struct CADLayerInfo: Identifiable, Hashable, Codable, Sendable {
    let id: UInt16
    let name: String
    let colorDarkRGBA: UInt32
    let colorLightRGBA: UInt32
    let defaultVisible: Bool

    func displayColor(isDarkBackground: Bool) -> Color {
        let packed = isDarkBackground ? colorDarkRGBA : colorLightRGBA
        let red = Double(packed & 0xFF) / 255.0
        let green = Double((packed >> 8) & 0xFF) / 255.0
        let blue = Double((packed >> 16) & 0xFF) / 255.0
        return Color(red: red, green: green, blue: blue)
    }
}

struct CADTileChunkMeta: Codable, Sendable {
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float
    let lineOffset: UInt32
    let lineCountLOD0: UInt32
    let lineCountLOD1: UInt32
    let lineCountLOD2: UInt32
    let triOffset: UInt32
    let triCount: UInt32
}

struct CADTextItem: Identifiable, Codable, Sendable {
    let id: Int
    let posX: Float
    let posY: Float
    let height: Float
    let rotationRad: Float
    let widthFactor: Float
    let text: String
    let colorDarkRGBA: UInt32
    let colorLightRGBA: UInt32
    let layerIndex: UInt16
    let hAlign: UInt8
    let vAlign: UInt8

    var worldPoint: SIMD2<Double> {
        SIMD2<Double>(Double(posX), Double(posY))
    }

    func approximateWorldBounds() -> CGRect {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let lineCount = max(1, lines.count)
        let maxLineChars = max(1, lines.map(\.count).max() ?? text.count)
        let h = max(Double(height), 0.1) * Double(lineCount) * 1.15
        let w = max(Double(height) * Double(widthFactor) * Double(maxLineChars) * 0.72, h)
        let x0: Double
        switch hAlign {
        case 1: x0 = -w * 0.5
        case 2: x0 = -w
        default: x0 = 0
        }
        let y0: Double
        switch vAlign {
        case 1: y0 = -h * 0.5
        case 2: y0 = -h
        default: y0 = 0
        }
        let corners = [(x0, y0), (x0 + w, y0), (x0 + w, y0 + h), (x0, y0 + h)]
        let c = cos(Double(rotationRad))
        let s = sin(Double(rotationRad))
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for (lx, ly) in corners {
            let wx = Double(posX) + (lx * c - ly * s)
            let wy = Double(posY) + (lx * s + ly * c)
            minX = min(minX, wx)
            minY = min(minY, wy)
            maxX = max(maxX, wx)
            maxY = max(maxY, wy)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 0.1), height: max(maxY - minY, 0.1))
    }
}

struct CADDocumentDiagnostics: Codable, Equatable, Sendable {
    let missingXrefCount: Int
    let unsupportedEntityCount: Int
    let insunits: Int16

    static let empty = CADDocumentDiagnostics(missingXrefCount: 0, unsupportedEntityCount: 0, insunits: 0)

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
    let triData: Data
    let triCount: Int
    let texts: [CADTextItem]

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
        self.layouts = layouts
        self.diagnostics = diagnostics
    }
}

struct CADSearchMatch: Identifiable, Equatable, Sendable {
    let id: Int
    let textIndex: Int
    let text: String
    let worldCenter: SIMD2<Double>
    let focusRect: CGRect
}

enum CADDocumentLoadOutcome: Sendable {
    case loaded(CADDocumentSnapshot)
    case cancelled
    case previewImageOnly(Data, formatInfo: String, reason: String)
    case passwordRequired(previewData: Data?, formatInfo: String)
    case invalidPassword(previewData: Data?, formatInfo: String)
    case failed(String)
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
