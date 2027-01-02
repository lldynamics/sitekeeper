import CoreGraphics
import Foundation
import simd

struct CADSegmentHit: Equatable, Sendable {
    let p0: SIMD2<Double>
    let p1: SIMD2<Double>
    let layerIndex: UInt16
    let lengthWorld: Double
    let distanceWorld: Double
    let lineIndex: Int
    let entity: CADEntityMeta?

    init(
        p0: SIMD2<Double>,
        p1: SIMD2<Double>,
        layerIndex: UInt16,
        lengthWorld: Double,
        distanceWorld: Double,
        lineIndex: Int = -1,
        entity: CADEntityMeta? = nil
    ) {
        self.p0 = p0
        self.p1 = p1
        self.layerIndex = layerIndex
        self.lengthWorld = lengthWorld
        self.distanceWorld = distanceWorld
        self.lineIndex = lineIndex
        self.entity = entity
    }
}

enum CADSnapKind: String, Equatable, Sendable {
    case endpoint
    case midpoint
    case intersection
    case perpendicular
    case center
    case polar
    case nearest

    var localizedTitle: String {
        switch self {
        case .endpoint: return AppLocalization.string("cad_snap_endpoint")
        case .midpoint: return AppLocalization.string("cad_snap_midpoint")
        case .intersection: return AppLocalization.string("cad_snap_intersection")
        case .perpendicular: return AppLocalization.string("cad_snap_perpendicular")
        case .center: return AppLocalization.string("cad_snap_center")
        case .polar: return AppLocalization.string("cad_snap_polar")
        case .nearest: return AppLocalization.string("cad_snap_nearest")
        }
    }
}

struct CADSnapMask: OptionSet, Codable, Equatable, Sendable {
    let rawValue: UInt8

    static let endpoint = CADSnapMask(rawValue: 1 << 0)
    static let midpoint = CADSnapMask(rawValue: 1 << 1)
    static let intersection = CADSnapMask(rawValue: 1 << 2)
    static let perpendicular = CADSnapMask(rawValue: 1 << 3)
    static let center = CADSnapMask(rawValue: 1 << 4)
    static let polar = CADSnapMask(rawValue: 1 << 5)
    static let nearest = CADSnapMask(rawValue: 1 << 6)
    static let all: CADSnapMask = [.endpoint, .midpoint, .intersection, .perpendicular, .center, .polar, .nearest]
}

struct CADSnapTarget: Equatable, Sendable {
    let point: SIMD2<Double>
    let kind: CADSnapKind
    var guideOrigin: SIMD2<Double>?

    init(point: SIMD2<Double>, kind: CADSnapKind, guideOrigin: SIMD2<Double>? = nil) {
        self.point = point
        self.kind = kind
        self.guideOrigin = guideOrigin
    }
}

enum AppCADGeometryQuery {
    static func hitTestSegment(
        worldPoint: SIMD2<Double>,
        maxWorldDistance: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>,
        spatialIndex: CADSpatialIndex? = nil
    ) -> CADSegmentHit? {
        let candidates = candidateSegments(
            near: worldPoint,
            radius: maxWorldDistance,
            layout: layout,
            visibleLayers: visibleLayers,
            spatialIndex: spatialIndex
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
                    distanceWorld: dist,
                    lineIndex: seg.lineIndex,
                    entity: layout.entityMeta(forLineAt: seg.lineIndex)
                )
            }
        }
        return best
    }

    static func findSnapTarget(
        worldPoint: SIMD2<Double>,
        maxWorldDistance: Double,
        layout: CADLayoutSnapshot,
        visibleLayers: Set<UInt16>,
        anchorPoint: SIMD2<Double>? = nil,
        orthoEnabled: Bool = false,
        spatialIndex: CADSpatialIndex? = nil,
        snapMask: CADSnapMask = .all
    ) -> CADSnapTarget? {
        let candidates = candidateSegments(
            near: worldPoint,
            radius: maxWorldDistance,
            layout: layout,
            visibleLayers: visibleLayers,
            spatialIndex: spatialIndex
        )
        if let geomSnap = findGeometrySnap(
            worldPoint: worldPoint,
            maxWorldDistance: maxWorldDistance,
            candidates: candidates,
            visibleLayers: visibleLayers,
            anchorPoint: anchorPoint,
            spatialIndex: spatialIndex,
            snapMask: snapMask
        ) {
            return geomSnap
        }
        if orthoEnabled, let anchorPoint {
            return polarSnapTarget(
                worldPoint: worldPoint,
                anchor: anchorPoint,
                maxDeviation: maxWorldDistance * 2.5,
                alwaysLock: true
            )
        }
        if snapMask.contains(.nearest),
           let nearest = closestNearestPoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance) {
            return nearest
        }
        if snapMask.contains(.polar), let anchorPoint {
            return polarSnapTarget(
                worldPoint: worldPoint,
                anchor: anchorPoint,
                maxDeviation: maxWorldDistance * 0.45,
                alwaysLock: false
            )
        }
        return nil
    }
}

