import CoreGraphics
import CoreText
import Foundation
import Metal

struct CADGlyphKey: Hashable {
    let fontID: Int
    let glyph: CGGlyph
}

struct CADPackedGlyphSlot {
    let pageIndex: UInt16
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let offsetX: Float
    let offsetY: Float
}

struct CADPendingTextQuad {
    let anchorX: Float
    let anchorY: Float
    let dirX: Float
    let dirY: Float
    let widthWorld: Float
    let heightWorld: Float
    let slot: CADPackedGlyphSlot
    let colorDark: UInt32
    let colorLight: UInt32
    let layerIndex: UInt16
}

struct CADGlyphAtlasPacker {
    let size: Int
    let maxPages: Int
    let padding: Int
    let slotGap: Int
    let defaultFont: CTFont
    let defaultAttributes: [NSAttributedString.Key: Any]
    var fontTable: [CTFont]
    var fontPostScriptNames: [String]
    var fontSizeTenths: [Int]
    var pages: [CADAtlasPageBuffer] = []
    var cache: [CADGlyphKey: CADPackedGlyphSlot?] = [:]
    var scratch = CADSDFScratchBuffers()
    var isFull = false
    var lastSlotOverflowed = false

    init(size: Int, maxPages: Int, padding: Int, slotGap: Int = 2, defaultFont: CTFont) {
        self.size = size
        self.maxPages = maxPages
        self.padding = padding
        self.slotGap = slotGap
        self.defaultFont = defaultFont
        self.defaultAttributes = [NSAttributedString.Key(kCTFontAttributeName as String): defaultFont]
        self.fontTable = [defaultFont]
        self.fontPostScriptNames = [CTFontCopyPostScriptName(defaultFont) as String]
        self.fontSizeTenths = [Int((CTFontGetSize(defaultFont) * 10.0).rounded())]
        if let page = CADAtlasPageBuffer(size: size) { pages.append(page) } else { isFull = true }
    }

