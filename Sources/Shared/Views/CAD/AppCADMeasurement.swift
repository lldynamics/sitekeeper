import CoreGraphics
import Foundation
import simd

enum CADMeasurementMode: String, CaseIterable, Equatable, Sendable {
    case distance
    case polyline
    case area

    var localizedTitle: String {
        switch self {
        case .distance: return AppLocalization.string("cad_measure_distance")
        case .polyline: return AppLocalization.string("cad_measure_polyline")
        case .area: return AppLocalization.string("cad_measure_area")
        }
    }
}

enum CADMeasurementUnit: String, CaseIterable, Codable, Sendable {
    case millimeters
    case centimeters
    case meters

    static func defaultUnit(forInsunits insunits: Int16) -> CADMeasurementUnit {
        switch insunits {
        case 5: return .centimeters
        case 6: return .meters
        default: return .millimeters
        }
    }

    var shortLabel: String {
        switch self {
        case .millimeters: return "mm"
        case .centimeters: return "cm"
        case .meters: return "m"
        }
    }

    func convert(worldLength: Double, insunits: Int16, calibrationFactor: Double) -> Double {
        let sourceMetersPerUnit: Double
        switch insunits {
        case 1: sourceMetersPerUnit = 0.0254 // Inches
        case 2: sourceMetersPerUnit = 0.3048 // Feet
        case 3: sourceMetersPerUnit = 1609.344 // Miles
        case 4: sourceMetersPerUnit = 0.001 // Millimeters
        case 5: sourceMetersPerUnit = 0.01 // Centimeters
        case 6: sourceMetersPerUnit = 1.0 // Meters
        case 7: sourceMetersPerUnit = 1000.0 // Kilometers
        case 8: sourceMetersPerUnit = 2.54e-8 // Microinches
        case 9: sourceMetersPerUnit = 2.54e-5 // Mils
        case 10: sourceMetersPerUnit = 0.9144 // Yards
        case 13: sourceMetersPerUnit = 1e-6 // Micrometers
        case 14: sourceMetersPerUnit = 0.1 // Decimeters
        case 21: sourceMetersPerUnit = 1200.0 / 3937.0 // US Survey Feet
        default: sourceMetersPerUnit = 0.001
        }
        let targetMetersPerUnit: Double
        switch self {
        case .millimeters: targetMetersPerUnit = 0.001
        case .centimeters: targetMetersPerUnit = 0.01
        case .meters: targetMetersPerUnit = 1.0
        }
        return worldLength * (sourceMetersPerUnit / targetMetersPerUnit) * calibrationFactor
    }
}

struct CADMeasurementState: Equatable, Sendable {
    var mode: CADMeasurementMode = .distance
    var points: [SIMD2<Double>] = []
    var unit: CADMeasurementUnit = .millimeters
    var insunits: Int16 = 4
    var calibrationFactor: Double = 1.0
    var activeSnap: CADSnapTarget?

    var segmentWorldLengths: [Double] {
        guard points.count >= 2 else { return [] }
        var lengths: [Double] = []
        lengths.reserveCapacity(points.count)
        for i in 0..<(points.count - 1) {
            lengths.append(simd_distance(points[i], points[i + 1]))
        }
        if mode == .area && points.count >= 3 {
            lengths.append(simd_distance(points[points.count - 1], points[0]))
        }
        return lengths
    }

    var totalWorldLength: Double {
        segmentWorldLengths.reduce(0, +)
    }

    var totalDisplayLength: Double {
        unit.convert(worldLength: totalWorldLength, insunits: insunits, calibrationFactor: calibrationFactor)
    }

    var polygonWorldArea: Double {
        guard mode == .area, points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<points.count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) * 0.5
    }

    var polygonDisplayAreaSquareMeters: Double {
        let metersScale = CADMeasurementUnit.meters.convert(
            worldLength: 1.0,
            insunits: insunits,
            calibrationFactor: calibrationFactor
        )
        return polygonWorldArea * metersScale * metersScale
    }

    func displayLength(ofSegmentAt index: Int) -> Double {
        let segments = segmentWorldLengths
        guard segments.indices.contains(index) else { return 0 }
        return unit.convert(worldLength: segments[index], insunits: insunits, calibrationFactor: calibrationFactor)
    }

    var formattedPrimaryResult: String {
        switch mode {
        case .distance, .polyline:
            if points.count < 2 {
                return AppLocalization.string("cad_measure_tap_prompt")
            }
            return Self.formatLength(totalDisplayLength, unit: unit)
        case .area:
            if points.count < 3 {
                return AppLocalization.string("cad_measure_area_prompt")
            }
            let areaText = String(format: "%.2f m²", polygonDisplayAreaSquareMeters)
            let perimeterText = Self.formatLength(totalDisplayLength, unit: unit)
            return "\(areaText) · \(AppLocalization.string("cad_measure_perimeter")) \(perimeterText)"
        }
    }

    mutating func appendPoint(_ point: SIMD2<Double>) {
        if mode == .distance && points.count >= 2 {
            points = [point]
        } else {
            points.append(point)
        }
    }

    mutating func calibrateLastSegment(toKnownDisplayLength targetLength: Double) {
        guard targetLength.isFinite, targetLength > 0,
              let lastWorldLen = segmentWorldLengths.last,
              lastWorldLen > 1e-9
        else {
            return
        }
        let rawUnitLen = unit.convert(worldLength: lastWorldLen, insunits: insunits, calibrationFactor: 1.0)
        guard rawUnitLen > 1e-9 else { return }
        calibrationFactor = targetLength / rawUnitLen
    }

    static func formatLength(_ value: Double, unit: CADMeasurementUnit) -> String {
        switch unit {
        case .millimeters:
            return value >= 10_000 ? String(format: "%.0f mm", value) : String(format: "%.1f mm", value)
        case .centimeters:
            return String(format: "%.1f cm", value)
        case .meters:
            return String(format: "%.3f m", value)
        }
    }
}
