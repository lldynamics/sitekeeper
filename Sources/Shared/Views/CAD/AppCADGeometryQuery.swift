import CoreGraphics
import Foundation
import simd

struct CADSegmentHit: Equatable, Sendable {
    let p0: SIMD2<Double>
    let p1: SIMD2<Double>
    let layerIndex: UInt16
    let lengthWorld: Double
    let distanceWorld: Double
}

enum CADSnapKind: String, Equatable, Sendable {
    case endpoint
    case midpoint
    case intersection
    case nearest

    var localizedTitle: String {
        switch self {
        case .endpoint: return AppLocalization.string("cad_snap_endpoint")
        case .midpoint: return AppLocalization.string("cad_snap_midpoint")
        case .intersection: return AppLocalization.string("cad_snap_intersection")
        case .nearest: return AppLocalization.string("cad_snap_nearest")
        }
    }
}

struct CADSnapTarget: Equatable, Sendable {
    let point: SIMD2<Double>
    let kind: CADSnapKind
}

enum AppCADGeometryQuery {
    private static let lineStride = 32
    private static let maxEvaluatedSegments = 6000

    static func hitTestSegment(
        worldPoint: SIMD2<Double>,
        maxWorldDistance: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>
    ) -> CADSegmentHit? {
        let candidates = candidateSegments(
            near: worldPoint,
            radius: maxWorldDistance,
            layout: layout,
            visibleLayers: visibleLayers
        )
        var best: CADSegmentHit?
        for seg in candidates {
            let (dist, _) = distanceAndClosestPoint(from: worldPoint, a: seg.p0, b: seg.p1)
            guard dist <= maxWorldDistance else { continue }
            if best == nil || dist < best!.distanceWorld {
                best = CADSegmentHit(
                    p0: seg.p0,
                    p1: seg.p1,
                    layerIndex: seg.layerIndex,
                    lengthWorld: seg.lengthWorld,
                    distanceWorld: dist
                )
            }
        }
        return best
    }

