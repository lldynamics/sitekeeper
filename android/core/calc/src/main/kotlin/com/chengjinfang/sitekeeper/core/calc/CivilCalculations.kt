package com.chengjinfang.sitekeeper.core.calc

enum class ConcreteGrade(
    val label: String,
    val cementKgPerM3: Double,
    val sandM3PerM3: Double,
    val gravelM3PerM3: Double,
) {
    C20("C20", cementKgPerM3 = 320.0, sandM3PerM3 = 0.53, gravelM3PerM3 = 0.84),
    C25("C25", cementKgPerM3 = 350.0, sandM3PerM3 = 0.50, gravelM3PerM3 = 0.80),
    C30("C30", cementKgPerM3 = 380.0, sandM3PerM3 = 0.47, gravelM3PerM3 = 0.77),
}

object CivilCalcFields {
    const val LENGTH = "length"
    const val WIDTH = "width"
    const val THICKNESS_CM = "thicknessCm"
    const val WASTE_PERCENT = "wastePercent"
    const val DIAMETER_MM = "diameterMm"
    const val BAR_COUNT = "barCount"
    const val UNIT_PRICE = "unitPrice"
    const val WALL_LENGTH = "wallLength"
    const val HEIGHT = "height"
    const val DOOR_DEDUCTION = "doorDeduction"
    const val WINDOW_DEDUCTION = "windowDeduction"
    const val TOTAL_DEDUCTION = "totalDeduction"
}

data class ConcreteEstimateMetrics(
    val netVolumeM3: Double,
    val totalVolumeM3: Double,
    val cementKg: Double,
    val cementBags50Kg: Double,
    val sandM3: Double,
    val gravelM3: Double,
)

data class RebarEstimateMetrics(
    val unitWeightKgPerM: Double,
    val totalWeightKg: Double,
    val tonnage: Double,
    val estimatedCost: Double?,
)

data class WallAreaMetrics(
    val perimeterM: Double,
    val grossAreaM2: Double,
    val deductionAreaM2: Double,
    val netAreaM2: Double,
)

object CivilCalculations {
    fun concreteEstimateValidated(
        lengthMeters: Double,
        widthMeters: Double,
        thicknessCm: Double,
        wastePercent: Double = 5.0,
        grade: ConcreteGrade = ConcreteGrade.C25,
    ): CalcResult<ConcreteEstimateMetrics> =
        CalculationValidator.within(lengthMeters, CivilCalcFields.LENGTH, min = 0.1, max = 10_000.0)
            .flatMap { length ->
                CalculationValidator.within(widthMeters, CivilCalcFields.WIDTH, min = 0.1, max = 10_000.0)
                    .flatMap { width ->
                        CalculationValidator.within(
                            thicknessCm,
                            CivilCalcFields.THICKNESS_CM,
                            min = 1.0,
                            max = 200.0,
                        ).flatMap { thickness ->
                            CalculationValidator.within(
                                wastePercent,
                                CivilCalcFields.WASTE_PERCENT,
                                min = 0.0,
                                max = 40.0,
                            ).flatMap { waste ->
                                val netVolume = length * width * thickness / 100.0
                                val totalVolume = netVolume * (1.0 + waste / 100.0)
                                val cementKg = totalVolume * grade.cementKgPerM3
                                val cementBags = cementKg / 50.0
                                val sand = totalVolume * grade.sandM3PerM3
                                val gravel = totalVolume * grade.gravelM3PerM3
                                if (!netVolume.isFinite() ||
                                    !totalVolume.isFinite() ||
                                    !cementKg.isFinite() ||
                                    !cementBags.isFinite() ||
                                    !sand.isFinite() ||
                                    !gravel.isFinite()
                                ) {
                                    CalcResult.Failure(CalcError.NotFinite(CivilCalcFields.LENGTH))
                                } else {
                                    CalcResult.Success(
                                        ConcreteEstimateMetrics(
                                            netVolumeM3 = netVolume,
                                            totalVolumeM3 = totalVolume,
                                            cementKg = cementKg,
                                            cementBags50Kg = cementBags,
                                            sandM3 = sand,
                                            gravelM3 = gravel,
                                        ),
                                    )
                                }
                            }
                        }
                    }
            }

