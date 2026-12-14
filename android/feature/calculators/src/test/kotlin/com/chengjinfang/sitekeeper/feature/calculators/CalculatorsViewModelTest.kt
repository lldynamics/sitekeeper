package com.chengjinfang.sitekeeper.feature.calculators

import com.chengjinfang.sitekeeper.core.calc.CalcError
import com.chengjinfang.sitekeeper.core.calc.CivilCalcFields
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.calc.SiteLengthUnit
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit
import com.chengjinfang.sitekeeper.core.calc.TraySize
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CalculatorsViewModelTest {

    // --- Hub & Navigation ---

    @Test
    fun `hub starts closed with all 11 calculators grouped and precalculated`() {
        val viewModel = CalculatorsViewModel()
        val state = viewModel.uiState.value

        assertFalse(state.isDetailOpen)
        assertEquals(CalculatorGroup.ALL, state.selectedGroup)
        assertEquals(11, CalculatorMode.entries.size)
        assertEquals(5, CalculatorMode.entries.count { it.group == CalculatorGroup.ELECTRICAL })
        assertEquals(4, CalculatorMode.entries.count { it.group == CalculatorGroup.CIVIL })
        assertEquals(2, CalculatorMode.entries.count { it.group == CalculatorGroup.SURVEY_TOOLS })

        viewModel.selectGroup(CalculatorGroup.CIVIL)
        assertEquals(CalculatorGroup.CIVIL, viewModel.uiState.value.selectedGroup)

        viewModel.openCalculator(CalculatorMode.CONCRETE)
        assertTrue(viewModel.uiState.value.isDetailOpen)
        assertEquals(CalculatorMode.CONCRETE, viewModel.uiState.value.activeMode)

        viewModel.closeCalculator()
        assertFalse(viewModel.uiState.value.isDetailOpen)
    }

    @Test
    fun `resetActiveCalculator restores defaults for currently active tool`() {
        val viewModel = CalculatorsViewModel()
        viewModel.openCalculator(CalculatorMode.CONCRETE)
        viewModel.updateConcreteLength("bad")
        assertTrue(viewModel.uiState.value.concrete.hasError)

        viewModel.resetActiveCalculator()
        val reset = viewModel.uiState.value.concrete
        assertFalse(reset.hasError)
        assertEquals("10", reset.lengthMetersInput)
        assertNotNull(reset.metrics)
    }

    // --- 1. Current & Breaker ---

    @Test
    fun `initial current breaker state calculates valid load current and sizing`() {
        val viewModel = CalculatorsViewModel()
        val cb = viewModel.uiState.value.currentBreaker

        assertFalse(cb.hasError)
        assertNotNull(cb.currentAmps)
        assertTrue((cb.currentAmps ?: 0.0) > 20.0)
        assertNotNull(cb.recommendedBreakerAmps)
        assertNotNull(cb.recommendedWireSectionMm2)
    }

    @Test
    fun `switching to single phase updates default voltage and recalculates`() {
        val viewModel = CalculatorsViewModel()
        viewModel.setThreePhase(false)

        val cb = viewModel.uiState.value.currentBreaker
        assertFalse(cb.isThreePhase)
        assertEquals("220", cb.voltageInput)
        assertFalse(cb.hasError)
        assertNotNull(cb.currentAmps)
    }

    @Test
    fun `invalid or blank current breaker inputs behave properly`() {
        val viewModel = CalculatorsViewModel()
        viewModel.updatePowerFactor("1.5")

        val outOfRange = viewModel.uiState.value.currentBreaker
        assertTrue(outOfRange.hasError)
        assertTrue(outOfRange.error is CalcError.OutOfRange)
        assertNull(outOfRange.currentAmps)
        assertNull(outOfRange.recommendedBreakerAmps)
        assertNull(outOfRange.recommendedWireSectionMm2)

        viewModel.updatePowerFactor("0.85")
        viewModel.updatePowerKw("")
        val blank = viewModel.uiState.value.currentBreaker
        assertFalse(blank.hasError)
        assertNull(blank.currentAmps)

        viewModel.updatePowerKw("abc")
        val invalidSyntax = viewModel.uiState.value.currentBreaker
        assertTrue(invalidSyntax.hasError)
        assertTrue(invalidSyntax.error is CalcError.InvalidNumber)
    }

    // --- 2. Voltage Drop ---

    @Test
    fun `voltage drop computes three phase drop and switches single phase loop modes`() {
        val viewModel = CalculatorsViewModel()
        val initial = viewModel.uiState.value.voltageDrop
        assertFalse(initial.hasError)
        assertNotNull(initial.dropV)
        assertNotNull(initial.dropPercent)
        assertNotNull(initial.sectionAmpacityAmps)
        assertNotNull(initial.recommendedSectionMm2)

        viewModel.setVoltageDropThreePhase(false)
        assertEquals("220", viewModel.uiState.value.voltageDrop.voltageInput)
        viewModel.setVoltageDropLoopLength(false)
        val oneWayDrop = viewModel.uiState.value.voltageDrop.dropV!!

        viewModel.setVoltageDropLoopLength(true)
        val loopDrop = viewModel.uiState.value.voltageDrop.dropV!!
        assertEquals(oneWayDrop, loopDrop * 2.0, 1e-9)

        viewModel.updateVoltageDropMaxDropPercent("0")
        assertTrue(viewModel.uiState.value.voltageDrop.error is CalcError.OutOfRange)
    }

    @Test
    fun `voltage drop flags excessive percentage against limit`() {
        val viewModel = CalculatorsViewModel()
        viewModel.updateVoltageDropCurrent("60")
        viewModel.updateVoltageDropLength("250")
        viewModel.updateVoltageDropSection("2.5")
        viewModel.updateVoltageDropMaxDropPercent("3")

        val vd = viewModel.uiState.value.voltageDrop
        assertFalse(vd.hasError)
        assertEquals(false, vd.isWithinDropLimit)
        assertEquals(false, vd.isWithinAmpacity)
    }

    // --- 3. Conduit Fill ---

    @Test
    fun `conduit fill validates 40 percent threshold and supports area mode`() {
        val viewModel = CalculatorsViewModel()
        val initial = viewModel.uiState.value.conduitFill
        assertFalse(initial.hasError)
        assertEquals(true, initial.isCompliant)
        val initialFill = initial.fillRatePercent!!

        viewModel.setConduitWireInputMode(ConduitWireInputMode.AREA)
        val areaMode = viewModel.uiState.value.conduitFill
        assertFalse(areaMode.hasError)
        assertEquals(initialFill, areaMode.fillRatePercent!!, 0.2)

        viewModel.setConduitWireInputMode(ConduitWireInputMode.DIAMETER)
        viewModel.updateConduitWireCount("25")
        val overfilled = viewModel.uiState.value.conduitFill
        assertFalse(overfilled.hasError)
        assertEquals(false, overfilled.isCompliant)
        assertTrue((overfilled.fillRatePercent ?: 0.0) > 40.0)

        viewModel.updateConduitWireCount("0")
        assertTrue(viewModel.uiState.value.conduitFill.error is CalcError.CountOutOfRange)
    }

    // --- 4. Tray Fill ---

    @Test
    fun `tray fill supports dynamic cable groups and tray size presets`() {
        val viewModel = CalculatorsViewModel()
        val initial = viewModel.uiState.value.trayFill
        assertFalse(initial.hasError)
        assertEquals(2, initial.cableGroups.size)
        assertEquals(true, initial.isCompliant)
        val initialArea = initial.totalCableAreaMm2!!

        viewModel.addTrayCableGroup()
        val added = viewModel.uiState.value.trayFill
        assertEquals(3, added.cableGroups.size)
        assertTrue((added.totalCableAreaMm2 ?: 0.0) > initialArea)

        val thirdId = added.cableGroups.last().id
        viewModel.updateTrayCableGroupDiameter(thirdId, "30")
        viewModel.updateTrayCableGroupCount(thirdId, "20")
        viewModel.selectTraySizePreset(TraySize(100.0, 50.0))
        assertEquals(false, viewModel.uiState.value.trayFill.isCompliant)

        viewModel.removeTrayCableGroup(thirdId)
        assertEquals(2, viewModel.uiState.value.trayFill.cableGroups.size)

        val firstId = viewModel.uiState.value.trayFill.cableGroups.first().id
        val secondId = viewModel.uiState.value.trayFill.cableGroups.last().id
        viewModel.removeTrayCableGroup(secondId)
        viewModel.removeTrayCableGroup(firstId)
        assertEquals(1, viewModel.uiState.value.trayFill.cableGroups.size)

        viewModel.updateTrayCableGroupDiameter(firstId, "-5")
        assertTrue(viewModel.uiState.value.trayFill.error is CalcError.MustBeGreaterThanZero)
    }

    // --- 5. Three-Phase Balance ---

    @Test
    fun `three phase balance dynamically adds removes circuits and computes imbalance`() {
        val viewModel = CalculatorsViewModel()
        val initial = viewModel.uiState.value.threePhaseBalance
        assertFalse(initial.hasError)
        assertEquals(5, initial.circuits.size)
        assertEquals(3, initial.phaseTotalsKw.size)
        assertEquals(true, initial.isBalanced)
        assertTrue(initial.circuits.all { val phase = it.assignedPhase; phase != null && phase in 0..2 })

        viewModel.addThreePhaseCircuit("30.0")
        val imbalanced = viewModel.uiState.value.threePhaseBalance
        assertEquals(6, imbalanced.circuits.size)
        assertEquals(false, imbalanced.isBalanced)
        assertTrue((imbalanced.imbalancePercent ?: 0.0) > 15.0)

        val lastId = imbalanced.circuits.last().id
        viewModel.updateThreePhaseCircuitLabel(lastId, "Hoist")
        assertEquals("Hoist", viewModel.uiState.value.threePhaseBalance.circuits.last().label)

        viewModel.updateThreePhaseCircuitPower(lastId, "bad")
        val badState = viewModel.uiState.value.threePhaseBalance
        assertTrue(badState.hasError)
        assertTrue(badState.circuits.all { it.assignedPhase == null })

        viewModel.removeThreePhaseCircuit(lastId)
        assertEquals(5, viewModel.uiState.value.threePhaseBalance.circuits.size)
        assertFalse(viewModel.uiState.value.threePhaseBalance.hasError)
    }

    // --- 6. Concrete ---

    @Test
    fun `concrete calculator computes mix volumes and validates bounds`() {
        val viewModel = CalculatorsViewModel()
        val c25 = viewModel.uiState.value.concrete
        assertFalse(c25.hasError)
        val m25 = c25.metrics!!
        assertEquals(6.0, m25.netVolumeM3, 1e-9)
        assertEquals(6.3, m25.totalVolumeM3, 1e-9)
        assertEquals(2205.0, m25.cementKg, 1e-9)
        assertEquals(44.1, m25.cementBags50Kg, 1e-9)

        viewModel.selectConcreteGrade(ConcreteGrade.C30)
        viewModel.updateConcreteWastePercent("10")
        val c30 = viewModel.uiState.value.concrete.metrics!!
        assertEquals(6.6, c30.totalVolumeM3, 1e-9)
        assertEquals(6.6 * 380.0, c30.cementKg, 1e-9)

        viewModel.updateConcreteThicknessCm("0.5")
        val error = viewModel.uiState.value.concrete.error
        assertTrue(error is CalcError.OutOfRange)
        assertEquals(CivilCalcFields.THICKNESS_CM, error?.field)
    }

    // --- 7. Rebar ---

    @Test
    fun `rebar calculator computes weight tonnage optional cost and validates bounds`() {
        val viewModel = CalculatorsViewModel()
        viewModel.updateRebarDiameter("18")
        viewModel.updateRebarLength("9")
        viewModel.updateRebarCount("50")
        viewModel.updateRebarUnitPrice("")

        val noPrice = viewModel.uiState.value.rebar
        assertFalse(noPrice.hasError)
        assertEquals(2.0, noPrice.metrics!!.unitWeightKgPerM, 1e-9)
        assertEquals(900.0, noPrice.metrics!!.totalWeightKg, 1e-9)
        assertEquals(0.9, noPrice.metrics!!.tonnage, 1e-9)
        assertNull(noPrice.metrics!!.estimatedCost)

        viewModel.updateRebarUnitPrice("4.5")
        assertEquals(4050.0, viewModel.uiState.value.rebar.metrics!!.estimatedCost!!, 1e-9)

        viewModel.updateRebarDiameter("3")
        assertTrue(viewModel.uiState.value.rebar.error is CalcError.OutOfRange)
    }

    // --- 8. Tile Estimate ---

    @Test
    fun `tile estimate calculates piece count boxes adhesive and validates waste`() {
        val viewModel = CalculatorsViewModel()
        viewModel.updateTileRoomLength("6")
        viewModel.updateTileRoomWidth("4")
        viewModel.selectTilePreset(800, 800)
        viewModel.updateTileWastePercent("10")
        viewModel.updateTilePiecesPerPackage("3")

        val tile = viewModel.uiState.value.tileEstimate
        assertFalse(tile.hasError)
        val metrics = tile.metrics!!
        assertEquals(24.0, metrics.floorArea, 1e-9)
        assertEquals(26.4, metrics.adjustedArea, 1e-9)
        assertEquals(42, metrics.pieceCount)
        assertEquals(14, metrics.packageCount)
        assertEquals(132.0, metrics.adhesiveKg, 1e-9)

        viewModel.updateTileWastePercent("60")
        assertTrue(viewModel.uiState.value.tileEstimate.error is CalcError.OutOfRange)
    }

    // --- 9. Wall Area ---

    @Test
    fun `wall area computes net area with blank optional walls and catches over deduction`() {
        val viewModel = CalculatorsViewModel()
        viewModel.updateWallLength(0, "5")
        viewModel.updateWallLength(1, "4")
        viewModel.updateWallLength(2, "5")
        viewModel.updateWallLength(3, "")
        viewModel.updateWallHeight("3")
        viewModel.updateWallDoorDeduction("2.1")
        viewModel.updateWallWindowDeduction("3.9")

        val wall = viewModel.uiState.value.wallArea
        assertFalse(wall.hasError)
        assertEquals(14.0, wall.metrics!!.perimeterM, 1e-9)
        assertEquals(42.0, wall.metrics!!.grossAreaM2, 1e-9)
        assertEquals(6.0, wall.metrics!!.deductionAreaM2, 1e-9)
        assertEquals(36.0, wall.metrics!!.netAreaM2, 1e-9)

        viewModel.updateWallDoorDeduction("50")
        val overDeducted = viewModel.uiState.value.wallArea
        assertTrue(overDeducted.error is CalcError.OutOfRange)
        assertEquals(CivilCalcFields.TOTAL_DEDUCTION, overDeducted.error?.field)
    }

    // --- 10. Slope & Height ---

    @Test
    fun `slope height converts both slope to height and height to slope across units`() {
        val viewModel = CalculatorsViewModel()
        viewModel.setSlopeMode(SlopeCalculationMode.SLOPE_TO_HEIGHT)
        viewModel.updateSlopeDistance("20")
        viewModel.selectSlopeDistanceUnit(SiteLengthUnit.METERS)
        viewModel.updateSlopeValue("50")
        viewModel.selectSlopeUnit(SiteSlopeUnit.RATIO)

        val fromRatio = viewModel.uiState.value.slopeHeight
        assertFalse(fromRatio.hasError)
        assertEquals(20.0, fromRatio.metrics!!.distanceMeters, 1e-9)
        assertEquals(0.4, fromRatio.metrics!!.heightMeters, 1e-9)
        assertEquals(0.02, fromRatio.metrics!!.gradient, 1e-9)

        viewModel.setSlopeMode(SlopeCalculationMode.HEIGHT_TO_SLOPE)
        viewModel.updateSlopeDistance("1000")
        viewModel.selectSlopeDistanceUnit(SiteLengthUnit.CENTIMETERS)
        viewModel.updateSlopeHeight("250")
        viewModel.selectSlopeHeightUnit(SiteLengthUnit.MILLIMETERS)

        val fromHeight = viewModel.uiState.value.slopeHeight
        assertFalse(fromHeight.hasError)
        assertEquals(10.0, fromHeight.metrics!!.distanceMeters, 1e-9)
        assertEquals(0.25, fromHeight.metrics!!.heightMeters, 1e-9)
        assertEquals(0.025, fromHeight.metrics!!.gradient, 1e-9)

        viewModel.setSlopeMode(SlopeCalculationMode.SLOPE_TO_HEIGHT)
        viewModel.updateSlopeValue("0")
        assertTrue(viewModel.uiState.value.slopeHeight.error is CalcError.MustBeGreaterThanZero)
    }

    // --- 11. Unit Converter ---

    @Test
    fun `unit converter converts length power and handles invalid values`() {
        val viewModel = CalculatorsViewModel()
        val initial = viewModel.uiState.value.unitConverter

        assertFalse(initial.hasError)
        assertEquals(1.0, initial.convertedValue ?: 0.0, 1e-6)

        viewModel.swapUnits()
        val swapped = viewModel.uiState.value.unitConverter
        assertEquals(10000.0, swapped.convertedValue ?: 0.0, 1e-6)

        viewModel.selectUnitCategory(UnitCategory.POWER)
        val powerOptions = unitOptionsFor(UnitCategory.POWER)
        viewModel.selectFromUnit(powerOptions.first { it.id == "kw" })
        viewModel.selectToUnit(powerOptions.first { it.id == "w" })
        viewModel.updateUnitInput("2.5")
        assertEquals(2500.0, viewModel.uiState.value.unitConverter.convertedValue ?: 0.0, 1e-6)

        viewModel.updateUnitInput("-3")
        assertTrue(viewModel.uiState.value.unitConverter.error is CalcError.MustBeNonNegative)
    }

    // --- Error Localization Mapping ---

    @Test
    fun `all core calc fields and error variants map to dedicated localized resources`() {
        val knownFields = listOf(
            "换算数值", "原单位系数", "目标单位系数", "功率", "电压", "功率因数",
            "计算过程", "计算结果", "电流", "长度", "截面积", "电阻率",
            "线管内径", "导线外径", "导线根数", "穿线率",
            "电缆外径", "电缆根数", "电缆面积", "桥架宽度", "桥架高度", "电缆总面积", "填充率",
            "坡比", "坡度", "高差", "水平距离",
            CivilCalcFields.LENGTH, CivilCalcFields.WIDTH, CivilCalcFields.THICKNESS_CM,
            CivilCalcFields.WASTE_PERCENT, CivilCalcFields.DIAMETER_MM, CivilCalcFields.BAR_COUNT,
            CivilCalcFields.UNIT_PRICE, CivilCalcFields.WALL_LENGTH, CivilCalcFields.HEIGHT,
            CivilCalcFields.DOOR_DEDUCTION, CivilCalcFields.WINDOW_DEDUCTION, CivilCalcFields.TOTAL_DEDUCTION,
            CalcFieldKeys.WIRE_AREA, CalcFieldKeys.MAX_DROP_PERCENT, CalcFieldKeys.CIRCUIT_LOAD,
            CalcFieldKeys.ROOM_LENGTH, CalcFieldKeys.ROOM_WIDTH, CalcFieldKeys.TILE_LENGTH,
            CalcFieldKeys.TILE_WIDTH, CalcFieldKeys.PIECES_PER_PACKAGE,
        )

        for (field in knownFields) {
            assertNotEquals(
                "Field '$field' should not fall back to generic label",
                R.string.calculators_field_generic,
                resolveCalcFieldNameRes(field),
            )
        }

        val errors = listOf(
            CalcError.InvalidNumber("功率"),
            CalcError.NotFinite("电压"),
            CalcError.MustBeNonNegative("换算数值"),
            CalcError.MustBeGreaterThanZero("水平距离"),
            CalcError.OutOfRange(CivilCalcFields.THICKNESS_CM, 1.0, 200.0),
            CalcError.CountOutOfRange(CivilCalcFields.BAR_COUNT, 1, 100_000),
        )
        val templates = errors.map { resolveCalcErrorTemplateRes(it) }.toSet()
        assertEquals(6, templates.size)
    }

    // --- History Formatting & Dialog State ---

    @Test
    fun `buildCalculatorHistoryDraft formats concise input and result for all 11 calculators`() {
        val viewModel = CalculatorsViewModel()

        for (mode in CalculatorMode.entries) {
            viewModel.openCalculator(mode)
            val draft = buildCalculatorHistoryDraft(viewModel.uiState.value)
            assertNotNull("Expected valid history draft for $mode", draft)
            assertTrue("Tool should not be blank for $mode", draft!!.tool.isNotBlank())
            assertTrue("Input should not be blank for $mode", draft.input.isNotBlank())
            assertTrue("Result should not be blank for $mode", draft.result.isNotBlank())
        }

        viewModel.openCalculator(CalculatorMode.CURRENT_BREAKER)
        val cbDraft = buildCalculatorHistoryDraft(viewModel.uiState.value)!!
        assertTrue(cbDraft.input.contains("kW"))
        assertTrue(cbDraft.result.contains("A"))

        viewModel.openCalculator(CalculatorMode.CONCRETE)
        val concreteDraft = buildCalculatorHistoryDraft(viewModel.uiState.value)!!
        assertTrue(concreteDraft.input.contains("C25"))
        assertTrue(concreteDraft.result.contains("m³"))

        viewModel.openCalculator(CalculatorMode.UNIT_CONVERTER)
        val ucDraft = buildCalculatorHistoryDraft(viewModel.uiState.value)!!
        assertTrue(ucDraft.input.contains("→"))
        assertTrue(ucDraft.result.contains("m"))
    }

    @Test
    fun `buildCalculatorHistoryDraft returns null on error or blank active calculator`() {
        val viewModel = CalculatorsViewModel()
        viewModel.openCalculator(CalculatorMode.CURRENT_BREAKER)
        viewModel.updatePowerKw("invalid")
        assertNull(buildCalculatorHistoryDraft(viewModel.uiState.value))

        viewModel.updatePowerKw("")
        assertNull(buildCalculatorHistoryDraft(viewModel.uiState.value))

        viewModel.openCalculator(CalculatorMode.WALL_AREA)
        viewModel.updateWallHeight("0")
        assertNull(buildCalculatorHistoryDraft(viewModel.uiState.value))
    }

    @Test
    fun `history dialog toggles and zero-arg ViewModel safely handles missing repository`() {
        val viewModel = CalculatorsViewModel()
        assertTrue(viewModel.uiState.value.historyRecords.isEmpty())
        assertFalse(viewModel.uiState.value.isHistoryDialogOpen)

        viewModel.openHistoryDialog()
        assertTrue(viewModel.uiState.value.isHistoryDialogOpen)

        viewModel.saveActiveCalculationToHistory()
        assertTrue(viewModel.uiState.value.historyRecords.isEmpty())
        assertEquals(0L, viewModel.uiState.value.historySavedEventId)

        viewModel.dismissHistoryDialog()
        assertFalse(viewModel.uiState.value.isHistoryDialogOpen)
    }

    @Test
    fun `formatHistoryTimestamp formats empty calendar date and ISO timestamp`() {
        assertEquals("", formatHistoryTimestamp(BusinessDateText.EMPTY))
        assertEquals("2026-11-22", formatHistoryTimestamp(BusinessDateText("2026-11-22")))
        val formattedIso = formatHistoryTimestamp(BusinessDateText("2026-11-22T10:15:00.000Z"))
        assertEquals(16, formattedIso.length)
        assertTrue(formattedIso.contains(":"))
    }
}
