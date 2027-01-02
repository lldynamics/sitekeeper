import Foundation
import simd
import SwiftUI

/// Clip original strokes separately from filled contours. New edges along the
/// measurement boundary must never inflate the quantity of pipe or cable.
struct CADZoneClip {
    typealias Point = SIMD2<Double>
    typealias Edge = (Point, Point)
    let points: [Point]
    let bounds: (Point, Point)
    let valid: Bool
    let convex: Bool

    init(_ vertices: [Point]) {
        var ring = vertices
        if ring.count > 1, ring.first == ring.last { ring.removeLast() }
        points = ring
        let lo = ring.reduce(Point(repeating: .infinity)) { simd_min($0, $1) }
        let hi = ring.reduce(Point(repeating: -.infinity)) { simd_max($0, $1) }
        bounds = (lo, hi)
        valid = ring.count >= 3 && ring.count <= 1024 && abs(Self.signedArea(ring)) > 1e-12 && Self.simple(ring)
        let sign = Self.signedArea(ring) < 0 ? -1.0 : 1.0
        convex = valid && ring.indices.allSatisfy { i in
            let b = ring[(i + 1) % ring.count]
            return Self.cross(b - ring[i], ring[(i + 2) % ring.count] - b) * sign >= 0
        }
    }

    static func cross(_ a: Point, _ b: Point) -> Double { a.x * b.y - a.y * b.x }

    static func signedArea(_ ring: [Point]) -> Double {
        guard let p = ring.first, ring.count > 2 else { return 0 }
        return (1..<(ring.count - 1)).reduce(0.0) { $0 + cross(ring[$1] - p, ring[$1 + 1] - p) } / 2
    }

    private static func simple(_ ring: [Point]) -> Bool {
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            guard a != b else { return false }
            for j in (i + 1)..<ring.count where j != i + 1 && (j + 1) % ring.count != i {
                let c = ring[j], d = ring[(j + 1) % ring.count]
                if max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x)
                    || max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) { continue }
                if cross(b-a, c-a) * cross(b-a, d-a) <= 0 && cross(d-c, a-c) * cross(d-c, b-c) <= 0 { return false }
            }
        }
        return true
    }

    func overlaps(_ e: CADEntityMeta) -> Bool {
        Double(e.maxX) >= bounds.0.x && Double(e.maxY) >= bounds.0.y
            && Double(e.minX) <= bounds.1.x && Double(e.minY) <= bounds.1.y
    }

    func encloses(_ e: CADEntityMeta) -> Bool {
        guard convex else { return false }
        for x in [e.minX, e.maxX] {
            for y in [e.minY, e.maxY] where !contains(Point(Double(x), Double(y))) { return false }
        }
        return true
    }

    func segments(layout: CADLayoutSnapshot, visible: Set<UInt16>) -> [Int: [Edge]] {
        guard valid else { return [:] }
        let needed = Set(layout.entities.lazy.filter {
            visible.contains($0.layerIndex) && overlaps($0) && !encloses($0) && [.line, .polyline].contains($0.kind)
        }.map(\.id))
        guard !needed.isEmpty else { return [:] }
        var result: [Int: [Edge]] = [:]
        layout.lineData.withUnsafeBytes { raw in
            let stride = CADLineLayout.stride
            for i in 0..<min(layout.lineCount, raw.count / stride) {
                guard let e = layout.entityMeta(forLineAt: i), needed.contains(e.id) else { continue }
                let p = raw.loadUnaligned(fromByteOffset: i * stride, as: SIMD4<Float>.self)
                result[e.id, default: []].append((Point(Double(p.x), Double(p.y)), Point(Double(p.z), Double(p.w))))
            }
        }
        return result
    }

    private func contains(_ p: Point) -> Bool {
        if CADRoom.contains(p, polygon: points) { return true }
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            if abs(Self.cross(p-a, b-a)) <= 1e-10 * simd_length(b-a), simd_dot(p-a, p-b) <= 0 { return true }
        }
        return false
    }

    func length(_ a: Point, _ b: Point) -> Double {
        let v = b - a
        guard valid, simd_length_squared(v) > 0 else { return 0 }
        var cuts = [0.0, 1.0]
        for i in points.indices {
            let c = points[i], d = points[(i + 1) % points.count]
            let det = Self.cross(v, d-c)
            if det == 0 {
                if Self.cross(c-a, v) == 0 {
                    for p in [c, d] {
                        let t = simd_dot(p-a, v) / simd_length_squared(v)
                        if t > 0 && t < 1 { cuts.append(t) }
                    }
                }
                continue
            }
            let t = Self.cross(c-a, d-c) / det, u = Self.cross(c-a, v) / det
            if t > 0 && t < 1 && u >= 0 && u <= 1 { cuts.append(t) }
        }
        cuts.sort()
        var fraction = 0.0
        for (t, u) in zip(cuts, cuts.dropFirst()) where u > t && contains(a + v * ((t + u) / 2)) {
            fraction += u - t
        }
        return simd_length(v) * fraction
    }

    // A signed triangle fan lets concave zones subtract their exterior lobes.
    func area(_ ring: [Point]) -> Double {
        guard valid else { return 0 }
        var total = 0.0
        for i in 1..<(points.count - 1) {
            let triangle = [points[0], points[i], points[i+1]]
            let sign = Self.signedArea(triangle)
            if sign == 0 { continue }
            var polygon = ring
            for j in triangle.indices {
                guard var a = polygon.last else { break }
                let p = triangle[j], v = triangle[(j + 1) % 3] - p
                var clipped: [Point] = []
                for b in polygon {
                    let sa = Self.cross(v, a-p), sb = Self.cross(v, b-p)
                    if (sa * sign >= 0) != (sb * sign >= 0) { clipped.append(a + (b-a) * (sa / (sa-sb))) }
                    if sb * sign >= 0 { clipped.append(b) }
                    a = b
                }
                polygon = clipped
            }
            total += Self.signedArea(polygon) * (sign > 0 ? 1 : -1)
        }
        return abs(total)
    }

    func measure(_ edges: [Edge], entity: CADEntityMeta) -> (length: Double, area: Double)? {
        guard valid, !edges.isEmpty, edges.count <= 4096 else { return nil }
        let full = edges.reduce(0.0) { $0 + simd_distance($1.0, $1.1) }
        guard abs(full - entity.totalLengthWorld) <= max(1e-6, full * 1e-5) else { return nil }
        let partial = edges.reduce(0.0) { $0 + length($1.0, $1.1) }
        guard entity.areaWorld > 0 else { return (partial, 0) }
        guard let ring = CADRoom.ordered(edges),
              abs(abs(Self.signedArea(ring)) - entity.areaWorld) <= max(1e-6, entity.areaWorld * 1e-5)
        else { return nil }
        return (partial, area(ring))
    }
}