    fun rebarEstimateValidated(
        diameterMm: Double,
        lengthMeters: Double,
        count: Int,
        unitPricePerKg: Double? = null,
    ): CalcResult<RebarEstimateMetrics> =
        CalculationValidator.within(diameterMm, CivilCalcFields.DIAMETER_MM, min = 4.0, max = 80.0)
            .flatMap { diameter ->
                CalculationValidator.within(lengthMeters, CivilCalcFields.LENGTH, min = 0.5, max = 100.0)
                    .flatMap { length ->
                        CalculationValidator.positiveCount(count, CivilCalcFields.BAR_COUNT, max = 100_000)
                            .flatMap { barCount ->
                                val priceResult = if (unitPricePerKg == null) {
                                    CalcResult.Success(null)
                                } else {
                                    CalculationValidator.within(
                                        unitPricePerKg,
                                        CivilCalcFields.UNIT_PRICE,
                                        min = 0.1,
                                        max = 100_000.0,
                                    ).map { it }
                                }
                                priceResult.flatMap { validPrice ->
                                    val unitWeight = diameter * diameter / 162.0
                                    val totalWeight = unitWeight * length * barCount
                                    val tonnage = totalWeight / 1000.0
                                    val estimatedCost = validPrice?.let { totalWeight * it }
                                    if (!unitWeight.isFinite() ||
                                        !totalWeight.isFinite() ||
                                        !tonnage.isFinite() ||
                                        (estimatedCost != null && !estimatedCost.isFinite())
                                    ) {
                                        CalcResult.Failure(CalcError.NotFinite(CivilCalcFields.LENGTH))
                                    } else {
                                        CalcResult.Success(
                                            RebarEstimateMetrics(
                                                unitWeightKgPerM = unitWeight,
                                                totalWeightKg = totalWeight,
                                                tonnage = tonnage,
                                                estimatedCost = estimatedCost,
                                            ),
                                        )
                                    }
                                }
                            }
                    }
            }

    fun wallAreaValidated(
        walls: List<Double>,
        heightMeters: Double,
        doorDeductionM2: Double = 0.0,
        windowDeductionM2: Double = 0.0,
    ): CalcResult<WallAreaMetrics> {
        for (wall in walls) {
            val checked = CalculationValidator.within(
                wall,
                CivilCalcFields.WALL_LENGTH,
                min = 0.0,
                max = 10_000.0,
            )
            if (checked is CalcResult.Failure) return checked
        }
        val perimeter = walls.sum()
        if (perimeter <= 0.0) {
            return CalcResult.Failure(CalcError.MustBeGreaterThanZero(CivilCalcFields.WALL_LENGTH))
        }
        return CalculationValidator.within(heightMeters, CivilCalcFields.HEIGHT, min = 1.8, max = 20.0)
            .flatMap { height ->
                CalculationValidator.within(
                    doorDeductionM2,
                    CivilCalcFields.DOOR_DEDUCTION,
                    min = 0.0,
                    max = 5_000.0,
                ).flatMap { doors ->
                    CalculationValidator.within(
                        windowDeductionM2,
                        CivilCalcFields.WINDOW_DEDUCTION,
                        min = 0.0,
                        max = 5_000.0,
                    ).flatMap { windows ->
                        val grossArea = perimeter * height
                        val deduction = doors + windows
                        if (!grossArea.isFinite() || !deduction.isFinite()) {
                            return@flatMap CalcResult.Failure(CalcError.NotFinite(CivilCalcFields.WALL_LENGTH))
                        }
                        if (deduction > grossArea) {
                            return@flatMap CalcResult.Failure(
                                CalcError.OutOfRange(
                                    field = CivilCalcFields.TOTAL_DEDUCTION,
                                    min = 0.0,
                                    max = grossArea,
                                ),
                            )
                        }
                        CalcResult.Success(
                            WallAreaMetrics(
                                perimeterM = perimeter,
                                grossAreaM2 = grossArea,
                                deductionAreaM2 = deduction,
                                netAreaM2 = (grossArea - deduction).coerceAtLeast(0.0),
                            ),
                        )
                    }
                }
            }
    }
}
