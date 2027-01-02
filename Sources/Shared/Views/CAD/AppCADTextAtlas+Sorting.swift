import CoreGraphics
import Foundation

extension AppCADTextAtlasBuilder {
    struct SortedQuadsResult {
        let quads: [CADTextQuadInstanceGPU]
        let pageRanges: [Range<Int>]
        let pageCellSlices: [[CADTextCellSlice]]
        let gridBounds: CGRect
        let gridDim: Int
        let maxQuadExtentWorld: Float
    }

    static func gridCoordinate(_ value: Double, dimension: Int) -> Int? {
        guard value.isFinite, dimension > 0 else { return nil }
        return Int(exactly: min(max(floor(value), 0), Double(dimension - 1)))
    }

    private struct QuadGrid {
        let bounds: CGRect
        let dimension: Int
        let invWidth: Double
        let invHeight: Double
        let maxExtent: Float
    }

    private static func makeGrid(for pendingQuads: [CADPendingTextQuad]) -> QuadGrid {
        let useCellGrid = pendingQuads.count >= 2_048
        let gridDim = useCellGrid ? 8 : 0
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        var maxExtent: Float = 0
        if useCellGrid {
            for q in pendingQuads {
                let ax = Double(q.anchorX), ay = Double(q.anchorY)
                if ax.isFinite, ay.isFinite {
                    minX = min(minX, ax)
                    minY = min(minY, ay)
                    maxX = max(maxX, ax)
                    maxY = max(maxY, ay)
                }
                let ext = max(abs(q.widthWorld), abs(q.heightWorld))
                if ext.isFinite { maxExtent = max(maxExtent, ext) }
            }
        }
        let validGrid = useCellGrid && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
        let gridBounds: CGRect
        let invGridW: Double
        let invGridH: Double
        if validGrid {
            gridBounds = CGRect(x: minX, y: minY, width: max(maxX - minX, 1.0), height: max(maxY - minY, 1.0))
            invGridW = Double(gridDim) / Double(gridBounds.width)
            invGridH = Double(gridDim) / Double(gridBounds.height)
        } else {
            gridBounds = .null
            invGridW = 0
            invGridH = 0
        }
        return QuadGrid(bounds: gridBounds, dimension: validGrid ? gridDim : 0,
                        invWidth: invGridW, invHeight: invGridH, maxExtent: maxExtent)
    }

    private static func gpuQuad(_ p: CADPendingTextQuad, invW: Float, invH: Float) -> CADTextQuadInstanceGPU {
        let s = p.slot
        return CADTextQuadInstanceGPU(
            anchorX: p.anchorX,
            anchorY: p.anchorY,
            dirX: p.dirX,
            dirY: p.dirY,
            widthWorld: p.widthWorld,
            heightWorld: p.heightWorld,
            u0: Float(s.x) * invW,
            v0: Float(s.y) * invH,
            u1: Float(s.x + s.width) * invW,
            v1: Float(s.y + s.height) * invH,
            colorDark: p.colorDark,
            colorLight: p.colorLight,
            layerIndex: p.layerIndex,
            pageIndex: s.pageIndex
        )
    }

    private static func appendGridPage(
        _ page: [CADPendingTextQuad], grid: QuadGrid, invW: Float, invH: Float, sorted: inout [CADTextQuadInstanceGPU]
    ) -> [CADTextCellSlice] {
        let gridDim = grid.dimension
        let cellCount = gridDim * gridDim
        var cellBuckets = [[CADPendingTextQuad]](repeating: [], count: cellCount)
        for p in page {
            guard let gx = gridCoordinate((Double(p.anchorX) - grid.bounds.minX) * grid.invWidth, dimension: gridDim),
                  let gy = gridCoordinate((Double(p.anchorY) - grid.bounds.minY) * grid.invHeight, dimension: gridDim) else {
                continue
            }
            cellBuckets[gy * gridDim + gx].append(p)
        }
        var slices: [CADTextCellSlice] = []
        for gy in 0..<gridDim {
            for gx in 0..<gridDim {
                let items = cellBuckets[gy * gridDim + gx]
                guard !items.isEmpty else { continue }
                let cellStart = sorted.count
                for p in items {
                    sorted.append(gpuQuad(p, invW: invW, invH: invH))
                }
                slices.append(CADTextCellSlice(cellX: gx, cellY: gy, range: cellStart..<sorted.count))
            }
        }
        return slices
    }

    static func buildSortedQuads(
        pendingQuads: [CADPendingTextQuad],
        pageCount: Int,
        atlasWidth: Int,
        pageHeights: [Int]
    ) -> SortedQuadsResult {
        guard pageCount > 0, !pendingQuads.isEmpty else {
            return SortedQuadsResult(
                quads: [],
                pageRanges: Array(repeating: 0..<0, count: pageCount),
                pageCellSlices: Array(repeating: [], count: pageCount),
                gridBounds: .null,
                gridDim: 0,
                maxQuadExtentWorld: 0
            )
        }
        let grid = makeGrid(for: pendingQuads)
        var buckets = [[CADPendingTextQuad]](repeating: [], count: pageCount)
        for q in pendingQuads {
            let idx = Int(q.slot.pageIndex)
            if idx < pageCount {
                buckets[idx].append(q)
            }
        }
        let invW = 1.0 / Float(atlasWidth)
        var sorted: [CADTextQuadInstanceGPU] = []
        sorted.reserveCapacity(pendingQuads.count)
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(pageCount)
        var allCellSlices: [[CADTextCellSlice]] = []
        allCellSlices.reserveCapacity(pageCount)
        for pageIdx in 0..<pageCount {
            let start = sorted.count
            let invH = 1.0 / Float(max(pageHeights[pageIdx], 1))
            if grid.dimension > 0 {
                let slices = appendGridPage(buckets[pageIdx], grid: grid, invW: invW, invH: invH, sorted: &sorted)
                allCellSlices.append(slices)
            } else {
                for p in buckets[pageIdx] {
                    sorted.append(gpuQuad(p, invW: invW, invH: invH))
                }
                allCellSlices.append([])
            }
            ranges.append(start..<sorted.count)
        }
        return SortedQuadsResult(
            quads: sorted,
            pageRanges: ranges,
            pageCellSlices: allCellSlices,
            gridBounds: grid.bounds,
            gridDim: grid.dimension,
            maxQuadExtentWorld: grid.maxExtent
        )
    }
}
