import CoreGraphics
import Foundation
import simd

extension CADGeometryDiffBuilder {
    private static let gridDim = 8
    private static let clusterGridDim = 10

    private static func safeUnitGridIndex(_ normalized: Double, dim: Int) -> Int {
        guard normalized.isFinite, dim > 0 else { return 0 }
        let scaled = normalized * Double(dim)
        guard scaled.isFinite else { return 0 }
        let clamped = min(max(scaled, 0.0), Double(dim - 1))
        return Int(clamped)
    }

    static func packDiffLayout(
        segments: [DiffSegment],
        diffTexts: [(CADTextItem, SIMD2<Double>, UInt16)],
        rawTextDiffs: [(CADTextDiffKind, String, String?, SIMD2<Double>, Float)],
        alignment: CADAlignment,
        layoutName: String,
        contextFillLayout: CADLayoutSnapshot,
        contextMask: Set<UInt16>?,
        contextRegion: CGRect?
    ) -> (CADLayoutSnapshot, [CADTextDiffItem], [CADDiffCluster]) {
        let (minX, minY, maxX, maxY) = bounds(for: segments, diffTexts: diffTexts)
        let originX = (minX + maxX) * 0.5
        let originY = (minY + maxY) * 0.5
        let spanW = max(maxX - minX, 1e-6)
        let spanH = max(maxY - minY, 1e-6)
        let coreSpan = Float(max(hypot(spanW, spanH), 1.0))

        let colorsDark: [UInt32] = [0x78A8_988C, 0xFF99_D334, 0xFF71_71F8]
        let colorsLight: [UInt32] = [0x6E91_8278, 0xFF69_9605, 0xFF26_26DC]

        let (lineData, rawChunks, cursor) = packLineChunks(
            segments: segments,
            minX: minX, minY: minY, spanW: spanW, spanH: spanH,
            originX: originX, originY: originY, coreSpan: coreSpan,
            colorsDark: colorsDark, colorsLight: colorsLight
        )

        let packedTexts = packLabels(diffTexts, alignment: alignment, originX: originX, originY: originY, colorsDark: colorsDark, colorsLight: colorsLight)
        let localTextDiffs = localizeDiffs(rawTextDiffs, originX: originX, originY: originY, coreSpan: coreSpan)
        let clusters = buildChangeClusters(
            segments: segments,
            textDiffs: localTextDiffs,
            minX: minX, minY: minY, spanW: spanW, spanH: spanH,
            originX: originX, originY: originY
        )

        let (triData, triCount) = packContextTriangles(
            from: contextFillLayout,
            mask: contextMask,
            region: contextRegion,
            targetOriginX: originX,
            targetOriginY: originY
        )
        let chunks = contextChunks(rawChunks, triCount: triCount, minX: minX, minY: minY, maxX: maxX, maxY: maxY,
                                   originX: originX, originY: originY)
        let layout = CADLayoutSnapshot(
            id: 0,
            name: layoutName,
            isModelSpace: true,
            originX: originX,
            originY: originY,
            minX: Float(minX - originX),
            minY: Float(minY - originY),
            maxX: Float(maxX - originX),
            maxY: Float(maxY - originY),
            chunks: chunks,
            lineData: lineData,
            lineCount: cursor,
            triData: triData,
            triCount: triCount,
            texts: packedTexts
        )
        return (layout, localTextDiffs, clusters)
    }

    private static func bounds(
        for segments: [DiffSegment], diffTexts: [(CADTextItem, SIMD2<Double>, UInt16)]
    ) -> (Double, Double, Double, Double) {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for seg in segments {
            minX = min(minX, seg.p0.x, seg.p1.x)
            minY = min(minY, seg.p0.y, seg.p1.y)
            maxX = max(maxX, seg.p0.x, seg.p1.x)
            maxY = max(maxY, seg.p0.y, seg.p1.y)
        }
        for (_, wp, _) in diffTexts {
            minX = min(minX, wp.x)
            minY = min(minY, wp.y)
            maxX = max(maxX, wp.x)
            maxY = max(maxY, wp.y)
        }
        if !minX.isFinite {
            minX = -50
            minY = -50
            maxX = 50
            maxY = 50
        }
        return (minX, minY, maxX, maxY)
    }

