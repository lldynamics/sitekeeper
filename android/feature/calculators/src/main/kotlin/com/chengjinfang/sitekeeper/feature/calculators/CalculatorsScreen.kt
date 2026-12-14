package com.chengjinfang.sitekeeper.feature.calculators

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.BookmarkAdd
import androidx.compose.material.icons.outlined.Cable
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.ElectricalServices
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Height
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.LineWeight
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.SquareFoot
import androidx.compose.material.icons.outlined.Straighten
import androidx.compose.material.icons.outlined.ViewInAr
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.chengjinfang.sitekeeper.core.calc.CalcError
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.calc.SiteLengthUnit
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit
import com.chengjinfang.sitekeeper.core.calc.TraySize
import com.chengjinfang.sitekeeper.core.database.HistoryRecordRepository
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Immutable
sealed interface CalculatorAction {
    data class OpenCalculator(val mode: CalculatorMode) : CalculatorAction
    data object CloseCalculator : CalculatorAction
    data class SelectGroup(val group: CalculatorGroup) : CalculatorAction
    data object ResetActive : CalculatorAction

    // History
    data object OpenHistory : CalculatorAction
    data object DismissHistory : CalculatorAction
    data class SaveToHistory(val labels: CalculatorHistoryLabels = CalculatorHistoryLabels.DEFAULT) : CalculatorAction
    data class DeleteHistoryRecord(val id: String) : CalculatorAction
    data object ClearAllHistory : CalculatorAction
    data object DismissHistorySaveError : CalculatorAction

    // 1. Current & Breaker
    data class CbThreePhase(val isThreePhase: Boolean) : CalculatorAction
    data class CbCopper(val isCopper: Boolean) : CalculatorAction
    data class CbPowerKw(val value: String) : CalculatorAction
    data class CbVoltage(val value: String) : CalculatorAction
    data class CbPowerFactor(val value: String) : CalculatorAction

    // 2. Voltage Drop
    data class VdThreePhase(val isThreePhase: Boolean) : CalculatorAction
    data class VdCopper(val isCopper: Boolean) : CalculatorAction
    data class VdLoopLength(val isLoopLength: Boolean) : CalculatorAction
    data class VdCurrent(val value: String) : CalculatorAction
    data class VdLength(val value: String) : CalculatorAction
    data class VdSection(val value: String) : CalculatorAction
    data class VdVoltage(val value: String) : CalculatorAction
    data class VdMaxDrop(val value: String) : CalculatorAction

    // 3. Conduit Fill
    data class CfInputMode(val mode: ConduitWireInputMode) : CalculatorAction
    data class CfConduitDiameter(val value: String) : CalculatorAction
    data class CfWireDiameter(val value: String) : CalculatorAction
    data class CfWireArea(val value: String) : CalculatorAction
    data class CfWireCount(val value: String) : CalculatorAction

    // 4. Tray Fill
    data class TfWidth(val value: String) : CalculatorAction
    data class TfHeight(val value: String) : CalculatorAction
    data class TfSelectPreset(val size: TraySize) : CalculatorAction
    data object TfAddGroup : CalculatorAction
    data class TfRemoveGroup(val id: Long) : CalculatorAction
    data class TfGroupDiameter(val id: Long, val value: String) : CalculatorAction
    data class TfGroupCount(val id: Long, val value: String) : CalculatorAction

    // 5. Three-Phase Balance
    data object TpAddCircuit : CalculatorAction
    data class TpRemoveCircuit(val id: Long) : CalculatorAction
    data class TpCircuitLabel(val id: Long, val label: String) : CalculatorAction
    data class TpCircuitPower(val id: Long, val value: String) : CalculatorAction

    // 6. Concrete
    data class ConcreteSelectGrade(val grade: ConcreteGrade) : CalculatorAction
    data class ConcreteLength(val value: String) : CalculatorAction
    data class ConcreteWidth(val value: String) : CalculatorAction
    data class ConcreteThickness(val value: String) : CalculatorAction
    data class ConcreteWaste(val value: String) : CalculatorAction

