import CoreGraphics
import CoreText
import Foundation
import Metal
#if canImport(UIKit)
import UIKit
#endif

struct CADCachedGlyphSDFKey: Hashable, Sendable {
    let fontName: String
    let fontSizeTenths: Int
    let glyph: CGGlyph
    let padding: Int
    let spreadTenths: Int
}

struct CADCachedGlyphSDF: Sendable {
    let width: Int
    let height: Int
    let offsetX: Float
    let offsetY: Float
    let pixels: [UInt8]
}

/// Process-wide bounded cache for rasterized SDF glyph bitmaps so repeated CJK/engineering glyphs
/// across layouts and drawings skip CoreText rasterization and 2D EDT recalculation.
final class CADGlyphSDFCache: @unchecked Sendable {
    static let shared = CADGlyphSDFCache()

    private struct Entry {
        let value: CADCachedGlyphSDF
        var accessTick: UInt64
    }

    private let lock = NSLock()
    private let maxBytes: Int
    private let maxEntries: Int
    private var totalBytes = 0
    private var tick: UInt64 = 0
    private var entries: [CADCachedGlyphSDFKey: Entry] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    init(maxBytes: Int = 4 * 1024 * 1024, maxEntries: Int = 4096) {
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = maxBytes
#if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clear()
        }
#endif
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func value(for key: CADCachedGlyphSDFKey) -> CADCachedGlyphSDF? {
        lock.withLock {
            guard var entry = entries[key] else { return nil }
            tick &+= 1
            entry.accessTick = tick
            entries[key] = entry
            return entry.value
        }
    }

    func store(_ value: CADCachedGlyphSDF, for key: CADCachedGlyphSDFKey) {
        let cost = value.pixels.count
        guard cost > 0, cost <= maxBytes else { return }
        lock.withLock {
            if let existing = entries[key] {
                totalBytes -= existing.value.pixels.count
            }
            tick &+= 1
            entries[key] = Entry(value: value, accessTick: tick)
            totalBytes += cost
            evictIfNeededLocked()
        }
    }

    func storeBatch(_ items: [(CADCachedGlyphSDFKey, CADCachedGlyphSDF)]) {
        guard !items.isEmpty else { return }
        lock.withLock {
            for (key, value) in items {
                let cost = value.pixels.count
                guard cost > 0, cost <= maxBytes else { continue }
                if let existing = entries[key] {
                    totalBytes -= existing.value.pixels.count
                }
                tick &+= 1
                entries[key] = Entry(value: value, accessTick: tick)
                totalBytes += cost
                evictIfNeededLocked()
            }
        }
    }

    func clear() {
        lock.withLock {
            entries.removeAll(keepingCapacity: false)
            totalBytes = 0
        }
    }

    private func evictIfNeededLocked() {
        guard totalBytes > maxBytes || entries.count > maxEntries else { return }
        let targetBytes = totalBytes > maxBytes ? (maxBytes * 3) / 4 : maxBytes
        let targetCount = entries.count > maxEntries ? max(1, maxEntries * 3 / 4) : maxEntries
        let sortedKeys = entries.sorted { $0.value.accessTick < $1.value.accessTick }.map(\.key)
        for key in sortedKeys {
            if totalBytes <= targetBytes && entries.count <= targetCount { break }
            if let removed = entries.removeValue(forKey: key) {
                totalBytes -= removed.value.pixels.count
            }
        }
    }
}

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

struct CADTextCellSlice {
    let cellX: Int
    let cellY: Int
    let range: Range<Int>
}

struct CADTextSpatialGrid: Sendable {
    let bounds: CGRect
    let dim: Int
    private let cells: [[Int]]
    private let overflowIndices: [Int]

