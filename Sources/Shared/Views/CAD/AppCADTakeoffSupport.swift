import Foundation
import simd
import SwiftUI

enum CADTakeoffMetric: String, CaseIterable, Sendable {
    case length
    case area

    var localizedTitle: String {
        switch self {
        case .length: return AppLocalization.string("cad_takeoff_metric_length")
        case .area: return AppLocalization.string("cad_takeoff_metric_area")
        }
    }

    var unitSymbol: String {
        switch self {
        case .length: return "m"
        case .area: return "m²"
        }
    }
}

struct CADLayerTakeoffSummary: Identifiable, Hashable, Sendable {
    let id: UInt16
    let layerName: String
    let colorDarkRGBA: UInt32
    let colorLightRGBA: UInt32
    let entityCount: Int
    let blockCount: Int
    let totalLengthMeters: Double
    let totalAreaSquareMeters: Double

    func displayColor(isDarkBackground: Bool) -> Color {
        CADLayerInfo(
            id: id,
            name: layerName,
            colorDarkRGBA: colorDarkRGBA,
            colorLightRGBA: colorLightRGBA,
            defaultVisible: true
        ).displayColor(isDarkBackground: isDarkBackground)
    }

    func quantity(for metric: CADTakeoffMetric) -> Double {
        switch metric {
        case .length: return totalLengthMeters
        case .area: return totalAreaSquareMeters
        }
    }
}

struct CADTakeoffReport: Equatable, Sendable {
    let layerSummaries: [CADLayerTakeoffSummary]
    let blockSummaries: [CADBlockSummaryGroup]
    let totalLengthMeters: Double
    let totalAreaSquareMeters: Double
    let totalEntityCount: Int
    let totalBlockInstances: Int
    var duplicateCount: Int = 0
    var isZoneFiltered: Bool = false
    var excludedCount = 0

    var isEmpty: Bool {
        layerSummaries.isEmpty && blockSummaries.isEmpty
    }
}

enum CADTakeoffBuilder {
    private struct MutableLayerBucket {
        var entityCount = 0
        var blockCount = 0
        var totalLengthWorld = 0.0
        var totalAreaWorld = 0.0
    }

    static func build(
        layout: CADLayoutSnapshot,
        layers: [CADLayerInfo],
        visibleLayers: Set<UInt16>,
        insunits: Int16,
        calibrationFactor: Double,
        zonePolygon: [SIMD2<Double>] = []
    ) -> CADTakeoffReport {
        let useZone = zonePolygon.count >= 3
        var buckets: [UInt16: MutableLayerBucket] = [:]
        let duplicates = duplicateLines(layout)
        let zone = useZone ? CADZoneClip(zonePolygon) : nil
        let segments = zone?.segments(layout: layout, visible: visibleLayers) ?? [:]
        var excluded = 0
        for entity in layout.entities where visibleLayers.contains(entity.layerIndex) {
            guard !duplicates.contains(entity.id), [.line, .polyline, .circle, .arc, .ellipse, .spline, .hatch].contains(entity.kind) else { continue }
            var length = entity.kind == .hatch ? 0 : entity.totalLengthWorld
            var area = entity.areaWorld
            if let zone {
                guard zone.overlaps(entity) else { continue }
                if !zone.encloses(entity) {
                    guard let parts = segments[entity.id],
                          let result = zone.measure(parts, entity: entity) else {
                        excluded += 1
                        continue
                    }
                    length = result.length
                    area = result.area
                    if length <= 0 && area <= 0 { continue }
                }
            }
            var bucket = buckets[entity.layerIndex] ?? MutableLayerBucket()
            bucket.entityCount += 1
            if length.isFinite, length > 0 { bucket.totalLengthWorld += length }
            if area.isFinite, area > 0 { bucket.totalAreaWorld += area }
            buckets[entity.layerIndex] = bucket
        }

        let filteredInserts: [CADBlockInsertItem] = useZone
            ? layout.blockInserts.filter { CADRoom.contains(SIMD2<Double>(Double($0.posX), Double($0.posY)), polygon: zonePolygon) }
            : layout.blockInserts
        let blockSummaries = CADBlockSummaryGroup.summarize(filteredInserts, visibleLayers: visibleLayers)
        for insert in filteredInserts where visibleLayers.contains(insert.layerIndex) {
            var bucket = buckets[insert.layerIndex] ?? MutableLayerBucket()
            bucket.blockCount += 1
            buckets[insert.layerIndex] = bucket
        }

        let summaries = layerSummaries(buckets, layers: layers, insunits: insunits, calibrationFactor: calibrationFactor)
        return CADTakeoffReport(
            layerSummaries: summaries,
            blockSummaries: blockSummaries,
            totalLengthMeters: summaries.reduce(0) { $0 + $1.totalLengthMeters },
            totalAreaSquareMeters: summaries.reduce(0) { $0 + $1.totalAreaSquareMeters },
            totalEntityCount: summaries.reduce(0) { $0 + $1.entityCount },
            totalBlockInstances: blockSummaries.reduce(0) { $0 + $1.count },
            duplicateCount: duplicates.count,
            isZoneFiltered: useZone,
            excludedCount: excluded
        )
    }

