package com.chengjinfang.sitekeeper.core.calc

import java.io.File
import java.math.BigDecimal
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EngineeringCalculationsVectorTest {

    private val root: JsonObject by lazy {
        val file = resolveVectorsFile()
        assertTrue("Expected vectors file at ${file.absolutePath}", file.exists())
        Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject
    }

    @Test
    fun allEngineeringCalculationVectorsMatchContract() {
        val eng = root.getValue("engineeringCalculations").jsonObject

        for (vec in eng.getValue("ampacity").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val actual = EngineeringCalculations.ampacity(
                section = input.getValue("section").toContractDouble(),
                isCopper = input.getValue("isCopper").jsonPrimitive.boolean,
            )
            assertEquals(id, expected.getValue("ampacity").toContractDouble(), actual, tol)
        }

        for (vec in eng.getValue("circleArea").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val actual = EngineeringCalculations.circleArea(
                diameter = input.getValue("diameter").toContractDouble(),
            )
            assertEquals(id, expected.getValue("area").toContractDouble(), actual, tol)
        }

        for (vec in eng.getValue("unitConvert").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val value = input.getValue("value").toContractDouble()
            val fromFactor = input.getValue("fromFactor").toContractDouble()
            val toFactor = input.getValue("toFactor").toContractDouble()
            assertEquals(
                id,
                expected.getValue("value").toContractDouble(),
                EngineeringCalculations.unitConvert(value, fromFactor, toFactor),
                tol,
            )
            assertDoubleResult(
                id = id,
                expected = expected.getValue("validatedResult").jsonObject,
                actual = EngineeringCalculations.unitConvertValidated(value, fromFactor, toFactor),
                tol = tol,
            )
        }

        for (vec in eng.getValue("circuitCurrent").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val powerKW = input.getValue("powerKW").toContractDouble()
            val voltage = input.getValue("voltage").toContractDouble()
            val powerFactor = input.getValue("powerFactor").toContractDouble()
            val isThreePhase = input.getValue("isThreePhase").jsonPrimitive.boolean
            assertEquals(
                id,
                expected.getValue("value").toContractDouble(),
                EngineeringCalculations.circuitCurrent(powerKW, voltage, powerFactor, isThreePhase),
                tol,
            )
            assertDoubleResult(
                id = id,
                expected = expected.getValue("validatedResult").jsonObject,
                actual = EngineeringCalculations.circuitCurrentValidated(powerKW, voltage, powerFactor, isThreePhase),
                tol = tol,
            )
        }

        for (vec in eng.getValue("recommendedBreaker").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val actual = EngineeringCalculations.recommendedBreaker(
                current = input.getValue("current").toContractDouble(),
                safetyFactor = input.getValue("safetyFactor").toContractDouble(),
            )
            val expEl = expected.getValue("breakerAmps")
            if (expEl is JsonNull) assertNull(id, actual) else assertEquals(id, expEl.jsonPrimitive.int, actual)
        }

        for (vec in eng.getValue("recommendedWireSectionByAmpacity").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val actual = EngineeringCalculations.recommendedWireSectionByAmpacity(
                current = input.getValue("current").toContractDouble(),
                isCopper = input.getValue("isCopper").jsonPrimitive.boolean,
                safetyFactor = input.getValue("safetyFactor").toContractDouble(),
            )
            val expEl = expected.getValue("section")
            if (expEl is JsonNull) {
                assertNull(id, actual)
            } else {
                assertNotNull(id, actual)
                assertEquals(id, expEl.toContractDouble(), actual!!, 1e-12)
            }
        }

        for (vec in eng.getValue("voltageDrop").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val current = input.getValue("current").toContractDouble()
            val length = input.getValue("length").toContractDouble()
            val section = input.getValue("section").toContractDouble()
            val voltage = input.getValue("voltage").toContractDouble()
            val isLoopLength = input.getValue("isLoopLength").jsonPrimitive.boolean
            val resistivity = input.getValue("resistivity").toContractDouble()
            val isThreePhase = input.getValue("isThreePhase").jsonPrimitive.boolean

            val metrics = EngineeringCalculations.voltageDrop(
                current, length, section, voltage, isLoopLength, resistivity, isThreePhase,
            )
            assertEquals(id, expected.getValue("resistance").toContractDouble(), metrics.resistance, tol)
            assertEquals(id, expected.getValue("dropV").toContractDouble(), metrics.dropV, tol)
            assertEquals(id, expected.getValue("dropPercent").toContractDouble(), metrics.dropPercent, tol)

            val validatedExpected = expected.getValue("validatedResult").jsonObject
            val validatedActual = EngineeringCalculations.voltageDropValidated(
                current, length, section, voltage, isLoopLength, resistivity, isThreePhase,
            )
            if (validatedExpected.getValue("ok").jsonPrimitive.boolean) {
                assertTrue(id, validatedActual is CalcResult.Success)
                val v = (validatedActual as CalcResult.Success).value
                assertEquals(id, validatedExpected.getValue("resistance").toContractDouble(), v.resistance, tol)
                assertEquals(id, validatedExpected.getValue("dropV").toContractDouble(), v.dropV, tol)
                assertEquals(id, validatedExpected.getValue("dropPercent").toContractDouble(), v.dropPercent, tol)
            } else {
                assertTrue(id, validatedActual is CalcResult.Failure)
                assertCalcError(
                    id = id,
                    expected = validatedExpected.getValue("error").jsonObject,
                    actual = (validatedActual as CalcResult.Failure).error,
                )
            }
        }

        for (vec in eng.getValue("recommendedWireSection").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val actual = EngineeringCalculations.recommendedWireSection(
                current = input.getValue("current").toContractDouble(),
                length = input.getValue("length").toContractDouble(),
                voltage = input.getValue("voltage").toContractDouble(),
                isLoopLength = input.getValue("isLoopLength").jsonPrimitive.boolean,
                isCopper = input.getValue("isCopper").jsonPrimitive.boolean,
                maxDropPercent = input.getValue("maxDropPercent").toContractDouble(),
                isThreePhase = input.getValue("isThreePhase").jsonPrimitive.boolean,
            )
            val expEl = expected.getValue("section")
            if (expEl is JsonNull) {
                assertNull(id, actual)
            } else {
                assertNotNull(id, actual)
                assertEquals(id, expEl.toContractDouble(), actual!!, 1e-12)
            }
        }

        for (vec in eng.getValue("conduitFillRate").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val d = input.getValue("conduitInnerDiameter").toContractDouble()
            val w = input.getValue("wireDiameter").toContractDouble()
            val c = input.getValue("wireCount").jsonPrimitive.int
            assertEquals(
                id,
                expected.getValue("fillRate").toContractDouble(),
                EngineeringCalculations.conduitFillRate(d, w, c),
                tol,
            )
            assertDoubleResult(
                id = id,
                expected = expected.getValue("validatedResult").jsonObject,
                actual = EngineeringCalculations.conduitFillRateValidated(d, w, c),
                tol = tol,
            )
        }

        for (vec in eng.getValue("recommendedConduitDiameter").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val actual = EngineeringCalculations.recommendedConduitDiameter(
                wireDiameter = input.getValue("wireDiameter").toContractDouble(),
                wireCount = input.getValue("wireCount").jsonPrimitive.int,
                maxFill = input.getValue("maxFill").toContractDouble(),
            )
            val expEl = expected.getValue("diameter")
            if (expEl is JsonNull) {
                assertNull(id, actual)
            } else {
                assertNotNull(id, actual)
                assertEquals(id, expEl.toContractDouble(), actual!!, 1e-12)
            }
        }

        for (vec in eng.getValue("cableArea").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val d = input.getValue("diameter").toContractDouble()
            val c = input.getValue("count").jsonPrimitive.int
            assertEquals(
                id,
                expected.getValue("area").toContractDouble(),
                EngineeringCalculations.cableArea(d, c),
                tol,
            )
            assertDoubleResult(
                id = id,
                expected = expected.getValue("validatedResult").jsonObject,
                actual = EngineeringCalculations.cableAreaValidated(d, c),
                tol = tol,
            )
        }

        for (vec in eng.getValue("trayFillRate").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            assertDoubleResult(
                id = id,
                expected = expected.getValue("validatedResult").jsonObject,
                actual = EngineeringCalculations.trayFillRateValidated(
                    width = input.getValue("width").toContractDouble(),
                    height = input.getValue("height").toContractDouble(),
                    cableArea = input.getValue("cableArea").toContractDouble(),
                ),
                tol = tol,
            )
        }

        for (vec in eng.getValue("recommendedTraySize").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val actual = EngineeringCalculations.recommendedTraySize(
                cableArea = input.getValue("cableArea").toContractDouble(),
                maxFill = input.getValue("maxFill").toContractDouble(),
            )
            val expEl = expected.getValue("size")
            if (expEl is JsonNull) {
                assertNull(id, actual)
            } else {
                val expObj = expEl.jsonObject
                assertNotNull(id, actual)
                assertEquals(id, expObj.getValue("width").toContractDouble(), actual!!.width, 1e-12)
                assertEquals(id, expObj.getValue("height").toContractDouble(), actual.height, 1e-12)
            }
        }

        for (vec in eng.getValue("threePhaseBalancing").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)
            val currents = input.getValue("currents").jsonArray.map { it.toContractDouble() }
            val assignments = EngineeringCalculations.assignThreePhases(currents)
            val totals = EngineeringCalculations.phaseTotals(currents, assignments)
            val imbalance = EngineeringCalculations.threePhaseImbalancePercent(totals)

            assertEquals(id, expected.getValue("assignments").jsonArray.map { it.jsonPrimitive.int }, assignments)
            val expectedTotals = expected.getValue("phaseTotals").jsonArray.map { it.toContractDouble() }
            assertEquals(id, expectedTotals.size, totals.size)
            for (i in expectedTotals.indices) {
                assertEquals("$id[$i]", expectedTotals[i], totals[i], tol)
            }
            assertEquals(id, expected.getValue("imbalancePercent").toContractDouble(), imbalance, tol)
        }

        for (vec in eng.getValue("tileEstimate").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expEl = obj.getValue("expected")
            val tol = obj.doubleOr("tolerance", 1e-12)
            val actual = EngineeringCalculations.tileEstimate(
                roomLengthMeters = BigDecimal(input.str("roomLengthMeters")),
                roomWidthMeters = BigDecimal(input.str("roomWidthMeters")),
                tileLengthMillimeters = BigDecimal(input.str("tileLengthMillimeters")),
                tileWidthMillimeters = BigDecimal(input.str("tileWidthMillimeters")),
                wastePercent = BigDecimal(input.str("wastePercent")),
                piecesPerPackage = input.getValue("piecesPerPackage").jsonPrimitive.int,
            )
            if (expEl is JsonNull) {
                assertNull(id, actual)
            } else {
                val expObj = expEl.jsonObject
                assertNotNull(id, actual)
                assertEquals(id, expObj.getValue("floorArea").toContractDouble(), actual!!.floorArea, tol)
                assertEquals(id, expObj.getValue("adjustedArea").toContractDouble(), actual.adjustedArea, tol)
                assertEquals(id, expObj.getValue("adhesiveKg").toContractDouble(), actual.adhesiveKg, tol)
                assertEquals(id, expObj.getValue("pieceCount").jsonPrimitive.int, actual.pieceCount)
                assertEquals(id, expObj.getValue("packageCount").jsonPrimitive.int, actual.packageCount)
            }
        }
    }

    @Test
    fun allSlopeHeightVectorsMatchContract() {
        val slopeRoot = root.getValue("slopeHeightCalculation").jsonObject

        for (vec in slopeRoot.getValue("fromHeight").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)

            val actual = SlopeHeightCalculation.fromHeight(
                horizontalDistance = input.getValue("horizontalDistance").toContractDouble(),
                distanceUnit = SiteLengthUnit.fromSymbol(input.str("distanceUnit"))!!,
                height = input.getValue("height").toContractDouble(),
                heightUnit = SiteLengthUnit.fromSymbol(input.str("heightUnit"))!!,
            )
            assertSlopeResult(id, expected, actual, tol)
        }

        for (vec in slopeRoot.getValue("fromSlope").jsonArray) {
            val obj = vec.jsonObject
            val id = obj.str("id")
            val input = obj.getValue("input").jsonObject
            val expected = obj.getValue("expected").jsonObject
            val tol = obj.doubleOr("tolerance", 1e-12)

            val actual = SlopeHeightCalculation.fromSlope(
                horizontalDistance = input.getValue("horizontalDistance").toContractDouble(),
                distanceUnit = SiteLengthUnit.fromSymbol(input.str("distanceUnit"))!!,
                slope = input.getValue("slope").toContractDouble(),
                slopeUnit = SiteSlopeUnit.fromSymbol(input.str("slopeUnit"))!!,
            )
            assertSlopeResult(id, expected, actual, tol)
        }
    }

    private fun assertSlopeResult(
        id: String,
        expected: JsonObject,
        actual: CalcResult<SlopeHeightMetrics>,
        tol: Double,
    ) {
        if (expected.getValue("ok").jsonPrimitive.boolean) {
            assertTrue(id, actual is CalcResult.Success)
            val m = (actual as CalcResult.Success).value
            assertEquals(id, expected.getValue("distanceMeters").toContractDouble(), m.distanceMeters, tol)
            assertEquals(id, expected.getValue("heightMeters").toContractDouble(), m.heightMeters, tol)
            assertEquals(id, expected.getValue("gradient").toContractDouble(), m.gradient, tol)
        } else {
            assertTrue(id, actual is CalcResult.Failure)
            assertCalcError(id, expected.getValue("error").jsonObject, (actual as CalcResult.Failure).error)
        }
    }

    private fun assertDoubleResult(
        id: String,
        expected: JsonObject,
        actual: CalcResult<Double>,
        tol: Double,
    ) {
        if (expected.getValue("ok").jsonPrimitive.boolean) {
            assertTrue(id, actual is CalcResult.Success)
            assertEquals(
                id,
                expected.getValue("value").toContractDouble(),
                (actual as CalcResult.Success).value,
                tol,
            )
        } else {
            assertTrue(id, actual is CalcResult.Failure)
            assertCalcError(id, expected.getValue("error").jsonObject, (actual as CalcResult.Failure).error)
        }
    }

    private fun assertCalcError(id: String, expected: JsonObject, actual: CalcError) {
        val expectedKind = expected.str("kind")
        val expectedField = expected.str("field")
        assertEquals(id, expectedField, actual.field)
        when (expectedKind) {
            "invalidNumber" -> assertTrue(id, actual is CalcError.InvalidNumber)
            "notFinite" -> assertTrue(id, actual is CalcError.NotFinite)
            "mustBeNonNegative" -> assertTrue(id, actual is CalcError.MustBeNonNegative)
            "mustBeGreaterThanZero" -> assertTrue(id, actual is CalcError.MustBeGreaterThanZero)
            "outOfRange" -> {
                assertTrue(id, actual is CalcError.OutOfRange)
                val out = actual as CalcError.OutOfRange
                assertEquals(id, expected.getValue("min").toContractDouble(), out.min, 1e-12)
                assertEquals(id, expected.getValue("max").toContractDouble(), out.max, 1e-12)
            }
            "countOutOfRange" -> {
                assertTrue(id, actual is CalcError.CountOutOfRange)
                val out = actual as CalcError.CountOutOfRange
                assertEquals(id, expected.getValue("min").jsonPrimitive.int, out.min)
                assertEquals(id, expected.getValue("max").jsonPrimitive.int, out.max)
            }
            else -> error("Unknown expected error kind '$expectedKind' in vector $id")
        }
    }

    private fun JsonObject.str(key: String): String = getValue(key).jsonPrimitive.content

    private fun JsonObject.doubleOr(key: String, default: Double): Double =
        this[key]?.toContractDouble() ?: default

    private fun JsonElement.toContractDouble(): Double {
        val primitive = jsonPrimitive
        if (primitive.isString) {
            return when (primitive.content) {
                "NaN" -> Double.NaN
                "Infinity" -> Double.POSITIVE_INFINITY
                "-Infinity" -> Double.NEGATIVE_INFINITY
                else -> primitive.content.toDouble()
            }
        }
        return primitive.double
    }

    private fun resolveVectorsFile(): File {
        val contractsProp = System.getProperty("contractsDir")
        val contractsDir = if (!contractsProp.isNullOrBlank()) {
            File(contractsProp)
        } else {
            File("contracts").takeIf { it.exists() }
                ?: File("../../contracts").takeIf { it.exists() }
                ?: File("../../../contracts")
        }
        return File(contractsDir, "calculators/engineering-calculations-vectors.json")
    }
}