    init(texts: [CADTextItem], fallbackBounds: CGRect, dim: Int = 16) {
        self.dim = max(dim, 1)
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for item in texts {
            let b = item.worldBounds
            guard b.minX.isFinite, b.minY.isFinite, b.maxX.isFinite, b.maxY.isFinite else { continue }
            minX = min(minX, b.minX)
            minY = min(minY, b.minY)
            maxX = max(maxX, b.maxX)
            maxY = max(maxY, b.maxY)
        }
        if minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite, maxX >= minX, maxY >= minY {
            self.bounds = CGRect(x: minX, y: minY, width: max(maxX - minX, 1.0), height: max(maxY - minY, 1.0))
        } else {
            self.bounds = CGRect(
                x: fallbackBounds.minX.isFinite ? fallbackBounds.minX : 0,
                y: fallbackBounds.minY.isFinite ? fallbackBounds.minY : 0,
                width: fallbackBounds.width.isFinite ? max(fallbackBounds.width, 1.0) : 1.0,
                height: fallbackBounds.height.isFinite ? max(fallbackBounds.height, 1.0) : 1.0
            )
        }
        var grid = [[Int]](repeating: [], count: self.dim * self.dim)
        var overflow: [Int] = []
        let invW = Double(self.dim) / self.bounds.width
        let invH = Double(self.dim) / self.bounds.height
        let maxIdx = self.dim - 1
        for (idx, item) in texts.enumerated() {
            let b = item.worldBounds
            guard b.minX.isFinite, b.minY.isFinite, b.maxX.isFinite, b.maxY.isFinite else { continue }
            let gx0 = Int(min(max(floor((b.minX - bounds.minX) * invW), 0), Double(maxIdx)))
            let gx1 = Int(min(max(floor((b.maxX - bounds.minX) * invW), 0), Double(maxIdx)))
            let gy0 = Int(min(max(floor((b.minY - bounds.minY) * invH), 0), Double(maxIdx)))
            let gy1 = Int(min(max(floor((b.maxY - bounds.minY) * invH), 0), Double(maxIdx)))
            let spanCount = (gx1 - gx0 + 1) * (gy1 - gy0 + 1)
            if spanCount > 64 {
                overflow.append(idx)
                continue
            }
            for gy in gy0...gy1 {
                let rowBase = gy * self.dim
                for gx in gx0...gx1 {
                    grid[rowBase + gx].append(idx)
                }
            }
        }
        self.cells = grid
        self.overflowIndices = overflow
    }

    func candidateIndices(in rect: CGRect) -> [Int] {
        guard !rect.isNull, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite,
              bounds.intersects(rect) || !overflowIndices.isEmpty
        else { return [] }
        let invW = Double(dim) / bounds.width
        let invH = Double(dim) / bounds.height
        let maxIdx = dim - 1
        let gx0 = Int(min(max(floor((rect.minX - bounds.minX) * invW), 0), Double(maxIdx)))
        let gx1 = Int(min(max(floor((rect.maxX - bounds.minX) * invW), 0), Double(maxIdx)))
        let gy0 = Int(min(max(floor((rect.minY - bounds.minY) * invH), 0), Double(maxIdx)))
        let gy1 = Int(min(max(floor((rect.maxY - bounds.minY) * invH), 0), Double(maxIdx)))
        if !bounds.intersects(rect) {
            return overflowIndices
        }
        let isSingleCell = gx0 == gx1 && gy0 == gy1 && overflowIndices.isEmpty
        if isSingleCell {
            return cells[gy0 * dim + gx0]
        }
        var seen = Set<Int>()
        var result: [Int] = []
        for idx in overflowIndices where seen.insert(idx).inserted {
            result.append(idx)
        }
        for gy in gy0...gy1 {
            let rowBase = gy * dim
            for gx in gx0...gx1 {
                for idx in cells[rowBase + gx] where seen.insert(idx).inserted {
                    result.append(idx)
                }
            }
        }
        return result
    }
}

final class CADTextAtlasResources: @unchecked Sendable {
    let textures: [MTLTexture]
    let pageRanges: [Range<Int>]
    let pageCellSlices: [[CADTextCellSlice]]
    let gridBounds: CGRect
    let gridDim: Int
    let maxQuadExtentWorld: Float
    let quadBuffer: MTLBuffer?
    let quadCount: Int
    let rasterFontSizePx: CGFloat
    let didOverflow: Bool

    init(
        textures: [MTLTexture],
        pageRanges: [Range<Int>] = [],
        pageCellSlices: [[CADTextCellSlice]] = [],
        gridBounds: CGRect = .null,
        gridDim: Int = 0,
        maxQuadExtentWorld: Float = 0,
        quadBuffer: MTLBuffer?,
        quadCount: Int,
        rasterFontSizePx: CGFloat = 48.0,
        didOverflow: Bool = false
    ) {
        self.textures = textures
        self.pageRanges = pageRanges
        self.pageCellSlices = pageCellSlices
        self.gridBounds = gridBounds
        self.gridDim = gridDim
        self.maxQuadExtentWorld = maxQuadExtentWorld
        self.quadBuffer = quadBuffer
        self.quadCount = quadCount
        self.rasterFontSizePx = rasterFontSizePx
        self.didOverflow = didOverflow
    }
}
