import CoreGraphics
import Foundation
import simd

enum CADMeasurementMode: String, CaseIterable, Equatable, Sendable {
    case distance
    case polyline
    case area
    case angle

    var localizedTitle: String {
        switch self {
        case .distance: return AppLocalization.string("cad_measure_distance")
        case .polyline: return AppLocalization.string("cad_measure_polyline")
        case .area: return AppLocalization.string("cad_measure_area")
        case .angle: return AppLocalization.string("cad_measure_angle")
        }
    }
}

enum CADMeasurementUnit: String, CaseIterable, Codable, Sendable {
    case millimeters
    case centimeters
    case meters
    case inches
    case feet

    static func defaultUnit(forInsunits insunits: Int16) -> CADMeasurementUnit {
        switch insunits {
        case 1: return .inches
        case 2: return .feet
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
        case .inches: return "in"
        case .feet: return "ft"
        }
    }

    private static let metersPerDrawingUnit: [Int16: Double] = [
        1: 0.0254, // Inches
        2: 0.3048, // Feet
        3: 1609.344, // Miles
        4: 0.001, // Millimeters
        5: 0.01, // Centimeters
        6: 1.0, // Meters
        7: 1000.0, // Kilometers
        8: 2.54e-8, // Microinches
        9: 2.54e-5, // Mils
        10: 0.9144, // Yards
        13: 1e-6, // Micrometers
        14: 0.1, // Decimeters
        21: 1200.0 / 3937.0, // US Survey Feet
    ]

