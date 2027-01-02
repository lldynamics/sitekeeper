import CoreGraphics
import CoreText
import Foundation
import Metal
#if canImport(UIKit)
import UIKit
#endif

enum AppCADTextAtlasBuilder {
    private static let atlasSize = 2048
    private static let maxPages = ProcessInfo.processInfo.physicalMemory < 4_000_000_000 ? 2 : 4
    static let defaultFontSizePx: CGFloat = 48.0
    static let highResFontSizePx: CGFloat = 48.0
    static let sdfSpreadPx: Float = 5.0
    private static let glyphPadPx = 5
    private static let slotGapPx = 2
    private static let maxQuadCount = ProcessInfo.processInfo.physicalMemory < 4_000_000_000 ? 32_000 : 64_000

    private static func visibleTexts(
        _ texts: [CADTextItem], candidateIndices: [Int]?, visibleWorldFilter: CGRect?
    ) -> [CADTextItem] {
        let filteredTexts: [CADTextItem]
        if let candidateIndices {
            if let filter = visibleWorldFilter {
                filteredTexts = candidateIndices.compactMap { idx in
                    guard texts.indices.contains(idx) else { return nil }
                    let item = texts[idx]
                    return item.worldBounds.intersects(filter) ? item : nil
                }
            } else {
                filteredTexts = candidateIndices.compactMap { texts.indices.contains($0) ? texts[$0] : nil }
            }
        } else if let filter = visibleWorldFilter {
            filteredTexts = texts.filter { $0.worldBounds.intersects(filter) }
        } else {
            filteredTexts = texts
        }
        return filteredTexts
    }

    private static func gatherQuads(
        _ filteredTexts: [CADTextItem], packer: inout CADGlyphAtlasPacker
    ) -> ([CADPendingTextQuad], Bool)? {
        var pendingQuads: [CADPendingTextQuad] = []
        pendingQuads.reserveCapacity(min(filteredTexts.count * 6, maxQuadCount))
        var didOverflow = false

        for (index, item) in filteredTexts.enumerated() {
            if index.isMultiple(of: 32), Task.isCancelled {
                return nil
            }
            if pendingQuads.count >= maxQuadCount {
                didOverflow = true
                break
            }
            if appendQuads(for: item, packer: &packer, pendingQuads: &pendingQuads) {
                didOverflow = true
            }
        }
        return (pendingQuads, didOverflow)
    }

    static func build(
        device: MTLDevice,
        texts: [CADTextItem],
        fontSizePx: CGFloat = defaultFontSizePx,
        visibleWorldFilter: CGRect? = nil,
        candidateIndices: [Int]? = nil,
        fontName: String = CADFontChoice.standard,
        commandQueue: MTLCommandQueue? = nil
    ) async -> CADTextAtlasResources? {
        guard !Task.isCancelled else { return nil }
        let filteredTexts = visibleTexts(texts, candidateIndices: candidateIndices, visibleWorldFilter: visibleWorldFilter)
        guard !filteredTexts.isEmpty else {
            return CADTextAtlasResources(textures: [], quadBuffer: nil, quadCount: 0, rasterFontSizePx: fontSizePx)
        }
        assert(MemoryLayout<CADTextQuadInstanceGPU>.stride == 52)

        let font = CTFontCreateWithName(fontName as CFString, fontSizePx, nil)
        prewarmGlyphCache(
            for: filteredTexts,
            defaultFont: font,
            padding: glyphPadPx,
            atlasSize: atlasSize
        )
        guard !Task.isCancelled else { return nil }
        var packer = CADGlyphAtlasPacker(
            size: atlasSize,
            maxPages: maxPages,
            padding: glyphPadPx,
            slotGap: slotGapPx,
            defaultFont: font
        )

        guard let (pendingQuads, didOverflow) = gatherQuads(filteredTexts, packer: &packer) else { return nil }

        guard !Task.isCancelled else { return nil }
        guard let (textures, pageHeights) = await packer.makeTextures(device: device, commandQueue: commandQueue) else {
            return CADTextAtlasResources(textures: [], quadBuffer: nil, quadCount: 0, rasterFontSizePx: fontSizePx, didOverflow: true)
        }

        let sortedResult = buildSortedQuads(
            pendingQuads: pendingQuads,
            pageCount: textures.count,
            atlasWidth: atlasSize,
            pageHeights: pageHeights
        )
        let buffer: MTLBuffer? = sortedResult.quads.isEmpty ? nil : sortedResult.quads.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        return CADTextAtlasResources(
            textures: textures,
            pageRanges: sortedResult.pageRanges,
            pageCellSlices: sortedResult.pageCellSlices,
            gridBounds: sortedResult.gridBounds,
            gridDim: sortedResult.gridDim,
            maxQuadExtentWorld: sortedResult.maxQuadExtentWorld,
            quadBuffer: buffer,
            quadCount: sortedResult.quads.count,
            rasterFontSizePx: fontSizePx,
            didOverflow: didOverflow
        )
    }
}

