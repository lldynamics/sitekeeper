package com.chengjinfang.sitekeeper.feature.calculators

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Height
import androidx.compose.material.icons.outlined.LineWeight
import androidx.compose.material.icons.outlined.SquareFoot
import androidx.compose.material.icons.outlined.Straighten
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.ViewInAr
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.calc.SiteLengthUnit
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit

private val concreteWastePresets = listOf(3, 5, 8, 10)
private val rebarDiameterPresets = listOf(6, 8, 10, 12, 16, 20, 25)
private val rebarLengthPresets = listOf(6, 9, 12)
private val tilePresets = listOf(
    300 to 300,
    400 to 400,
    600 to 600,
    800 to 800,
    600 to 1200,
)
private val tileWastePresets = listOf(5, 8, 10, 15)

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ConcreteCard(
    state: ConcreteState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.ViewInAr,
        title = stringResource(R.string.calculators_concrete_header),
    ) {
        PresetLabel(text = stringResource(R.string.calculators_concrete_grade))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ConcreteGrade.entries.forEach { grade ->
                FilterChip(
                    selected = state.grade == grade,
                    onClick = { onAction(CalculatorAction.ConcreteSelectGrade(grade)) },
                    label = { Text(text = grade.label) },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.lengthMetersInput,
                onValueChange = { onAction(CalculatorAction.ConcreteLength(it)) },
                label = stringResource(R.string.calculators_concrete_length_m),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.widthMetersInput,
                onValueChange = { onAction(CalculatorAction.ConcreteWidth(it)) },
                label = stringResource(R.string.calculators_concrete_width_m),
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.thicknessCmInput,
                onValueChange = { onAction(CalculatorAction.ConcreteThickness(it)) },
                label = stringResource(R.string.calculators_concrete_thickness_cm),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.wastePercentInput,
                onValueChange = { onAction(CalculatorAction.ConcreteWaste(it)) },
                label = stringResource(R.string.calculators_concrete_waste_percent),
                imeAction = ImeAction.Done,
                modifier = Modifier.weight(1f),
            )
        }

        PresetLabel(text = stringResource(R.string.calculators_concrete_waste_presets))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            concreteWastePresets.forEach { waste ->
                FilterChip(
                    selected = isNumericPresetSelected(state.wastePercentInput, waste.toDouble()),
                    onClick = { onAction(CalculatorAction.ConcreteWaste(waste.toString())) },
                    label = { Text(text = "${waste}%") },
                )
            }
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.metrics != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val metrics = state.metrics ?: return@CalculatorResultSurface
            ResultRow(
                label = stringResource(R.string.calculators_concrete_result_total_vol),
                value = "${formatEngineeringDecimal(metrics.totalVolumeM3, 2)} m³",
                highlight = true,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_concrete_result_net_vol),
                value = "${formatEngineeringDecimal(metrics.netVolumeM3, 2)} m³",
            )
            ResultRow(
                label = stringResource(R.string.calculators_concrete_result_cement),
                value = stringResource(
                    R.string.calculators_concrete_cement_value,
                    formatEngineeringDecimal(metrics.cementKg, 1),
                    formatEngineeringDecimal(metrics.cementBags50Kg, 1),
                ),
            )
            ResultRow(
                label = stringResource(R.string.calculators_concrete_result_sand),
                value = "${formatEngineeringDecimal(metrics.sandM3, 2)} m³",
            )
            ResultRow(
                label = stringResource(R.string.calculators_concrete_result_gravel),
                value = "${formatEngineeringDecimal(metrics.gravelM3, 2)} m³",
            )
        }
    }
}

