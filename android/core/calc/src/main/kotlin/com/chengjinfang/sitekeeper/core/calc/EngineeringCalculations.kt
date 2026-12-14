package com.chengjinfang.sitekeeper.core.calc

import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.sqrt

data class VoltageDropMetrics(
    val resistance: Double,
    val dropV: Double,
    val dropPercent: Double,
)

data class TileEstimateMetrics(
    val floorArea: Double,
    val adjustedArea: Double,
    val adhesiveKg: Double,
    val pieceCount: Int,
    val packageCount: Int,
)

data class TraySize(
    val width: Double,
    val height: Double,
)

object EngineeringCalculations {
    private object Limits {
        const val GENERIC_VALUE_MAX = 1_000_000_000.0
        const val POWER_KW_MAX = 5_000_000.0
        const val VOLTAGE_MAX = 100_000.0
        const val CURRENT_MAX = 100_000.0
        const val LENGTH_MAX = 1_000_000.0
        const val SECTION_MAX = 20_000.0
        const val RESISTIVITY_MAX = 10.0
        const val DIAMETER_MAX = 10_000.0
        const val CABLE_AREA_MAX = 500_000_000.0
        const val COUNT_MAX = 100_000
    }

    private const val COPPER_RESISTIVITY = 0.0175
    private const val ALUMINUM_RESISTIVITY = 0.0283
    private const val ALUMINUM_AMPACITY_FACTOR = 0.78

    val standardWireSections: List<Double> = listOf(
        1.5, 2.5, 4.0, 6.0, 10.0, 16.0, 25.0, 35.0, 50.0, 70.0, 95.0, 120.0, 150.0, 185.0, 240.0,
    )

    val standardBreakerSizes: List<Int> = listOf(
        6, 10, 16, 20, 25, 32, 40, 50, 63, 80, 100, 125, 160, 200, 250,
    )

    val copperAmpacity: Map<Double, Double> = mapOf(
        1.5 to 18.0,
        2.5 to 25.0,
        4.0 to 33.0,
        6.0 to 42.0,
        10.0 to 58.0,
        16.0 to 77.0,
        25.0 to 101.0,
        35.0 to 125.0,
        50.0 to 153.0,
        70.0 to 196.0,
        95.0 to 238.0,
        120.0 to 276.0,
        150.0 to 319.0,
        185.0 to 364.0,
        240.0 to 430.0,
    )

    val commonConduitInnerDiameters: List<Double> = listOf(16.0, 20.0, 25.0, 32.0, 40.0, 50.0, 63.0)

    val commonTraySizes: List<TraySize> = listOf(
        TraySize(100.0, 50.0),
        TraySize(150.0, 75.0),
        TraySize(200.0, 100.0),
        TraySize(300.0, 100.0),
        TraySize(300.0, 150.0),
        TraySize(400.0, 150.0),
        TraySize(500.0, 150.0),
        TraySize(600.0, 200.0),
        TraySize(800.0, 200.0),
    )

    fun unitConvertValidated(value: Double, fromFactor: Double, toFactor: Double): CalcResult<Double> =
        CalculationValidator.nonNegative(value, field = "换算数值", max = Limits.GENERIC_VALUE_MAX)
            .flatMap { normalizedValue ->
                CalculationValidator.positive(fromFactor, field = "原单位系数", max = Limits.GENERIC_VALUE_MAX)
                    .flatMap { normalizedFrom ->
                        CalculationValidator.positive(toFactor, field = "目标单位系数", max = Limits.GENERIC_VALUE_MAX)
                            .map { normalizedTo ->
                                normalizedValue * normalizedFrom / normalizedTo
                            }
                    }
            }

    fun unitConvert(value: Double, fromFactor: Double, toFactor: Double): Double =
        unitConvertValidated(value, fromFactor, toFactor).getOrNull() ?: 0.0

    fun circuitCurrentValidated(
        powerKW: Double,
        voltage: Double,
        powerFactor: Double,
        isThreePhase: Boolean,
    ): CalcResult<Double> =
        CalculationValidator.positive(powerKW, field = "功率", max = Limits.POWER_KW_MAX)
            .flatMap { normalizedPowerKW ->
                CalculationValidator.positive(voltage, field = "电压", max = Limits.VOLTAGE_MAX)
                    .flatMap { normalizedVoltage ->
                        CalculationValidator.within(
                            powerFactor,
                            field = "功率因数",
                            min = 0.0,
                            max = 1.0,
                            includeMin = false,
                        ).flatMap { normalizedPowerFactor ->
                            val powerW = normalizedPowerKW * 1000.0
                            val divisor = if (isThreePhase) {
                                sqrt(3.0) * normalizedVoltage * normalizedPowerFactor
                            } else {
                                normalizedVoltage * normalizedPowerFactor
                            }
                            if (!divisor.isFinite() || divisor <= 0.0) {
                                CalcResult.Failure(CalcError.NotFinite("计算过程"))
                            } else {
                                val result = powerW / divisor
                                if (result.isFinite()) {
                                    CalcResult.Success(result)
                                } else {
                                    CalcResult.Failure(CalcError.NotFinite("计算结果"))
                                }
                            }
                        }
                    }
            }

