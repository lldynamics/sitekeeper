import CoreGraphics
import Darwin
import Foundation
import Observation
import simd
import SwiftUI

/// Immutable page-aligned allocation shared between Swift `Data` and Metal `MTLBuffer(bytesNoCopy:)`.
final class CADRawAlignedAllocation: @unchecked Sendable {
    static let pageSize = max(Int(getpagesize()), 4096)

    let ptr: UnsafeMutableRawPointer
    let byteCount: Int
    let alignedLength: Int

    private init(ptr: UnsafeMutableRawPointer, byteCount: Int, alignedLength: Int) {
        self.ptr = ptr
        self.byteCount = byteCount
        self.alignedLength = alignedLength
    }

    deinit {
        munmap(ptr, alignedLength)
    }

    static func copy(from source: UnsafeRawPointer, byteCount: Int, minimumBytes: Int = 4096) -> (Data, CADRawAlignedAllocation?) {
        guard byteCount > 0 else { return (Data(), nil) }
        guard byteCount >= minimumBytes else {
            return (Data(bytes: source, count: byteCount), nil)
        }
        let pageSize = Self.pageSize
        let remainder = byteCount % pageSize
        let pad = remainder == 0 ? 0 : (pageSize - remainder)
        guard byteCount <= Int.max - pad else {
            return (Data(bytes: source, count: byteCount), nil)
        }
        let alignedLength = byteCount + pad
        // Use anonymous mmap pages so both iOS devices and Simulator XPC shared memory accept bytesNoCopy.
        guard let ptr = mmap(nil, alignedLength, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
              ptr != MAP_FAILED
        else {
            return (Data(bytes: source, count: byteCount), nil)
        }
        memcpy(ptr, source, byteCount)
        let allocation = CADRawAlignedAllocation(ptr: ptr, byteCount: byteCount, alignedLength: alignedLength)
        let data = Data(bytesNoCopy: ptr, count: byteCount, deallocator: .custom { _, _ in
            _ = allocation
        })
        return (data, allocation)
    }

    static func copy(
        from data: Data,
        range: Range<Int>,
        minimumBytes: Int = 4096
    ) -> (Data, CADRawAlignedAllocation?) {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= data.count else {
            return (Data(), nil)
        }
        return data[range].withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return (Data(), nil) }
            return copy(from: base, byteCount: raw.count, minimumBytes: minimumBytes)
        }
    }
}

enum CADLineLayout {
    static let stride = 40 // Matches SkCadLineInstance and CADLineInstanceGPU
}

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
    let worldBounds: CGRect

    enum CodingKeys: String, CodingKey {
        case id, posX, posY, height, rotationRad, widthFactor, text
        case colorDarkRGBA, colorLightRGBA, layerIndex, hAlign, vAlign
    }

    init(
        id: Int,
        posX: Float,
        posY: Float,
        height: Float,
        rotationRad: Float,
        widthFactor: Float,
        text: String,
        colorDarkRGBA: UInt32,
        colorLightRGBA: UInt32,
        layerIndex: UInt16,
        hAlign: UInt8,
        vAlign: UInt8
    ) {
        self.id = id
        self.posX = posX
        self.posY = posY
        self.height = height
        self.rotationRad = rotationRad
        self.widthFactor = widthFactor
        self.text = text
        self.colorDarkRGBA = colorDarkRGBA
        self.colorLightRGBA = colorLightRGBA
        self.layerIndex = layerIndex
        self.hAlign = hAlign
        self.vAlign = vAlign
        self.worldBounds = Self.computeWorldBounds(
            posX: posX,
            posY: posY,
            height: height,
            rotationRad: rotationRad,
            widthFactor: widthFactor,
            text: text,
            hAlign: hAlign,
            vAlign: vAlign
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(Int.self, forKey: .id),
            posX: try c.decode(Float.self, forKey: .posX),
            posY: try c.decode(Float.self, forKey: .posY),
            height: try c.decode(Float.self, forKey: .height),
            rotationRad: try c.decode(Float.self, forKey: .rotationRad),
            widthFactor: try c.decode(Float.self, forKey: .widthFactor),
            text: try c.decode(String.self, forKey: .text),
            colorDarkRGBA: try c.decode(UInt32.self, forKey: .colorDarkRGBA),
            colorLightRGBA: try c.decode(UInt32.self, forKey: .colorLightRGBA),
            layerIndex: try c.decode(UInt16.self, forKey: .layerIndex),
            hAlign: try c.decode(UInt8.self, forKey: .hAlign),
            vAlign: try c.decode(UInt8.self, forKey: .vAlign)
        )
    }

    var worldPoint: SIMD2<Double> {
        SIMD2<Double>(Double(posX), Double(posY))
    }

    func approximateWorldBounds() -> CGRect {
        worldBounds
    }

    private static func computeWorldBounds(
        posX: Float,
        posY: Float,
        height: Float,
        rotationRad: Float,
        widthFactor: Float,
        text: String,
        hAlign: UInt8,
        vAlign: UInt8
    ) -> CGRect {
        let lineCount: Int
        let maxLineChars: Int
        if text.contains("\n") {
            var count = 0
            var longest = 0
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                count += 1
                longest = max(longest, line.count)
            }
            lineCount = max(1, count)
            maxLineChars = max(1, longest)
        } else {
            lineCount = 1
            maxLineChars = max(1, text.count)
        }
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
        let c = cos(Double(rotationRad))
        let s = sin(Double(rotationRad))
        let px = Double(posX)
        let py = Double(posY)
        let corners = [(x0, y0), (x0 + w, y0), (x0 + w, y0 + h), (x0, y0 + h)]
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for (lx, ly) in corners {
            let wx = px + (lx * c - ly * s)
            let wy = py + (lx * s + ly * c)
            minX = min(minX, wx)
            minY = min(minY, wy)
            maxX = max(maxX, wx)
            maxY = max(maxY, wy)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 0.1), height: max(maxY - minY, 0.1))
    }
}
