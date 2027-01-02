/// Field names are the stable keys shared with the calculator contract vectors.
public enum CalculationError: Error, Equatable, Sendable {
    case invalidNumber(field: String)
    case notFinite(field: String)
    case mustBeNonNegative(field: String)
    case mustBeGreaterThanZero(field: String)
    case outOfRange(field: String, min: Double, max: Double)
    case countOutOfRange(field: String, min: Int, max: Int)

    public var fieldName: String {
        switch self {
        case .invalidNumber(let field),
             .notFinite(let field),
             .mustBeNonNegative(let field),
             .mustBeGreaterThanZero(let field),
             .outOfRange(let field, _, _),
             .countOutOfRange(let field, _, _):
            return field
        }
    }
}

public enum CalculationValidator {
    public static func positive(_ value: Double, field: String, max: Double? = nil) -> Result<Double, CalculationError> {
        guard value.isFinite else { return .failure(.notFinite(field: field)) }
        guard value > 0 else { return .failure(.mustBeGreaterThanZero(field: field)) }
        if let max, value > max {
            return .failure(.outOfRange(field: field, min: 0, max: max))
        }
        return .success(value)
    }

    public static func nonNegative(_ value: Double, field: String, max: Double? = nil) -> Result<Double, CalculationError> {
        guard value.isFinite else { return .failure(.notFinite(field: field)) }
        guard value >= 0 else { return .failure(.mustBeNonNegative(field: field)) }
        if let max, value > max {
            return .failure(.outOfRange(field: field, min: 0, max: max))
        }
        return .success(value)
    }

    public static func within(
        _ value: Double,
        field: String,
        min: Double,
        max: Double,
        includeMin: Bool = true,
        includeMax: Bool = true
    ) -> Result<Double, CalculationError> {
        guard value.isFinite else { return .failure(.notFinite(field: field)) }
        let minValid = includeMin ? value >= min : value > min
        let maxValid = includeMax ? value <= max : value < max
        guard minValid, maxValid else {
            return .failure(.outOfRange(field: field, min: min, max: max))
        }
        return .success(value)
    }

    public static func positiveCount(_ value: Int, field: String, max: Int) -> Result<Int, CalculationError> {
        guard value > 0, value <= max else {
            return .failure(.countOutOfRange(field: field, min: 1, max: max))
        }
        return .success(value)
    }
}
