import Foundation
import simd

enum CADRoom {
    private static let boundarySegmentLimit = 512

    typealias Point = SIMD2<Double>
    private struct VertexIndex {
        let tolSq: Double
        let invTol: Double
        private(set) var nodes: [Point] = []
        private var buckets: [Cell: [Int]] = [:]

        init(tolerance: Double) {
            tolSq = tolerance * tolerance
            invTol = 1.0 / max(tolerance, 1e-9)
        }

        private struct Cell: Hashable {
            let x: Int64
            let y: Int64
        }
        private func cell(for p: Point) -> Cell {
            let qx = floor(p.x * invTol)
            let qy = floor(p.y * invTol)
            return Cell(
                x: Int64(min(max(qx.isFinite ? qx : 0, -1e15), 1e15)),
                y: Int64(min(max(qy.isFinite ? qy : 0, -1e15), 1e15))
            )
        }

        mutating func nodeID(for p: Point) -> Int {
            let c = cell(for: p)
            for dy in Int64(-1)...Int64(1) {
                for dx in Int64(-1)...Int64(1) {
                    if let ids = buckets[Cell(x: c.x + dx, y: c.y + dy)] {
                        for id in ids where simd_length_squared(nodes[id] - p) <= tolSq {
                            return id
                        }
                    }
                }
            }
            let id = nodes.count
            nodes.append(p)
            buckets[c, default: []].append(id)
            return id
        }
    }

    static func contains(_ point: Point, polygon: [Point]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var a = polygon[polygon.count - 1]
        for b in polygon {
            if (a.y > point.y) != (b.y > point.y),
               point.x - a.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) {
                inside.toggle()
            }
            a = b
        }
        return inside
    }

    // Geometry arrives in tile order. Cluster endpoints within tolerance via 3x3 cell lookup
    // so tiny export gaps never split across quantization rounding boundaries.
    static func ordered(_ edges: [(Point, Point)]) -> [Point]? {
        guard !edges.isEmpty, edges.count >= 3, edges.count <= 4096 else { return nil }
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for (a, b) in edges {
            minX = min(minX, a.x, b.x)
            minY = min(minY, a.y, b.y)
            maxX = max(maxX, a.x, b.x)
            maxY = max(maxY, a.y, b.y)
        }
        let span = max(hypot(maxX - minX, maxY - minY), 1.0)
        let tol = max(span * 1e-5, 1e-4)
        var vertices = VertexIndex(tolerance: tol)
        var graph = [Int: [Int]]()
        var firstKey: Int?
        for (a, b) in edges {
            let ka = vertices.nodeID(for: a)
            let kb = vertices.nodeID(for: b)
            guard ka != kb else { continue }
            if firstKey == nil { firstKey = ka }
            graph[ka, default: []].append(kb)
            graph[kb, default: []].append(ka)
        }
        guard let start = firstKey, graph.count >= 3, graph.values.allSatisfy({ $0.count == 2 }) else { return nil }
        var path = [vertices.nodes[start]]
        var keys = [start]
        var last: Int?
        var current = start
        while let next = graph[current]?.first(where: { $0 != last }), keys.count <= graph.count {
            if next == start { return keys.count == graph.count ? path : nil }
            path.append(vertices.nodes[next])
            keys.append(next)
            last = current
            current = next
        }
        return nil
    }

    static func contour(
        at point: Point,
        layout: CADLayoutSnapshot,
        visible: Set<UInt16>,
        spatialIndex: CADSpatialIndex? = nil
    ) -> [Point]? {
        if let polylineRoom = closedPolylineContour(at: point, layout: layout, visible: visible, spatialIndex: spatialIndex) {
            return polylineRoom
        }
        guard !Task.isCancelled else { return nil }
        return traceClosedLineBoundary(at: point, layout: layout, visible: visible, spatialIndex: spatialIndex)
    }

    private static func closedPolylineContour(
        at point: Point,
        layout: CADLayoutSnapshot,
        visible: Set<UInt16>,
        spatialIndex: CADSpatialIndex?
    ) -> [Point]? {
        let candidates = layout.entities.filter {
            $0.kind == .polyline && $0.isClosed && visible.contains($0.layerIndex)
                && $0.areaWorld > 0 && $0.boundsRect.contains(CGPoint(x: point.x, y: point.y))
        }.sorted { $0.areaWorld < $1.areaWorld }.prefix(64)
        guard !candidates.isEmpty else { return nil }
        let ids = Set(candidates.map(\.id))
        var unionRect = CGRect.null
        for candidate in candidates {
            unionRect = unionRect.union(candidate.boundsRect)
        }
        let candidateIndices = spatialIndex?.candidateLineIndices(in: unionRect.insetBy(dx: -1.0, dy: -1.0), limit: 64_000)
        let edges = polylineEdges(layout: layout, ids: ids, candidateIndices: candidateIndices)
        guard !Task.isCancelled else { return nil }
        for e in candidates {
            if let path = ordered(edges[e.id] ?? []), contains(point, polygon: path) { return path }
        }
        return nil
    }

    private static func polylineEdges(layout: CADLayoutSnapshot, ids: Set<Int>, candidateIndices: [Int]?) -> [Int: [(Point, Point)]] {
        var edges = [Int: [(Point, Point)]]()
        layout.lineData.withUnsafeBytes { bytes in
            let stride = CADLineLayout.stride
            let total = min(layout.lineCount, bytes.count / stride)
            let inspect: (Int) -> Void = { idx in
                guard idx >= 0, idx < total,
                      let id = layout.entityMeta(forLineAt: idx)?.id, ids.contains(id),
                      (edges[id]?.count ?? 0) <= 4096 else { return }
                let v = bytes.loadUnaligned(fromByteOffset: idx * stride, as: SIMD4<Float>.self)
                edges[id, default: []].append((Point(Double(v.x), Double(v.y)), Point(Double(v.z), Double(v.w))))
            }
            if let candidateIndices, candidateIndices.count < 64_000 {
                for (step, idx) in candidateIndices.enumerated() {
                    if step.isMultiple(of: 1024), Task.isCancelled { return }
                    inspect(idx)
                }
            } else {
                for idx in 0..<total {
                    if idx.isMultiple(of: 1024), Task.isCancelled { return }
                    inspect(idx)
                }
            }
        }
        return edges
    }
}