    fun circuitCurrent(powerKW: Double, voltage: Double, powerFactor: Double, isThreePhase: Boolean): Double =
        circuitCurrentValidated(powerKW, voltage, powerFactor, isThreePhase).getOrNull() ?: 0.0

    fun recommendedBreaker(current: Double, safetyFactor: Double = 1.25): Int? {
        if (!current.isFinite() || current <= 0.0 || !safetyFactor.isFinite() || safetyFactor <= 0.0) {
            return null
        }
        val rated = current * safetyFactor
        if (!rated.isFinite()) return null
        return standardBreakerSizes.firstOrNull { it.toDouble() >= rated }
    }

    fun recommendedWireSectionByAmpacity(
        current: Double,
        isCopper: Boolean,
        safetyFactor: Double = 1.15,
    ): Double? {
        if (!current.isFinite() || current <= 0.0 || !safetyFactor.isFinite() || safetyFactor <= 0.0) {
            return null
        }
        val target = current * safetyFactor
        if (!target.isFinite()) return null
        return standardWireSections.firstOrNull { section ->
            ampacity(section = section, isCopper = isCopper) >= target
        }
    }

    fun voltageDropValidated(
        current: Double,
        length: Double,
        section: Double,
        voltage: Double,
        isLoopLength: Boolean,
        resistivity: Double,
        isThreePhase: Boolean = false,
    ): CalcResult<VoltageDropMetrics> =
        CalculationValidator.positive(current, field = "电流", max = Limits.CURRENT_MAX)
            .flatMap { normalizedCurrent ->
                CalculationValidator.positive(length, field = "长度", max = Limits.LENGTH_MAX)
                    .flatMap { normalizedLength ->
                        CalculationValidator.positive(section, field = "截面积", max = Limits.SECTION_MAX)
                            .flatMap { normalizedSection ->
                                CalculationValidator.positive(voltage, field = "电压", max = Limits.VOLTAGE_MAX)
                                    .flatMap { normalizedVoltage ->
                                        CalculationValidator.positive(
                                            resistivity,
                                            field = "电阻率",
                                            max = Limits.RESISTIVITY_MAX,
                                        ).flatMap { normalizedResistivity ->
                                            val effectiveLength: Double
                                            val resistance: Double
                                            val dropV: Double
                                            if (isThreePhase) {
                                                effectiveLength = normalizedLength
                                                resistance = normalizedResistivity * effectiveLength / normalizedSection
                                                dropV = sqrt(3.0) * normalizedCurrent * resistance
                                            } else {
                                                effectiveLength = if (isLoopLength) normalizedLength else normalizedLength * 2.0
                                                resistance = normalizedResistivity * effectiveLength / normalizedSection
                                                dropV = normalizedCurrent * resistance
                                            }
                                            val dropPercent = dropV / normalizedVoltage * 100.0
                                            if (!resistance.isFinite() || !dropV.isFinite() || !dropPercent.isFinite()) {
                                                CalcResult.Failure(CalcError.NotFinite("计算结果"))
                                            } else {
                                                CalcResult.Success(
                                                    VoltageDropMetrics(
                                                        resistance = resistance,
                                                        dropV = dropV,
                                                        dropPercent = dropPercent,
                                                    ),
                                                )
                                            }
                                        }
                                    }
                            }
                    }
            }

    fun voltageDrop(
        current: Double,
        length: Double,
        section: Double,
        voltage: Double,
        isLoopLength: Boolean,
        resistivity: Double,
        isThreePhase: Boolean = false,
    ): VoltageDropMetrics =
        voltageDropValidated(
            current = current,
            length = length,
            section = section,
            voltage = voltage,
            isLoopLength = isLoopLength,
            resistivity = resistivity,
            isThreePhase = isThreePhase,
        ).getOrNull() ?: VoltageDropMetrics(0.0, 0.0, 0.0)

