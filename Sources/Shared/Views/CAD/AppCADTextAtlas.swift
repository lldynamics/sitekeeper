import CoreGraphics
import CoreText
import Foundation
import Metal

struct CADTextQuadInstanceGPU {
    var anchorX: Float
    var anchorY: Float
    var dirX: Float
    var dirY: Float
    var widthWorld: Float
    var heightWorld: Float
    var u0: Float
    var v0: Float
    var u1: Float
    var v1: Float
    var colorDark: UInt32
    var colorLight: UInt32
    var layerIndex: UInt16
    var pageIndex: UInt16
}

final class CADTextAtlasResources: @unchecked Sendable {
    let textures: [MTLTexture]
    let quadBuffer: MTLBuffer?
    let quadCount: Int
    let rasterFontSizePx: CGFloat
    let didOverflow: Bool

    init(
        textures: [MTLTexture],
        quadBuffer: MTLBuffer?,
        quadCount: Int,
        rasterFontSizePx: CGFloat = 48.0,
        didOverflow: Bool = false
    ) {
        self.textures = textures
        self.quadBuffer = quadBuffer
        self.quadCount = quadCount
        self.rasterFontSizePx = rasterFontSizePx
        self.didOverflow = didOverflow
    }
}

enum AppCADTextAtlasBuilder {
    private static let atlasSize = 2048
    private static let maxPages = 4
    static let defaultFontSizePx: CGFloat = 48.0
    static let highResFontSizePx: CGFloat = 96.0
    private static let paddingPx = 4
    private static let maxQuadCount = 8000

    static func build(
        device: MTLDevice,
        texts: [CADTextItem],
        fontSizePx: CGFloat = defaultFontSizePx,
        visibleWorldFilter: CGRect? = nil
    ) -> CADTextAtlasResources {
        let filteredTexts: [CADTextItem]
        if let filter = visibleWorldFilter {
            filteredTexts = texts.filter { $0.approximateWorldBounds().intersects(filter) }
        } else {
            filteredTexts = texts
        }
        guard !filteredTexts.isEmpty else {
            return CADTextAtlasResources(textures: [], quadBuffer: nil, quadCount: 0, rasterFontSizePx: fontSizePx)
        }
        assert(MemoryLayout<CADTextQuadInstanceGPU>.stride == 52)

        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, fontSizePx, nil)
        var packer = AtlasPacker(
            size: atlasSize,
            maxPages: maxPages,
            padding: paddingPx,
            font: font
        )

        var quads: [CADTextQuadInstanceGPU] = []
        quads.reserveCapacity(min(filteredTexts.count, maxQuadCount))
        var didOverflow = false

        for item in filteredTexts {
            if quads.count >= maxQuadCount {
                didOverflow = true
                break
            }
            if appendQuads(for: item, packer: &packer, quads: &quads) {
                didOverflow = true
            }
        }

        let textures = packer.makeTextures(device: device)
        let buffer: MTLBuffer? = quads.isEmpty ? nil : quads.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        return CADTextAtlasResources(
            textures: textures,
            quadBuffer: buffer,
            quadCount: quads.count,
            rasterFontSizePx: fontSizePx,
            didOverflow: didOverflow
        )
    }

    @discardableResult
    private static func appendQuads(
        for item: CADTextItem,
        packer: inout AtlasPacker,
        quads: inout [CADTextQuadInstanceGPU]
    ) -> Bool {
        let lines = item.text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty, item.height.isFinite, item.height > 0 else { return false }

        let cosR = cos(item.rotationRad)
        let sinR = sin(item.rotationRad)
        let dir = SIMD2<Float>(cosR, sinR)
        let up = SIMD2<Float>(-sinR, cosR)
        let lineHeight = item.height
        let lineStep = lineHeight * 1.25
        let totalHeight = lineHeight + Float(max(lines.count - 1, 0)) * lineStep

        let vStartOffset: Float
        switch item.vAlign {
        case 1: vStartOffset = totalHeight * 0.5 - lineHeight
        case 2: vStartOffset = -lineHeight
        default: vStartOffset = Float(max(lines.count - 1, 0)) * lineStep
        }

        var overflowed = false
        for (lineIdx, line) in lines.enumerated() {
            if quads.count >= maxQuadCount {
                overflowed = true
                break
            }
            guard let slot = packer.slot(for: line) else {
                overflowed = true
                continue
            }
            let widthWorld = lineHeight * slot.aspectRatio * item.widthFactor
            let hOffset: Float
            switch item.hAlign {
            case 1: hOffset = -widthWorld * 0.5
            case 2: hOffset = -widthWorld
            default: hOffset = 0
            }
            let vOffset = vStartOffset - Float(lineIdx) * lineStep
            let anchor = SIMD2<Float>(item.posX, item.posY) + dir * hOffset + up * vOffset
            quads.append(CADTextQuadInstanceGPU(
                anchorX: anchor.x,
                anchorY: anchor.y,
                dirX: dir.x,
                dirY: dir.y,
                widthWorld: widthWorld,
                heightWorld: lineHeight,
                u0: slot.u0,
                v0: slot.v0,
                u1: slot.u1,
                v1: slot.v1,
                colorDark: item.colorDarkRGBA,
                colorLight: item.colorLightRGBA,
                layerIndex: item.layerIndex,
                pageIndex: slot.pageIndex
            ))
        }
        return overflowed
    }
}