extension AppCADTextAtlasBuilder {
    @discardableResult
    private static func appendQuads(
        for item: CADTextItem,
        packer: inout CADGlyphAtlasPacker,
        pendingQuads: inout [CADPendingTextQuad]
    ) -> Bool {
        guard item.posX.isFinite, item.posY.isFinite, item.rotationRad.isFinite,
              item.height.isFinite, item.height > 0, item.widthFactor.isFinite, item.widthFactor > 0 else {
            return false
        }
        let lines = splitLines(item.text)
        guard !lines.isEmpty else { return false }

        let cosR = cos(item.rotationRad)
        let sinR = sin(item.rotationRad)
        let dir = SIMD2<Float>(cosR, sinR)
        let up = SIMD2<Float>(-sinR, cosR)
        let lineHeight = item.height
        let lineStep = lineHeight * 1.25
        let totalHeight = lineHeight + Float(max(lines.count - 1, 0)) * lineStep
        guard lineStep.isFinite, totalHeight.isFinite else { return false }
        let vStartOffset: Float
        switch item.vAlign {
        case 1: vStartOffset = totalHeight * 0.5 - lineHeight
        case 2: vStartOffset = -lineHeight
        default: vStartOffset = Float(max(lines.count - 1, 0)) * lineStep
        }

        let itemOrigin = SIMD2<Float>(item.posX, item.posY)
        var overflowed = false
        for (lineIdx, line) in lines.enumerated() {
            if line.isEmpty { continue }
            if pendingQuads.count >= maxQuadCount {
                overflowed = true
                break
            }
            let vOffset = vStartOffset - Float(lineIdx) * lineStep
            if appendLineGlyphs(
                line: line,
                item: item,
                itemOrigin: itemOrigin,
                dir: dir,
                up: up,
                vOffset: vOffset,
                packer: &packer,
                pendingQuads: &pendingQuads
            ) {
                overflowed = true
            }
        }
        return overflowed
    }

    private static func appendLineGlyphs(
        line: String,
        item: CADTextItem,
        itemOrigin: SIMD2<Float>,
        dir: SIMD2<Float>,
        up: SIMD2<Float>,
        vOffset: Float,
        packer: inout CADGlyphAtlasPacker,
        pendingQuads: inout [CADPendingTextQuad]
    ) -> Bool {
        let ctLine = packer.makeCTLine(for: line)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidthPx = CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)
        let worldPerPxY = item.height / Float(max(ascent + descent, 1.0))
        let worldPerPxX = worldPerPxY * item.widthFactor
        let widthWorld = Float(lineWidthPx) * worldPerPxX
        guard widthWorld.isFinite, worldPerPxX.isFinite, worldPerPxY.isFinite else { return false }
        let hOffset: Float
        switch item.hAlign {
        case 1: hOffset = -widthWorld * 0.5
        case 2: hOffset = -widthWorld
        default: hOffset = 0
        }
        let baselineOrigin = itemOrigin + dir * hOffset + up * (vOffset + Float(descent) * worldPerPxY)

        guard baselineOrigin.x.isFinite, baselineOrigin.y.isFinite,
              let runs = CTLineGetGlyphRuns(ctLine) as? [CTRun] else { return false }
        return appendRuns(runs, item: item, baselineOrigin: baselineOrigin, dir: dir, up: up,
                          worldPerPxX: worldPerPxX, worldPerPxY: worldPerPxY,
                          packer: &packer, pendingQuads: &pendingQuads)
    }

    private static func appendRuns(
        _ runs: [CTRun], item: CADTextItem, baselineOrigin: SIMD2<Float>, dir: SIMD2<Float>, up: SIMD2<Float>,
        worldPerPxX: Float, worldPerPxY: Float, packer: inout CADGlyphAtlasPacker,
        pendingQuads: inout [CADPendingTextQuad]
    ) -> Bool {
        var overflowed = false
        for run in runs {
            let available = maxQuadCount - pendingQuads.count
            guard available > 0 else { return true }
            let count = min(available, CTRunGetGlyphCount(run))
            if count < CTRunGetGlyphCount(run) { overflowed = true }
            guard count > 0 else { continue }
            let runFont = packer.resolveRunFont(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)

            for i in 0..<count {
                if pendingQuads.count >= maxQuadCount {
                    return true
                }
                guard let slot = packer.slot(for: glyphs[i], font: runFont) else {
                    if packer.lastSlotOverflowed { overflowed = true }
                    continue
                }
                let localX = (Float(positions[i].x) + slot.offsetX) * worldPerPxX
                let localY = (Float(positions[i].y) + slot.offsetY) * worldPerPxY
                let anchor = baselineOrigin + dir * localX + up * localY
                let width = Float(slot.width) * worldPerPxX
                let height = Float(slot.height) * worldPerPxY
                guard anchor.x.isFinite, anchor.y.isFinite, width.isFinite, height.isFinite else { continue }
                pendingQuads.append(CADPendingTextQuad(
                    anchorX: anchor.x,
                    anchorY: anchor.y,
                    dirX: dir.x,
                    dirY: dir.y,
                    widthWorld: width,
                    heightWorld: height,
                    slot: slot,
                    colorDark: item.colorDarkRGBA,
                    colorLight: item.colorLightRGBA,
                    layerIndex: item.layerIndex
                ))
            }
        }
        return overflowed
    }

    private static func splitLines(_ text: String) -> [String] {
        if text.contains("\n") {
            var lines = text
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            while lines.last?.isEmpty == true { lines.removeLast() }
            while lines.first?.isEmpty == true { lines.removeFirst() }
            return lines
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? [] : [trimmed]
    }
}
