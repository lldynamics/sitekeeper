import CoreGraphics
import Foundation
import simd

extension AppCADGeometryQuery {
    private static let lineStride = CADLineLayout.stride
    private static let maxEvaluatedSegments = 6_000

    struct RawSeg {
        let p0: SIMD2<Double>
        let p1: SIMD2<Double>
        let lengthWorld: Double
        let layerIndex: UInt16
        let lineIndex: Int
    }

    static func candidateSegments(
        near point: SIMD2<Double>,
        radius: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>,
        spatialIndex: CADSpatialIndex?
    ) -> [RawSeg] {
        guard layout.lineData.count >= lineStride, radius > 0 else { return [] }
        let searchRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )
        if let spatialIndex {
            return candidateSegmentsFromIndex(
                spatialIndex: spatialIndex,
                layout: layout,
                searchRect: searchRect,
                visibleLayers: visibleLayers
            )
        }
        let matchingChunks = layout.chunks.filter {
            Double($0.maxX) >= searchRect.minX
                && Double($0.minX) <= searchRect.maxX
                && Double($0.maxY) >= searchRect.minY
                && Double($0.minY) <= searchRect.maxY
        }

        var result: [RawSeg] = []
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let totalCount = raw.count / lineStride
            for chunk in matchingChunks {
                appendSegments(
                    from: base,
                    totalCount: totalCount,
                    chunk: chunk,
                    searchRect: searchRect,
                    visibleLayers: visibleLayers,
                    into: &result
                )
                if result.count >= maxEvaluatedSegments { break }
            }
        }
        return result
    }

    private static func candidateSegmentsFromIndex(
        spatialIndex: CADSpatialIndex,
        layout: CADLayoutSnapshot,
        searchRect: CGRect,
        visibleLayers: Set<UInt16>
    ) -> [RawSeg] {
        let indices = spatialIndex.candidateLineIndices(in: searchRect, limit: maxEvaluatedSegments)
        guard !indices.isEmpty else { return [] }
        var result: [RawSeg] = []
        result.reserveCapacity(min(indices.count, 128))
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let totalCount = raw.count / lineStride
            for idx in indices where idx >= 0 && idx < totalCount {
                if let seg = readSegment(
                    from: base,
                    index: idx,
                    searchRect: searchRect,
                    visibleLayers: visibleLayers
                ) {
                    result.append(seg)
                }
            }
        }
        return result
    }

    private static func appendSegments(
        from base: UnsafeRawPointer,
        totalCount: Int,
        chunk: CADTileChunkMeta,
        searchRect: CGRect,
        visibleLayers: Set<UInt16>,
        into result: inout [RawSeg]
    ) {
        let start = Int(chunk.lineOffset)
        let end = min(start + Int(chunk.lineCountLOD0), totalCount)
        guard start < end else { return }
        for idx in start..<end {
            if let seg = readSegment(
                from: base,
                index: idx,
                searchRect: searchRect,
                visibleLayers: visibleLayers
            ) {
                result.append(seg)
                if result.count >= maxEvaluatedSegments { return }
            }
        }
    }

    private static func readSegment(
        from base: UnsafeRawPointer,
        index idx: Int,
        searchRect: CGRect,
        visibleLayers: Set<UInt16>
    ) -> RawSeg? {
        let ptr = base.advanced(by: idx * lineStride)
        let layerIdx = ptr.loadUnaligned(fromByteOffset: 28, as: UInt16.self)
        guard visibleLayers.contains(layerIdx) else { return nil }
        let p0x = Double(ptr.loadUnaligned(fromByteOffset: 0, as: Float.self))
        let p0y = Double(ptr.loadUnaligned(fromByteOffset: 4, as: Float.self))
        let p1x = Double(ptr.loadUnaligned(fromByteOffset: 8, as: Float.self))
        let p1y = Double(ptr.loadUnaligned(fromByteOffset: 12, as: Float.self))
        guard max(p0x, p1x) >= searchRect.minX,
              min(p0x, p1x) <= searchRect.maxX,
              max(p0y, p1y) >= searchRect.minY,
              min(p0y, p1y) <= searchRect.maxY
        else { return nil }
        let lengthWorld = Double(ptr.loadUnaligned(fromByteOffset: 24, as: Float.self))
        return RawSeg(
            p0: SIMD2<Double>(p0x, p0y),
            p1: SIMD2<Double>(p1x, p1y),
            lengthWorld: lengthWorld,
            layerIndex: layerIdx,
            lineIndex: idx
        )
    }
}