    func convert(worldLength: Double, insunits: Int16, calibrationFactor: Double) -> Double {
        let sourceMetersPerUnit = Self.metersPerDrawingUnit[insunits] ?? 0.001
        let targetMetersPerUnit: Double
        switch self {
        case .millimeters: targetMetersPerUnit = 0.001
        case .centimeters: targetMetersPerUnit = 0.01
        case .meters: targetMetersPerUnit = 1.0
        case .inches: targetMetersPerUnit = 0.0254
        case .feet: targetMetersPerUnit = 0.3048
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
    var scaleVerified = true
    var pickRoom = false
    var noRoom = false
    var isOrthoEnabled: Bool = false
    var snapMask: CADSnapMask = .all
    var activeSnap: CADSnapTarget?
    var previewPoint: SIMD2<Double>?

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
            let a = points[i] - points[0]
            let b = points[(i + 1) % points.count] - points[0]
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

    var angleDegrees: Double? {
        guard mode == .angle, points.count >= 3 else { return nil }
        let v1 = points[0] - points[1]
        let v2 = points[2] - points[1]
        let l1 = simd_length(v1)
        let l2 = simd_length(v2)
        guard l1 > 1e-9, l2 > 1e-9 else { return nil }
        let cosVal = min(max(simd_dot(v1, v2) / (l1 * l2), -1.0), 1.0)
        return acos(cosVal) * 180.0 / .pi
    }

    var livePreviewReadout: String? {
        guard let previewPoint else { return nil }
        if mode == .angle && points.count == 2 {
            let v1 = points[0] - points[1]
            let v2 = previewPoint - points[1]
            let l1 = simd_length(v1), l2 = simd_length(v2)
            if l1 > 1e-9, l2 > 1e-9 {
                let deg = acos(min(max(simd_dot(v1, v2) / (l1 * l2), -1.0), 1.0)) * 180.0 / .pi
                return String(format: "%.1f°", deg)
            }
        }
        guard let last = points.last else { return nil }
        let dist = simd_distance(last, previewPoint)
        let display = unit.convert(worldLength: dist, insunits: insunits, calibrationFactor: calibrationFactor)
        return Self.formatLength(display, unit: unit)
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
            let areaText: String
            switch unit {
            case .inches:
                let sqIn = polygonDisplayAreaSquareMeters / (0.0254 * 0.0254)
                areaText = String(format: "%.1f in²", sqIn)
            case .feet:
                let sqFt = polygonDisplayAreaSquareMeters / (0.3048 * 0.3048)
                areaText = String(format: "%.2f ft²", sqFt)
            default:
                areaText = String(format: "%.2f m²", polygonDisplayAreaSquareMeters)
            }
            let perimeterText = Self.formatLength(totalDisplayLength, unit: unit)
            return "\(areaText) · \(AppLocalization.string("cad_measure_perimeter")) \(perimeterText)"
        case .angle:
            guard let deg = angleDegrees else {
                return AppLocalization.string("cad_measure_angle_prompt")
            }
            return String(format: "%.1f°", deg)
        }
    }

    mutating func appendPoint(_ point: SIMD2<Double>) {
        if (mode == .distance && points.count >= 2) || (mode == .angle && points.count >= 3) {
            points = [point]
        } else {
            points.append(point)
        }
    }

    mutating func applyKnownLength(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = Double(trimmed.replacingOccurrences(of: ",", with: ".")), target.isFinite, target > 0 else { return false }
        var next = self
        next.scaleVerified = false
        next.calibrateLastSegment(toKnownDisplayLength: target)
        guard next.scaleVerified else { return false }
        self = next
        return true
    }

    var calibrationSegmentLength: Double? {
        guard points.count >= 2 else { return nil }
        // The closing edge in an area measurement was not picked by the user.
        let length = simd_distance(points[points.count - 2], points[points.count - 1])
        return length.isFinite && length > 1e-9 ? length : nil
    }

    mutating func calibrateLastSegment(toKnownDisplayLength targetLength: Double) {
        guard targetLength.isFinite, targetLength > 0, let lastWorldLen = calibrationSegmentLength else { return }
        let rawUnitLen = unit.convert(worldLength: lastWorldLen, insunits: insunits, calibrationFactor: 1.0)
        guard rawUnitLen > 1e-9 else { return }
        let factor = targetLength / rawUnitLen
        guard factor.isFinite, (1e-9...1e9).contains(factor) else { return }
        calibrationFactor = factor
        scaleVerified = true
    }

    static func formatLength(_ value: Double, unit: CADMeasurementUnit) -> String {
        switch unit {
        case .millimeters:
            return value >= 10_000 ? String(format: "%.0f mm", value) : String(format: "%.1f mm", value)
        case .centimeters:
            return String(format: "%.1f cm", value)
        case .meters:
            return String(format: "%.3f m", value)
        case .inches:
            return String(format: "%.2f in", value)
        case .feet:
            return String(format: "%.3f ft", value)
        }
    }

    var totalMeters: Double {
        CADMeasurementUnit.meters.convert(
            worldLength: totalWorldLength,
            insunits: insunits,
            calibrationFactor: calibrationFactor
        )
    }

    func makeCalculatorPrefill() -> CADCalculatorPrefill {
        switch mode {
        case .area:
            let area = polygonDisplayAreaSquareMeters
            let perimeter = totalMeters
            let (rectL, rectW) = inferredRectMeters()
            return CADCalculatorPrefill(
                lengthMeters: rectL,
                widthMeters: rectW,
                areaSquareMeters: area,
                perimeterMeters: perimeter,
                displayValue: area,
                unit: unit,
                sourceSummary: formattedPrimaryResult
            )
        case .distance, .polyline:
            return CADCalculatorPrefill(
                lengthMeters: totalMeters,
                widthMeters: nil,
                areaSquareMeters: nil,
                perimeterMeters: totalMeters,
                displayValue: totalDisplayLength,
                unit: unit,
                sourceSummary: formattedPrimaryResult
            )
        case .angle:
            return CADCalculatorPrefill(
                lengthMeters: nil,
                widthMeters: nil,
                areaSquareMeters: nil,
                perimeterMeters: nil,
                displayValue: angleDegrees ?? 0,
                unit: unit,
                sourceSummary: formattedPrimaryResult
            )
        }
    }

    private func inferredRectMeters() -> (Double?, Double?) {
        guard points.count == 4 else { return (nil, nil) }
        let segs = segmentWorldLengths
        guard segs.count == 4 else { return (nil, nil) }
        let s0 = CADMeasurementUnit.meters.convert(worldLength: segs[0], insunits: insunits, calibrationFactor: calibrationFactor)
        let s1 = CADMeasurementUnit.meters.convert(worldLength: segs[1], insunits: insunits, calibrationFactor: calibrationFactor)
        let s2 = CADMeasurementUnit.meters.convert(worldLength: segs[2], insunits: insunits, calibrationFactor: calibrationFactor)
        let s3 = CADMeasurementUnit.meters.convert(worldLength: segs[3], insunits: insunits, calibrationFactor: calibrationFactor)
        let tol = max(s0, s1, 1e-3) * 0.08
        guard abs(s0 - s2) <= tol, abs(s1 - s3) <= tol else { return (nil, nil) }
        let avgA = (s0 + s2) * 0.5
        let avgB = (s1 + s3) * 0.5
        let rectArea = avgA * avgB
        let polygonArea = polygonDisplayAreaSquareMeters
        // Reject sheared parallelograms whose polygon area diverges substantially from avgA * avgB.
        guard rectArea > 1e-6, polygonArea > 0, abs(rectArea - polygonArea) <= rectArea * 0.08 else {
            return (nil, nil)
        }
        return (max(avgA, avgB), min(avgA, avgB))
    }
}