    // 7. Rebar
    data class RebarDiameter(val value: String) : CalculatorAction
    data class RebarLength(val value: String) : CalculatorAction
    data class RebarCount(val value: String) : CalculatorAction
    data class RebarUnitPrice(val value: String) : CalculatorAction

    // 8. Tile Estimate
    data class TileRoomLength(val value: String) : CalculatorAction
    data class TileRoomWidth(val value: String) : CalculatorAction
    data class TileLength(val value: String) : CalculatorAction
    data class TileWidth(val value: String) : CalculatorAction
    data class TileSelectPreset(val lengthMm: Int, val widthMm: Int) : CalculatorAction
    data class TileWaste(val value: String) : CalculatorAction
    data class TilePiecesPerBox(val value: String) : CalculatorAction

    // 9. Wall Area
    data class WallLength(val index: Int, val value: String) : CalculatorAction
    data class WallHeight(val value: String) : CalculatorAction
    data class WallDoorDeduction(val value: String) : CalculatorAction
    data class WallWindowDeduction(val value: String) : CalculatorAction

    // 10. Slope & Height
    data class SlopeMode(val mode: SlopeCalculationMode) : CalculatorAction
    data class SlopeDistance(val value: String) : CalculatorAction
    data class SlopeDistanceUnit(val unit: SiteLengthUnit) : CalculatorAction
    data class SlopeValue(val value: String) : CalculatorAction
    data class SlopeUnit(val unit: SiteSlopeUnit) : CalculatorAction
    data class SlopeHeight(val value: String) : CalculatorAction
    data class SlopeHeightUnit(val unit: SiteLengthUnit) : CalculatorAction

    // 11. Unit Converter
    data class UcCategory(val category: UnitCategory) : CalculatorAction
    data class UcInput(val value: String) : CalculatorAction
    data class UcFromUnit(val unit: UnitOption) : CalculatorAction
    data class UcToUnit(val unit: UnitOption) : CalculatorAction
    data object UcSwap : CalculatorAction
}

@Composable
fun CalculatorsRoute(
    historyRecordRepository: HistoryRecordRepository? = null,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    modifier: Modifier = Modifier,
    viewModel: CalculatorsViewModel = if (historyRecordRepository != null) {
        viewModel(factory = CalculatorsViewModel.factory(historyRecordRepository))
    } else {
        viewModel()
    },
) {
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()

    BackHandler(enabled = uiState.isDetailOpen && !uiState.isHistoryDialogOpen) {
        viewModel.closeCalculator()
    }

    CalculatorsScreen(
        uiState = uiState,
        contentPadding = contentPadding,
        onAction = { action -> dispatchCalculatorAction(viewModel, action) },
        modifier = modifier,
    )
}

