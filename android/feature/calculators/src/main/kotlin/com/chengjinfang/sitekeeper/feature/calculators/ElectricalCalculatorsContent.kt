package com.chengjinfang.sitekeeper.feature.calculators

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Cable
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.ElectricalServices
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.calc.EngineeringCalculations
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras
import java.util.Locale

private val powerFactorPresets = listOf("0.80", "0.85", "0.90", "0.95", "1.0")
private val wireOdPresets = listOf("3.2", "4.2", "5.0", "6.5", "8.0")

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CurrentAndBreakerCard(
    state: CurrentBreakerState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    CalculatorCardContainer(
        icon = Icons.Outlined.ElectricalServices,
        title = stringResource(R.string.calculators_cb_header),
    ) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            FilterChip(
                selected = !state.isThreePhase,
                onClick = { onAction(CalculatorAction.CbThreePhase(false)) },
                label = { Text(text = stringResource(R.string.calculators_cb_single_phase)) },
            )
            FilterChip(
                selected = state.isThreePhase,
                onClick = { onAction(CalculatorAction.CbThreePhase(true)) },
                label = { Text(text = stringResource(R.string.calculators_cb_three_phase)) },
            )
            FilterChip(
                selected = state.isCopper,
                onClick = { onAction(CalculatorAction.CbCopper(true)) },
                label = { Text(text = stringResource(R.string.calculators_cb_copper)) },
            )
            FilterChip(
                selected = !state.isCopper,
                onClick = { onAction(CalculatorAction.CbCopper(false)) },
                label = { Text(text = stringResource(R.string.calculators_cb_aluminum)) },
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.powerKwInput,
                onValueChange = { onAction(CalculatorAction.CbPowerKw(it)) },
                label = stringResource(R.string.calculators_cb_power_kw),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.voltageInput,
                onValueChange = { onAction(CalculatorAction.CbVoltage(it)) },
                label = stringResource(R.string.calculators_cb_voltage_v),
                modifier = Modifier.weight(1f),
            )
        }

        CalculatorNumberField(
            value = state.powerFactorInput,
            onValueChange = { onAction(CalculatorAction.CbPowerFactor(it)) },
            label = stringResource(R.string.calculators_cb_power_factor),
            supportingText = stringResource(R.string.calculators_cb_power_factor_hint),
            imeAction = ImeAction.Done,
            modifier = Modifier.fillMaxWidth(),
        )

        PresetLabel(text = stringResource(R.string.calculators_cb_pf_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(powerFactorPresets, key = { it }) { preset ->
                FilterChip(
                    selected = isNumericPresetSelected(state.powerFactorInput, preset.toDouble()),
                    onClick = { onAction(CalculatorAction.CbPowerFactor(preset)) },
                    label = { Text(text = preset) },
                )
            }
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.currentAmps != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val amps = state.currentAmps ?: return@CalculatorResultSurface
            ResultRow(
                label = stringResource(R.string.calculators_cb_result_current),
                value = String.format(Locale.US, "%.2f A", amps),
                highlight = true,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            ResultRow(
                label = stringResource(R.string.calculators_cb_result_breaker),
                value = state.recommendedBreakerAmps?.let { "${it} A" }
                    ?: stringResource(R.string.calculators_cb_exceeds_table),
            )
            ResultRow(
                label = stringResource(R.string.calculators_cb_result_wire),
                value = state.recommendedWireSectionMm2?.let {
                    "${formatEngineeringDecimal(it, 1)} mm²"
                } ?: stringResource(R.string.calculators_cb_exceeds_table),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun VoltageDropCard(
    state: VoltageDropState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    val badgeTone = when {
        state.isWithinDropLimit == null -> null
        state.isWithinDropLimit && (state.isWithinAmpacity != false) -> StatusTone.SUCCESS
        state.isWithinDropLimit -> StatusTone.WARNING
        else -> StatusTone.DANGER
    }
    val badgeText = when {
        state.isWithinDropLimit == null -> null
        state.isWithinDropLimit && state.isWithinAmpacity == false -> stringResource(R.string.calculators_vd_ampacity_exceeded)
        state.isWithinDropLimit -> stringResource(R.string.calculators_status_pass)
        else -> stringResource(R.string.calculators_status_fail)
    }

    CalculatorCardContainer(
        icon = Icons.Outlined.Bolt,
        title = stringResource(R.string.calculators_vd_header),
        badge = if (badgeTone != null && badgeText != null) {
            { StatusChip(label = badgeText, tone = badgeTone) }
        } else {
            null
        },
    ) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            FilterChip(
                selected = !state.isThreePhase,
                onClick = { onAction(CalculatorAction.VdThreePhase(false)) },
                label = { Text(text = stringResource(R.string.calculators_cb_single_phase)) },
            )
            FilterChip(
                selected = state.isThreePhase,
                onClick = { onAction(CalculatorAction.VdThreePhase(true)) },
                label = { Text(text = stringResource(R.string.calculators_cb_three_phase)) },
            )
            FilterChip(
                selected = state.isCopper,
                onClick = { onAction(CalculatorAction.VdCopper(true)) },
                label = { Text(text = stringResource(R.string.calculators_cb_copper)) },
            )
            FilterChip(
                selected = !state.isCopper,
                onClick = { onAction(CalculatorAction.VdCopper(false)) },
                label = { Text(text = stringResource(R.string.calculators_cb_aluminum)) },
            )
        }

        if (!state.isThreePhase) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(
                    selected = !state.isLoopLength,
                    onClick = { onAction(CalculatorAction.VdLoopLength(false)) },
                    label = { Text(text = stringResource(R.string.calculators_vd_one_way)) },
                )
                FilterChip(
                    selected = state.isLoopLength,
                    onClick = { onAction(CalculatorAction.VdLoopLength(true)) },
                    label = { Text(text = stringResource(R.string.calculators_vd_loop_length)) },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.currentAmpsInput,
                onValueChange = { onAction(CalculatorAction.VdCurrent(it)) },
                label = stringResource(R.string.calculators_vd_current_a),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.lengthMetersInput,
                onValueChange = { onAction(CalculatorAction.VdLength(it)) },
                label = stringResource(R.string.calculators_vd_length_m),
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.sectionMm2Input,
                onValueChange = { onAction(CalculatorAction.VdSection(it)) },
                label = stringResource(R.string.calculators_vd_section_mm2),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.voltageInput,
                onValueChange = { onAction(CalculatorAction.VdVoltage(it)) },
                label = stringResource(R.string.calculators_vd_voltage_v),
                modifier = Modifier.weight(1f),
            )
        }

        PresetLabel(text = stringResource(R.string.calculators_vd_section_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(EngineeringCalculations.standardWireSections, key = { it }) { section ->
                FilterChip(
                    selected = isNumericPresetSelected(state.sectionMm2Input, section),
                    onClick = { onAction(CalculatorAction.VdSection(formatEngineeringDecimal(section, 1))) },
                    label = { Text(text = "${formatEngineeringDecimal(section, 1)} mm²") },
                )
            }
        }

        CalculatorNumberField(
            value = state.maxDropPercentInput,
            onValueChange = { onAction(CalculatorAction.VdMaxDrop(it)) },
            label = stringResource(R.string.calculators_vd_max_drop_percent),
            imeAction = ImeAction.Done,
            modifier = Modifier.fillMaxWidth(),
        )

        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = isNumericPresetSelected(state.maxDropPercentInput, 3.0),
                onClick = { onAction(CalculatorAction.VdMaxDrop("3")) },
                label = { Text(text = stringResource(R.string.calculators_vd_limit_3)) },
            )
            FilterChip(
                selected = isNumericPresetSelected(state.maxDropPercentInput, 5.0),
                onClick = { onAction(CalculatorAction.VdMaxDrop("5")) },
                label = { Text(text = stringResource(R.string.calculators_vd_limit_5)) },
            )
        }

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.dropV != null && state.dropPercent != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val dropV = state.dropV ?: return@CalculatorResultSurface
            val dropPct = state.dropPercent ?: return@CalculatorResultSurface
            val semantic = SitekeeperThemeExtras.semanticColors
            val highlightColor = if (state.isWithinDropLimit == false) {
                MaterialTheme.colorScheme.error
            } else {
                semantic.success
            }
            ResultRow(
                label = stringResource(R.string.calculators_vd_result_drop),
                value = stringResource(
                    R.string.calculators_vd_drop_value,
                    formatEngineeringDecimal(dropV, 2),
                    formatEngineeringDecimal(dropPct, 2),
                ),
                highlight = true,
                valueColor = highlightColor,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            state.endVoltageV?.let { endV ->
                ResultRow(
                    label = stringResource(R.string.calculators_vd_result_end_voltage),
                    value = "${formatEngineeringDecimal(endV, 1)} V",
                )
            }
            state.resistanceOhm?.let { resistance ->
                ResultRow(
                    label = stringResource(R.string.calculators_vd_result_resistance),
                    value = "${formatEngineeringDecimal(resistance, 4)} Ω",
                )
            }
            ResultRow(
                label = stringResource(R.string.calculators_vd_result_ampacity),
                value = state.sectionAmpacityAmps?.let { "${formatEngineeringDecimal(it, 1)} A" }
                    ?: stringResource(R.string.calculators_vd_custom_section),
                valueColor = if (state.isWithinAmpacity == false) MaterialTheme.colorScheme.error else null,
            )
            ResultRow(
                label = stringResource(R.string.calculators_vd_result_recommended_section),
                value = state.recommendedSectionMm2?.let { "${formatEngineeringDecimal(it, 1)} mm²" }
                    ?: stringResource(R.string.calculators_cb_exceeds_table),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ConduitFillCard(
    state: ConduitFillState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    val badgeTone = state.isCompliant?.let { if (it) StatusTone.SUCCESS else StatusTone.DANGER }
    val badgeText = state.isCompliant?.let {
        stringResource(if (it) R.string.calculators_status_pass else R.string.calculators_status_fail)
    }

    CalculatorCardContainer(
        icon = Icons.Outlined.Cable,
        title = stringResource(R.string.calculators_cf_header),
        badge = if (badgeTone != null && badgeText != null) {
            { StatusChip(label = badgeText, tone = badgeTone) }
        } else {
            null
        },
    ) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = state.inputMode == ConduitWireInputMode.DIAMETER,
                onClick = { onAction(CalculatorAction.CfInputMode(ConduitWireInputMode.DIAMETER)) },
                label = { Text(text = stringResource(R.string.calculators_cf_mode_diameter)) },
            )
            FilterChip(
                selected = state.inputMode == ConduitWireInputMode.AREA,
                onClick = { onAction(CalculatorAction.CfInputMode(ConduitWireInputMode.AREA)) },
                label = { Text(text = stringResource(R.string.calculators_cf_mode_area)) },
            )
        }

        CalculatorNumberField(
            value = state.conduitDiameterMmInput,
            onValueChange = { onAction(CalculatorAction.CfConduitDiameter(it)) },
            label = stringResource(R.string.calculators_cf_conduit_id_mm),
            modifier = Modifier.fillMaxWidth(),
        )

        PresetLabel(text = stringResource(R.string.calculators_cf_conduit_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(EngineeringCalculations.commonConduitInnerDiameters, key = { it }) { diameter ->
                FilterChip(
                    selected = isNumericPresetSelected(state.conduitDiameterMmInput, diameter),
                    onClick = {
                        onAction(CalculatorAction.CfConduitDiameter(formatEngineeringDecimal(diameter, 0)))
                    },
                    label = { Text(text = "Ø${formatEngineeringDecimal(diameter, 0)}") },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (state.inputMode == ConduitWireInputMode.DIAMETER) {
                CalculatorNumberField(
                    value = state.wireDiameterMmInput,
                    onValueChange = { onAction(CalculatorAction.CfWireDiameter(it)) },
                    label = stringResource(R.string.calculators_cf_wire_od_mm),
                    modifier = Modifier.weight(1f),
                )
            } else {
                CalculatorNumberField(
                    value = state.wireAreaMm2Input,
                    onValueChange = { onAction(CalculatorAction.CfWireArea(it)) },
                    label = stringResource(R.string.calculators_cf_wire_area_mm2),
                    modifier = Modifier.weight(1f),
                )
            }
            CalculatorNumberField(
                value = state.wireCountInput,
                onValueChange = { onAction(CalculatorAction.CfWireCount(it)) },
                label = stringResource(R.string.calculators_cf_wire_count),
                keyboardType = KeyboardType.Number,
                imeAction = ImeAction.Done,
                modifier = Modifier.weight(1f),
            )
        }

        if (state.inputMode == ConduitWireInputMode.DIAMETER) {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(wireOdPresets, key = { it }) { od ->
                    FilterChip(
                        selected = isNumericPresetSelected(state.wireDiameterMmInput, od.toDouble()),
                        onClick = { onAction(CalculatorAction.CfWireDiameter(od)) },
                        label = { Text(text = "${od} mm") },
                    )
                }
            }
        }

        Text(
            text = stringResource(R.string.calculators_cf_limit_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.fillRatePercent != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val fillPct = state.fillRatePercent ?: return@CalculatorResultSurface
            val semantic = SitekeeperThemeExtras.semanticColors
            val statusColor = if (state.isCompliant == false) MaterialTheme.colorScheme.error else semantic.success
            ResultRow(
                label = stringResource(R.string.calculators_cf_result_fill_rate),
                value = "${formatEngineeringDecimal(fillPct, 1)} %",
                highlight = true,
                valueColor = statusColor,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            state.totalWireAreaMm2?.let { wireArea ->
                ResultRow(
                    label = stringResource(R.string.calculators_cf_result_wire_area),
                    value = "${formatEngineeringDecimal(wireArea, 1)} mm²",
                )
            }
            state.conduitAreaMm2?.let { conduitArea ->
                ResultRow(
                    label = stringResource(R.string.calculators_cf_result_conduit_area),
                    value = "${formatEngineeringDecimal(conduitArea, 1)} mm²",
                )
            }
            ResultRow(
                label = stringResource(R.string.calculators_cf_result_recommended_id),
                value = state.recommendedDiameterMm?.let { "Ø${formatEngineeringDecimal(it, 0)} mm" }
                    ?: stringResource(R.string.calculators_cf_exceeds_table),
            )
        }
    }
}

@Composable
internal fun TrayFillCard(
    state: TrayFillState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    val badgeTone = state.isCompliant?.let { if (it) StatusTone.SUCCESS else StatusTone.DANGER }
    val badgeText = state.isCompliant?.let {
        stringResource(if (it) R.string.calculators_status_pass else R.string.calculators_status_fail)
    }

    CalculatorCardContainer(
        icon = Icons.Outlined.Layers,
        title = stringResource(R.string.calculators_tf_header),
        badge = if (badgeTone != null && badgeText != null) {
            { StatusChip(label = badgeText, tone = badgeTone) }
        } else {
            null
        },
    ) {
        PresetLabel(text = stringResource(R.string.calculators_tf_tray_presets))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(EngineeringCalculations.commonTraySizes, key = { "${it.width}_${it.height}" }) { size ->
                val selected = isNumericPresetSelected(state.trayWidthMmInput, size.width) &&
                    isNumericPresetSelected(state.trayHeightMmInput, size.height)
                FilterChip(
                    selected = selected,
                    onClick = { onAction(CalculatorAction.TfSelectPreset(size)) },
                    label = {
                        Text(
                            text = "${formatEngineeringDecimal(size.width, 0)}×${formatEngineeringDecimal(size.height, 0)}",
                        )
                    },
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CalculatorNumberField(
                value = state.trayWidthMmInput,
                onValueChange = { onAction(CalculatorAction.TfWidth(it)) },
                label = stringResource(R.string.calculators_tf_width_mm),
                modifier = Modifier.weight(1f),
            )
            CalculatorNumberField(
                value = state.trayHeightMmInput,
                onValueChange = { onAction(CalculatorAction.TfHeight(it)) },
                label = stringResource(R.string.calculators_tf_height_mm),
                modifier = Modifier.weight(1f),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PresetLabel(text = stringResource(R.string.calculators_tf_cable_groups))
            TextButton(onClick = { onAction(CalculatorAction.TfAddGroup) }) {
                Icon(
                    imageVector = Icons.Outlined.Add,
                    contentDescription = null,
                    modifier = Modifier.padding(end = 4.dp),
                )
                Text(text = stringResource(R.string.calculators_tf_add_group))
            }
        }

        state.cableGroups.forEachIndexed { index, group ->
            OutlinedCard(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = stringResource(R.string.calculators_tf_group_label, index + 1),
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            group.computedAreaMm2?.let { area ->
                                Text(
                                    text = stringResource(
                                        R.string.calculators_tf_group_area,
                                        formatEngineeringDecimal(area, 1),
                                    ),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            if (state.cableGroups.size > 1) {
                                IconButton(onClick = { onAction(CalculatorAction.TfRemoveGroup(group.id)) }) {
                                    Icon(
                                        imageVector = Icons.Outlined.DeleteOutline,
                                        contentDescription = stringResource(R.string.calculators_tf_remove_group),
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        CalculatorNumberField(
                            value = group.diameterMmInput,
                            onValueChange = { onAction(CalculatorAction.TfGroupDiameter(group.id, it)) },
                            label = stringResource(R.string.calculators_tf_cable_od_mm),
                            isError = group.error != null,
                            modifier = Modifier.weight(1f),
                        )
                        CalculatorNumberField(
                            value = group.countInput,
                            onValueChange = { onAction(CalculatorAction.TfGroupCount(group.id, it)) },
                            label = stringResource(R.string.calculators_tf_cable_count),
                            keyboardType = KeyboardType.Number,
                            imeAction = if (index == state.cableGroups.lastIndex) ImeAction.Done else ImeAction.Next,
                            isError = group.error != null,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        Text(
            text = stringResource(R.string.calculators_cf_limit_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.fillRatePercent != null,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val fillPct = state.fillRatePercent ?: return@CalculatorResultSurface
            val semantic = SitekeeperThemeExtras.semanticColors
            val statusColor = if (state.isCompliant == false) MaterialTheme.colorScheme.error else semantic.success
            ResultRow(
                label = stringResource(R.string.calculators_tf_result_fill_rate),
                value = "${formatEngineeringDecimal(fillPct, 1)} %",
                highlight = true,
                valueColor = statusColor,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            state.totalCableAreaMm2?.let { cableArea ->
                ResultRow(
                    label = stringResource(R.string.calculators_tf_result_cable_area),
                    value = "${formatEngineeringDecimal(cableArea, 1)} mm²",
                )
            }
            state.trayAreaMm2?.let { trayArea ->
                ResultRow(
                    label = stringResource(R.string.calculators_tf_result_tray_area),
                    value = "${formatEngineeringDecimal(trayArea, 0)} mm²",
                )
            }
            ResultRow(
                label = stringResource(R.string.calculators_tf_result_recommended_tray),
                value = state.recommendedTraySize?.let {
                    "${formatEngineeringDecimal(it.width, 0)} × ${formatEngineeringDecimal(it.height, 0)} mm"
                } ?: stringResource(R.string.calculators_tf_exceeds_table),
            )
        }
    }
}

@Composable
internal fun ThreePhaseBalanceCard(
    state: ThreePhaseBalanceState,
    onAction: (CalculatorAction) -> Unit,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
) {
    val badgeTone = state.isBalanced?.let { if (it) StatusTone.SUCCESS else StatusTone.WARNING }
    val badgeText = state.isBalanced?.let {
        stringResource(
            if (it) R.string.calculators_tp_status_balanced else R.string.calculators_tp_status_imbalanced,
        )
    }

    CalculatorCardContainer(
        icon = Icons.Outlined.Calculate,
        title = stringResource(R.string.calculators_tp_header),
        badge = if (badgeTone != null && badgeText != null) {
            { StatusChip(label = badgeText, tone = badgeTone) }
        } else {
            null
        },
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PresetLabel(text = stringResource(R.string.calculators_tp_circuits_label))
            TextButton(onClick = { onAction(CalculatorAction.TpAddCircuit) }) {
                Icon(
                    imageVector = Icons.Outlined.Add,
                    contentDescription = null,
                    modifier = Modifier.padding(end = 4.dp),
                )
                Text(text = stringResource(R.string.calculators_tp_add_circuit))
            }
        }

        state.circuits.forEachIndexed { index, item ->
            OutlinedCard(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = stringResource(R.string.calculators_tp_circuit_default, index + 1),
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            item.assignedPhase?.let { phaseIndex ->
                                val (phaseRes, tone) = when (phaseIndex) {
                                    0 -> R.string.calculators_tp_phase_a to StatusTone.WARNING
                                    1 -> R.string.calculators_tp_phase_b to StatusTone.SUCCESS
                                    else -> R.string.calculators_tp_phase_c to StatusTone.INFO
                                }
                                StatusChip(
                                    label = stringResource(phaseRes),
                                    tone = tone,
                                )
                            }
                            if (state.circuits.size > 1) {
                                IconButton(onClick = { onAction(CalculatorAction.TpRemoveCircuit(item.id)) }) {
                                    Icon(
                                        imageVector = Icons.Outlined.DeleteOutline,
                                        contentDescription = stringResource(R.string.calculators_tp_remove_circuit),
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        OutlinedTextField(
                            value = item.label,
                            onValueChange = { onAction(CalculatorAction.TpCircuitLabel(item.id, it)) },
                            label = { Text(text = stringResource(R.string.calculators_tp_circuit_name)) },
                            placeholder = {
                                Text(text = stringResource(R.string.calculators_tp_circuit_default, index + 1))
                            },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(
                                keyboardType = KeyboardType.Text,
                                imeAction = ImeAction.Next,
                            ),
                            modifier = Modifier.weight(1.2f),
                        )
                        CalculatorNumberField(
                            value = item.powerKwInput,
                            onValueChange = { onAction(CalculatorAction.TpCircuitPower(item.id, it)) },
                            label = stringResource(R.string.calculators_tp_circuit_power_kw),
                            imeAction = if (index == state.circuits.lastIndex) ImeAction.Done else ImeAction.Next,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        Text(
            text = stringResource(R.string.calculators_tp_threshold_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        CalculatorResultSurface(
            error = state.error,
            hasResults = state.imbalancePercent != null && state.phaseTotalsKw.size == 3,
            onSaveToHistory = onSaveToHistory,
            recentlySaved = recentlySaved,
        ) {
            val imbalance = state.imbalancePercent ?: return@CalculatorResultSurface
            val semantic = SitekeeperThemeExtras.semanticColors
            val highlightColor = if (state.isBalanced == false) semantic.warning else semantic.success
            ResultRow(
                label = stringResource(R.string.calculators_tp_result_imbalance),
                value = "${formatEngineeringDecimal(imbalance, 1)} %",
                highlight = true,
                valueColor = highlightColor,
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            state.totalLoadKw?.let { total ->
                ResultRow(
                    label = stringResource(R.string.calculators_tp_result_total_load),
                    value = "${formatEngineeringDecimal(total, 2)} kW",
                )
            }
            ResultRow(
                label = stringResource(R.string.calculators_tp_result_phase_a),
                value = "${formatEngineeringDecimal(state.phaseTotalsKw[0], 2)} kW",
            )
            ResultRow(
                label = stringResource(R.string.calculators_tp_result_phase_b),
                value = "${formatEngineeringDecimal(state.phaseTotalsKw[1], 2)} kW",
            )
            ResultRow(
                label = stringResource(R.string.calculators_tp_result_phase_c),
                value = "${formatEngineeringDecimal(state.phaseTotalsKw[2], 2)} kW",
            )
        }
    }
}
