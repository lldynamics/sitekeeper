package com.chengjinfang.sitekeeper.feature.calculators

import androidx.compose.runtime.Immutable
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Immutable
data class CalculatorHistoryLabels(
    val toolNames: Map<CalculatorMode, String> = defaultToolNames(),
    val singlePhaseShort: String = "1-Ph",
    val threePhaseShort: String = "3-Ph",
    val copperShort: String = "Cu",
    val aluminumShort: String = "Al",
    val breakerPrefix: String = "MCB",
    val recommendedPrefix: String = "Rec.",
    val exceedsTable: String = "Exceeds table",
    val statusPass: String = "Compliant",
    val statusFail: String = "Exceeds Limit",
    val circuitsUnit: String = "circuits",
    val statusBalanced: String = "Balanced",
    val statusUnbalanced: String = "Unbalanced",
    val cementLabel: String = "Cement",
    val bagsUnit: String = "bags",
    val costPrefix: String = "Est. Cost",
    val piecesUnit: String = "pcs",
    val boxesUnit: String = "boxes",
    val adhesiveLabel: String = "Adhesive",
    val perimeterLabel: String = "Perimeter",
    val netAreaLabel: String = "Net",
    val grossAreaLabel: String = "Gross",
) {
    fun toolTitle(mode: CalculatorMode): String =
        toolNames[mode] ?: DEFAULT_TOOL_NAMES.getValue(mode)

    companion object {
        private val DEFAULT_TOOL_NAMES: Map<CalculatorMode, String> = mapOf(
            CalculatorMode.CURRENT_BREAKER to "Current & Breaker",
            CalculatorMode.VOLTAGE_DROP to "Voltage Drop",
            CalculatorMode.CONDUIT_FILL to "Conduit Fill",
            CalculatorMode.TRAY_FILL to "Tray Fill",
            CalculatorMode.THREE_PHASE_BALANCE to "Three-Phase Balance",
            CalculatorMode.CONCRETE to "Concrete Volume",
            CalculatorMode.REBAR to "Rebar Weight",
            CalculatorMode.TILE_ESTIMATE to "Tile Quantity",
            CalculatorMode.WALL_AREA to "Wall Area",
            CalculatorMode.SLOPE_HEIGHT to "Slope & Height",
            CalculatorMode.UNIT_CONVERTER to "Unit Converter",
        )

        private fun defaultToolNames(): Map<CalculatorMode, String> = DEFAULT_TOOL_NAMES

        val DEFAULT = CalculatorHistoryLabels()
    }
}

@Immutable
data class CalculatorHistoryDraft(
    val tool: String,
    val input: String,
    val result: String,
)

private val HISTORY_TIMESTAMP_FORMATTER: DateTimeFormatter =
    DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm", Locale.US)

internal fun formatHistoryTimestamp(date: BusinessDateText): String {
    if (date.isEmpty) return ""
    val instant = date.toInstantOrNull()
    if (date.includesTime && instant != null) {
        return HISTORY_TIMESTAMP_FORMATTER.format(instant.atZone(ZoneId.systemDefault()))
    }
    return date.toLocalDateOrNull()?.toString() ?: date.rawText
}

internal fun buildCalculatorHistoryDraft(
    state: CalculatorsUiState,
    labels: CalculatorHistoryLabels = CalculatorHistoryLabels.DEFAULT,
): CalculatorHistoryDraft? {
    val tool = labels.toolTitle(state.activeMode)
    return when (state.activeMode) {
        CalculatorMode.CURRENT_BREAKER -> formatCurrentBreakerDraft(tool, state.currentBreaker, labels)
        CalculatorMode.VOLTAGE_DROP -> formatVoltageDropDraft(tool, state.voltageDrop, labels)
        CalculatorMode.CONDUIT_FILL -> formatConduitFillDraft(tool, state.conduitFill, labels)
        CalculatorMode.TRAY_FILL -> formatTrayFillDraft(tool, state.trayFill, labels)
        CalculatorMode.THREE_PHASE_BALANCE -> formatThreePhaseDraft(tool, state.threePhaseBalance, labels)
        CalculatorMode.CONCRETE -> formatConcreteDraft(tool, state.concrete, labels)
        CalculatorMode.REBAR -> formatRebarDraft(tool, state.rebar, labels)
        CalculatorMode.TILE_ESTIMATE -> formatTileDraft(tool, state.tileEstimate, labels)
        CalculatorMode.WALL_AREA -> formatWallAreaDraft(tool, state.wallArea, labels)
        CalculatorMode.SLOPE_HEIGHT -> formatSlopeHeightDraft(tool, state.slopeHeight)
        CalculatorMode.UNIT_CONVERTER -> formatUnitConverterDraft(tool, state.unitConverter)
    }
}

