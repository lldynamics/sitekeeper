import CoreGraphics
import Foundation
import simd

struct CADCenterAnchor: Equatable, Sendable {
    let center: SIMD2<Double>
    let radius: Double
    let layerIndex: UInt16
    let entityId: Int
}

final class CADSpatialIndex: Sendable {
    private static let lineStride = CADLineLayout.stride
    private static let maxCellsPerSegment = 24
    private static let maxTotalBucketEntries = 4_000_000

    let originX: Double
    let originY: Double
    let cellWidth: Double
    let cellHeight: Double
    let gridCols: Int
    let gridRows: Int
    let lineCount: Int
    let centerAnchors: [CADCenterAnchor]

    private let cellOffsets: [Int32]
    private let cellIndices: [UInt32]
    private let overflowIndices: [UInt32]

    init?(layout: CADLayoutSnapshot) {
        guard !Task.isCancelled, layout.lineCount >= 0 else { return nil }
        let count = min(layout.lineCount, layout.lineData.count / Self.lineStride)
        self.lineCount = count

        let bounds = Self.computeRobustBounds(layout: layout, count: count)
        let dim = Self.gridDimension(forLineCount: count)
        self.gridCols = dim
        self.gridRows = dim
        self.originX = bounds.originX
        self.originY = bounds.originY
        self.cellWidth = bounds.width / Double(dim)
        self.cellHeight = bounds.height / Double(dim)

        var counts = [Int32](repeating: 0, count: dim * dim)
        var overflow: [UInt32] = []
        Self.countBuckets(
            layout: layout,
            count: count,
            originX: originX,
            originY: originY,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            gridCols: dim,
            gridRows: dim,
            counts: &counts
        )
        guard !Task.isCancelled else { return nil }
        let offsets = Self.bucketOffsets(counts)
        var flat = [UInt32](repeating: 0, count: Int(offsets[dim * dim]))
        var writeCursors = offsets
        Self.fillBuckets(
            layout: layout,
            count: count,
            originX: originX,
            originY: originY,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            gridCols: dim,
            gridRows: dim,
            writeCursors: &writeCursors,
            flat: &flat,
            overflow: &overflow
        )
        guard !Task.isCancelled else { return nil }
        self.cellOffsets = offsets
        self.cellIndices = flat
        self.overflowIndices = overflow
        self.centerAnchors = Self.extractCenterAnchors(from: layout, lineCount: count)
            .filter { $0.center.x.isFinite && $0.center.y.isFinite }
            .sorted { $0.center.x < $1.center.x }
        guard !Task.isCancelled else { return nil }
    }

