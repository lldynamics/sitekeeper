import CoreGraphics
import Foundation
import simd

enum CADEntityKind: UInt8, Codable, Hashable, Sendable {
    case unknown = 0
    case line = 1
    case polyline = 2
    case circle = 3
    case arc = 4
    case ellipse = 5
    case spline = 6
    case hatch = 7
    case blockInsert = 8
    case dimension = 9
    case other = 10

    var localizedTitle: String {
        switch self {
        case .line: return AppLocalization.string("cad_entity_line")
        case .polyline: return AppLocalization.string("cad_entity_polyline")
        case .circle: return AppLocalization.string("cad_entity_circle")
        case .arc: return AppLocalization.string("cad_entity_arc")
        case .ellipse: return AppLocalization.string("cad_entity_ellipse")
        case .spline: return AppLocalization.string("cad_entity_spline")
        case .hatch: return AppLocalization.string("cad_entity_hatch")
        case .blockInsert: return AppLocalization.string("cad_entity_block")
        case .dimension: return AppLocalization.string("cad_entity_dimension")
        case .unknown, .other: return AppLocalization.string("cad_entity_other")
        }
    }
}

struct CADEntityMeta: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let kind: CADEntityKind
    let layerIndex: UInt16
    let isClosed: Bool
    let totalLengthWorld: Double
    let areaWorld: Double
    let radiusWorld: Double
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float
    let blockName: String

    var boundsRect: CGRect {
        let w = max(Double(maxX - minX), 1e-4)
        let h = max(Double(maxY - minY), 1e-4)
        return CGRect(x: Double(minX), y: Double(minY), width: w, height: h)
    }

    func areaSquareMeters(insunits: Int16, calibrationFactor: Double) -> Double {
        guard areaWorld.isFinite, areaWorld > 0 else { return 0 }
        let metersScale = CADMeasurementUnit.meters.convert(
            worldLength: 1.0,
            insunits: insunits,
            calibrationFactor: calibrationFactor
        )
        return areaWorld * metersScale * metersScale
    }
}

struct CADBlockInsertItem: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let name: String
    let posX: Float
    let posY: Float
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float
    let layerIndex: UInt16

    var worldPoint: SIMD2<Double> {
        SIMD2<Double>(Double(posX), Double(posY))
    }

    var boundsRect: CGRect {
        let w = max(Double(maxX - minX), 1.0)
        let h = max(Double(maxY - minY), 1.0)
        return CGRect(x: Double(minX), y: Double(minY), width: w, height: h)
    }
}

struct CADBlockSummaryGroup: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let items: [CADBlockInsertItem]

    var count: Int { items.count }

    static func summarize(_ inserts: [CADBlockInsertItem], visibleLayers: Set<UInt16>? = nil) -> [Self] {
        var grouped: [String: (display: String, items: [CADBlockInsertItem])] = [:]
        for item in inserts {
            if let visibleLayers, !visibleLayers.contains(item.layerIndex) {
                continue
            }
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.uppercased()
            grouped[key, default: (trimmed, [])].items.append(item)
        }
        return grouped.map { key, value in
            CADBlockSummaryGroup(id: key, name: value.display, items: value.items)
        }
        .sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

struct CADCalculatorPrefill: Equatable, Sendable {
    var lengthMeters: Double?
    var widthMeters: Double?
    var areaSquareMeters: Double?
    var perimeterMeters: Double?
    var displayValue: Double
    var unit: CADMeasurementUnit
    var sourceSummary: String
}