@Composable
internal fun RebarCard(
    state: RebarState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.LineWeight,
        title = stringResource(R.string.calculators_rebar_header),
    ) {
        PresetLabel(text = stringResource(R.string.calculators_rebar_diameter_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(rebarDiameterPresets, key = { it }) { diameter ->
                FilterChip(
                    selected = isNumericPresetSelected(state.diameterMmInput, diameter.toDouble()),
                    onClick = { onAction(CalculatorAction.RebarDiameter(diameter.toString())) },
                    label = { Text(text = "Ø${diameter}") },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.diameterMmInput,
                onValueChange = { onAction(CalculatorAction.RebarDiameter(it)) },
                label = stringResource(R.string.calculators_rebar_diameter_mm),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.lengthMetersInput,
                onValueChange = { onAction(CalculatorAction.RebarLength(it)) },
                label = stringResource(R.string.calculators_rebar_length_m),
                modifier = Modifier.weight(1f),
            )
        }

        PresetLabel(text = stringResource(R.string.calculators_rebar_length_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(rebarLengthPresets, key = { it }) { length ->
                FilterChip(
                    selected = isNumericPresetSelected(state.lengthMetersInput, length.toDouble()),
                    onClick = { onAction(CalculatorAction.RebarLength(length.toString())) },
                    label = { Text(text = "${length} m") },
                )
            }
        }

        CalculatorNumberField(
            value = state.barCountInput,
            onValueChange = { onAction(CalculatorAction.RebarCount(it)) },
            label = stringResource(R.string.calculators_rebar_count),
            keyboardType = KeyboardType.Number,
            modifier = Modifier.fillMaxWidth(),
        )

        CalculatorNumberField(
            value = state.unitPriceInput,
            onValueChange = { onAction(CalculatorAction.RebarUnitPrice(it)) },
            label = stringResource(R.string.calculators_rebar_unit_price),
            supportingText = stringResource(R.string.calculators_rebar_unit_price_hint),
            imeAction = ImeAction.Done,
            modifier = Modifier.fillMaxWidth(),
        )

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.metrics != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val metrics = state.metrics ?: return@CalculatorResultSurface
            ResultRow(
                label = stringResource(R.string.calculators_rebar_result_total_weight),
                value = "${formatEngineeringDecimal(metrics.totalWeightKg, 2)} kg",
                highlight = true,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_rebar_result_tonnage),
                value = "${formatEngineeringDecimal(metrics.tonnage, 3)} t",
            )
            ResultRow(
                label = stringResource(R.string.calculators_rebar_result_unit_weight),
                value = "${formatEngineeringDecimal(metrics.unitWeightKgPerM, 3)} kg/m",
            )
            metrics.estimatedCost?.let { cost ->
                ResultRow(
                    label = stringResource(R.string.calculators_rebar_result_cost),
                    value = formatEngineeringDecimal(cost, 2),
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun TileEstimateCard(
    state: TileEstimateState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.GridView,
        title = stringResource(R.string.calculators_tile_header),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.roomLengthMetersInput,
                onValueChange = { onAction(CalculatorAction.TileRoomLength(it)) },
                label = stringResource(R.string.calculators_tile_room_length_m),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.roomWidthMetersInput,
                onValueChange = { onAction(CalculatorAction.TileRoomWidth(it)) },
                label = stringResource(R.string.calculators_tile_room_width_m),
                modifier = Modifier.weight(1f),
            )
        }

        PresetLabel(text = stringResource(R.string.calculators_tile_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(tilePresets, key = { "${it.first}_${it.second}" }) { (l, w) ->
                val selected = isNumericPresetSelected(state.tileLengthMmInput, l.toDouble()) &&
                    isNumericPresetSelected(state.tileWidthMmInput, w.toDouble())
                FilterChip(
                    selected = selected,
                    onClick = { onAction(CalculatorAction.TileSelectPreset(l, w)) },
                    label = { Text(text = "${l}×${w}") },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.tileLengthMmInput,
                onValueChange = { onAction(CalculatorAction.TileLength(it)) },
                label = stringResource(R.string.calculators_tile_length_mm),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.tileWidthMmInput,
                onValueChange = { onAction(CalculatorAction.TileWidth(it)) },
                label = stringResource(R.string.calculators_tile_width_mm),
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.wastePercentInput,
                onValueChange = { onAction(CalculatorAction.TileWaste(it)) },
                label = stringResource(R.string.calculators_tile_waste_percent),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.piecesPerPackageInput,
                onValueChange = { onAction(CalculatorAction.TilePiecesPerBox(it)) },
                label = stringResource(R.string.calculators_tile_pieces_per_box),
                keyboardType = KeyboardType.Number,
                imeAction = ImeAction.Done,
                modifier = Modifier.weight(1f),
            )
        }

        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            tileWastePresets.forEach { waste ->
                FilterChip(
                    selected = isNumericPresetSelected(state.wastePercentInput, waste.toDouble()),
                    onClick = { onAction(CalculatorAction.TileWaste(waste.toString())) },
                    label = { Text(text = "${waste}%") },
                )
            }
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.metrics != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val metrics = state.metrics ?: return@CalculatorResultSurface
            ResultRow(
                label = stringResource(R.string.calculators_tile_result_pieces),
                value = stringResource(R.string.calculators_tile_unit_pcs, metrics.pieceCount),
                highlight = true,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_tile_result_boxes),
                value = stringResource(R.string.calculators_tile_unit_boxes, metrics.packageCount),
            )
            ResultRow(
                label = stringResource(R.string.calculators_tile_result_floor_area),
                value = "${formatEngineeringDecimal(metrics.floorArea, 2)} m²",
            )
            ResultRow(
                label = stringResource(R.string.calculators_tile_result_adjusted_area),
                value = "${formatEngineeringDecimal(metrics.adjustedArea, 2)} m²",
            )
            ResultRow(
                label = stringResource(R.string.calculators_tile_result_adhesive),
                value = "${formatEngineeringDecimal(metrics.adhesiveKg, 1)} kg",
            )
        }
    }
}

@Composable
internal fun WallAreaCard(
    state: WallAreaState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.SquareFoot,
        title = stringResource(R.string.calculators_wall_header),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.wall1MetersInput,
                onValueChange = { onAction(CalculatorAction.WallLength(0, it)) },
                label = stringResource(R.string.calculators_wall_length_1),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.wall2MetersInput,
                onValueChange = { onAction(CalculatorAction.WallLength(1, it)) },
                label = stringResource(R.string.calculators_wall_length_2),
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.wall3MetersInput,
                onValueChange = { onAction(CalculatorAction.WallLength(2, it)) },
                label = stringResource(R.string.calculators_wall_length_3),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.wall4MetersInput,
                onValueChange = { onAction(CalculatorAction.WallLength(3, it)) },
                label = stringResource(R.string.calculators_wall_length_4),
                modifier = Modifier.weight(1f),
            )
        }

        CalculatorNumberField(
            value = state.heightMetersInput,
            onValueChange = { onAction(CalculatorAction.WallHeight(it)) },
            label = stringResource(R.string.calculators_wall_height_m),
            supportingText = stringResource(R.string.calculators_wall_height_hint),
            modifier = Modifier.fillMaxWidth(),
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.doorDeductionM2Input,
                onValueChange = { onAction(CalculatorAction.WallDoorDeduction(it)) },
                label = stringResource(R.string.calculators_wall_door_deduction),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.windowDeductionM2Input,
                onValueChange = { onAction(CalculatorAction.WallWindowDeduction(it)) },
                label = stringResource(R.string.calculators_wall_window_deduction),
                imeAction = ImeAction.Done,
                modifier = Modifier.weight(1f),
            )
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.metrics != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val metrics = state.metrics ?: return@CalculatorResultSurface
            ResultRow(
                label = stringResource(R.string.calculators_wall_result_net_area),
                value = "${formatEngineeringDecimal(metrics.netAreaM2, 2)} m²",
                highlight = true,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_wall_result_perimeter),
                value = "${formatEngineeringDecimal(metrics.perimeterM, 2)} m",
            )
            ResultRow(
                label = stringResource(R.string.calculators_wall_result_gross_area),
                value = "${formatEngineeringDecimal(metrics.grossAreaM2, 2)} m²",
            )
            ResultRow(
                label = stringResource(R.string.calculators_wall_result_deduction),
                value = "${formatEngineeringDecimal(metrics.deductionAreaM2, 2)} m²",
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun SlopeHeightCard(
    state: SlopeHeightState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.Height,
        title = stringResource(R.string.calculators_slope_header),
    ) {
        val modes = SlopeCalculationMode.entries
        SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
            modes.forEachIndexed { index, mode ->
                SegmentedButton(
                    selected = state.mode == mode,
                    onClick = { onAction(CalculatorAction.SlopeMode(mode)) },
                    shape = SegmentedButtonDefaults.itemShape(index = index, count = modes.size),
                    label = {
                        Text(
                            text = stringResource(
                                if (mode == SlopeCalculationMode.SLOPE_TO_HEIGHT) {
                                    R.string.calculators_slope_mode_to_height
                                } else {
                                    R.string.calculators_slope_mode_to_slope
                                },
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                )
            }
        }

        CalculatorNumberField(
            value = state.distanceInput,
            onValueChange = { onAction(CalculatorAction.SlopeDistance(it)) },
            label = "${stringResource(R.string.calculators_slope_distance)} (${state.distanceUnit.symbol})",
            modifier = Modifier.fillMaxWidth(),
        )

        PresetLabel(text = stringResource(R.string.calculators_slope_distance_unit))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SiteLengthUnit.entries.forEach { unit ->
                FilterChip(
                    selected = state.distanceUnit == unit,
                    onClick = { onAction(CalculatorAction.SlopeDistanceUnit(unit)) },
                    label = { Text(text = unit.symbol) },
                )
            }
        }

        if (state.mode == SlopeCalculationMode.SLOPE_TO_HEIGHT) {
            CalculatorNumberField(
                value = state.slopeInput,
                onValueChange = { onAction(CalculatorAction.SlopeValue(it)) },
                label = "${stringResource(R.string.calculators_slope_slope_value)} (${state.slopeUnit.symbol})",
                supportingText = if (state.slopeUnit == SiteSlopeUnit.RATIO) {
                    stringResource(R.string.calculators_slope_ratio_hint)
                } else {
                    null
                },
                imeAction = ImeAction.Done,
                modifier = Modifier.fillMaxWidth(),
            )

            PresetLabel(text = stringResource(R.string.calculators_slope_slope_unit))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SiteSlopeUnit.entries.forEach { unit ->
                    FilterChip(
                        selected = state.slopeUnit == unit,
                        onClick = { onAction(CalculatorAction.SlopeUnit(unit)) },
                        label = { Text(text = unit.symbol) },
                    )
                }
            }
        } else {
            CalculatorNumberField(
                value = state.heightInput,
                onValueChange = { onAction(CalculatorAction.SlopeHeight(it)) },
                label = "${stringResource(R.string.calculators_slope_height_value)} (${state.heightUnit.symbol})",
                imeAction = ImeAction.Done,
                modifier = Modifier.fillMaxWidth(),
            )

            PresetLabel(text = stringResource(R.string.calculators_slope_height_unit))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SiteLengthUnit.entries.forEach { unit ->
                    FilterChip(
                        selected = state.heightUnit == unit,
                        onClick = { onAction(CalculatorAction.SlopeHeightUnit(unit)) },
                        label = { Text(text = unit.symbol) },
                    )
                }
            }
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.metrics != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val metrics = state.metrics ?: return@CalculatorResultSurface
            val gradientPercent = metrics.gradient * 100.0
            val gradientPerMille = metrics.gradient * 1000.0
            val ratioLabel = if (metrics.gradient > 0.0) {
                "1:${formatEngineeringDecimal(1.0 / metrics.gradient, 2)}"
            } else {
                "—"
            }

            if (state.mode == SlopeCalculationMode.SLOPE_TO_HEIGHT) {
                ResultRow(
                    label = stringResource(R.string.calculators_slope_result_height),
                    value = "${formatEngineeringDecimal(metrics.heightMeters, 4)} m",
                    highlight = true,
                )
            } else {
                ResultRow(
                    label = stringResource(R.string.calculators_slope_result_percent),
                    value = "${formatEngineeringDecimal(gradientPercent, 3)} %",
                    highlight = true,
                )
            }
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_slope_result_distance),
                value = "${formatEngineeringDecimal(metrics.distanceMeters, 4)} m",
            )
            if (state.mode == SlopeCalculationMode.HEIGHT_TO_SLOPE) {
                ResultRow(
                    label = stringResource(R.string.calculators_slope_result_height),
                    value = "${formatEngineeringDecimal(metrics.heightMeters, 4)} m",
                )
            } else {
                ResultRow(
                    label = stringResource(R.string.calculators_slope_result_percent),
                    value = "${formatEngineeringDecimal(gradientPercent, 3)} %",
                )
            }
            ResultRow(
                label = stringResource(R.string.calculators_slope_result_per_mille),
                value = "${formatEngineeringDecimal(gradientPerMille, 2)} ‰",
            )
            ResultRow(
                label = stringResource(R.string.calculators_slope_result_ratio),
                value = ratioLabel,
            )
        }
    }
}