private fun formatCurrentBreakerDraft(
    tool: String,
    state: CurrentBreakerState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val amps = state.currentAmps ?: return null
    val phase = if (state.isThreePhase) labels.threePhaseShort else labels.singlePhaseShort
    val core = if (state.isCopper) labels.copperShort else labels.aluminumShort
    val input = "$phase · $core · ${state.powerKwInput.trim()} kW · ${state.voltageInput.trim()} V · cos φ ${state.powerFactorInput.trim()}"
    val ampsText = String.format(Locale.US, "%.2f A", amps)
    val breakerText = state.recommendedBreakerAmps?.let { "${it} A" } ?: labels.exceedsTable
    val wireText = state.recommendedWireSectionMm2?.let {
        "${formatEngineeringDecimal(it, 1)} mm²"
    } ?: labels.exceedsTable
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = "$ampsText · ${labels.breakerPrefix} $breakerText · $wireText",
    )
}

private fun formatVoltageDropDraft(
    tool: String,
    state: VoltageDropState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val dropV = state.dropV ?: return null
    val dropPercent = state.dropPercent ?: return null
    val phase = if (state.isThreePhase) labels.threePhaseShort else labels.singlePhaseShort
    val core = if (state.isCopper) labels.copperShort else labels.aluminumShort
    val lengthSuffix = if (!state.isThreePhase && state.isLoopLength) " (2×)" else ""
    val input = "$phase · $core · ${state.currentAmpsInput.trim()} A · ${state.lengthMetersInput.trim()} m$lengthSuffix · ${state.sectionMm2Input.trim()} mm² · ${state.voltageInput.trim()} V"
    val status = if (state.isWithinDropLimit == true) labels.statusPass else labels.statusFail
    val dropText = "${formatEngineeringDecimal(dropV, 2)} V (${formatEngineeringDecimal(dropPercent, 2)}%)"
    val endVoltage = state.endVoltageV?.let { " · ${formatEngineeringDecimal(it, 1)} V" } ?: ""
    val recommended = state.recommendedSectionMm2?.let {
        " · ${labels.recommendedPrefix} ${formatEngineeringDecimal(it, 1)} mm²"
    } ?: ""
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = "$dropText ($status)$endVoltage$recommended",
    )
}

private fun formatConduitFillDraft(
    tool: String,
    state: ConduitFillState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val fillRate = state.fillRatePercent ?: return null
    val wireSpec = if (state.inputMode == ConduitWireInputMode.DIAMETER) {
        "OD ${state.wireDiameterMmInput.trim()} mm"
    } else {
        "${state.wireAreaMm2Input.trim()} mm²"
    }
    val input = "Ø${state.conduitDiameterMmInput.trim()} mm · $wireSpec × ${state.wireCountInput.trim()}"
    val status = if (state.isCompliant == true) labels.statusPass else labels.statusFail
    val recommended = state.recommendedDiameterMm?.let {
        " · ${labels.recommendedPrefix} Ø${formatEngineeringDecimal(it, 0)} mm"
    } ?: ""
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = "${formatEngineeringDecimal(fillRate, 1)}% ($status)$recommended",
    )
}

private fun formatTrayFillDraft(
    tool: String,
    state: TrayFillState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val fillRate = state.fillRatePercent ?: return null
    val groups = state.cableGroups.joinToString(", ") { group ->
        "Ø${group.diameterMmInput.trim()}×${group.countInput.trim()}"
    }
    val input = "${state.trayWidthMmInput.trim()}×${state.trayHeightMmInput.trim()} mm · $groups"
    val status = if (state.isCompliant == true) labels.statusPass else labels.statusFail
    val recommended = state.recommendedTraySize?.let {
        " · ${labels.recommendedPrefix} ${formatEngineeringDecimal(it.width, 0)}×${formatEngineeringDecimal(it.height, 0)} mm"
    } ?: ""
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = "${formatEngineeringDecimal(fillRate, 1)}% ($status)$recommended",
    )
}