private struct PackedSlot {
    let pageIndex: UInt16
    let u0: Float
    let v0: Float
    let u1: Float
    let v1: Float
    let aspectRatio: Float
}

private struct AtlasPacker {
    let size: Int
    let maxPages: Int
    let padding: Int
    let font: CTFont
    var pages: [PageBuffer] = []
    var cache: [String: PackedSlot] = [:]
    var isFull = false

    init(size: Int, maxPages: Int, padding: Int, font: CTFont) {
        self.size = size
        self.maxPages = maxPages
        self.padding = padding
        self.font = font
        pages.append(PageBuffer(size: size))
    }

    mutating func slot(for string: String) -> PackedSlot? {
        if let existing = cache[string] {
            return existing
        }
        if isFull { return nil }

        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let attrStr = NSAttributedString(string: string, attributes: attrs)
        let ctLine = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)
        let boxW = max(Int(ceil(lineWidth)) + 4, 8)
        let boxH = max(Int(ceil(ascent + descent)) + 4, 8)
        guard boxW + padding * 2 <= size, boxH + padding * 2 <= size else { return nil }

        let placement = allocateRect(width: boxW, height: boxH)
        guard let (pageIdx, x, y) = placement else {
            if boxW <= 64, boxH <= 64 {
                isFull = true
            }
            return nil
        }

        pages[pageIdx].drawLine(
            ctLine,
            x: x,
            yFromTop: y,
            boxHeight: boxH,
            descent: descent
        )
        let inv = 1.0 / Float(size)
        let packed = PackedSlot(
            pageIndex: UInt16(pageIdx),
            u0: Float(x) * inv,
            v0: Float(y) * inv,
            u1: Float(x + boxW) * inv,
            v1: Float(y + boxH) * inv,
            aspectRatio: Float(boxW) / Float(max(boxH, 1))
        )
        cache[string] = packed
        return packed
    }

    private mutating func allocateRect(width: Int, height: Int) -> (Int, Int, Int)? {
        for pageIdx in pages.indices {
            if let pos = pages[pageIdx].place(width: width, height: height, padding: padding) {
                return (pageIdx, pos.0, pos.1)
            }
        }
        guard pages.count < maxPages else { return nil }
        pages.append(PageBuffer(size: size))
        let pageIdx = pages.count - 1
        guard let pos = pages[pageIdx].place(width: width, height: height, padding: padding) else {
            return nil
        }
        return (pageIdx, pos.0, pos.1)
    }

    func makeTextures(device: MTLDevice) -> [MTLTexture] {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: size,
            height: size,
            mipmapped: false
        )
        desc.usage = .shaderRead
        desc.storageMode = .shared
        return pages.compactMap { page in
            guard page.hasContent, let texture = device.makeTexture(descriptor: desc) else { return nil }
            page.pixels.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                texture.replace(
                    region: MTLRegionMake2D(0, 0, size, size),
                    mipmapLevel: 0,
                    withBytes: ptr,
                    bytesPerRow: size
                )
            }
            return texture
        }
    }
}

private struct PageBuffer {
    let size: Int
    var pixels: [UInt8]
    var cursorX: Int = 2
    var cursorY: Int = 2
    var rowHeight: Int = 0
    var hasContent = false

    init(size: Int) {
        self.size = size
        self.pixels = [UInt8](repeating: 0, count: size * size)
    }

    mutating func place(width: Int, height: Int, padding: Int) -> (Int, Int)? {
        if cursorX + width + padding > size {
            cursorX = padding
            cursorY += rowHeight + padding
            rowHeight = 0
        }
        if cursorY + height + padding > size {
            return nil
        }
        let pos = (cursorX, cursorY)
        cursorX += width + padding
        rowHeight = max(rowHeight, height)
        hasContent = true
        return pos
    }

    mutating func drawLine(
        _ ctLine: CTLine,
        x: Int,
        yFromTop: Int,
        boxHeight: Int,
        descent: CGFloat
    ) {
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGImageAlphaInfo.none.rawValue
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: size,
                      height: size,
                      bitsPerComponent: 8,
                      bytesPerRow: size,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else { return }
            ctx.setFillColor(gray: 1.0, alpha: 1.0)
            ctx.textMatrix = .identity
            let baselineY = CGFloat(size - (yFromTop + boxHeight)) + descent + 2.0
            ctx.textPosition = CGPoint(x: CGFloat(x) + 2.0, y: baselineY)
            CTLineDraw(ctLine, ctx)
        }
    }
}
