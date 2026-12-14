package com.chengjinfang.sitekeeper.feature.calculators

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.chengjinfang.sitekeeper.core.calc.CalcError
import com.chengjinfang.sitekeeper.core.calc.ConcreteEstimateMetrics
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.calc.RebarEstimateMetrics
import com.chengjinfang.sitekeeper.core.calc.SiteLengthUnit
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit
import com.chengjinfang.sitekeeper.core.calc.SlopeHeightMetrics
import com.chengjinfang.sitekeeper.core.calc.TileEstimateMetrics
import com.chengjinfang.sitekeeper.core.calc.TraySize
import com.chengjinfang.sitekeeper.core.calc.WallAreaMetrics
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Locale

enum class CalculatorGroup(
    @StringRes val filterLabelRes: Int,
    @StringRes val sectionTitleRes: Int,
) {
    ALL(R.string.calculators_group_all, R.string.calculators_title),
    ELECTRICAL(R.string.calculators_group_electrical, R.string.calculators_group_label_electrical),
    CIVIL(R.string.calculators_group_civil, R.string.calculators_group_label_civil),
    SURVEY_TOOLS(R.string.calculators_group_survey, R.string.calculators_group_label_survey),
}

enum class CalculatorMode(
    val group: CalculatorGroup,
    @StringRes val titleRes: Int,
    @StringRes val descriptionRes: Int,
) {
    CURRENT_BREAKER(
        group = CalculatorGroup.ELECTRICAL,
        titleRes = R.string.calculators_tool_current_breaker_title,
        descriptionRes = R.string.calculators_tool_current_breaker_desc,
    ),
    VOLTAGE_DROP(
        group = CalculatorGroup.ELECTRICAL,
        titleRes = R.string.calculators_tool_voltage_drop_title,
        descriptionRes = R.string.calculators_tool_voltage_drop_desc,
    ),
    CONDUIT_FILL(
        group = CalculatorGroup.ELECTRICAL,
        titleRes = R.string.calculators_tool_conduit_fill_title,
        descriptionRes = R.string.calculators_tool_conduit_fill_desc,
    ),
    TRAY_FILL(
        group = CalculatorGroup.ELECTRICAL,
        titleRes = R.string.calculators_tool_tray_fill_title,
        descriptionRes = R.string.calculators_tool_tray_fill_desc,
    ),
    THREE_PHASE_BALANCE(
        group = CalculatorGroup.ELECTRICAL,
        titleRes = R.string.calculators_tool_three_phase_title,
        descriptionRes = R.string.calculators_tool_three_phase_desc,
    ),
    CONCRETE(
        group = CalculatorGroup.CIVIL,
        titleRes = R.string.calculators_tool_concrete_title,
        descriptionRes = R.string.calculators_tool_concrete_desc,
    ),
    REBAR(
        group = CalculatorGroup.CIVIL,
        titleRes = R.string.calculators_tool_rebar_title,
        descriptionRes = R.string.calculators_tool_rebar_desc,
    ),
    TILE_ESTIMATE(
        group = CalculatorGroup.CIVIL,
        titleRes = R.string.calculators_tool_tile_title,
        descriptionRes = R.string.calculators_tool_tile_desc,
    ),
    WALL_AREA(
        group = CalculatorGroup.CIVIL,
        titleRes = R.string.calculators_tool_wall_area_title,
        descriptionRes = R.string.calculators_tool_wall_area_desc,
    ),
    SLOPE_HEIGHT(
        group = CalculatorGroup.SURVEY_TOOLS,
        titleRes = R.string.calculators_tool_slope_height_title,
        descriptionRes = R.string.calculators_tool_slope_height_desc,
    ),
    UNIT_CONVERTER(
        group = CalculatorGroup.SURVEY_TOOLS,
        titleRes = R.string.calculators_tool_unit_converter_title,
        descriptionRes = R.string.calculators_tool_unit_converter_desc,
    ),
}

enum class UnitCategory(@StringRes val labelRes: Int) {
    LENGTH(R.string.calculators_category_length),
    AREA(R.string.calculators_category_area),
    VOLUME(R.string.calculators_category_volume),
    MASS(R.string.calculators_category_mass),
    POWER(R.string.calculators_category_power),
}

@Immutable
data class UnitOption(
    val id: String,
    val symbol: String,
    @StringRes val nameRes: Int,
    val factorToBase: Double,
)