private fun formatThreePhaseDraft(
    tool: String,
    state: ThreePhaseBalanceState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val imbalance = state.imbalancePercent ?: return null
    if (state.phaseTotalsKw.size != 3) return null
    val totalKw = state.totalLoadKw ?: return null
    val input = "${state.circuits.size} ${labels.circuitsUnit} · ${formatEngineeringDecimal(totalKw, 2)} kW"
    val status = if (state.isBalanced == true) labels.statusBalanced else labels.statusUnbalanced
    val result = "${formatEngineeringDecimal(imbalance, 1)}% ($status) · A:${formatEngineeringDecimal(state.phaseTotalsKw[0], 2)} / B:${formatEngineeringDecimal(state.phaseTotalsKw[1], 2)} / C:${formatEngineeringDecimal(state.phaseTotalsKw[2], 2)} kW"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatConcreteDraft(
    tool: String,
    state: ConcreteState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val metrics = state.metrics ?: return null
    val input = "${state.grade.label} · ${state.lengthMetersInput.trim()}×${state.widthMetersInput.trim()} m · ${state.thicknessCmInput.trim()} cm · +${state.wastePercentInput.trim()}%"
    val result = "${formatEngineeringDecimal(metrics.totalVolumeM3, 2)} m³ · ${labels.cementLabel} ${formatEngineeringDecimal(metrics.cementKg, 1)} kg (${formatEngineeringDecimal(metrics.cementBags50Kg, 1)} ${labels.bagsUnit})"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatRebarDraft(
    tool: String,
    state: RebarState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val metrics = state.metrics ?: return null
    val input = "Ø${state.diameterMmInput.trim()} mm · ${state.lengthMetersInput.trim()} m × ${state.barCountInput.trim()}"
    val costPart = metrics.estimatedCost?.let {
        " · ${labels.costPrefix} ${formatEngineeringDecimal(it, 2)}"
    } ?: ""
    val result = "${formatEngineeringDecimal(metrics.totalWeightKg, 2)} kg (${formatEngineeringDecimal(metrics.tonnage, 3)} t)$costPart"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatTileDraft(
    tool: String,
    state: TileEstimateState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val metrics = state.metrics ?: return null
    val input = "${state.roomLengthMetersInput.trim()}×${state.roomWidthMetersInput.trim()} m · ${state.tileLengthMmInput.trim()}×${state.tileWidthMmInput.trim()} mm · +${state.wastePercentInput.trim()}%"
    val result = "${metrics.pieceCount} ${labels.piecesUnit} · ${metrics.packageCount} ${labels.boxesUnit} · ${labels.adhesiveLabel} ${formatEngineeringDecimal(metrics.adhesiveKg, 1)} kg"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatWallAreaDraft(
    tool: String,
    state: WallAreaState,
    labels: CalculatorHistoryLabels,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val metrics = state.metrics ?: return null
    val input = "${labels.perimeterLabel} ${formatEngineeringDecimal(metrics.perimeterM, 2)} m × ${state.heightMetersInput.trim()} m · -${formatEngineeringDecimal(metrics.deductionAreaM2, 2)} m²"
    val result = "${labels.netAreaLabel} ${formatEngineeringDecimal(metrics.netAreaM2, 2)} m² (${labels.grossAreaLabel} ${formatEngineeringDecimal(metrics.grossAreaM2, 2)} m²)"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatSlopeHeightDraft(
    tool: String,
    state: SlopeHeightState,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val metrics = state.metrics ?: return null
    val input = if (state.mode == SlopeCalculationMode.SLOPE_TO_HEIGHT) {
        val slopeText = if (state.slopeUnit == SiteSlopeUnit.RATIO) {
            "1:${state.slopeInput.trim()}"
        } else {
            "${state.slopeInput.trim()} ${state.slopeUnit.symbol}"
        }
        "${state.distanceInput.trim()} ${state.distanceUnit.symbol} · $slopeText"
    } else {
        "${state.distanceInput.trim()} ${state.distanceUnit.symbol} · ΔH ${state.heightInput.trim()} ${state.heightUnit.symbol}"
    }
    val pct = formatEngineeringDecimal(metrics.gradient * 100.0, 3)
    val ratio = if (metrics.gradient > 0.0) {
        "1:${formatEngineeringDecimal(1.0 / metrics.gradient, 2)}"
    } else {
        "—"
    }
    val result = "ΔH ${formatEngineeringDecimal(metrics.heightMeters, 4)} m · $pct% ($ratio)"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}

private fun formatUnitConverterDraft(
    tool: String,
    state: UnitConverterState,
): CalculatorHistoryDraft? {
    if (state.hasError) return null
    val converted = state.convertedValue ?: return null
    val input = "${state.inputText.trim()} ${state.fromUnit.symbol} → ${state.toUnit.symbol}"
    val result = "${formatEngineeringDecimal(converted)} ${state.toUnit.symbol}"
    return CalculatorHistoryDraft(
        tool = tool,
        input = input,
        result = result,
    )
}
