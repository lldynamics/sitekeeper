import CoreGraphics
import Foundation
import simd

extension CADSpatialIndex {
    static func extractCenterAnchors(
        from layout: CADLayoutSnapshot,
        lineCount: Int
    ) -> [CADCenterAnchor] {
        guard !layout.entities.isEmpty else { return [] }
        var anchors: [CADCenterAnchor] = []
        var arcEntityIDs: [Int: CADEntityMeta] = [:]
        for entity in layout.entities {
            if entity.kind == .circle {
                let center = SIMD2<Double>(
                    Double(entity.minX + entity.maxX) * 0.5,
                    Double(entity.minY + entity.maxY) * 0.5
                )
                let radius = entity.radiusWorld > 0
                    ? entity.radiusWorld
                    : Double(entity.maxX - entity.minX) * 0.5
                if radius > 1e-6 {
                    anchors.append(CADCenterAnchor(
                        center: center,
                        radius: radius,
                        layerIndex: entity.layerIndex,
                        entityId: entity.id
                    ))
                }
            } else if entity.kind == .arc {
                arcEntityIDs[entity.id] = entity
            }
        }
        if !arcEntityIDs.isEmpty {
            anchors.append(contentsOf: extractArcCenters(layout: layout, lineCount: lineCount, arcs: arcEntityIDs))
        }
        return anchors
    }

    private static func extractArcCenters(
        layout: CADLayoutSnapshot,
        lineCount: Int,
        arcs: [Int: CADEntityMeta]
    ) -> [CADCenterAnchor] {
        guard layout.lineEntityData.count >= lineCount * 4 else { return [] }
        // Segments from Rust are spatially reordered, so collect vertices per arc and pick
        // three well-separated non-collinear vertices for stable circumcenter reconstruction.
        var verticesByArc: [Int: [SIMD2<Double>]] = [:]
        layout.lineEntityData.withUnsafeBytes { entityRaw in
            layout.lineData.withUnsafeBytes { lineRaw in
                guard let eBase = entityRaw.baseAddress, let lBase = lineRaw.baseAddress else { return }
                for idx in 0..<lineCount {
                    let eid = Int(eBase.loadUnaligned(fromByteOffset: idx * 4, as: UInt32.self))
                    guard arcs[eid] != nil else { continue }
                    let lPtr = lBase.advanced(by: idx * CADLineLayout.stride)
                    let p0 = SIMD2<Double>(
                        Double(lPtr.loadUnaligned(fromByteOffset: 0, as: Float.self)),
                        Double(lPtr.loadUnaligned(fromByteOffset: 4, as: Float.self))
                    )
                    let p1 = SIMD2<Double>(
                        Double(lPtr.loadUnaligned(fromByteOffset: 8, as: Float.self)),
                        Double(lPtr.loadUnaligned(fromByteOffset: 12, as: Float.self))
                    )
                    guard p0.x.isFinite, p0.y.isFinite, p1.x.isFinite, p1.y.isFinite else { continue }
                    if (verticesByArc[eid]?.count ?? 0) < 64 {
                        verticesByArc[eid, default: []].append(p0)
                        verticesByArc[eid, default: []].append(p1)
                    }
                }
            }
        }
        return verticesByArc.compactMap { eid, points in
            guard let meta = arcs[eid],
                  let triple = wellSeparatedTriple(from: points),
                  let (center, radius) = circumcenter(triple.0, triple.1, triple.2),
                  radius > 1e-6
            else { return nil }
            return CADCenterAnchor(center: center, radius: radius, layerIndex: meta.layerIndex, entityId: eid)
        }
    }

    private static func wellSeparatedTriple(
        from points: [SIMD2<Double>]
    ) -> (SIMD2<Double>, SIMD2<Double>, SIMD2<Double>)? {
        guard points.count >= 3 else { return nil }
        let p0 = points[0]
        var a = p0
        var maxDistA = -1.0
        for p in points {
            let d = simd_distance_squared(p0, p)
            if d > maxDistA {
                maxDistA = d
                a = p
            }
        }
        var b = a
        var maxDistB = -1.0
        for p in points {
            let d = simd_distance_squared(a, p)
            if d > maxDistB {
                maxDistB = d
                b = p
            }
        }
        guard maxDistB > 1e-12 else { return nil }
        var c = b
        var maxCross = 0.0
        let ab = b - a
        for p in points {
            let ap = p - a
            let area2 = abs(ab.x * ap.y - ab.y * ap.x)
            if area2 > maxCross {
                maxCross = area2
                c = p
            }
        }
        guard maxCross > 1e-9 else { return nil }
        return (a, b, c)
    }

    private static func circumcenter(
        _ a: SIMD2<Double>,
        _ b: SIMD2<Double>,
        _ c: SIMD2<Double>
    ) -> (SIMD2<Double>, Double)? {
        let d = 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
        guard abs(d) > 1e-9 else { return nil }
        let aSq = a.x * a.x + a.y * a.y
        let bSq = b.x * b.x + b.y * b.y
        let cSq = c.x * c.x + c.y * c.y
        let ux = (aSq * (b.y - c.y) + bSq * (c.y - a.y) + cSq * (a.y - b.y)) / d
        let uy = (aSq * (c.x - b.x) + bSq * (a.x - c.x) + cSq * (b.x - a.x)) / d
        let center = SIMD2<Double>(ux, uy)
        let radius = simd_distance(center, a)
        guard center.x.isFinite, center.y.isFinite, radius.isFinite else { return nil }
        return (center, radius)
    }
}