private fun dispatchCalculatorAction(viewModel: CalculatorsViewModel, action: CalculatorAction) {
    when (action) {
        is CalculatorAction.OpenCalculator -> viewModel.openCalculator(action.mode)
        CalculatorAction.CloseCalculator -> viewModel.closeCalculator()
        is CalculatorAction.SelectGroup -> viewModel.selectGroup(action.group)
        CalculatorAction.ResetActive -> viewModel.resetActiveCalculator()

        CalculatorAction.OpenHistory -> viewModel.openHistoryDialog()
        CalculatorAction.DismissHistory -> viewModel.dismissHistoryDialog()
        is CalculatorAction.SaveToHistory -> viewModel.saveActiveCalculationToHistory(action.labels)
        is CalculatorAction.DeleteHistoryRecord -> viewModel.deleteHistoryRecord(action.id)
        CalculatorAction.ClearAllHistory -> viewModel.clearAllHistory()
        CalculatorAction.DismissHistorySaveError -> viewModel.clearHistorySaveError()

        is CalculatorAction.CbThreePhase -> viewModel.setThreePhase(action.isThreePhase)
        is CalculatorAction.CbCopper -> viewModel.setCopperConductor(action.isCopper)
        is CalculatorAction.CbPowerKw -> viewModel.updatePowerKw(action.value)
        is CalculatorAction.CbVoltage -> viewModel.updateVoltage(action.value)
        is CalculatorAction.CbPowerFactor -> viewModel.updatePowerFactor(action.value)

        is CalculatorAction.VdThreePhase -> viewModel.setVoltageDropThreePhase(action.isThreePhase)
        is CalculatorAction.VdCopper -> viewModel.setVoltageDropCopper(action.isCopper)
        is CalculatorAction.VdLoopLength -> viewModel.setVoltageDropLoopLength(action.isLoopLength)
        is CalculatorAction.VdCurrent -> viewModel.updateVoltageDropCurrent(action.value)
        is CalculatorAction.VdLength -> viewModel.updateVoltageDropLength(action.value)
        is CalculatorAction.VdSection -> viewModel.updateVoltageDropSection(action.value)
        is CalculatorAction.VdVoltage -> viewModel.updateVoltageDropVoltage(action.value)
        is CalculatorAction.VdMaxDrop -> viewModel.updateVoltageDropMaxDropPercent(action.value)

        is CalculatorAction.CfInputMode -> viewModel.setConduitWireInputMode(action.mode)
        is CalculatorAction.CfConduitDiameter -> viewModel.updateConduitDiameter(action.value)
        is CalculatorAction.CfWireDiameter -> viewModel.updateConduitWireDiameter(action.value)
        is CalculatorAction.CfWireArea -> viewModel.updateConduitWireArea(action.value)
        is CalculatorAction.CfWireCount -> viewModel.updateConduitWireCount(action.value)

        is CalculatorAction.TfWidth -> viewModel.updateTrayWidth(action.value)
        is CalculatorAction.TfHeight -> viewModel.updateTrayHeight(action.value)
        is CalculatorAction.TfSelectPreset -> viewModel.selectTraySizePreset(action.size)
        CalculatorAction.TfAddGroup -> viewModel.addTrayCableGroup()
        is CalculatorAction.TfRemoveGroup -> viewModel.removeTrayCableGroup(action.id)
        is CalculatorAction.TfGroupDiameter -> viewModel.updateTrayCableGroupDiameter(action.id, action.value)
        is CalculatorAction.TfGroupCount -> viewModel.updateTrayCableGroupCount(action.id, action.value)

        CalculatorAction.TpAddCircuit -> viewModel.addThreePhaseCircuit()
        is CalculatorAction.TpRemoveCircuit -> viewModel.removeThreePhaseCircuit(action.id)
        is CalculatorAction.TpCircuitLabel -> viewModel.updateThreePhaseCircuitLabel(action.id, action.label)
        is CalculatorAction.TpCircuitPower -> viewModel.updateThreePhaseCircuitPower(action.id, action.value)

        is CalculatorAction.ConcreteSelectGrade -> viewModel.selectConcreteGrade(action.grade)
        is CalculatorAction.ConcreteLength -> viewModel.updateConcreteLength(action.value)
        is CalculatorAction.ConcreteWidth -> viewModel.updateConcreteWidth(action.value)
        is CalculatorAction.ConcreteThickness -> viewModel.updateConcreteThicknessCm(action.value)
        is CalculatorAction.ConcreteWaste -> viewModel.updateConcreteWastePercent(action.value)

        is CalculatorAction.RebarDiameter -> viewModel.updateRebarDiameter(action.value)
        is CalculatorAction.RebarLength -> viewModel.updateRebarLength(action.value)
        is CalculatorAction.RebarCount -> viewModel.updateRebarCount(action.value)
        is CalculatorAction.RebarUnitPrice -> viewModel.updateRebarUnitPrice(action.value)

        is CalculatorAction.TileRoomLength -> viewModel.updateTileRoomLength(action.value)
        is CalculatorAction.TileRoomWidth -> viewModel.updateTileRoomWidth(action.value)
        is CalculatorAction.TileLength -> viewModel.updateTileLengthMm(action.value)
        is CalculatorAction.TileWidth -> viewModel.updateTileWidthMm(action.value)
        is CalculatorAction.TileSelectPreset -> viewModel.selectTilePreset(action.lengthMm, action.widthMm)
        is CalculatorAction.TileWaste -> viewModel.updateTileWastePercent(action.value)
        is CalculatorAction.TilePiecesPerBox -> viewModel.updateTilePiecesPerPackage(action.value)

        is CalculatorAction.WallLength -> viewModel.updateWallLength(action.index, action.value)
        is CalculatorAction.WallHeight -> viewModel.updateWallHeight(action.value)
        is CalculatorAction.WallDoorDeduction -> viewModel.updateWallDoorDeduction(action.value)
        is CalculatorAction.WallWindowDeduction -> viewModel.updateWallWindowDeduction(action.value)

        is CalculatorAction.SlopeMode -> viewModel.setSlopeMode(action.mode)
        is CalculatorAction.SlopeDistance -> viewModel.updateSlopeDistance(action.value)
        is CalculatorAction.SlopeDistanceUnit -> viewModel.selectSlopeDistanceUnit(action.unit)
        is CalculatorAction.SlopeValue -> viewModel.updateSlopeValue(action.value)
        is CalculatorAction.SlopeUnit -> viewModel.selectSlopeUnit(action.unit)
        is CalculatorAction.SlopeHeight -> viewModel.updateSlopeHeight(action.value)
        is CalculatorAction.SlopeHeightUnit -> viewModel.selectSlopeHeightUnit(action.unit)

        is CalculatorAction.UcCategory -> viewModel.selectUnitCategory(action.category)
        is CalculatorAction.UcInput -> viewModel.updateUnitInput(action.value)
        is CalculatorAction.UcFromUnit -> viewModel.selectFromUnit(action.unit)
        is CalculatorAction.UcToUnit -> viewModel.selectToUnit(action.unit)
        CalculatorAction.UcSwap -> viewModel.swapUnits()
    }
}