fun unitOptionsFor(category: UnitCategory): List<UnitOption> = when (category) {
    UnitCategory.LENGTH -> listOf(
        UnitOption("mm", "mm", R.string.calculators_unit_mm, 0.001),
        UnitOption("cm", "cm", R.string.calculators_unit_cm, 0.01),
        UnitOption("m", "m", R.string.calculators_unit_m, 1.0),
        UnitOption("km", "km", R.string.calculators_unit_km, 1000.0),
        UnitOption("in", "in", R.string.calculators_unit_in, 0.0254),
        UnitOption("ft", "ft", R.string.calculators_unit_ft, 0.3048),
    )
    UnitCategory.AREA -> listOf(
        UnitOption("mm2", "mm²", R.string.calculators_unit_mm2, 0.000001),
        UnitOption("cm2", "cm²", R.string.calculators_unit_cm2, 0.0001),
        UnitOption("m2", "m²", R.string.calculators_unit_m2, 1.0),
        UnitOption("ft2", "ft²", R.string.calculators_unit_ft2, 0.09290304),
    )
    UnitCategory.VOLUME -> listOf(
        UnitOption("l", "L", R.string.calculators_unit_liter, 0.001),
        UnitOption("m3", "m³", R.string.calculators_unit_m3, 1.0),
        UnitOption("ft3", "ft³", R.string.calculators_unit_ft3, 0.0283168466),
    )
    UnitCategory.MASS -> listOf(
        UnitOption("g", "g", R.string.calculators_unit_g, 0.001),
        UnitOption("kg", "kg", R.string.calculators_unit_kg, 1.0),
        UnitOption("t", "t", R.string.calculators_unit_ton, 1000.0),
        UnitOption("lb", "lb", R.string.calculators_unit_lb, 0.45359237),
    )
    UnitCategory.POWER -> listOf(
        UnitOption("w", "W", R.string.calculators_unit_w, 1.0),
        UnitOption("kw", "kW", R.string.calculators_unit_kw, 1000.0),
        UnitOption("mw", "MW", R.string.calculators_unit_mw, 1_000_000.0),
        UnitOption("hp", "hp", R.string.calculators_unit_hp, 745.699872),
    )
}