    func makeCTLine(for string: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: defaultAttributes))
    }

    func resolveRunFont(_ run: CTRun) -> CTFont {
        let attrs = CTRunGetAttributes(run)
        let key = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        if let raw = CFDictionaryGetValue(attrs, key) {
            return Unmanaged<CTFont>.fromOpaque(raw).takeUnretainedValue()
        }
        return defaultFont
    }

    private mutating func fontID(for font: CTFont) -> Int {
        for (idx, existing) in fontTable.enumerated() where CFEqual(existing, font) {
            return idx
        }
        fontTable.append(font)
        fontPostScriptNames.append(CTFontCopyPostScriptName(font) as String)
        fontSizeTenths.append(Int((CTFontGetSize(font) * 10.0).rounded()))
        return fontTable.count - 1
    }

    mutating func slot(for glyph: CGGlyph, font: CTFont) -> CADPackedGlyphSlot? {
        lastSlotOverflowed = false
        let fid = fontID(for: font)
        let key = CADGlyphKey(fontID: fid, glyph: glyph)
        if let cached = cache[key] {
            return cached
        }

        let sharedKey = CADCachedGlyphSDFKey(
            fontName: fontPostScriptNames[fid],
            fontSizeTenths: fontSizeTenths[fid],
            glyph: glyph,
            padding: padding,
            spreadTenths: Int((AppCADTextAtlasBuilder.sdfSpreadPx * 10.0).rounded())
        )
        guard let resolvedSDF = glyphSDF(glyph, font: font, key: key, sharedKey: sharedKey) else { return nil }

        if isFull {
            lastSlotOverflowed = true
            return nil
        }
        guard resolvedSDF.width + padding * 2 <= size, resolvedSDF.height + padding * 2 <= size else {
            cache[key] = .some(nil)
            return nil
        }

        guard let (pageIdx, x, y) = allocateRect(width: resolvedSDF.width, height: resolvedSDF.height) else {
            if resolvedSDF.width <= 128, resolvedSDF.height <= 128 {
                isFull = true
            }
            lastSlotOverflowed = true
            return nil
        }

        pages[pageIdx].blitSDF(
            resolvedSDF.pixels,
            x: x,
            yFromTop: y,
            width: resolvedSDF.width,
            height: resolvedSDF.height
        )
        let packed = CADPackedGlyphSlot(
            pageIndex: UInt16(pageIdx),
            x: x,
            y: y,
            width: resolvedSDF.width,
            height: resolvedSDF.height,
            offsetX: resolvedSDF.offsetX,
            offsetY: resolvedSDF.offsetY
        )
        cache[key] = .some(packed)
        return packed
    }

    private mutating func glyphSDF(
        _ glyph: CGGlyph, font: CTFont, key: CADGlyphKey, sharedKey: CADCachedGlyphSDFKey
    ) -> CADCachedGlyphSDF? {
        if let shared = CADGlyphSDFCache.shared.value(for: sharedKey) { return shared }
        var g = glyph
        var bbox = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .default, &g, &bbox, 1)
        guard bbox.origin.x.isFinite, bbox.origin.y.isFinite,
              bbox.width.isFinite, bbox.height.isFinite,
              bbox.width > 0.01, bbox.height > 0.01
        else {
            cache[key] = .some(nil)
            return nil
        }

        if isFull {
            lastSlotOverflowed = true
            return nil
        }

        let boxW = max(Int(ceil(bbox.width)) + padding * 2, 6)
        let boxH = max(Int(ceil(bbox.height)) + padding * 2, 6)
        guard boxW + padding * 2 <= size, boxH + padding * 2 <= size else {
            cache[key] = .some(nil)
            return nil
        }

        guard let computed = AppCADTextAtlasBuilder.rasterizeGlyphSDF(
            glyph: g,
            font: font,
            bboxOrigin: bbox.origin,
            boxWidth: boxW,
            boxHeight: boxH,
            padding: padding,
            scratch: &scratch
        ) else {
            cache[key] = .some(nil)
            return nil
        }
        CADGlyphSDFCache.shared.store(computed, for: sharedKey)
        return computed
    }

    private mutating func allocateRect(width: Int, height: Int) -> (Int, Int, Int)? {
        for pageIdx in pages.indices {
            if let pos = pages[pageIdx].place(width: width, height: height, padding: slotGap) {
                return (pageIdx, pos.0, pos.1)
            }
        }
        guard pages.count < maxPages, let page = CADAtlasPageBuffer(size: size) else { return nil }
        pages.append(page)
        let pageIdx = pages.count - 1
        guard let pos = pages[pageIdx].place(width: width, height: height, padding: slotGap) else {
            return nil
        }
        return (pageIdx, pos.0, pos.1)
    }

    func makeTextures(device: MTLDevice, commandQueue: MTLCommandQueue?) async -> ([MTLTexture], [Int])? {
        var built: [MTLTexture] = []
        var heights: [Int] = []
        built.reserveCapacity(pages.count)
        heights.reserveCapacity(pages.count)
        let useMipmaps = commandQueue != nil
        for page in pages where page.hasContent {
            let texHeight = page.alignedUsedHeight(padding: padding)
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r8Unorm,
                width: size,
                height: texHeight,
                mipmapped: useMipmaps
            )
            desc.usage = .shaderRead
            desc.storageMode = .shared
            guard !Task.isCancelled, let texture = device.makeTexture(descriptor: desc) else {
                return nil
            }
            page.withPixelBuffer { ptr in
                texture.replace(
                    region: MTLRegionMake2D(0, 0, size, texHeight),
                    mipmapLevel: 0,
                    withBytes: ptr,
                    bytesPerRow: size
                )
            }
            built.append(texture)
            heights.append(texHeight)
        }
        if let commandQueue, !built.isEmpty {
            guard let cmd = commandQueue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else { return nil }
            for texture in built where texture.mipmapLevelCount > 1 {
                blit.generateMipmaps(for: texture)
            }
            blit.endEncoding()
            let completed = await withCheckedContinuation { continuation in
                cmd.addCompletedHandler { result in
                    continuation.resume(returning: result.status == .completed)
                }
                cmd.commit()
            }
            guard completed, !Task.isCancelled else { return nil }
        }
        return (built, heights)
    }
}

final class CADAtlasPageBuffer {
    let size: Int
    private let pixelPtr: UnsafeMutablePointer<UInt8>
    private let pixelCount: Int
    var cursorX: Int = 2
    var cursorY: Int = 2
    var rowHeight: Int = 0
    var maxUsedY: Int = 0
    var hasContent = false

    init?(size: Int) {
        guard size > 0, size <= Int.max / size else { return nil }
        self.size = size
        self.pixelCount = size * size
        guard let raw = calloc(pixelCount, 1) else {
            return nil
        }
        self.pixelPtr = raw.assumingMemoryBound(to: UInt8.self)
    }

    deinit {
        free(pixelPtr)
    }

    func place(width: Int, height: Int, padding: Int) -> (Int, Int)? {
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
        maxUsedY = max(maxUsedY, cursorY + height)
        hasContent = true
        return pos
    }

    func alignedUsedHeight(padding: Int) -> Int {
        let raw = max(maxUsedY + padding, 64)
        let rounded = ((raw + 63) / 64) * 64
        return min(rounded, size)
    }

    func blitSDF(
        _ sdf: [UInt8],
        x: Int,
        yFromTop: Int,
        width w: Int,
        height h: Int
    ) {
        guard x >= 0, yFromTop >= 0, w > 0, h > 0,
              x + w <= size, yFromTop + h <= size,
              sdf.count >= w * h
        else { return }
        sdf.withUnsafeBufferPointer { src in
            guard let srcBase = src.baseAddress else { return }
            for row in 0..<h {
                memcpy(
                    pixelPtr.advanced(by: (yFromTop + row) * size + x),
                    srcBase.advanced(by: row * w),
                    w
                )
            }
        }
    }

    func withPixelBuffer(_ body: (UnsafeRawPointer) -> Void) {
        body(UnsafeRawPointer(pixelPtr))
    }
}