    private static func packLabels(
        _ diffTexts: [(CADTextItem, SIMD2<Double>, UInt16)], alignment: CADAlignment, originX: Double, originY: Double,
        colorsDark: [UInt32], colorsLight: [UInt32]
    ) -> [CADTextItem] {
        return diffTexts.enumerated().map { idx, entry in
            let (orig, wp, layerIdx) = entry
            let ci = Int(min(layerIdx, 2))
            return CADTextItem(
                id: idx,
                posX: Float(wp.x - originX),
                posY: Float(wp.y - originY),
                height: layerIdx == 2 ? orig.height * Float(alignment.scale) : orig.height,
                rotationRad: layerIdx == 2 ? orig.rotationRad + Float(atan2(alignment.b, alignment.a)) : orig.rotationRad,
                widthFactor: orig.widthFactor,
                text: orig.text,
                colorDarkRGBA: colorsDark[ci],
                colorLightRGBA: colorsLight[ci],
                layerIndex: layerIdx,
                hAlign: orig.hAlign,
                vAlign: orig.vAlign
            )
        }
    }

    private static func localizeDiffs(
        _ rawTextDiffs: [(CADTextDiffKind, String, String?, SIMD2<Double>, Float)],
        originX: Double, originY: Double, coreSpan: Float
    ) -> [CADTextDiffItem] {
        return rawTextDiffs.enumerated().map { idx, entry in
            let lx = entry.3.x - originX
            let ly = entry.3.y - originY
            let r = max(Double(entry.4) * 3.0, Double(coreSpan) * 0.015)
            return CADTextDiffItem(
                id: idx,
                kind: entry.0,
                currentText: entry.1,
                baselineText: entry.2,
                worldCenter: SIMD2<Double>(lx, ly),
                focusRect: CGRect(x: lx - r, y: ly - r, width: r * 2, height: r * 2)
            )
        }
    }

    private static func contextChunks(
        _ rawChunks: [CADTileChunkMeta], triCount: Int, minX: Double, minY: Double, maxX: Double, maxY: Double,
        originX: Double, originY: Double
    ) -> [CADTileChunkMeta] {
        var chunks = rawChunks
        if triCount > 0 {
            if chunks.isEmpty {
                chunks.append(CADTileChunkMeta(
                    minX: Float(minX - originX),
                    minY: Float(minY - originY),
                    maxX: Float(maxX - originX),
                    maxY: Float(maxY - originY),
                    lineOffset: 0, lineCountLOD0: 0, lineCountLOD1: 0, lineCountLOD2: 0,
                    triOffset: 0, triCount: UInt32(triCount)
                ))
            } else {
                let first = chunks[0]
                chunks[0] = CADTileChunkMeta(
                    minX: min(first.minX, Float(minX - originX)),
                    minY: min(first.minY, Float(minY - originY)),
                    maxX: max(first.maxX, Float(maxX - originX)),
                    maxY: max(first.maxY, Float(maxY - originY)),
                    lineOffset: first.lineOffset,
                    lineCountLOD0: first.lineCountLOD0,
                    lineCountLOD1: first.lineCountLOD1,
                    lineCountLOD2: first.lineCountLOD2,
                    triOffset: 0,
                    triCount: UInt32(triCount)
                )
            }
        }
        return chunks
    }
}