extension AppCADGeometryQuery {
    private static func findGeometrySnap(
        worldPoint: SIMD2<Double>,
        maxWorldDistance: Double,
        candidates: [RawSeg],
        visibleLayers: Set<UInt16>,
        anchorPoint: SIMD2<Double>?,
        spatialIndex: CADSpatialIndex?,
        snapMask: CADSnapMask
    ) -> CADSnapTarget? {
        let ep = snapMask.contains(.endpoint)
            ? closestEndpoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance)
            : nil
        if let ep, ep.dist <= maxWorldDistance * 0.85 {
            return CADSnapTarget(point: ep.point, kind: .endpoint)
        }
        if snapMask.contains(.intersection) {
            let sortedForIntersection = Array(
                candidates
                    .sorted { distanceAndClosestPoint(from: worldPoint, a: $0.p0, b: $0.p1).0 < distanceAndClosestPoint(from: worldPoint, a: $1.p0, b: $1.p1).0 }
                    .prefix(48)
            )
            if let inter = bestIntersection(among: sortedForIntersection, near: worldPoint, maxDistance: maxWorldDistance * 0.85) {
                return CADSnapTarget(point: inter, kind: .intersection)
            }
        }
        if snapMask.contains(.center),
           let centerAnchor = spatialIndex?.nearestCenterAnchor(
               to: worldPoint,
               maxDistance: maxWorldDistance * 0.85,
               visibleLayers: visibleLayers
           ) {
            return CADSnapTarget(point: centerAnchor.center, kind: .center)
        }
        if snapMask.contains(.perpendicular),
           let anchorPoint,
           let perp = closestPerpendicularFoot(
               fromAnchor: anchorPoint,
               nearCursor: worldPoint,
               in: candidates,
               maxDistance: maxWorldDistance * 0.85
           ) {
            return CADSnapTarget(point: perp.point, kind: .perpendicular, guideOrigin: anchorPoint)
        }
        if snapMask.contains(.midpoint),
           let mid = closestMidpoint(to: worldPoint, in: candidates, maxDistance: maxWorldDistance * 0.80) {
            return CADSnapTarget(point: mid.point, kind: .midpoint)
        }
        if let ep {
            return CADSnapTarget(point: ep.point, kind: .endpoint)
        }
        return nil
    }

    private static func closestPerpendicularFoot(
        fromAnchor anchor: SIMD2<Double>,
        nearCursor cursor: SIMD2<Double>,
        in segments: [RawSeg],
        maxDistance: Double
    ) -> (point: SIMD2<Double>, dist: Double)? {
        var best: (point: SIMD2<Double>, dist: Double)?
        for seg in segments {
            let ab = seg.p1 - seg.p0
            let lenSq = simd_length_squared(ab)
            guard lenSq > 1e-10 else { continue }
            let t = simd_dot(anchor - seg.p0, ab) / lenSq
            guard t >= 0.0, t <= 1.0 else { continue }
            let foot = seg.p0 + ab * t
            guard simd_distance(anchor, foot) > maxDistance * 0.25 else { continue }
            let cursorDist = simd_distance(cursor, foot)
            if cursorDist <= maxDistance, best == nil || cursorDist < best!.dist {
                best = (foot, cursorDist)
            }
        }
        return best
    }

    private static func polarSnapTarget(
        worldPoint: SIMD2<Double>,
        anchor: SIMD2<Double>,
        maxDeviation: Double,
        alwaysLock: Bool
    ) -> CADSnapTarget? {
        let delta = worldPoint - anchor
        let dist = simd_length(delta)
        guard dist > 1e-6 else { return nil }
        let angle = atan2(delta.y, delta.x)
        let step = Double.pi / 4.0 // 0, 45, 90, 135, 180...
        let snappedAngle = (angle / step).rounded() * step
        let dir = SIMD2<Double>(cos(snappedAngle), sin(snappedAngle))
        let projectedDist = simd_dot(delta, dir)
        guard projectedDist > 0 else { return nil }
        let snappedPoint = anchor + dir * projectedDist
        let deviation = simd_distance(worldPoint, snappedPoint)
        if alwaysLock || deviation <= maxDeviation {
            return CADSnapTarget(point: snappedPoint, kind: .polar, guideOrigin: anchor)
        }
        return nil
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
        if (t < 1e-4 || t > 1.0 - 1e-4) && (u < 1e-4 || u > 1.0 - 1e-4) {
            return nil
        }
        return p1 + d1 * t
    }
}

extension AppCADGeometryQuery {
    static func alternatives(at point: SIMD2<Double>, radius: Double, layout: CADLayoutSnapshot,
                             visible: Set<UInt16>, index: CADSpatialIndex?) -> [CADSnapTarget] {
        let segments = candidateSegments(near: point, radius: radius, layout: layout, visibleLayers: visible, spatialIndex: index)
        var seen = Set<SIMD2<Double>>()
        var choices: [CADSnapTarget] = []
        for s in segments {
            for p in [s.p0, s.p1, (s.p0 + s.p1) * 0.5] where simd_distance(point, p) <= radius {
                if seen.insert(p).inserted { choices.append(CADSnapTarget(point: p, kind: p == s.p0 || p == s.p1 ? .endpoint : .midpoint)) }
            }
        }
        return Array(choices.sorted { simd_distance($0.point, point) < simd_distance($1.point, point) }.prefix(16))
    }
}