@Immutable
data class CurrentBreakerState(
    val isThreePhase: Boolean = true,
    val isCopper: Boolean = true,
    val powerKwInput: String = "15",
    val voltageInput: String = "380",
    val powerFactorInput: String = "0.85",
    val currentAmps: Double? = null,
    val recommendedBreakerAmps: Int? = null,
    val recommendedWireSectionMm2: Double? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class VoltageDropState(
    val isThreePhase: Boolean = true,
    val isCopper: Boolean = true,
    val isLoopLength: Boolean = false,
    val currentAmpsInput: String = "32",
    val lengthMetersInput: String = "80",
    val sectionMm2Input: String = "10",
    val voltageInput: String = "380",
    val maxDropPercentInput: String = "5",
    val dropV: Double? = null,
    val dropPercent: Double? = null,
    val resistanceOhm: Double? = null,
    val endVoltageV: Double? = null,
    val sectionAmpacityAmps: Double? = null,
    val recommendedSectionMm2: Double? = null,
    val isWithinDropLimit: Boolean? = null,
    val isWithinAmpacity: Boolean? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

enum class ConduitWireInputMode {
    DIAMETER,
    AREA,
}

@Immutable
data class ConduitFillState(
    val inputMode: ConduitWireInputMode = ConduitWireInputMode.DIAMETER,
    val conduitDiameterMmInput: String = "25",
    val wireDiameterMmInput: String = "4.2",
    val wireAreaMm2Input: String = "13.85",
    val wireCountInput: String = "4",
    val fillRatePercent: Double? = null,
    val isCompliant: Boolean? = null,
    val conduitAreaMm2: Double? = null,
    val totalWireAreaMm2: Double? = null,
    val recommendedDiameterMm: Double? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class TrayCableGroup(
    val id: Long,
    val diameterMmInput: String,
    val countInput: String,
    val computedAreaMm2: Double? = null,
    val error: CalcError? = null,
)

fun defaultTrayCableGroups(): List<TrayCableGroup> = listOf(
    TrayCableGroup(id = 1L, diameterMmInput = "18", countInput = "6"),
    TrayCableGroup(id = 2L, diameterMmInput = "12", countInput = "8"),
)

@Immutable
data class TrayFillState(
    val trayWidthMmInput: String = "200",
    val trayHeightMmInput: String = "100",
    val cableGroups: List<TrayCableGroup> = defaultTrayCableGroups(),
    val nextGroupId: Long = 3L,
    val fillRatePercent: Double? = null,
    val isCompliant: Boolean? = null,
    val trayAreaMm2: Double? = null,
    val totalCableAreaMm2: Double? = null,
    val recommendedTraySize: TraySize? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class ThreePhaseCircuitItem(
    val id: Long,
    val label: String,
    val powerKwInput: String,
    val assignedPhase: Int? = null,
)

fun defaultThreePhaseCircuits(): List<ThreePhaseCircuitItem> = listOf(
    ThreePhaseCircuitItem(id = 1L, label = "", powerKwInput = "4.5"),
    ThreePhaseCircuitItem(id = 2L, label = "", powerKwInput = "3.2"),
    ThreePhaseCircuitItem(id = 3L, label = "", powerKwInput = "2.8"),
    ThreePhaseCircuitItem(id = 4L, label = "", powerKwInput = "2.0"),
    ThreePhaseCircuitItem(id = 5L, label = "", powerKwInput = "1.5"),
)

@Immutable
data class ThreePhaseBalanceState(
    val circuits: List<ThreePhaseCircuitItem> = defaultThreePhaseCircuits(),
    val nextCircuitId: Long = 6L,
    val phaseTotalsKw: List<Double> = emptyList(),
    val totalLoadKw: Double? = null,
    val imbalancePercent: Double? = null,
    val isBalanced: Boolean? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class ConcreteState(
    val grade: ConcreteGrade = ConcreteGrade.C25,
    val lengthMetersInput: String = "10",
    val widthMetersInput: String = "4",
    val thicknessCmInput: String = "15",
    val wastePercentInput: String = "5",
    val metrics: ConcreteEstimateMetrics? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class RebarState(
    val diameterMmInput: String = "16",
    val lengthMetersInput: String = "9",
    val barCountInput: String = "50",
    val unitPriceInput: String = "",
    val metrics: RebarEstimateMetrics? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class TileEstimateState(
    val roomLengthMetersInput: String = "5",
    val roomWidthMetersInput: String = "4",
    val tileLengthMmInput: String = "600",
    val tileWidthMmInput: String = "600",
    val wastePercentInput: String = "8",
    val piecesPerPackageInput: String = "4",
    val metrics: TileEstimateMetrics? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class WallAreaState(
    val wall1MetersInput: String = "5",
    val wall2MetersInput: String = "4",
    val wall3MetersInput: String = "5",
    val wall4MetersInput: String = "4",
    val heightMetersInput: String = "2.8",
    val doorDeductionM2Input: String = "2.1",
    val windowDeductionM2Input: String = "2.4",
    val metrics: WallAreaMetrics? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

enum class SlopeCalculationMode {
    SLOPE_TO_HEIGHT,
    HEIGHT_TO_SLOPE,
}

@Immutable
data class SlopeHeightState(
    val mode: SlopeCalculationMode = SlopeCalculationMode.SLOPE_TO_HEIGHT,
    val distanceInput: String = "10",
    val distanceUnit: SiteLengthUnit = SiteLengthUnit.METERS,
    val slopeInput: String = "2",
    val slopeUnit: SiteSlopeUnit = SiteSlopeUnit.PERCENT,
    val heightInput: String = "0.2",
    val heightUnit: SiteLengthUnit = SiteLengthUnit.METERS,
    val metrics: SlopeHeightMetrics? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class UnitConverterState(
    val category: UnitCategory = UnitCategory.LENGTH,
    val inputText: String = "100",
    val fromUnit: UnitOption = unitOptionsFor(UnitCategory.LENGTH)[1], // cm
    val toUnit: UnitOption = unitOptionsFor(UnitCategory.LENGTH)[2], // m
    val convertedValue: Double? = null,
    val error: CalcError? = null,
) {
    val hasError: Boolean get() = error != null
}

@Immutable
data class CalculatorsUiState(
    val activeMode: CalculatorMode = CalculatorMode.CURRENT_BREAKER,
    val isDetailOpen: Boolean = false,
    val selectedGroup: CalculatorGroup = CalculatorGroup.ALL,
    val currentBreaker: CurrentBreakerState = CurrentBreakerState(),
    val voltageDrop: VoltageDropState = VoltageDropState(),
    val conduitFill: ConduitFillState = ConduitFillState(),
    val trayFill: TrayFillState = TrayFillState(),
    val threePhaseBalance: ThreePhaseBalanceState = ThreePhaseBalanceState(),
    val concrete: ConcreteState = ConcreteState(),
    val rebar: RebarState = RebarState(),
    val tileEstimate: TileEstimateState = TileEstimateState(),
    val wallArea: WallAreaState = WallAreaState(),
    val slopeHeight: SlopeHeightState = SlopeHeightState(),
    val unitConverter: UnitConverterState = UnitConverterState(),
    val historyRecords: List<HistoryRecord> = emptyList(),
    val isHistoryDialogOpen: Boolean = false,
    val historySavedEventId: Long = 0L,
    val lastSavedHistoryTool: String = "",
    val historySaveError: Boolean = false,
)

internal fun formatEngineeringDecimal(value: Double, maxScale: Int = 6): String {
    if (!value.isFinite()) return "—"
    return try {
        val rounded = BigDecimal.valueOf(value)
            .setScale(maxScale, RoundingMode.HALF_UP)
            .stripTrailingZeros()
        if (rounded.compareTo(BigDecimal.ZERO) == 0) "0" else rounded.toPlainString()
    } catch (_: NumberFormatException) {
        String.format(Locale.US, "%.2f", value)
    }
}