    fun recommendedWireSection(
        current: Double,
        length: Double,
        voltage: Double,
        isLoopLength: Boolean,
        isCopper: Boolean,
        maxDropPercent: Double = 5.0,
        isThreePhase: Boolean = false,
    ): Double? {
        if (!current.isFinite() || current <= 0.0 ||
            !length.isFinite() || length <= 0.0 ||
            !voltage.isFinite() || voltage <= 0.0 ||
            !maxDropPercent.isFinite() || maxDropPercent <= 0.0 || maxDropPercent > 100.0
        ) {
            return null
        }
        val resistivity = if (isCopper) COPPER_RESISTIVITY else ALUMINUM_RESISTIVITY
        return standardWireSections.firstOrNull { section ->
            val drop = voltageDropValidated(
                current = current,
                length = length,
                section = section,
                voltage = voltage,
                isLoopLength = isLoopLength,
                resistivity = resistivity,
                isThreePhase = isThreePhase,
            ).getOrNull() ?: return@firstOrNull false
            val amp = ampacity(section = section, isCopper = isCopper)
            drop.dropPercent <= maxDropPercent && current <= amp
        }
    }

    fun ampacity(section: Double, isCopper: Boolean): Double {
        val base = copperAmpacity[section] ?: return 0.0
        return if (isCopper) base else base * ALUMINUM_AMPACITY_FACTOR
    }

    fun circleArea(diameter: Double): Double = PI * diameter * diameter / 4.0

    fun conduitFillRateValidated(
        conduitInnerDiameter: Double,
        wireDiameter: Double,
        wireCount: Int,
    ): CalcResult<Double> =
        CalculationValidator.positive(conduitInnerDiameter, field = "线管内径", max = Limits.DIAMETER_MAX)
            .flatMap { normalizedConduitDiameter ->
                CalculationValidator.positive(wireDiameter, field = "导线外径", max = Limits.DIAMETER_MAX)
                    .flatMap { normalizedWireDiameter ->
                        CalculationValidator.positiveCount(wireCount, field = "导线根数", max = Limits.COUNT_MAX)
                            .flatMap { normalizedWireCount ->
                                val conduitArea = circleArea(normalizedConduitDiameter)
                                val wireArea = circleArea(normalizedWireDiameter) * normalizedWireCount.toDouble()
                                val fillRate = wireArea / conduitArea
                                if (fillRate.isFinite()) {
                                    CalcResult.Success(fillRate)
                                } else {
                                    CalcResult.Failure(CalcError.NotFinite("穿线率"))
                                }
                            }
                    }
            }

    fun conduitFillRate(conduitInnerDiameter: Double, wireDiameter: Double, wireCount: Int): Double =
        conduitFillRateValidated(conduitInnerDiameter, wireDiameter, wireCount).getOrNull() ?: 0.0

    fun recommendedConduitDiameter(
        wireDiameter: Double,
        wireCount: Int,
        maxFill: Double = 0.4,
    ): Double? {
        if (!wireDiameter.isFinite() || wireDiameter <= 0.0 ||
            wireCount <= 0 || wireCount > Limits.COUNT_MAX ||
            !maxFill.isFinite() || maxFill <= 0.0 || maxFill > 1.0
        ) {
            return null
        }
        return commonConduitInnerDiameters.firstOrNull { diameter ->
            val fillRate = conduitFillRateValidated(
                conduitInnerDiameter = diameter,
                wireDiameter = wireDiameter,
                wireCount = wireCount,
            ).getOrNull() ?: return@firstOrNull false
            fillRate <= maxFill
        }
    }

    fun cableAreaValidated(diameter: Double, count: Int): CalcResult<Double> =
        CalculationValidator.positive(diameter, field = "电缆外径", max = Limits.DIAMETER_MAX)
            .flatMap { normalizedDiameter ->
                CalculationValidator.positiveCount(count, field = "电缆根数", max = Limits.COUNT_MAX)
                    .flatMap { normalizedCount ->
                        val area = circleArea(normalizedDiameter) * normalizedCount.toDouble()
                        if (!area.isFinite() || area > Limits.CABLE_AREA_MAX) {
                            CalcResult.Failure(
                                CalcError.OutOfRange(
                                    field = "电缆面积",
                                    min = 0.0,
                                    max = Limits.CABLE_AREA_MAX,
                                ),
                            )
                        } else {
                            CalcResult.Success(area)
                        }
                    }
            }

    fun cableArea(diameter: Double, count: Int): Double =
        cableAreaValidated(diameter, count).getOrNull() ?: 0.0

    fun trayFillRateValidated(width: Double, height: Double, cableArea: Double): CalcResult<Double> =
        CalculationValidator.positive(width, field = "桥架宽度", max = Limits.LENGTH_MAX)
            .flatMap { normalizedWidth ->
                CalculationValidator.positive(height, field = "桥架高度", max = Limits.LENGTH_MAX)
                    .flatMap { normalizedHeight ->
                        CalculationValidator.nonNegative(cableArea, field = "电缆总面积", max = Limits.CABLE_AREA_MAX)
                            .flatMap { normalizedCableArea ->
                                val fillRate = normalizedCableArea / (normalizedWidth * normalizedHeight)
                                if (fillRate.isFinite()) {
                                    CalcResult.Success(fillRate)
                                } else {
                                    CalcResult.Failure(CalcError.NotFinite("填充率"))
                                }
                            }
                    }
            }

