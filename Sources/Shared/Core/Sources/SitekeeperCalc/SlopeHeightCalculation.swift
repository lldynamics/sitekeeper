import Foundation

public enum SiteLengthUnit: String, CaseIterable, Identifiable, Sendable {
    case meters = "m"
    case centimeters = "cm"
    case millimeters = "mm"

    public var id: String { rawValue }
    public var metersPerUnit: Double {
        switch self {
        case .meters: 1
        case .centimeters: 0.01
        case .millimeters: 0.001
        }
    }
}

public enum SiteSlopeUnit: String, CaseIterable, Identifiable, Sendable {
    case percent = "%"
    case perMille = "‰"
    case ratio = "1:n"

    public var id: String { rawValue }
}

public struct SlopeHeightMetrics: Equatable, Sendable {
    public let distanceMeters: Double
    public let heightMeters: Double
    public let gradient: Double

    public init(distanceMeters: Double, heightMeters: Double, gradient: Double) {
        self.distanceMeters = distanceMeters
        self.heightMeters = heightMeters
        self.gradient = gradient
    }
}

/// Magnitude-only geometry. The caller owns rise/fall direction, input text,
/// display formatting, and the narrower ranges presented by its form.
public enum SlopeHeightCalculation {
    public static func fromSlope(
        horizontalDistance: Double,
        distanceUnit: SiteLengthUnit,
        slope: Double,
        slopeUnit: SiteSlopeUnit
    ) -> Result<SlopeHeightMetrics, CalculationError> {
        distanceInMeters(horizontalDistance, unit: distanceUnit).flatMap { distanceMeters in
            let validatedSlope = slopeUnit == .ratio
                ? CalculationValidator.positive(slope, field: "坡比")
                : CalculationValidator.nonNegative(slope, field: "坡度")
            return validatedSlope.flatMap { value in
                let gradient: Double
                switch slopeUnit {
                case .percent: gradient = value / 100
                case .perMille: gradient = value / 1000
                case .ratio: gradient = 1 / value
                }
                return result(
                    distanceMeters: distanceMeters,
                    heightMeters: distanceMeters * gradient,
                    gradient: gradient
                )
            }
        }
    }

    public static func fromHeight(
        horizontalDistance: Double,
        distanceUnit: SiteLengthUnit,
        height: Double,
        heightUnit: SiteLengthUnit
    ) -> Result<SlopeHeightMetrics, CalculationError> {
        distanceInMeters(horizontalDistance, unit: distanceUnit).flatMap { distanceMeters in
            CalculationValidator.nonNegative(height, field: "高差").flatMap { value in
                let heightMeters = value * heightUnit.metersPerUnit
                return result(
                    distanceMeters: distanceMeters,
                    heightMeters: heightMeters,
                    gradient: heightMeters / distanceMeters
                )
            }
        }
    }

    private static func distanceInMeters(
        _ value: Double,
        unit: SiteLengthUnit
    ) -> Result<Double, CalculationError> {
        CalculationValidator.positive(value, field: "水平距离").flatMap {
            // A positive subnormal input can become zero during unit conversion.
            CalculationValidator.positive($0 * unit.metersPerUnit, field: "水平距离")
        }
    }

    private static func result(
        distanceMeters: Double,
        heightMeters: Double,
        gradient: Double
    ) -> Result<SlopeHeightMetrics, CalculationError> {
        guard gradient.isFinite, heightMeters.isFinite else {
            return .failure(.notFinite(field: "计算结果"))
        }
        return .success(SlopeHeightMetrics(
            distanceMeters: distanceMeters, heightMeters: heightMeters, gradient: gradient
        ))
    }
}