    func candidateLineIndices(in rect: CGRect, limit: Int = 6_000) -> [Int] {
        guard lineCount > 0, limit > 0, !rect.isNull, !rect.isInfinite else { return [] }
        let std = rect.standardized
        guard std.minX.isFinite, std.maxX.isFinite, std.minY.isFinite, std.maxY.isFinite,
              let minCol = Self.safeGridIndex(Double(std.minX), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
              let maxCol = Self.safeGridIndex(Double(std.maxX), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
              let minRow = Self.safeGridIndex(Double(std.minY), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
              let maxRow = Self.safeGridIndex(Double(std.maxY), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
              minCol <= maxCol, minRow <= maxRow
        else { return [] }

        // fillBuckets emits a line once per covered cell OR once in overflow.
        // Single-cell queries need no deduplication. Keep dense scratch space local
        // to each query and bounded to 128 KiB even for very large drawings.
        let multipleCells = minCol != maxCol || minRow != maxRow
        let wordCount = multipleCells && lineCount <= 1_048_576 ? (lineCount + 63) / 64 : 0
        var seen = [UInt64](repeating: 0, count: wordCount)
        var sparse = Set<UInt32>()
        func insertIfNew(_ rawIdx: UInt32) -> Bool {
            guard wordCount > 0 else { return !multipleCells || sparse.insert(rawIdx).inserted }
            let index = Int(rawIdx)
            let word = index >> 6
            let mask = UInt64(1) << (index & 63)
            if seen[word] & mask != 0 { return false }
            seen[word] |= mask
            return true
        }
        var result: [Int] = []
        result.reserveCapacity(min(256, limit))

        for row in minRow...maxRow {
            let rowOffset = row * gridCols
            for col in minCol...maxCol {
                let cellIdx = rowOffset + col
                let start = Int(cellOffsets[cellIdx])
                let end = Int(cellOffsets[cellIdx + 1])
                if start < end {
                    for pos in start..<end {
                        let rawIdx = cellIndices[pos]
                        let index = Int(rawIdx)
                        guard insertIfNew(rawIdx) else { continue }
                        result.append(index)
                        if result.count >= limit { return result }
                    }
                }
            }
        }
        for rawIdx in overflowIndices {
            result.append(Int(rawIdx))
            if result.count >= limit { break }
        }
        return result
    }

    func nearestCenterAnchor(
        to point: SIMD2<Double>,
        maxDistance: Double,
        visibleLayers: Set<UInt16>
    ) -> CADCenterAnchor? {
        guard maxDistance > 0, point.x.isFinite, point.y.isFinite, !centerAnchors.isEmpty else { return nil }
        var lower = 0
        var upper = centerAnchors.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if centerAnchors[middle].center.x < point.x - maxDistance {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        var best: (anchor: CADCenterAnchor, dist: Double)?
        for anchor in centerAnchors[lower...] {
            if anchor.center.x > point.x + maxDistance { break }
            guard visibleLayers.contains(anchor.layerIndex) else { continue }
            let d = simd_distance(point, anchor.center)
            if d <= maxDistance, d < (best?.dist ?? .infinity) {
                best = (anchor, d)
            }
        }
        return best?.anchor
    }
}

extension CADSpatialIndex {
    private static func bucketOffsets(_ counts: [Int32]) -> [Int32] {
        var offsets = [Int32](repeating: 0, count: counts.count + 1)
        var running: Int32 = 0
        for i in 0..<(counts.count) {
            offsets[i] = running
            running += counts[i]
        }
        offsets[counts.count] = running
        return offsets
    }

    private static func gridDimension(forLineCount count: Int) -> Int {
        if count >= 120_000 { return 128 }
        if count >= 35_000 { return 96 }
        return 64
    }

    private static func safeGridIndex(
        _ value: Double,
        origin: Double,
        cellSize: Double,
        maxIndex: Int
    ) -> Int? {
        guard value.isFinite, origin.isFinite, cellSize.isFinite, cellSize > 0, maxIndex >= 0 else {
            return nil
        }
        let raw = floor((value - origin) / cellSize)
        guard raw.isFinite else { return nil }
        let clamped = min(max(raw, 0.0), Double(maxIndex))
        return Int(clamped)
    }

    private static func computeRobustBounds(
        layout: CADLayoutSnapshot,
        count: Int
    ) -> (originX: Double, originY: Double, width: Double, height: Double) {
        if let sampled = sampledPercentileBounds(layout: layout, count: count) {
            return sampled
        }
        let bounds = layout.boundsRect.standardized
        if !bounds.isNull, !bounds.isInfinite,
           bounds.minX.isFinite, bounds.minY.isFinite,
           bounds.width.isFinite, bounds.height.isFinite {
            return (
                originX: Double(bounds.minX),
                originY: Double(bounds.minY),
                width: max(Double(bounds.width), 1.0),
                height: max(Double(bounds.height), 1.0)
            )
        }
        return (originX: 0.0, originY: 0.0, width: 1.0, height: 1.0)
    }

    private static func sampledPercentileBounds(
        layout: CADLayoutSnapshot,
        count: Int
    ) -> (originX: Double, originY: Double, width: Double, height: Double)? {
        guard count >= 16 else { return nil }
        let maxSamples = 4_096
        let stride = max(count / maxSamples, 1)
        var xs: [Double] = []
        var ys: [Double] = []
        xs.reserveCapacity(min(count, maxSamples))
        ys.reserveCapacity(min(count, maxSamples))
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var idx = 0
            while idx < count {
                let ptr = base.advanced(by: idx * lineStride)
                let x0 = Double(ptr.loadUnaligned(fromByteOffset: 0, as: Float.self))
                let y0 = Double(ptr.loadUnaligned(fromByteOffset: 4, as: Float.self))
                let x1 = Double(ptr.loadUnaligned(fromByteOffset: 8, as: Float.self))
                let y1 = Double(ptr.loadUnaligned(fromByteOffset: 12, as: Float.self))
                if x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite {
                    xs.append((x0 + x1) * 0.5)
                    ys.append((y0 + y1) * 0.5)
                }
                idx += stride
            }
        }
        guard xs.count >= 8 else { return nil }
        xs.sort()
        ys.sort()
        let lo = min(max(Int(Double(xs.count - 1) * 0.02), 0), xs.count - 1)
        let hi = min(max(Int(Double(xs.count - 1) * 0.98), lo), xs.count - 1)
        let spanX = xs[hi] - xs[lo]
        let spanY = ys[hi] - ys[lo]
        guard spanX.isFinite, spanY.isFinite, spanX > 0 || spanY > 0 else { return nil }
        let padX = max(spanX * 0.02, 1.0)
        let padY = max(spanY * 0.02, 1.0)
        return (
            originX: xs[lo] - padX,
            originY: ys[lo] - padY,
            width: max(spanX + padX * 2, 1.0),
            height: max(spanY + padY * 2, 1.0)
        )
    }

    private static func countBuckets(
        layout: CADLayoutSnapshot,
        count: Int,
        originX: Double,
        originY: Double,
        cellWidth: Double,
        cellHeight: Double,
        gridCols: Int,
        gridRows: Int,
        counts: inout [Int32]
    ) {
        guard count > 0 else { return }
        var totalEntries = 0
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for idx in 0..<count {
                if idx.isMultiple(of: 1024), Task.isCancelled { return }
                let ptr = base.advanced(by: idx * lineStride)
                let x0 = Double(ptr.loadUnaligned(fromByteOffset: 0, as: Float.self))
                let y0 = Double(ptr.loadUnaligned(fromByteOffset: 4, as: Float.self))
                let x1 = Double(ptr.loadUnaligned(fromByteOffset: 8, as: Float.self))
                let y1 = Double(ptr.loadUnaligned(fromByteOffset: 12, as: Float.self))
                guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite,
                      let c0 = safeGridIndex(min(x0, x1), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
                      let c1 = safeGridIndex(max(x0, x1), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
                      let r0 = safeGridIndex(min(y0, y1), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
                      let r1 = safeGridIndex(max(y0, y1), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
                      c0 <= c1, r0 <= r1
                else { continue }
                let spanCells = (c1 - c0 + 1) * (r1 - r0 + 1)
                if spanCells > maxCellsPerSegment || totalEntries + spanCells > maxTotalBucketEntries {
                    continue
                }
                for r in r0...r1 {
                    let rowBase = r * gridCols
                    for c in c0...c1 {
                        counts[rowBase + c] += 1
                    }
                }
                totalEntries += spanCells
            }
        }
    }

    private static func fillBuckets(
        layout: CADLayoutSnapshot,
        count: Int,
        originX: Double,
        originY: Double,
        cellWidth: Double,
        cellHeight: Double,
        gridCols: Int,
        gridRows: Int,
        writeCursors: inout [Int32],
        flat: inout [UInt32],
        overflow: inout [UInt32]
    ) {
        guard count > 0 else { return }
        var totalEntries = 0
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for idx in 0..<count {
                if idx.isMultiple(of: 1024), Task.isCancelled { return }
                let ptr = base.advanced(by: idx * lineStride)
                let x0 = Double(ptr.loadUnaligned(fromByteOffset: 0, as: Float.self))
                let y0 = Double(ptr.loadUnaligned(fromByteOffset: 4, as: Float.self))
                let x1 = Double(ptr.loadUnaligned(fromByteOffset: 8, as: Float.self))
                let y1 = Double(ptr.loadUnaligned(fromByteOffset: 12, as: Float.self))
                guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite,
                      let c0 = safeGridIndex(min(x0, x1), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
                      let c1 = safeGridIndex(max(x0, x1), origin: originX, cellSize: cellWidth, maxIndex: gridCols - 1),
                      let r0 = safeGridIndex(min(y0, y1), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
                      let r1 = safeGridIndex(max(y0, y1), origin: originY, cellSize: cellHeight, maxIndex: gridRows - 1),
                      c0 <= c1, r0 <= r1
                else { continue }
                let rawIdx = UInt32(idx)
                let spanCells = (c1 - c0 + 1) * (r1 - r0 + 1)
                if spanCells > maxCellsPerSegment || totalEntries + spanCells > maxTotalBucketEntries {
                    overflow.append(rawIdx)
                    continue
                }
                for r in r0...r1 {
                    let rowBase = r * gridCols
                    for c in c0...c1 {
                        let cellIdx = rowBase + c
                        let dst = Int(writeCursors[cellIdx])
                        if dst < flat.count {
                            flat[dst] = rawIdx
                            writeCursors[cellIdx] += 1
                        }
                    }
                }
                totalEntries += spanCells
            }
        }
    }
}