extension CADGeometryDiffBuilder {
    private static func packContextTriangles(
        from layout: CADLayoutSnapshot,
        mask: Set<UInt16>?,
        region: CGRect?,
        targetOriginX: Double,
        targetOriginY: Double
    ) -> (Data, Int) {
        let triStride = 20
        let maxVerts = 60_000
        let total = min(layout.triCount, layout.triData.count / triStride)
        let triTotal = (total / 3) * 3
        guard triTotal >= 3 else { return (Data(), 0) }
        var out = Data()
        out.reserveCapacity(min(triTotal, maxVerts) * triStride)
        var emitted = 0
        let darkFill: UInt32 = 0x33A8_988C
        let lightFill: UInt32 = 0x2E91_8278
        layout.triData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var i = 0
            while i + 2 < triTotal && emitted + 3 <= maxVerts {
                if i.isMultiple(of: 3000), Task.isCancelled { break }
                defer { i += 3 }
                let p0 = base.advanced(by: i * triStride)
                let layerIdx = UInt16(littleEndian: p0.loadUnaligned(fromByteOffset: 16, as: UInt16.self))
                if let mask, !mask.contains(layerIdx) { continue }
                let p1 = base.advanced(by: (i + 1) * triStride)
                let p2 = base.advanced(by: (i + 2) * triStride)
                let wx0 = Double(p0.loadUnaligned(fromByteOffset: 0, as: Float.self)) + layout.originX
                let wy0 = Double(p0.loadUnaligned(fromByteOffset: 4, as: Float.self)) + layout.originY
                let wx1 = Double(p1.loadUnaligned(fromByteOffset: 0, as: Float.self)) + layout.originX
                let wy1 = Double(p1.loadUnaligned(fromByteOffset: 4, as: Float.self)) + layout.originY
                let wx2 = Double(p2.loadUnaligned(fromByteOffset: 0, as: Float.self)) + layout.originX
                let wy2 = Double(p2.loadUnaligned(fromByteOffset: 4, as: Float.self)) + layout.originY
                if let region {
                    let cx = (wx0 + wx1 + wx2) / 3.0
                    let cy = (wy0 + wy1 + wy2) / 3.0
                    if !region.contains(CGPoint(x: cx, y: cy)) { continue }
                }
                for (wx, wy) in [(wx0, wy0), (wx1, wy1), (wx2, wy2)] {
                    var x = Float(wx - targetOriginX).bitPattern.littleEndian
                    var y = Float(wy - targetOriginY).bitPattern.littleEndian
                    var cd = darkFill.littleEndian
                    var cl = lightFill.littleEndian
                    var li = UInt16(0).littleEndian
                    var fl = UInt16(0).littleEndian
                    withUnsafeBytes(of: &x) { out.append(contentsOf: $0) }
                    withUnsafeBytes(of: &y) { out.append(contentsOf: $0) }
                    withUnsafeBytes(of: &cd) { out.append(contentsOf: $0) }
                    withUnsafeBytes(of: &cl) { out.append(contentsOf: $0) }
                    withUnsafeBytes(of: &li) { out.append(contentsOf: $0) }
                    withUnsafeBytes(of: &fl) { out.append(contentsOf: $0) }
                }
                emitted += 3
            }
        }
        return (out, emitted)
    }

    private static func gridBuckets(
        _ segments: [DiffSegment], minX: Double, minY: Double, spanW: Double, spanH: Double
    ) -> [[DiffSegment]] {
        var buckets = [[DiffSegment]](repeating: [], count: gridDim * gridDim)
        for seg in segments {
            let mx = ((seg.p0.x + seg.p1.x) * 0.5 - minX) / spanW
            let my = ((seg.p0.y + seg.p1.y) * 0.5 - minY) / spanH
            let gx = safeUnitGridIndex(mx, dim: gridDim)
            let gy = safeUnitGridIndex(my, dim: gridDim)
            buckets[gy * gridDim + gx].append(seg)
        }
        return buckets
    }

    private static func sortByLength(_ cell: [DiffSegment]) -> [(DiffSegment, Float)] {
        return cell
            .map { seg -> (DiffSegment, Float) in
                let len = Float(hypot(seg.p1.x - seg.p0.x, seg.p1.y - seg.p0.y))
                return (seg, len)
            }
            .sorted { $0.1 > $1.1 }
    }

    private static func packLineChunks(
        segments: [DiffSegment],
        minX: Double, minY: Double, spanW: Double, spanH: Double,
        originX: Double, originY: Double, coreSpan: Float,
        colorsDark: [UInt32], colorsLight: [UInt32]
    ) -> (Data, [CADTileChunkMeta], Int) {
        let buckets = gridBuckets(segments, minX: minX, minY: minY, spanW: spanW, spanH: spanH)
        var lineData = Data(count: segments.count * lineStride)
        var chunks: [CADTileChunkMeta] = []
        var cursor = 0
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for cell in buckets where !cell.isEmpty {
                let sorted = sortByLength(cell)
                var cMinX = Float.infinity, cMinY = Float.infinity, cMaxX = -Float.infinity, cMaxY = -Float.infinity
                var lod1 = 0, lod2 = 0
                for (seg, len) in sorted {
                    let x0 = Float(seg.p0.x - originX), y0 = Float(seg.p0.y - originY)
                    let x1 = Float(seg.p1.x - originX), y1 = Float(seg.p1.y - originY)
                    cMinX = min(cMinX, x0, x1)
                    cMinY = min(cMinY, y0, y1)
                    cMaxX = max(cMaxX, x0, x1)
                    cMaxY = max(cMaxY, y0, y1)
                    if len >= coreSpan * 0.0008 { lod1 += 1 }
                    if len >= coreSpan * 0.003 { lod2 += 1 }
                    let off = cursor * lineStride
                    let layerIdx = Int(min(seg.layerIndex, 2))
                    base.storeBytes(of: x0.bitPattern, toByteOffset: off + 0, as: UInt32.self)
                    base.storeBytes(of: y0.bitPattern, toByteOffset: off + 4, as: UInt32.self)
                    base.storeBytes(of: x1.bitPattern, toByteOffset: off + 8, as: UInt32.self)
                    base.storeBytes(of: y1.bitPattern, toByteOffset: off + 12, as: UInt32.self)
                    base.storeBytes(of: colorsDark[layerIdx], toByteOffset: off + 16, as: UInt32.self)
                    base.storeBytes(of: colorsLight[layerIdx], toByteOffset: off + 20, as: UInt32.self)
                    base.storeBytes(of: len.bitPattern, toByteOffset: off + 24, as: UInt32.self)
                    base.storeBytes(of: seg.layerIndex, toByteOffset: off + 28, as: UInt16.self)
                    base.storeBytes(of: seg.flags, toByteOffset: off + 30, as: UInt16.self)
                    base.storeBytes(of: Float(0).bitPattern, toByteOffset: off + 32, as: UInt32.self)
                    base.storeBytes(of: Float(0).bitPattern, toByteOffset: off + 36, as: UInt32.self)
                    cursor += 1
                }
                let lod0 = sorted.count
                let clampedLOD1 = min(max(lod1, Int(ceil(Double(lod0) * 0.35))), lod0)
                let clampedLOD2 = min(max(lod2, Int(ceil(Double(lod0) * 0.12))), clampedLOD1)
                chunks.append(CADTileChunkMeta(
                    minX: cMinX, minY: cMinY, maxX: cMaxX, maxY: cMaxY,
                    lineOffset: UInt32(cursor - lod0), lineCountLOD0: UInt32(lod0),
                    lineCountLOD1: UInt32(clampedLOD1), lineCountLOD2: UInt32(clampedLOD2),
                    triOffset: 0, triCount: 0
                ))
            }
        }
        return (lineData, chunks, cursor)
    }

    private static func buildChangeClusters(
        segments: [DiffSegment],
        textDiffs: [CADTextDiffItem],
        minX: Double, minY: Double, spanW: Double, spanH: Double,
        originX: Double, originY: Double
    ) -> [CADDiffCluster] {
        struct CellAccum {
            var rect: CGRect?
            var added = 0
            var removed = 0
            var texts = 0
            mutating func include(_ r: CGRect) { rect = rect?.union(r) ?? r }
        }
        var grid: [Int: CellAccum] = [:]
        for seg in segments where seg.layerIndex != 0 {
            let mx = ((seg.p0.x + seg.p1.x) * 0.5 - minX) / spanW
            let my = ((seg.p0.y + seg.p1.y) * 0.5 - minY) / spanH
            let gx = safeUnitGridIndex(mx, dim: clusterGridDim)
            let gy = safeUnitGridIndex(my, dim: clusterGridDim)
            let key = gy * clusterGridDim + gx
            let x0 = seg.p0.x - originX, y0 = seg.p0.y - originY
            let x1 = seg.p1.x - originX, y1 = seg.p1.y - originY
            let r = CGRect(x: min(x0, x1), y: min(y0, y1), width: max(abs(x1 - x0), 1e-3), height: max(abs(y1 - y0), 1e-3))
            var acc = grid[key] ?? CellAccum()
            acc.include(r)
            if seg.layerIndex == 1 { acc.added += 1 } else { acc.removed += 1 }
            grid[key] = acc
        }
        for td in textDiffs {
            let mx = (td.worldCenter.x + originX - minX) / spanW
            let my = (td.worldCenter.y + originY - minY) / spanH
            let gx = safeUnitGridIndex(mx, dim: clusterGridDim)
            let gy = safeUnitGridIndex(my, dim: clusterGridDim)
            let key = gy * clusterGridDim + gx
            var acc = grid[key] ?? CellAccum()
            acc.include(td.focusRect)
            acc.texts += 1
            grid[key] = acc
        }
        return grid.values
            .compactMap { acc -> (CGRect, Int, Int, Int)? in
                guard let rect = acc.rect else { return nil }
                return (rect, acc.added, acc.removed, acc.texts)
            }
            .sorted { ($0.1 + $0.2 + $0.3) > ($1.1 + $1.2 + $1.3) }
            .prefix(64)
            .enumerated()
            .map { idx, entry in
                CADDiffCluster(
                    id: idx,
                    focusRect: entry.0,
                    addedSegments: entry.1,
                    removedSegments: entry.2,
                    textChangeCount: entry.3
                )
            }
    }
}