    fun recommendedTraySize(cableArea: Double, maxFill: Double = 0.4): TraySize? {
        if (!cableArea.isFinite() || cableArea <= 0.0 || cableArea > Limits.CABLE_AREA_MAX ||
            !maxFill.isFinite() || maxFill <= 0.0 || maxFill > 1.0
        ) {
            return null
        }
        return commonTraySizes.firstOrNull { tray ->
            val fillRate = trayFillRateValidated(
                width = tray.width,
                height = tray.height,
                cableArea = cableArea,
            ).getOrNull() ?: return@firstOrNull false
            fillRate <= maxFill
        }
    }

    fun assignThreePhases(currents: List<Double>): List<Int> {
        if (currents.isEmpty()) return emptyList()
        val totals = doubleArrayOf(0.0, 0.0, 0.0)
        val assignments = IntArray(currents.size)
        val ordered = currents.mapIndexed { index, raw ->
            IndexedLoad(index = index, current = if (raw.isFinite()) max(raw, 0.0) else 0.0)
        }.sortedWith(compareByDescending<IndexedLoad> { it.current }.thenBy { it.index })

        for (item in ordered) {
            var targetPhase = 0
            for (phase in 1..2) {
                if (totals[phase] < totals[targetPhase]) {
                    targetPhase = phase
                }
            }
            assignments[item.index] = targetPhase
            totals[targetPhase] += item.current
        }
        return assignments.toList()
    }

    fun phaseTotals(currents: List<Double>, assignments: List<Int>): List<Double> {
        val totals = doubleArrayOf(0.0, 0.0, 0.0)
        val count = minOf(currents.size, assignments.size)
        for (index in 0 until count) {
            val phase = assignments[index]
            if (phase !in 0..2) continue
            val raw = currents[index]
            val normalized = if (raw.isFinite()) max(raw, 0.0) else 0.0
            totals[phase] += normalized
        }
        return totals.toList()
    }

    fun threePhaseImbalancePercent(phaseTotals: List<Double>): Double {
        if (phaseTotals.isEmpty()) return 0.0
        val sanitized = phaseTotals.map { if (it.isFinite()) max(it, 0.0) else 0.0 }
        val maxValue = sanitized.max()
        val minValue = sanitized.min()
        if (maxValue <= 0.0) return 0.0
        return (maxValue - minValue) / maxValue * 100.0
    }

    fun tileEstimate(
        roomLengthMeters: BigDecimal,
        roomWidthMeters: BigDecimal,
        tileLengthMillimeters: BigDecimal,
        tileWidthMillimeters: BigDecimal,
        wastePercent: BigDecimal,
        piecesPerPackage: Int,
    ): TileEstimateMetrics? {
        if (roomLengthMeters <= BigDecimal.ZERO ||
            roomWidthMeters <= BigDecimal.ZERO ||
            tileLengthMillimeters <= BigDecimal.ZERO ||
            tileWidthMillimeters <= BigDecimal.ZERO ||
            wastePercent < BigDecimal.ZERO ||
            piecesPerPackage < 1
        ) {
            return null
        }

        val floorArea = roomLengthMeters.multiply(roomWidthMeters)
        val adjustedArea = floorArea.multiply(BigDecimal.ONE.add(wastePercent.movePointLeft(2)))
        val tileArea = tileLengthMillimeters.movePointLeft(3).multiply(tileWidthMillimeters.movePointLeft(3))
        if (tileArea <= BigDecimal.ZERO) return null

        val pieceCount = runCatching {
            adjustedArea.divide(tileArea, 0, RoundingMode.CEILING).intValueExact()
        }.getOrNull() ?: return null
        if (pieceCount < 0) return null

        val packageCountLong = (pieceCount.toLong() + piecesPerPackage.toLong() - 1L) / piecesPerPackage.toLong()
        if (packageCountLong > Int.MAX_VALUE.toLong()) return null
        val packageCount = packageCountLong.toInt()
        return TileEstimateMetrics(
            floorArea = floorArea.toDouble(),
            adjustedArea = adjustedArea.toDouble(),
            adhesiveKg = adjustedArea.multiply(BigDecimal(5)).toDouble(),
            pieceCount = pieceCount,
            packageCount = packageCount,
        )
    }

    private data class IndexedLoad(val index: Int, val current: Double)
}