    static func findSnapTarget(
        worldPoint: SIMD2<Double>,
        maxWorldDistance: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>
    ) -> CADSnapTarget? {
        let candidates = candidateSegments(
            near: worldPoint,
            radius: maxWorldDistance,
            layout: layout,
            visibleLayers: visibleLayers
        )
        guard !candidates.isEmpty else { return nil }

        let ep = closestEndpoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance)
        if let ep, ep.dist <= maxWorldDistance * 0.85 {
            return CADSnapTarget(point: ep.point, kind: .endpoint)
        }
        if let inter = bestIntersection(
            among: Array(candidates.prefix(48)),
            near: worldPoint,
            maxDistance: maxWorldDistance * 0.85
        ) {
            return CADSnapTarget(point: inter, kind: .intersection)
        }
        if let mid = closestMidpoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance * 0.80) {
            return CADSnapTarget(point: mid.point, kind: .midpoint)
        }
        if let ep {
            return CADSnapTarget(point: ep.point, kind: .endpoint)
        }
        return closestNearestPoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance)
    }

    private static func closestEndpoint(
        to point: SIMD2<Double>,
        in segments: [RawSeg],
        maxDistance: Double
    ) -> (point: SIMD2<Double>, dist: Double)? {
        var best: (point: SIMD2<Double>, dist: Double)?
        for seg in segments {
            for ep in [seg.p0, seg.p1] {
                let d = simd_distance(point, ep)
                if d <= maxDistance, best == nil || d < best!.dist {
                    best = (ep, d)
                }
            }
        }
        return best
    }

    private static func closestMidpoint(
        to point: SIMD2<Double>,
        in segments: [RawSeg],
        maxDistance: Double
    ) -> (point: SIMD2<Double>, dist: Double)? {
        var best: (point: SIMD2<Double>, dist: Double)?
        for seg in segments {
            let mid = (seg.p0 + seg.p1) * 0.5
            let d = simd_distance(point, mid)
            if d <= maxDistance, best == nil || d < best!.dist {
                best = (mid, d)
            }
        }
        return best
    }

    private static func closestNearestPoint(
        to point: SIMD2<Double>,
        in segments: [RawSeg],
        maxDistance: Double
    ) -> CADSnapTarget? {
        var best: (point: SIMD2<Double>, dist: Double)?
        for seg in segments {
            let (d, pt) = distanceAndClosestPoint(from: point, a: seg.p0, b: seg.p1)
            if d <= maxDistance, best == nil || d < best!.dist {
                best = (pt, d)
            }
        }
        return best.map { CADSnapTarget(point: $0.point, kind: .nearest) }
    }

    private struct RawSeg {
        let p0: SIMD2<Double>
        let p1: SIMD2<Double>
        let lengthWorld: Double
        let layerIndex: UInt16
    }

    private static func candidateSegments(
        near point: SIMD2<Double>,
        radius: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>
    ) -> [RawSeg] {
        guard layout.lineData.count >= lineStride, radius > 0 else { return [] }
        let searchRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )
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
            let ptr = base.advanced(by: idx * lineStride)
            let layerIdx = ptr.loadUnaligned(fromByteOffset: 28, as: UInt16.self)
            guard visibleLayers.contains(layerIdx) else { continue }
            let p0x = Double(ptr.loadUnaligned(fromByteOffset: 0, as: Float.self))
            let p0y = Double(ptr.loadUnaligned(fromByteOffset: 4, as: Float.self))
            let p1x = Double(ptr.loadUnaligned(fromByteOffset: 8, as: Float.self))
            let p1y = Double(ptr.loadUnaligned(fromByteOffset: 12, as: Float.self))
            guard max(p0x, p1x) >= searchRect.minX,
                  min(p0x, p1x) <= searchRect.maxX,
                  max(p0y, p1y) >= searchRect.minY,
                  min(p0y, p1y) <= searchRect.maxY
            else { continue }
            let lengthWorld = Double(ptr.loadUnaligned(fromByteOffset: 24, as: Float.self))
            result.append(RawSeg(
                p0: SIMD2<Double>(p0x, p0y),
                p1: SIMD2<Double>(p1x, p1y),
                lengthWorld: lengthWorld,
                layerIndex: layerIdx
            ))
            if result.count >= maxEvaluatedSegments { return }
        }
    }

    private static func distanceAndClosestPoint(
        from p: SIMD2<Double>,
        a: SIMD2<Double>,
        b: SIMD2<Double>
    ) -> (Double, SIMD2<Double>) {
        let ab = b - a
        let lenSq = simd_length_squared(ab)
        guard lenSq > 1e-12 else {
            return (simd_distance(p, a), a)
        }
        let t = min(max(simd_dot(p - a, ab) / lenSq, 0.0), 1.0)
        let proj = a + ab * t
        return (simd_distance(p, proj), proj)
    }

    private static func bestIntersection(
        among segments: [RawSeg],
        near point: SIMD2<Double>,
        maxDistance: Double
    ) -> SIMD2<Double>? {
        guard segments.count >= 2 else { return nil }
        var bestPoint: SIMD2<Double>?
        var bestDist = maxDistance

        for i in 0..<(segments.count - 1) {
            let s1 = segments[i]
            for j in (i + 1)..<segments.count {
                let s2 = segments[j]
                guard let hit = segmentIntersection(s1.p0, s1.p1, s2.p0, s2.p1) else { continue }
                let dist = simd_distance(point, hit)
                if dist <= bestDist {
                    bestDist = dist
                    bestPoint = hit
                }
            }
        }
        return bestPoint
    }

    private static func segmentIntersection(
        _ p1: SIMD2<Double>,
        _ p2: SIMD2<Double>,
        _ p3: SIMD2<Double>,
        _ p4: SIMD2<Double>
    ) -> SIMD2<Double>? {
        let d1 = p2 - p1
        let d2 = p4 - p3
        let denom = d1.x * d2.y - d1.y * d2.x
        guard abs(denom) > 1e-9 else { return nil }
        let delta = p3 - p1
        let t = (delta.x * d2.y - delta.y * d2.x) / denom
        let u = (delta.x * d1.y - delta.y * d1.x) / denom
        guard t >= -1e-4, t <= 1.0 + 1e-4, u >= -1e-4, u <= 1.0 + 1e-4 else {
            return nil
        }
        // Ignore pure shared-endpoint contacts since endpoint snap handles those cleanly
        if (t < 1e-4 || t > 1.0 - 1e-4) && (u < 1e-4 || u > 1.0 - 1e-4) {
            return nil
        }
        return p1 + d1 * t
    }
}