extension CADRoom {
    /// Traces the minimal enclosed cycle around `point` formed by independent visible LINE / POLYLINE walls
    /// (including intersecting T-junctions and X-crossings) using half-edge left-turn face traversal.
    static func traceClosedLineBoundary(
        at point: Point,
        layout: CADLayoutSnapshot,
        visible: Set<UInt16>,
        spatialIndex: CADSpatialIndex? = nil
    ) -> [Point]? {
        let span = max(layout.span, 1.0)
        guard span.isFinite, point.x.isFinite, point.y.isFinite else { return nil }
        let tol = max(span * 1e-5, 1e-4)
        // Start near the picked point; a quarter-sheet query can contain many unrelated rooms.
        var radius = span / 1024
        let index = spatialIndex ?? (layout.lineCount > 2000 ? CADSpatialIndex(layout: layout) : nil)
        while radius <= span, !Task.isCancelled {
            let segments = collectLocalBoundarySegments(
                around: point, layout: layout, visible: visible, spatialIndex: index, radius: radius
            )
            guard segments.count <= boundarySegmentLimit else { return nil }
            if segments.count >= 3,
               let cycle = traceCycle(at: point, segments: segments, tolerance: tol),
               cycle.allSatisfy({ max(abs($0.x - point.x), abs($0.y - point.y)) <= radius + tol }) {
                return cycle
            }
            radius *= 2
        }
        return nil
    }

