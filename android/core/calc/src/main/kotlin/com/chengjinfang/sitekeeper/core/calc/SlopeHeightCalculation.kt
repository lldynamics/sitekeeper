package com.chengjinfang.sitekeeper.core.calc

enum class SiteLengthUnit(val symbol: String, val metersPerUnit: Double) {
    METERS("m", 1.0),
    CENTIMETERS("cm", 0.01),
    MILLIMETERS("mm", 0.001);

    companion object {
        fun fromSymbol(symbol: String): SiteLengthUnit? = entries.firstOrNull { it.symbol == symbol }
    }
}

enum class SiteSlopeUnit(val symbol: String) {
    PERCENT("%"),
    PER_MILLE("‰"),
    RATIO("1:n");

    companion object {
        fun fromSymbol(symbol: String): SiteSlopeUnit? = entries.firstOrNull { it.symbol == symbol }
    }
}

data class SlopeHeightMetrics(
    val distanceMeters: Double,
    val heightMeters: Double,
    val gradient: Double,
)

object SlopeHeightCalculation {
    fun fromSlope(
        horizontalDistance: Double,
        distanceUnit: SiteLengthUnit,
        slope: Double,
        slopeUnit: SiteSlopeUnit,
    ): CalcResult<SlopeHeightMetrics> =
        distanceInMeters(horizontalDistance, distanceUnit).flatMap { distanceMeters ->
            val validatedSlope = if (slopeUnit == SiteSlopeUnit.RATIO) {
                CalculationValidator.positive(slope, field = "坡比")
            } else {
                CalculationValidator.nonNegative(slope, field = "坡度")
            }
            validatedSlope.flatMap { value ->
                val gradient = when (slopeUnit) {
                    SiteSlopeUnit.PERCENT -> value / 100.0
                    SiteSlopeUnit.PER_MILLE -> value / 1000.0
                    SiteSlopeUnit.RATIO -> 1.0 / value
                }
                buildResult(
                    distanceMeters = distanceMeters,
                    heightMeters = distanceMeters * gradient,
                    gradient = gradient,
                )
            }
        }

    fun fromHeight(
        horizontalDistance: Double,
        distanceUnit: SiteLengthUnit,
        height: Double,
        heightUnit: SiteLengthUnit,
    ): CalcResult<SlopeHeightMetrics> =
        distanceInMeters(horizontalDistance, distanceUnit).flatMap { distanceMeters ->
            CalculationValidator.nonNegative(height, field = "高差").flatMap { value ->
                val heightMeters = value * heightUnit.metersPerUnit
                buildResult(
                    distanceMeters = distanceMeters,
                    heightMeters = heightMeters,
                    gradient = heightMeters / distanceMeters,
                )
            }
        }

    private fun distanceInMeters(value: Double, unit: SiteLengthUnit): CalcResult<Double> =
        CalculationValidator.positive(value, field = "水平距离").flatMap { valid ->
            CalculationValidator.positive(valid * unit.metersPerUnit, field = "水平距离")
        }

    private fun buildResult(
        distanceMeters: Double,
        heightMeters: Double,
        gradient: Double,
    ): CalcResult<SlopeHeightMetrics> {
        if (!gradient.isFinite() || !heightMeters.isFinite()) {
            return CalcResult.Failure(CalcError.NotFinite("计算结果"))
        }
        return CalcResult.Success(
            SlopeHeightMetrics(
                distanceMeters = distanceMeters,
                heightMeters = heightMeters,
                gradient = gradient,
            ),
        )
    }
}