@Composable
internal fun UnitConverterCard(
    state: UnitConverterState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    val options = unitOptionsFor(state.category)

    CalculatorCardContainer(
        icon = Icons.Outlined.Straighten,
        title = stringResource(R.string.calculators_uc_header),
    ) {
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(UnitCategory.entries, key = { it.name }) { category ->
                FilterChip(
                    selected = state.category == category,
                    onClick = { onAction(CalculatorAction.UcCategory(category)) },
                    label = { Text(text = stringResource(category.labelRes)) },
                )
            }
        }

        CalculatorNumberField(
            value = state.inputText,
            onValueChange = { onAction(CalculatorAction.UcInput(it)) },
            label = stringResource(R.string.calculators_uc_input_label, state.fromUnit.symbol),
            isError = state.hasError,
            imeAction = ImeAction.Done,
            modifier = Modifier.fillMaxWidth(),
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            PresetLabel(text = stringResource(R.string.calculators_uc_from_unit))
            IconButton(onClick = { onAction(CalculatorAction.UcSwap) }) {
                Icon(
                    imageVector = Icons.Outlined.SwapHoriz,
                    contentDescription = stringResource(R.string.calculators_uc_swap),
                    tint = MaterialTheme.colorScheme.primary,
                )
            }
        }

        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(options, key = { "from_${it.id}" }) { unit ->
                FilterChip(
                    selected = state.fromUnit.id == unit.id,
                    onClick = { onAction(CalculatorAction.UcFromUnit(unit)) },
                    label = { Text(text = "${stringResource(unit.nameRes)} (${unit.symbol})") },
                )
            }
        }

        PresetLabel(text = stringResource(R.string.calculators_uc_to_unit))

        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(options, key = { "to_${it.id}" }) { unit ->
                FilterChip(
                    selected = state.toUnit.id == unit.id,
                    onClick = { onAction(CalculatorAction.UcToUnit(unit)) },
                    label = { Text(text = "${stringResource(unit.nameRes)} (${unit.symbol})") },
                )
            }
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.convertedValue != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val result = state.convertedValue ?: return@CalculatorResultSurface
            Text(
                text = stringResource(R.string.calculators_uc_result_label),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                text = "${formatEngineeringDecimal(result)} ${state.toUnit.symbol}",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.primary,
            )
        }
    }
}