    private static func traceCycle(at point: Point, segments localSegments: [(Point, Point)], tolerance tol: Double) -> [Point]? {
        let splitSegments = splitIntersectingSegments(localSegments, tolerance: tol)
        guard splitSegments.count >= 3, !Task.isCancelled else { return nil }
        let (nodes, adj) = buildPlanarGraph(from: splitSegments, tolerance: tol)
        guard nodes.count >= 3, let seed = findRightwardSeedEdge(from: point, nodes: nodes, adj: adj) else {
            return nil
        }
        guard let cycle = walkMinimalLeftTurnCycle(start: seed.u, next: seed.v, nodes: nodes, adj: adj),
              cycle.count >= 3,
              contains(point, polygon: cycle) else {
            return nil
        }
        return cycle
    }

    private static func collectLocalBoundarySegments(
        around point: Point,
        layout: CADLayoutSnapshot,
        visible: Set<UInt16>,
        spatialIndex: CADSpatialIndex?,
        radius: Double
    ) -> [(Point, Point)] {
        let searchRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )
        let maxSegments = boundarySegmentLimit + 1 // Reserve a sentinel so a clipped boundary cannot masquerade as complete.
        var segments: [(Point, Point)] = []
        layout.lineData.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            let stride = CADLineLayout.stride
            let total = min(layout.lineCount, bytes.count / stride)
            let inspect: (Int) -> Void = { idx in
                guard idx >= 0, idx < total, segments.count < maxSegments else { return }
                let ptr = base.advanced(by: idx * stride)
                let layer = UInt16(littleEndian: ptr.loadUnaligned(fromByteOffset: 28, as: UInt16.self))
                guard visible.contains(layer) else { return }
                let p = ptr.loadUnaligned(fromByteOffset: 0, as: SIMD4<Float>.self)
                let a = Point(Double(p.x), Double(p.y))
                let b = Point(Double(p.z), Double(p.w))
                guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite,
                      simd_length_squared(b - a) > 1e-10 else { return }
                if max(a.x, b.x) >= searchRect.minX, min(a.x, b.x) <= searchRect.maxX,
                   max(a.y, b.y) >= searchRect.minY, min(a.y, b.y) <= searchRect.maxY {
                    segments.append((a, b))
                }
            }
            if let indices = spatialIndex?.candidateLineIndices(in: searchRect, limit: 4_001), indices.count <= 4_000 {
                for idx in indices {
                    if segments.count == maxSegments || Task.isCancelled { break }
                    inspect(idx)
                }
            } else {
                for idx in 0..<total {
                    if segments.count == maxSegments || Task.isCancelled { break }
                    inspect(idx)
                }
            }
        }
        return segments
    }

    private static func splitIntersectingSegments(
        _ segments: [(Point, Point)],
        tolerance: Double
    ) -> [(Point, Point)] {
        guard segments.count <= boundarySegmentLimit else { return [] }
        var params = [[Double]](repeating: [0.0, 1.0], count: segments.count)
        let eps = 1e-7
        for i in 0..<segments.count {
            guard !Task.isCancelled else { return [] }
            let (a0, a1) = segments[i]
            let dA = a1 - a0
            let minAx = min(a0.x, a1.x) - tolerance, maxAx = max(a0.x, a1.x) + tolerance
            let minAy = min(a0.y, a1.y) - tolerance, maxAy = max(a0.y, a1.y) + tolerance
            for j in (i + 1)..<segments.count {
                let (b0, b1) = segments[j]
                if max(b0.x, b1.x) < minAx || min(b0.x, b1.x) > maxAx
                    || max(b0.y, b1.y) < minAy || min(b0.y, b1.y) > maxAy {
                    continue
                }
                let dB = b1 - b0
                let denom = dA.x * dB.y - dA.y * dB.x
                guard abs(denom) > 1e-12 else { continue }
                let diff = b0 - a0
                let t = (diff.x * dB.y - diff.y * dB.x) / denom
                let u = (diff.x * dA.y - diff.y * dA.x) / denom
                guard t >= -eps, t <= 1.0 + eps, u >= -eps, u <= 1.0 + eps else { continue }
                if t > eps && t < 1.0 - eps { params[i].append(t) }
                if u > eps && u < 1.0 - eps { params[j].append(u) }
            }
        }
        return fragments(segments, parameters: params, tolerance: tolerance)
    }

    private static func fragments(_ segments: [(Point, Point)], parameters params: [[Double]], tolerance: Double) -> [(Point, Point)] {
        var output: [(Point, Point)] = []
        output.reserveCapacity(segments.count)
        for i in 0..<segments.count {
            guard !Task.isCancelled else { return [] }
            let (a0, a1) = segments[i]
            let sorted = params[i].sorted()
            var prev = sorted[0]
            for next in sorted.dropFirst() where next - prev > 1e-6 {
                let p0 = a0 + (a1 - a0) * prev
                let p1 = a0 + (a1 - a0) * next
                if simd_distance(p0, p1) > tolerance * 0.5 {
                    output.append((p0, p1))
                }
                prev = next
            }
        }
        return output
    }

    private static func buildPlanarGraph(
        from segments: [(Point, Point)],
        tolerance: Double
    ) -> (nodes: [Point], adj: [[Int]]) {
        var vertices = VertexIndex(tolerance: tolerance)
        var edgeSet = Set<UInt64>()
        var adj: [[Int]] = []
        for (a, b) in segments {
            let u = vertices.nodeID(for: a)
            let v = vertices.nodeID(for: b)
            guard u != v else { continue }
            if adj.count < vertices.nodes.count {
                adj.append(contentsOf: repeatElement([], count: vertices.nodes.count - adj.count))
            }
            let key = (UInt64(min(u, v)) << 32) | UInt64(max(u, v))
            guard edgeSet.insert(key).inserted else { continue }
            adj[u].append(v)
            adj[v].append(u)
        }
        return (vertices.nodes, adj)
    }

    private static func findRightwardSeedEdge(
        from point: Point,
        nodes: [Point],
        adj: [[Int]]
    ) -> (u: Int, v: Int)? {
        var best: (dist: Double, u: Int, v: Int)?
        for u in adj.indices {
            let pu = nodes[u]
            for v in adj[u] where u < v {
                let pv = nodes[v]
                guard (pu.y > point.y) != (pv.y > point.y) else { continue }
                let hitX = pu.x + (point.y - pu.y) * (pv.x - pu.x) / (pv.y - pu.y)
                let dx = hitX - point.x
                guard dx > 1e-9 else { continue }
                if best == nil || dx < best!.dist {
                    // Orient directed edge so `point` lies on its left side (CCW interior).
                    let directed = pv.y > pu.y ? (u, v) : (v, u)
                    best = (dx, directed.0, directed.1)
                }
            }
        }
        return best.map { ($0.u, $0.v) }
    }

    private static func walkMinimalLeftTurnCycle(
        start: Int,
        next firstNext: Int,
        nodes: [Point],
        adj: [[Int]]
    ) -> [Point]? {
        var polygon: [Point] = [nodes[start]]
        var prev = start
        var curr = firstNext
        let maxSteps = boundarySegmentLimit
        for _ in 0..<maxSteps {
            if curr == start {
                return polygon.count >= 3 ? polygon : nil
            }
            polygon.append(nodes[curr])
            let incoming = nodes[prev] - nodes[curr]
            let inAngle = atan2(incoming.y, incoming.x)
            var chosen: (id: Int, ccwDelta: Double)?
            for neighbor in adj[curr] where neighbor != prev {
                let outgoing = nodes[neighbor] - nodes[curr]
                let outAngle = atan2(outgoing.y, outgoing.x)
                // Choose the clockwise-most outgoing turn relative to incoming vector so the interior stays on the left.
                var delta = inAngle - outAngle
                while delta <= 1e-9 { delta += .pi * 2.0 }
                while delta > .pi * 2.0 + 1e-9 { delta -= .pi * 2.0 }
                if chosen == nil || delta < chosen!.ccwDelta {
                    chosen = (neighbor, delta)
                }
            }
            guard let nextVertex = chosen?.id else { return nil }
            prev = curr
            curr = nextVertex
        }
        return nil
    }
}