    private static func layerSummaries(_ buckets: [UInt16: MutableLayerBucket], layers: [CADLayerInfo],
                                       insunits: Int16, calibrationFactor: Double) -> [CADLayerTakeoffSummary] {
        let layerLookup = Dictionary(
            layers.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let metersScale = CADMeasurementUnit.meters.convert(
            worldLength: 1.0,
            insunits: insunits,
            calibrationFactor: calibrationFactor
        )
        let areaScale = metersScale * metersScale

        return buckets.map { layerID, bucket in
            let info = layerLookup[layerID]
            return CADLayerTakeoffSummary(
                id: layerID,
                layerName: info?.name ?? "Layer \(layerID)",
                colorDarkRGBA: info?.colorDarkRGBA ?? 0xFFFF_FFFF,
                colorLightRGBA: info?.colorLightRGBA ?? 0xFF00_0000,
                entityCount: bucket.entityCount,
                blockCount: bucket.blockCount,
                totalLengthMeters: bucket.totalLengthWorld * metersScale,
                totalAreaSquareMeters: bucket.totalAreaWorld * areaScale
            )
        }
        .sorted { lhs, rhs in
            if abs(lhs.totalLengthMeters - rhs.totalLengthMeters) > 1e-3 {
                return lhs.totalLengthMeters > rhs.totalLengthMeters
            }
            if abs(lhs.totalAreaSquareMeters - rhs.totalAreaSquareMeters) > 1e-3 {
                return lhs.totalAreaSquareMeters > rhs.totalAreaSquareMeters
            }
            return lhs.entityCount > rhs.entityCount
        }
    }

    private struct CellKey: Hashable {
        let layer: UInt16
        let mx: Int64
        let my: Int64
    }
    private struct Entry {
        let entityID: Int
        let p0: SIMD2<Double>
        let p1: SIMD2<Double>
    }

    // Compare endpoints within tolerance via 3x3 cell buckets so near-duplicate / reversed lines
    // never miss across quantization rounding boundaries while crossing diagonals stay distinct.
    private static func duplicateLines(_ layout: CADLayoutSnapshot) -> Set<Int> {
        let tol = max(layout.span * 1e-5, 1e-4)
        let tolSq = tol * tol
        let invTol = 1.0 / tol
        func cell(_ v: Double) -> Int64 {
            let d = floor(v * invTol)
            guard d.isFinite else { return 0 }
            return Int64(min(max(d, -1e15), 1e15))
        }
        var buckets = [CellKey: [Entry]]()
        var duplicates = Set<Int>()
        layout.lineData.withUnsafeBytes { raw in
            let stride = CADLineLayout.stride
            for i in 0..<min(layout.lineCount, raw.count / stride) {
                if i.isMultiple(of: 1024), Task.isCancelled { return }
                guard let e = layout.entityMeta(forLineAt: i), e.kind == .line else { continue }
                let p = raw.loadUnaligned(fromByteOffset: i * stride, as: SIMD4<Float>.self)
                let a = SIMD2<Double>(Double(p.x), Double(p.y))
                let b = SIMD2<Double>(Double(p.z), Double(p.w))
                let mx = cell((a.x + b.x) * 0.5)
                let my = cell((a.y + b.y) * 0.5)
                var matchedExisting = false
                search: for dy in Int64(-1)...Int64(1) {
                    for dx in Int64(-1)...Int64(1) {
                        guard let list = buckets[CellKey(layer: e.layerIndex, mx: mx + dx, my: my + dy)] else { continue }
                        for other in list {
                            let sameDir = simd_length_squared(a - other.p0) <= tolSq && simd_length_squared(b - other.p1) <= tolSq
                            let revDir = simd_length_squared(a - other.p1) <= tolSq && simd_length_squared(b - other.p0) <= tolSq
                            if sameDir || revDir {
                                if other.entityID != e.id { duplicates.insert(e.id) }
                                matchedExisting = true
                                break search
                            }
                        }
                    }
                }
                if !matchedExisting {
                    buckets[CellKey(layer: e.layerIndex, mx: mx, my: my), default: []].append(
                        Entry(entityID: e.id, p0: a, p1: b)
                    )
                }
            }
        }
        return duplicates
    }

    static func buildCSV(
        report: CADTakeoffReport,
        drawingName: String,
        layoutName: String,
        calibrationFactor: Double
    ) -> String {
        var rows: [[String]] = []
        rows.append([
            AppLocalization.string("cad_takeoff_csv_drawing"),
            drawingName,
            AppLocalization.string("cad_takeoff_csv_layout"),
            layoutName,
            AppLocalization.string("cad_takeoff_csv_scale"),
            String(format: "%.4f", calibrationFactor)
        ])
        rows.append([])
        rows.append([
            AppLocalization.string("cad_takeoff_csv_layer"),
            AppLocalization.string("cad_takeoff_csv_entities"),
            AppLocalization.string("cad_takeoff_csv_length_m"),
            AppLocalization.string("cad_takeoff_csv_area_m2"),
            AppLocalization.string("cad_takeoff_csv_blocks")
        ])
        for row in report.layerSummaries {
            rows.append([
                row.layerName,
                "\(row.entityCount)",
                String(format: "%.3f", row.totalLengthMeters),
                String(format: "%.3f", row.totalAreaSquareMeters),
                "\(row.blockCount)"
            ])
        }
        if !report.blockSummaries.isEmpty {
            rows.append([])
            rows.append([
                AppLocalization.string("cad_takeoff_csv_block_name"),
                AppLocalization.string("cad_takeoff_csv_block_qty")
            ])
            for block in report.blockSummaries {
                rows.append([block.name, "\(block.count)"])
            }
        }
        let body = rows.map { cols in cols.map(escapeCSVCell).joined(separator: ",") }.joined(separator: "\r\n")
        return "\u{FEFF}" + body + "\r\n"
    }

    static func escapeCSVCell(_ raw: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let firstRawScalar = raw.unicodeScalars.first
        let firstVisibleScalar = raw.unicodeScalars.first { !trimSet.contains($0) }
        let dangerousPrefixes: Set<UnicodeScalar> = ["=", "+", "-", "@", "|", "\t", "\r", "\n"]
        let startsWithControl = firstRawScalar.map { CharacterSet.controlCharacters.contains($0) } ?? false
        let startsWithFormula = firstVisibleScalar.map { dangerousPrefixes.contains($0) } ?? false
        let safe = (startsWithControl || startsWithFormula) ? ("'" + raw) : raw
        let needsQuotes = safe.contains(",")
            || safe.contains(";")
            || safe.contains("\t")
            || safe.contains("\"")
            || safe.contains("\n")
            || safe.contains("\r")
        guard needsQuotes else { return safe }
        return "\"\(safe.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    static func sanitizedExportFileStem(_ raw: String, fallback: String = "drawing") -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var cleaned = String(raw.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) })
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "-")
        }
        cleaned = cleaned
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        if cleaned.count > 64 {
            cleaned = String(cleaned.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: ".- "))
        }
        return cleaned.isEmpty ? fallback : cleaned
    }
}