@Composable
fun CalculatorsScreen(
    uiState: CalculatorsUiState,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onAction: (CalculatorAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val snackbarHostState = remember { SnackbarHostState() }
    val historyLabels = rememberLocalizedHistoryLabels()
    var showInlineSaved by remember { mutableStateOf(false) }

    LaunchedEffect(uiState.activeMode) {
        showInlineSaved = false
    }

    LaunchedEffect(uiState.historySavedEventId) {
        if (uiState.historySavedEventId > 0L) {
            showInlineSaved = true
            val toolName = uiState.lastSavedHistoryTool
            launch {
                snackbarHostState.showSnackbar(
                    context.getString(R.string.calculators_history_saved_snackbar, toolName),
                )
            }
            delay(2_500)
            showInlineSaved = false
        }
    }

    LaunchedEffect(uiState.historySaveError) {
        if (uiState.historySaveError) {
            snackbarHostState.showSnackbar(
                context.getString(R.string.calculators_history_save_failed),
            )
            onAction(CalculatorAction.DismissHistorySaveError)
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        if (uiState.isDetailOpen) {
            CalculatorDetailView(
                uiState = uiState,
                contentPadding = contentPadding,
                historyLabels = historyLabels,
                recentlySaved = showInlineSaved,
                onAction = onAction,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            CalculatorHubView(
                selectedGroup = uiState.selectedGroup,
                historyCount = uiState.historyRecords.size,
                contentPadding = contentPadding,
                onAction = onAction,
                modifier = Modifier.fillMaxSize(),
            )
        }

        SnackbarHost(
            hostState = snackbarHostState,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(
                    start = 16.dp,
                    end = 16.dp,
                    bottom = contentPadding.calculateBottomPadding() + 12.dp,
                ),
        )
    }

    if (uiState.isHistoryDialogOpen) {
        CalculatorHistoryDialog(
            records = uiState.historyRecords,
            onDeleteRecord = { id -> onAction(CalculatorAction.DeleteHistoryRecord(id)) },
            onClearAll = { onAction(CalculatorAction.ClearAllHistory) },
            onDismiss = { onAction(CalculatorAction.DismissHistory) },
        )
    }
}

@Composable
private fun CalculatorHubView(
    selectedGroup: CalculatorGroup,
    historyCount: Int,
    contentPadding: PaddingValues,
    onAction: (CalculatorAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val visibleGroups = if (selectedGroup == CalculatorGroup.ALL) {
        listOf(CalculatorGroup.ELECTRICAL, CalculatorGroup.CIVIL, CalculatorGroup.SURVEY_TOOLS)
    } else {
        listOf(selectedGroup)
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = contentPadding.calculateTopPadding() + 16.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SectionHeader(
                    title = stringResource(R.string.calculators_title),
                    subtitle = stringResource(R.string.calculators_subtitle),
                    modifier = Modifier.weight(1f),
                )
                HistoryTopBarButton(
                    count = historyCount,
                    onClick = { onAction(CalculatorAction.OpenHistory) },
                )
            }
        }

        item {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(CalculatorGroup.entries, key = { it.name }) { group ->
                    FilterChip(
                        selected = selectedGroup == group,
                        onClick = { onAction(CalculatorAction.SelectGroup(group)) },
                        label = { Text(text = stringResource(group.filterLabelRes)) },
                    )
                }
            }
        }

        visibleGroups.forEach { group ->
            val tools = CalculatorMode.entries.filter { it.group == group }
            item(key = "header_${group.name}") {
                Text(
                    text = stringResource(group.sectionTitleRes),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            items(tools, key = { it.name }) { mode ->
                CalculatorHubCard(
                    mode = mode,
                    onClick = { onAction(CalculatorAction.OpenCalculator(mode)) },
                )
            }
        }
    }
}

@Composable
private fun HistoryTopBarButton(
    count: Int,
    onClick: () -> Unit,
) {
    BadgedBox(
        badge = {
            if (count > 0) {
                Badge {
                    Text(text = if (count > 99) "99+" else count.toString())
                }
            }
        },
    ) {
        FilledTonalButton(
            onClick = onClick,
            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
        ) {
            Icon(
                imageVector = Icons.Outlined.History,
                contentDescription = null,
                modifier = Modifier.size(18.dp),
            )
            Spacer(modifier = Modifier.width(6.dp))
            Text(
                text = stringResource(R.string.calculators_history_action),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun CalculatorHubCard(
    mode: CalculatorMode,
    onClick: () -> Unit,
) {
    val semantic = SitekeeperThemeExtras.semanticColors
    val (containerColor, iconTint) = when (mode.group) {
        CalculatorGroup.ELECTRICAL -> semantic.infoContainer to semantic.onInfoContainer
        CalculatorGroup.CIVIL -> semantic.warningContainer to semantic.onWarningContainer
        CalculatorGroup.SURVEY_TOOLS -> semantic.successContainer to semantic.onSuccessContainer
        CalculatorGroup.ALL -> MaterialTheme.colorScheme.primaryContainer to MaterialTheme.colorScheme.onPrimaryContainer
    }

    ElevatedCard(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(containerColor),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = mode.icon(),
                    contentDescription = null,
                    tint = iconTint,
                    modifier = Modifier.size(22.dp),
                )
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = stringResource(mode.titleRes),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = stringResource(mode.descriptionRes),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Icon(
                imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                contentDescription = stringResource(R.string.calculators_open_tool),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun CalculatorDetailView(
    uiState: CalculatorsUiState,
    contentPadding: PaddingValues,
    historyLabels: CalculatorHistoryLabels,
    recentlySaved: Boolean,
    onAction: (CalculatorAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val switcherState = rememberLazyListState()
    LaunchedEffect(uiState.activeMode) {
        switcherState.animateScrollToItem(uiState.activeMode.ordinal)
    }

    val saveToHistoryAction: () -> Unit = {
        onAction(CalculatorAction.SaveToHistory(historyLabels))
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = contentPadding.calculateTopPadding() + 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                IconButton(onClick = { onAction(CalculatorAction.CloseCalculator) }) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                        contentDescription = stringResource(R.string.calculators_back_to_hub),
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = stringResource(uiState.activeMode.titleRes),
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = stringResource(uiState.activeMode.group.sectionTitleRes),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                IconButton(onClick = { onAction(CalculatorAction.OpenHistory) }) {
                    BadgedBox(
                        badge = {
                            val count = uiState.historyRecords.size
                            if (count > 0) {
                                Badge {
                                    Text(text = if (count > 99) "99+" else count.toString())
                                }
                            }
                        },
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.History,
                            contentDescription = stringResource(R.string.calculators_history_action),
                        )
                    }
                }
                TextButton(onClick = { onAction(CalculatorAction.ResetActive) }) {
                    Text(text = stringResource(R.string.calculators_reset))
                }
            }
        }

        item {
            LazyRow(
                state = switcherState,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(CalculatorMode.entries, key = { it.name }) { mode ->
                    FilterChip(
                        selected = uiState.activeMode == mode,
                        onClick = { onAction(CalculatorAction.OpenCalculator(mode)) },
                        label = { Text(text = stringResource(mode.titleRes)) },
                    )
                }
            }
        }

        item {
            when (uiState.activeMode) {
                CalculatorMode.CURRENT_BREAKER -> CurrentAndBreakerCard(
                    state = uiState.currentBreaker,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.VOLTAGE_DROP -> VoltageDropCard(
                    state = uiState.voltageDrop,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.CONDUIT_FILL -> ConduitFillCard(
                    state = uiState.conduitFill,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.TRAY_FILL -> TrayFillCard(
                    state = uiState.trayFill,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.THREE_PHASE_BALANCE -> ThreePhaseBalanceCard(
                    state = uiState.threePhaseBalance,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.CONCRETE -> ConcreteCard(
                    state = uiState.concrete,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.REBAR -> RebarCard(
                    state = uiState.rebar,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.TILE_ESTIMATE -> TileEstimateCard(
                    state = uiState.tileEstimate,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.WALL_AREA -> WallAreaCard(
                    state = uiState.wallArea,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.SLOPE_HEIGHT -> SlopeHeightCard(
                    state = uiState.slopeHeight,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
                CalculatorMode.UNIT_CONVERTER -> UnitConverterCard(
                    state = uiState.unitConverter,
                    onAction = onAction,
                    onSaveToHistory = saveToHistoryAction,
                    recentlySaved = recentlySaved,
                )
            }
        }
    }
}

@Composable
private fun CalculatorHistoryDialog(
    records: List<HistoryRecord>,
    onDeleteRecord: (String) -> Unit,
    onClearAll: () -> Unit,
    onDismiss: () -> Unit,
) {
    var showClearAllConfirm by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    imageVector = Icons.Outlined.History,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                )
                Text(
                    text = stringResource(R.string.calculators_history_title),
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (records.isNotEmpty()) {
                    StatusChip(
                        label = records.size.toString(),
                        tone = StatusTone.INFO,
                    )
                }
            }
        },
        text = {
            if (records.isEmpty()) {
                EmptyStateCard(
                    icon = Icons.Outlined.History,
                    title = stringResource(R.string.calculators_history_empty_title),
                    message = stringResource(R.string.calculators_history_empty_message),
                )
            } else {
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 420.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(records, key = { it.id }) { record ->
                        HistoryRecordItemCard(
                            record = record,
                            onDelete = { onDeleteRecord(record.id) },
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text(text = stringResource(R.string.calculators_history_close))
            }
        },
        dismissButton = {
            if (records.isNotEmpty()) {
                TextButton(onClick = { showClearAllConfirm = true }) {
                    Text(
                        text = stringResource(R.string.calculators_history_clear_all),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
    )

    if (showClearAllConfirm) {
        AlertDialog(
            onDismissRequest = { showClearAllConfirm = false },
            title = { Text(text = stringResource(R.string.calculators_history_clear_confirm_title)) },
            text = {
                Text(
                    text = stringResource(
                        R.string.calculators_history_clear_confirm_message,
                        records.size,
                    ),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showClearAllConfirm = false
                        onClearAll()
                    },
                ) {
                    Text(
                        text = stringResource(R.string.calculators_history_clear_all),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = { showClearAllConfirm = false }) {
                    Text(text = stringResource(R.string.calculators_cancel))
                }
            },
        )
    }
}

@Composable
private fun HistoryRecordItemCard(
    record: HistoryRecord,
    onDelete: () -> Unit,
) {
    val timestampText = remember(record.date) { formatHistoryTimestamp(record.date) }

    OutlinedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, top = 8.dp, end = 6.dp, bottom = 10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                StatusChip(
                    label = record.tool,
                    tone = StatusTone.INFO,
                    modifier = Modifier.weight(1f, fill = false),
                )
                Spacer(modifier = Modifier.weight(1f))
                IconButton(onClick = onDelete) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.calculators_history_delete_item),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            if (record.input.isNotBlank()) {
                Text(
                    text = record.input,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(end = 6.dp),
                )
            }

            if (record.result.isNotBlank()) {
                Text(
                    text = record.result,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(end = 6.dp),
                )
            }

            if (timestampText.isNotBlank()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Schedule,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(13.dp),
                    )
                    Text(
                        text = timestampText,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

@Composable
private fun rememberLocalizedHistoryLabels(): CalculatorHistoryLabels {
    val toolNames = mapOf(
        CalculatorMode.CURRENT_BREAKER to stringResource(CalculatorMode.CURRENT_BREAKER.titleRes),
        CalculatorMode.VOLTAGE_DROP to stringResource(CalculatorMode.VOLTAGE_DROP.titleRes),
        CalculatorMode.CONDUIT_FILL to stringResource(CalculatorMode.CONDUIT_FILL.titleRes),
        CalculatorMode.TRAY_FILL to stringResource(CalculatorMode.TRAY_FILL.titleRes),
        CalculatorMode.THREE_PHASE_BALANCE to stringResource(CalculatorMode.THREE_PHASE_BALANCE.titleRes),
        CalculatorMode.CONCRETE to stringResource(CalculatorMode.CONCRETE.titleRes),
        CalculatorMode.REBAR to stringResource(CalculatorMode.REBAR.titleRes),
        CalculatorMode.TILE_ESTIMATE to stringResource(CalculatorMode.TILE_ESTIMATE.titleRes),
        CalculatorMode.WALL_AREA to stringResource(CalculatorMode.WALL_AREA.titleRes),
        CalculatorMode.SLOPE_HEIGHT to stringResource(CalculatorMode.SLOPE_HEIGHT.titleRes),
        CalculatorMode.UNIT_CONVERTER to stringResource(CalculatorMode.UNIT_CONVERTER.titleRes),
    )
    return CalculatorHistoryLabels(
        toolNames = toolNames,
        singlePhaseShort = stringResource(R.string.calculators_history_label_single_phase),
        threePhaseShort = stringResource(R.string.calculators_history_label_three_phase),
        copperShort = stringResource(R.string.calculators_history_label_copper),
        aluminumShort = stringResource(R.string.calculators_history_label_aluminum),
        breakerPrefix = stringResource(R.string.calculators_history_label_breaker),
        recommendedPrefix = stringResource(R.string.calculators_history_label_recommended),
        exceedsTable = stringResource(R.string.calculators_cb_exceeds_table),
        statusPass = stringResource(R.string.calculators_status_pass),
        statusFail = stringResource(R.string.calculators_status_fail),
        circuitsUnit = stringResource(R.string.calculators_history_label_circuits),
        statusBalanced = stringResource(R.string.calculators_history_label_balanced),
        statusUnbalanced = stringResource(R.string.calculators_history_label_unbalanced),
        cementLabel = stringResource(R.string.calculators_history_label_cement),
        bagsUnit = stringResource(R.string.calculators_history_label_bags),
        costPrefix = stringResource(R.string.calculators_history_label_cost),
        piecesUnit = stringResource(R.string.calculators_history_label_pieces),
        boxesUnit = stringResource(R.string.calculators_history_label_boxes),
        adhesiveLabel = stringResource(R.string.calculators_history_label_adhesive),
        perimeterLabel = stringResource(R.string.calculators_history_label_perimeter),
        netAreaLabel = stringResource(R.string.calculators_history_label_net),
        grossAreaLabel = stringResource(R.string.calculators_history_label_gross),
    )
}

@Composable
internal fun CalculatorCardContainer(
    icon: ImageVector,
    title: String,
    badge: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    ElevatedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                )
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f),
                )
                if (badge != null) {
                    badge()
                }
            }
            content()
        }
    }
}

@Composable
internal fun CalculatorResultSurface(
    error: CalcError?,
    hasResults: Boolean,
    onSaveToHistory: (() -> Unit)? = null,
    recentlySaved: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (error != null) {
                Text(
                    text = error.localizedMessage(),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error,
                )
            } else if (hasResults) {
                content()
                if (onSaveToHistory != null) {
                    Spacer(modifier = Modifier.height(2.dp))
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (recentlySaved) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.CheckCircleOutline,
                                    contentDescription = null,
                                    tint = SitekeeperThemeExtras.semanticColors.success,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text(
                                    text = stringResource(R.string.calculators_history_saved_inline),
                                    style = MaterialTheme.typography.labelMedium,
                                    color = SitekeeperThemeExtras.semanticColors.success,
                                )
                            }
                        } else {
                            Spacer(modifier = Modifier.width(1.dp))
                        }
                        FilledTonalButton(onClick = onSaveToHistory) {
                            Icon(
                                imageVector = Icons.Outlined.BookmarkAdd,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(text = stringResource(R.string.calculators_save_to_history))
                        }
                    }
                }
            } else {
                Text(
                    text = stringResource(R.string.calculators_enter_values),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
internal fun CalculatorNumberField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    isError: Boolean = false,
    keyboardType: KeyboardType = KeyboardType.Decimal,
    imeAction: ImeAction = ImeAction.Next,
    supportingText: String? = null,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(text = label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingText = supportingText?.let { text -> { Text(text = text) } },
        isError = isError,
        singleLine = true,
        keyboardOptions = KeyboardOptions(
            keyboardType = keyboardType,
            imeAction = imeAction,
        ),
        modifier = modifier,
    )
}

@Composable
internal fun PresetLabel(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
internal fun ResultRow(
    label: String,
    value: String,
    highlight: Boolean = false,
    valueColor: Color? = null,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
        )
        Spacer(modifier = Modifier.width(8.dp))
        Text(
            text = value,
            style = if (highlight) {
                MaterialTheme.typography.titleLarge
            } else {
                MaterialTheme.typography.titleMedium
            },
            fontWeight = FontWeight.Bold,
            color = valueColor ?: if (highlight) {
                MaterialTheme.colorScheme.primary
            } else {
                MaterialTheme.colorScheme.onSurface
            },
        )
    }
}

internal fun isNumericPresetSelected(input: String, preset: Double): Boolean {
    val parsed = input.trim().toDoubleOrNull() ?: return false
    return abs(parsed - preset) < 1e-6
}

private fun CalculatorMode.icon(): ImageVector = when (this) {
    CalculatorMode.CURRENT_BREAKER -> Icons.Outlined.ElectricalServices
    CalculatorMode.VOLTAGE_DROP -> Icons.Outlined.Bolt
    CalculatorMode.CONDUIT_FILL -> Icons.Outlined.Cable
    CalculatorMode.TRAY_FILL -> Icons.Outlined.Layers
    CalculatorMode.THREE_PHASE_BALANCE -> Icons.Outlined.Calculate
    CalculatorMode.CONCRETE -> Icons.Outlined.ViewInAr
    CalculatorMode.REBAR -> Icons.Outlined.LineWeight
    CalculatorMode.TILE_ESTIMATE -> Icons.Outlined.GridView
    CalculatorMode.WALL_AREA -> Icons.Outlined.SquareFoot
    CalculatorMode.SLOPE_HEIGHT -> Icons.Outlined.Height
    CalculatorMode.UNIT_CONVERTER -> Icons.Outlined.Straighten
}
