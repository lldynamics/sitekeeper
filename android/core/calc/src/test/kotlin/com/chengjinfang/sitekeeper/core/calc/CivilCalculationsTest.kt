package com.chengjinfang.sitekeeper.core.calc

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CivilCalculationsTest {

    @Test
    fun concreteEstimateMatchesMixProportionsAndThicknessConversion() {
        val result = CivilCalculations.concreteEstimateValidated(
            lengthMeters = 10.0,
            widthMeters = 4.0,
            thicknessCm = 15.0,
            wastePercent = 5.0,
            grade = ConcreteGrade.C25,
        )

        val metrics = result.getOrNull()!!
        assertEquals(6.0, metrics.netVolumeM3, 1e-9)
        assertEquals(6.3, metrics.totalVolumeM3, 1e-9)
        assertEquals(2205.0, metrics.cementKg, 1e-9)
        assertEquals(44.1, metrics.cementBags50Kg, 1e-9)
        assertEquals(3.15, metrics.sandM3, 1e-9)
        assertEquals(5.04, metrics.gravelM3, 1e-9)

        val c30ZeroWaste = CivilCalculations.concreteEstimateValidated(
            lengthMeters = 5.0,
            widthMeters = 2.0,
            thicknessCm = 20.0,
            wastePercent = 0.0,
            grade = ConcreteGrade.C30,
        ).getOrNull()!!
        assertEquals(2.0, c30ZeroWaste.netVolumeM3, 1e-9)
        assertEquals(2.0, c30ZeroWaste.totalVolumeM3, 1e-9)
        assertEquals(760.0, c30ZeroWaste.cementKg, 1e-9)
        assertEquals(0.94, c30ZeroWaste.sandM3, 1e-9)
        assertEquals(1.54, c30ZeroWaste.gravelM3, 1e-9)
    }

    @Test
    fun concreteEstimateRejectsOutOfRangeInputs() {
        val thinResult = CivilCalculations.concreteEstimateValidated(
            lengthMeters = 10.0,
            widthMeters = 4.0,
            thicknessCm = 0.5,
        )
        assertTrue(thinResult is CalcResult.Failure)

        val highWasteResult = CivilCalculations.concreteEstimateValidated(
            lengthMeters = 10.0,
            widthMeters = 4.0,
            thicknessCm = 10.0,
            wastePercent = 45.0,
        )
        assertTrue(highWasteResult is CalcResult.Failure)
    }

    @Test
    fun rebarEstimateComputesUnitWeightTonnageAndOptionalCost() {
        val noPrice = CivilCalculations.rebarEstimateValidated(
            diameterMm = 18.0,
            lengthMeters = 9.0,
            count = 50,
        ).getOrNull()!!
        // 18 * 18 / 162 = 2.0 kg/m -> 2.0 * 9.0 * 50 = 900.0 kg -> 0.9 t
        assertEquals(2.0, noPrice.unitWeightKgPerM, 1e-9)
        assertEquals(900.0, noPrice.totalWeightKg, 1e-9)
        assertEquals(0.9, noPrice.tonnage, 1e-9)
        assertNull(noPrice.estimatedCost)

        val withPrice = CivilCalculations.rebarEstimateValidated(
            diameterMm = 18.0,
            lengthMeters = 9.0,
            count = 50,
            unitPricePerKg = 4.5,
        ).getOrNull()!!
        assertEquals(4050.0, withPrice.estimatedCost!!, 1e-9)
    }

    @Test
    fun rebarEstimateValidatesBounds() {
        assertTrue(
            CivilCalculations.rebarEstimateValidated(
                diameterMm = 3.0,
                lengthMeters = 9.0,
                count = 10,
            ) is CalcResult.Failure,
        )
        assertTrue(
            CivilCalculations.rebarEstimateValidated(
                diameterMm = 12.0,
                lengthMeters = 9.0,
                count = 0,
            ) is CalcResult.Failure,
        )
        assertTrue(
            CivilCalculations.rebarEstimateValidated(
                diameterMm = 12.0,
                lengthMeters = 9.0,
                count = 10,
                unitPricePerKg = 0.0,
            ) is CalcResult.Failure,
        )
    }

    @Test
    fun wallAreaComputesPerimeterDeductionsAndValidatesBounds() {
        val metrics = CivilCalculations.wallAreaValidated(
            walls = listOf(5.0, 4.0, 5.0, 0.0),
            heightMeters = 3.0,
            doorDeductionM2 = 2.1,
            windowDeductionM2 = 3.9,
        ).getOrNull()!!
        assertEquals(14.0, metrics.perimeterM, 1e-9)
        assertEquals(42.0, metrics.grossAreaM2, 1e-9)
        assertEquals(6.0, metrics.deductionAreaM2, 1e-9)
        assertEquals(36.0, metrics.netAreaM2, 1e-9)

        val allZeroWalls = CivilCalculations.wallAreaValidated(
            walls = listOf(0.0, 0.0),
            heightMeters = 2.8,
        )
        assertTrue(allZeroWalls is CalcResult.Failure)

        val overDeducted = CivilCalculations.wallAreaValidated(
            walls = listOf(2.0),
            heightMeters = 2.0,
            doorDeductionM2 = 3.0,
            windowDeductionM2 = 2.0,
        )
        assertTrue(overDeducted is CalcResult.Failure)
    }
}
