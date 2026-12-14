package com.chengjinfang.sitekeeper.feature.checklists

import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Engineering
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.RequestQuote
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.chengjinfang.sitekeeper.core.database.LaborRecordDao
import com.chengjinfang.sitekeeper.core.database.MaterialItemDao
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.QuoteItemDao
import com.chengjinfang.sitekeeper.core.model.LaborWorkloadUnit
import com.chengjinfang.sitekeeper.core.model.MaterialPurchaseStatus
import com.chengjinfang.sitekeeper.core.model.QuoteStatus
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras

@Composable
fun ChecklistsRoute(
    materialItemDao: MaterialItemDao,
    quoteItemDao: QuoteItemDao,
    laborRecordDao: LaborRecordDao,
    projectDao: ProjectDao,
    onBackClick: (() -> Unit)? = null,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    modifier: Modifier = Modifier,
) {
    val viewModel: ChecklistsViewModel = viewModel(
        factory = ChecklistsViewModel.factory(
            materialItemDao = materialItemDao,
            quoteItemDao = quoteItemDao,
            laborRecordDao = laborRecordDao,
            projectDao = projectDao,
        ),
    )
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()

    ChecklistsScreen(
        uiState = uiState,
        onBackClick = onBackClick,
        contentPadding = contentPadding,
        onSelectTab = viewModel::selectTab,
        onSelectProjectFilter = viewModel::selectProjectFilter,
        onAddForCurrentTab = viewModel::openAddForCurrentTab,
        onEditMaterial = viewModel::openEditMaterial,
        onUpdateMaterialForm = viewModel::updateMaterialForm,
        onDismissMaterialDialog = viewModel::dismissMaterialDialog,
        onSaveMaterial = viewModel::saveMaterial,
        onUpdateMaterialStatus = viewModel::updateMaterialStatus,
        onEditQuote = viewModel::openEditQuote,
        onUpdateQuoteForm = viewModel::updateQuoteForm,
        onDismissQuoteDialog = viewModel::dismissQuoteDialog,
        onSaveQuote = viewModel::saveQuote,
        onUpdateQuoteStatus = viewModel::updateQuoteStatus,
        onEditLabor = viewModel::openEditLabor,
        onUpdateLaborForm = viewModel::updateLaborForm,
        onDismissLaborDialog = viewModel::dismissLaborDialog,
        onSaveLabor = viewModel::saveLabor,
        onToggleLaborSettled = viewModel::toggleLaborSettled,
        onRequestDelete = viewModel::requestDelete,
        onDismissDelete = viewModel::dismissDeleteDialog,
        onConfirmDelete = viewModel::confirmDelete,
        modifier = modifier,
        onRetryRead = viewModel::retryRead,
    )
}

@Composable
fun ChecklistsScreen(
    uiState: ChecklistsUiState,
    onBackClick: (() -> Unit)? = null,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onSelectTab: (ChecklistTab) -> Unit,
    onSelectProjectFilter: (String?) -> Unit,
    onAddForCurrentTab: () -> Unit,
    onEditMaterial: (String) -> Unit,
    onUpdateMaterialForm: ((MaterialFormState) -> MaterialFormState) -> Unit,
    onDismissMaterialDialog: () -> Unit,
    onSaveMaterial: () -> Unit,
    onUpdateMaterialStatus: (String, MaterialPurchaseStatus) -> Unit,
    onEditQuote: (String) -> Unit,
    onUpdateQuoteForm: ((QuoteFormState) -> QuoteFormState) -> Unit,
    onDismissQuoteDialog: () -> Unit,
    onSaveQuote: () -> Unit,
    onUpdateQuoteStatus: (String, QuoteStatus) -> Unit,
    onEditLabor: (String) -> Unit,
    onUpdateLaborForm: ((LaborFormState) -> LaborFormState) -> Unit,
    onDismissLaborDialog: () -> Unit,
    onSaveLabor: () -> Unit,
    onToggleLaborSettled: (String) -> Unit,
    onRequestDelete: (PendingChecklistDelete) -> Unit,
    onDismissDelete: () -> Unit,
    onConfirmDelete: () -> Unit,
    modifier: Modifier = Modifier,
    onRetryRead: (() -> Unit)? = null,
) {
    val isReady = uiState.readStatus == ChecklistReadStatus.READY
    Box(modifier = modifier.fillMaxSize()) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = 16.dp,
                end = 16.dp,
                top = contentPadding.calculateTopPadding() + 16.dp,
                bottom = contentPadding.calculateBottomPadding() + 88.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (onBackClick != null) {
                        IconButton(onClick = onBackClick) {
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                                contentDescription = stringResource(R.string.checklists_back),
                            )
                        }
                    }
                    SectionHeader(
                        title = stringResource(R.string.checklists_title),
                        subtitle = stringResource(R.string.checklists_subtitle),
                        actionLabel = if (isReady) stringResource(R.string.checklists_add_action) else null,
                        onActionClick = onAddForCurrentTab,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            item {
                TabRow(selectedTabIndex = uiState.selectedTab.ordinal) {
                    ChecklistTab.entries.forEach { tab ->
                        Tab(
                            selected = uiState.selectedTab == tab,
                            onClick = { onSelectTab(tab) },
                            text = {
                                Text(
                                    text = stringResource(tab.labelRes()),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            },
                        )
                    }
                }
            }

            if (!isReady) {
                item {
                    if (uiState.readStatus == ChecklistReadStatus.FAILED) {
                        EmptyStateCard(
                            icon = Icons.Outlined.ErrorOutline,
                            title = stringResource(R.string.checklists_read_failed_title),
                            message = stringResource(R.string.checklists_read_failed_message),
                            actionLabel = stringResource(R.string.checklists_retry_read),
                            onActionClick = onRetryRead,
                        )
                    } else {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }
                }
                return@LazyColumn
            }

            if (uiState.projects.isNotEmpty()) {
                item {
                    LazyRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        item {
                            FilterChip(
                                selected = uiState.selectedProjectId == null,
                                onClick = { onSelectProjectFilter(null) },
                                label = { Text(text = stringResource(R.string.checklists_filter_all_projects)) },
                            )
                        }
                        items(uiState.projects, key = { it.id }) { project ->
                            FilterChip(
                                selected = uiState.selectedProjectId == project.id,
                                onClick = {
                                    val next = if (uiState.selectedProjectId == project.id) null else project.id
                                    onSelectProjectFilter(next)
                                },
                                label = {
                                    Text(
                                        text = project.name,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                }
            }

            when (uiState.selectedTab) {
                ChecklistTab.MATERIALS -> {
                    item {
                        MaterialsSummaryCard(summary = uiState.materialSummary)
                    }
                    if (uiState.materials.isEmpty()) {
                        item {
                            EmptyStateCard(
                                icon = Icons.Outlined.Inventory2,
                                title = stringResource(R.string.checklists_materials_empty_title),
                                message = stringResource(R.string.checklists_materials_empty_message),
                                actionLabel = stringResource(R.string.checklists_materials_add),
                                onActionClick = onAddForCurrentTab,
                            )
                        }
                    } else {
                        items(uiState.materials, key = { "mat_${it.id}" }) { item ->
                            MaterialItemCard(
                                item = item,
                                onEditClick = { onEditMaterial(item.id) },
                                onStatusChange = { status -> onUpdateMaterialStatus(item.id, status) },
                                onDeleteClick = {
                                    onRequestDelete(PendingChecklistDelete.Material(item.id, item.name))
                                },
                            )
                        }
                    }
                }

                ChecklistTab.QUOTES -> {
                    item {
                        QuotesSummaryCard(summary = uiState.quoteSummary)
                    }
                    if (uiState.quotes.isEmpty()) {
                        item {
                            EmptyStateCard(
                                icon = Icons.Outlined.RequestQuote,
                                title = stringResource(R.string.checklists_quotes_empty_title),
                                message = stringResource(R.string.checklists_quotes_empty_message),
                                actionLabel = stringResource(R.string.checklists_quotes_add),
                                onActionClick = onAddForCurrentTab,
                            )
                        }
                    } else {
                        items(uiState.quotes, key = { "quote_${it.id}" }) { item ->
                            QuoteItemCard(
                                item = item,
                                onEditClick = { onEditQuote(item.id) },
                                onStatusChange = { status -> onUpdateQuoteStatus(item.id, status) },
                                onDeleteClick = {
                                    onRequestDelete(
                                        PendingChecklistDelete.Quote(
                                            id = item.id,
                                            label = item.name.ifBlank { item.versionName },
                                        ),
                                    )
                                },
                            )
                        }
                    }
                }

                ChecklistTab.LABOR -> {
                    item {
                        LaborSummaryCard(summary = uiState.laborSummary)
                    }
                    if (uiState.laborRecords.isEmpty()) {
                        item {
                            EmptyStateCard(
                                icon = Icons.Outlined.Engineering,
                                title = stringResource(R.string.checklists_labor_empty_title),
                                message = stringResource(R.string.checklists_labor_empty_message),
                                actionLabel = stringResource(R.string.checklists_labor_add),
                                onActionClick = onAddForCurrentTab,
                            )
                        }
                    } else {
                        items(uiState.laborRecords, key = { "labor_${it.id}" }) { record ->
                            val fallbackLabel = listOf(record.workType, record.teamName, record.dateText)
                                .firstOrNull { it.isNotBlank() }
                                ?: stringResource(R.string.checklists_labor_untitled)
                            LaborRecordCard(
                                record = record,
                                onEditClick = { onEditLabor(record.id) },
                                onToggleSettled = { onToggleLaborSettled(record.id) },
                                onDeleteClick = {
                                    onRequestDelete(PendingChecklistDelete.Labor(record.id, fallbackLabel))
                                },
                            )
                        }
                    }
                }
            }
        }

        if (isReady) FloatingActionButton(
            onClick = onAddForCurrentTab,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(
                    end = 16.dp,
                    bottom = contentPadding.calculateBottomPadding() + 16.dp,
                ),
            containerColor = MaterialTheme.colorScheme.primary,
            contentColor = MaterialTheme.colorScheme.onPrimary,
        ) {
            Icon(
                imageVector = Icons.Outlined.Add,
                contentDescription = stringResource(R.string.checklists_add_action),
            )
        }
    }

    uiState.materialForm?.let { form ->
        MaterialEditorDialog(
            form = form,
            projects = uiState.projects,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdate = onUpdateMaterialForm,
            onDismiss = onDismissMaterialDialog,
            onConfirm = onSaveMaterial,
        )
    }

    uiState.quoteForm?.let { form ->
        QuoteEditorDialog(
            form = form,
            projects = uiState.projects,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdate = onUpdateQuoteForm,
            onDismiss = onDismissQuoteDialog,
            onConfirm = onSaveQuote,
        )
    }

    uiState.laborForm?.let { form ->
        LaborEditorDialog(
            form = form,
            projects = uiState.projects,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdate = onUpdateLaborForm,
            onDismiss = onDismissLaborDialog,
            onConfirm = onSaveLabor,
        )
    }

    val pendingDelete = uiState.pendingDelete
    if (pendingDelete != null) {
        AlertDialog(
            onDismissRequest = onDismissDelete,
            title = { Text(text = stringResource(R.string.checklists_delete_title)) },
            text = { Text(text = stringResource(R.string.checklists_delete_message, pendingDelete.label)) },
            confirmButton = {
                TextButton(onClick = onConfirmDelete) {
                    Text(
                        text = stringResource(R.string.checklists_delete_confirm),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissDelete) {
                    Text(text = stringResource(R.string.checklists_cancel))
                }
            },
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MaterialsSummaryCard(summary: MaterialSummaryUi) {
    ElevatedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = stringResource(R.string.checklists_materials_priced_subtotal),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(
                        text = summary.pricedSubtotalText,
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
                Text(
                    text = stringResource(R.string.checklists_summary_items_count, summary.itemCount),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (summary.unpricedCount > 0) {
                    StatusChip(
                        label = stringResource(R.string.checklists_materials_unpriced_badge, summary.unpricedCount),
                        tone = StatusTone.WARNING,
                    )
                }
                if (summary.invalidCount > 0) {
                    StatusChip(
                        label = stringResource(R.string.checklists_invalid_badge, summary.invalidCount),
                        tone = StatusTone.DANGER,
                    )
                }
                if (summary.itemCount > 0 && summary.unpricedCount == 0 && summary.invalidCount == 0) {
                    StatusChip(
                        label = stringResource(R.string.checklists_all_priced_badge),
                        tone = StatusTone.SUCCESS,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuotesSummaryCard(summary: QuoteSummaryUi) {
    ElevatedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = stringResource(R.string.checklists_quotes_total_amount),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(
                        text = summary.totalAmountText ?: "—",
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
                Text(
                    text = stringResource(R.string.checklists_summary_items_count, summary.itemCount),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            if (summary.invalidCount > 0) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    StatusChip(
                        label = stringResource(R.string.checklists_invalid_badge, summary.invalidCount),
                        tone = StatusTone.DANGER,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LaborSummaryCard(summary: LaborSummaryUi) {
    val semantic = SitekeeperThemeExtras.semanticColors
    ElevatedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.checklists_labor_summary_title),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    text = stringResource(R.string.checklists_summary_items_count, summary.itemCount),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SummaryValueColumn(
                    label = stringResource(R.string.checklists_labor_total_label),
                    value = summary.totalAmountText ?: "—",
                    modifier = Modifier.weight(1f),
                )
                SummaryValueColumn(
                    label = stringResource(R.string.checklists_labor_settled_label),
                    value = summary.settledAmountText ?: "—",
                    valueColor = semantic.success,
                    modifier = Modifier.weight(1f),
                )
                SummaryValueColumn(
                    label = stringResource(R.string.checklists_labor_unsettled_label),
                    value = summary.unsettledAmountText ?: "—",
                    valueColor = semantic.warning,
                    modifier = Modifier.weight(1f),
                )
            }

            if (summary.unspecifiedUnitCount > 0 || summary.unpricedCount > 0 || summary.invalidCount > 0) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (summary.unspecifiedUnitCount > 0) {
                        StatusChip(
                            label = stringResource(
                                R.string.checklists_labor_unconfirmed_unit_badge,
                                summary.unspecifiedUnitCount,
                            ),
                            tone = StatusTone.WARNING,
                        )
                    }
                    if (summary.unpricedCount > 0) {
                        StatusChip(
                            label = stringResource(R.string.checklists_labor_unpriced_badge, summary.unpricedCount),
                            tone = StatusTone.WARNING,
                        )
                    }
                    if (summary.invalidCount > 0) {
                        StatusChip(
                            label = stringResource(R.string.checklists_invalid_badge, summary.invalidCount),
                            tone = StatusTone.DANGER,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SummaryValueColumn(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    valueColor: androidx.compose.ui.graphics.Color = MaterialTheme.colorScheme.onSurface,
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = value,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Bold,
                color = valueColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MaterialItemCard(
    item: MaterialRowUi,
    onEditClick: () -> Unit,
    onStatusChange: (MaterialPurchaseStatus) -> Unit,
    onDeleteClick: () -> Unit,
) {
    var statusMenuExpanded by remember { mutableStateOf(false) }

    ElevatedCard(
        onClick = onEditClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = item.name,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box {
                    StatusChip(
                        label = stringResource(item.purchaseStatus.labelRes()),
                        tone = item.purchaseStatus.tone(),
                        modifier = Modifier.clickable { statusMenuExpanded = true },
                    )
                    DropdownMenu(
                        expanded = statusMenuExpanded,
                        onDismissRequest = { statusMenuExpanded = false },
                    ) {
                        MaterialPurchaseStatus.entries.forEach { status ->
                            DropdownMenuItem(
                                text = { Text(text = stringResource(status.labelRes())) },
                                onClick = {
                                    statusMenuExpanded = false
                                    onStatusChange(status)
                                },
                            )
                        }
                    }
                }
                IconButton(onClick = onDeleteClick) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.checklists_delete_action),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            val qtyDisplay = buildString {
                append(item.quantityText.ifBlank { "—" })
                if (item.unit.isNotBlank()) {
                    append(' ')
                    append(item.unit)
                }
            }
            val priceDisplay = item.unitPriceText.ifBlank { stringResource(R.string.checklists_unpriced_short) }
            val lineTotalDisplay = item.lineTotalText ?: "—"

            Text(
                text = stringResource(
                    R.string.checklists_materials_row_metrics,
                    qtyDisplay,
                    priceDisplay,
                    lineTotalDisplay,
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                fontWeight = FontWeight.Medium,
            )

            val details = listOfNotNull(
                item.specification.takeIf { it.isNotBlank() },
                item.brand.takeIf { it.isNotBlank() },
                item.supplier.takeIf { it.isNotBlank() },
                item.arrivalDateText.takeIf { it.isNotBlank() },
            )
            if (details.isNotEmpty()) {
                Text(
                    text = details.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (!item.projectName.isNullOrBlank()) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    StatusChip(label = item.projectName, tone = StatusTone.INFO)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuoteItemCard(
    item: QuoteRowUi,
    onEditClick: () -> Unit,
    onStatusChange: (QuoteStatus) -> Unit,
    onDeleteClick: () -> Unit,
) {
    var statusMenuExpanded by remember { mutableStateOf(false) }

    ElevatedCard(
        onClick = onEditClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = item.name.ifBlank { stringResource(R.string.checklists_quotes_untitled) },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box {
                    StatusChip(
                        label = stringResource(item.status.labelRes()),
                        tone = item.status.tone(),
                        modifier = Modifier.clickable { statusMenuExpanded = true },
                    )
                    DropdownMenu(
                        expanded = statusMenuExpanded,
                        onDismissRequest = { statusMenuExpanded = false },
                    ) {
                        QuoteStatus.entries.forEach { status ->
                            DropdownMenuItem(
                                text = { Text(text = stringResource(status.labelRes())) },
                                onClick = {
                                    statusMenuExpanded = false
                                    onStatusChange(status)
                                },
                            )
                        }
                    }
                }
                IconButton(onClick = onDeleteClick) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.checklists_delete_action),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            val qtyDisplay = buildString {
                append(item.quantityText.ifBlank { "—" })
                if (item.unit.isNotBlank()) {
                    append(' ')
                    append(item.unit)
                }
            }
            val priceDisplay = item.unitPriceText.ifBlank { "—" }
            val lineTotalDisplay = item.lineTotalText ?: "—"

            Text(
                text = stringResource(
                    R.string.checklists_quotes_row_metrics,
                    qtyDisplay,
                    priceDisplay,
                    lineTotalDisplay,
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                fontWeight = FontWeight.Medium,
            )

            Text(
                text = stringResource(
                    R.string.checklists_quotes_tax_discount_summary,
                    item.taxRateText.ifBlank { "0" },
                    item.discountRateText.ifBlank { "0" },
                ),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )

            if (item.notes.isNotBlank()) {
                Text(
                    text = item.notes,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusChip(
                    label = item.versionName.ifBlank { "V1" },
                    tone = StatusTone.NEUTRAL,
                )
                if (!item.projectName.isNullOrBlank()) {
                    StatusChip(label = item.projectName, tone = StatusTone.INFO)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LaborRecordCard(
    record: LaborRowUi,
    onEditClick: () -> Unit,
    onToggleSettled: () -> Unit,
    onDeleteClick: () -> Unit,
) {
    val title = listOf(record.workType, record.teamName)
        .filter { it.isNotBlank() }
        .joinToString(" · ")
        .ifBlank { stringResource(R.string.checklists_labor_untitled) }

    ElevatedCard(
        onClick = onEditClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (record.dateText.isNotBlank()) {
                        Text(
                            text = record.dateText,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                StatusChip(
                    label = stringResource(
                        if (record.isSettled) R.string.checklists_labor_settled else R.string.checklists_labor_unsettled,
                    ),
                    tone = if (record.isSettled) StatusTone.SUCCESS else StatusTone.WARNING,
                    modifier = Modifier.clickable(onClick = onToggleSettled),
                )
                IconButton(onClick = onDeleteClick) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.checklists_delete_action),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            val workloadDisplay = record.workloadText ?: "—"
            val rateDisplay = record.unitRateText.ifBlank { stringResource(R.string.checklists_unpriced_short) }
            val lineAmountDisplay = record.lineAmountText ?: "—"
            Text(
                text = stringResource(
                    R.string.checklists_labor_row_metrics,
                    workloadDisplay,
                    rateDisplay,
                    lineAmountDisplay,
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                fontWeight = FontWeight.Medium,
            )

            if (record.workersText.isNotBlank() || record.hoursText.isNotBlank()) {
                val breakdown = if (record.workersText.isNotBlank()) {
                    stringResource(
                        R.string.checklists_labor_workers_hours,
                        record.workersText,
                        record.hoursText.ifBlank { "—" },
                    )
                } else {
                    stringResource(
                        R.string.checklists_labor_hours_only,
                        record.hoursText.ifBlank { "—" },
                    )
                }
                Text(
                    text = breakdown,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            if (record.note.isNotBlank()) {
                Text(
                    text = record.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (record.workloadUnit == LaborWorkloadUnit.LEGACY_UNSPECIFIED) {
                    StatusChip(
                        label = stringResource(R.string.checklists_labor_unit_unconfirmed),
                        tone = StatusTone.WARNING,
                    )
                } else {
                    StatusChip(
                        label = stringResource(record.workloadUnit.labelRes()),
                        tone = StatusTone.NEUTRAL,
                    )
                }
                if (!record.projectName.isNullOrBlank()) {
                    StatusChip(label = record.projectName, tone = StatusTone.INFO)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MaterialEditorDialog(
    form: MaterialFormState,
    projects: List<ChecklistProjectOption>,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdate: ((MaterialFormState) -> MaterialFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val isEditing = form.editingId != null
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = {
            Text(
                text = stringResource(
                    if (isEditing) R.string.checklists_materials_edit_title else R.string.checklists_materials_add,
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedTextField(
                    value = form.name,
                    onValueChange = { value -> onUpdate { it.copy(name = value, nameError = false) } },
                    label = { Text(text = stringResource(R.string.checklists_field_name)) },
                    isError = form.nameError,
                    supportingText = if (form.nameError) {
                        { Text(text = stringResource(R.string.checklists_error_name_required)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.quantityInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(quantityInput = value, quantityError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_quantity)) },
                        isError = form.quantityError,
                        supportingText = if (form.quantityError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.unit,
                        onValueChange = { value -> onUpdate { it.copy(unit = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_unit)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                }
                OutlinedTextField(
                    value = form.unitPriceInput,
                    onValueChange = { value ->
                        onUpdate { it.copy(unitPriceInput = value, unitPriceError = false) }
                    },
                    label = { Text(text = stringResource(R.string.checklists_field_unit_price_optional)) },
                    isError = form.unitPriceError,
                    supportingText = if (form.unitPriceError) {
                        { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Decimal,
                        imeAction = ImeAction.Next,
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = form.specification,
                    onValueChange = { value -> onUpdate { it.copy(specification = value) } },
                    label = { Text(text = stringResource(R.string.checklists_field_specification)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.brand,
                        onValueChange = { value -> onUpdate { it.copy(brand = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_brand)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.supplier,
                        onValueChange = { value -> onUpdate { it.copy(supplier = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_supplier)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                }
                OutlinedTextField(
                    value = form.arrivalDateInput,
                    onValueChange = { value ->
                        onUpdate { it.copy(arrivalDateInput = value, arrivalDateError = false) }
                    },
                    label = { Text(text = stringResource(R.string.checklists_field_arrival_date)) },
                    placeholder = { Text(text = stringResource(R.string.checklists_date_hint)) },
                    isError = form.arrivalDateError,
                    supportingText = if (form.arrivalDateError) {
                        { Text(text = stringResource(R.string.checklists_error_date_invalid)) }
                    } else null,
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )

                Text(
                    text = stringResource(R.string.checklists_field_purchase_status),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    MaterialPurchaseStatus.entries.forEach { status ->
                        FilterChip(
                            selected = form.purchaseStatus == status,
                            onClick = { onUpdate { it.copy(purchaseStatus = status) } },
                            label = { Text(text = stringResource(status.labelRes())) },
                        )
                    }
                }

                ProjectPickerSection(
                    selectedProjectId = form.projectId,
                    projects = projects,
                    onSelectProject = { pid -> onUpdate { it.copy(projectId = pid) } },
                )

                if (saveError) {
                    Text(
                        text = stringResource(R.string.checklists_save_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
            DialogSaveButton(isSaving = isSaving, onConfirm = onConfirm)
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !isSaving) {
                Text(text = stringResource(R.string.checklists_cancel))
            }
        },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuoteEditorDialog(
    form: QuoteFormState,
    projects: List<ChecklistProjectOption>,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdate: ((QuoteFormState) -> QuoteFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val isEditing = form.editingId != null
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = {
            Text(
                text = stringResource(
                    if (isEditing) R.string.checklists_quotes_edit_title else R.string.checklists_quotes_add,
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedTextField(
                    value = form.name,
                    onValueChange = { value -> onUpdate { it.copy(name = value, nameError = false) } },
                    label = { Text(text = stringResource(R.string.checklists_field_name)) },
                    isError = form.nameError,
                    supportingText = if (form.nameError) {
                        { Text(text = stringResource(R.string.checklists_error_name_required)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.quantityInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(quantityInput = value, quantityError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_quantity)) },
                        isError = form.quantityError,
                        supportingText = if (form.quantityError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.unit,
                        onValueChange = { value -> onUpdate { it.copy(unit = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_unit)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                }
                OutlinedTextField(
                    value = form.unitPriceInput,
                    onValueChange = { value ->
                        onUpdate { it.copy(unitPriceInput = value, unitPriceError = false) }
                    },
                    label = { Text(text = stringResource(R.string.checklists_field_unit_price_required)) },
                    isError = form.unitPriceError,
                    supportingText = if (form.unitPriceError) {
                        { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Decimal,
                        imeAction = ImeAction.Next,
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.taxRateInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(taxRateInput = value, taxRateError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_tax_rate)) },
                        isError = form.taxRateError,
                        supportingText = if (form.taxRateError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.discountRateInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(discountRateInput = value, discountRateError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_discount_rate)) },
                        isError = form.discountRateError,
                        supportingText = if (form.discountRateError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                }
                OutlinedTextField(
                    value = form.versionName,
                    onValueChange = { value -> onUpdate { it.copy(versionName = value) } },
                    label = { Text(text = stringResource(R.string.checklists_field_version_name)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = form.notes,
                    onValueChange = { value -> onUpdate { it.copy(notes = value) } },
                    label = { Text(text = stringResource(R.string.checklists_field_notes)) },
                    minLines = 2,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth(),
                )

                Text(
                    text = stringResource(R.string.checklists_field_quote_status),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    QuoteStatus.entries.forEach { status ->
                        FilterChip(
                            selected = form.status == status,
                            onClick = { onUpdate { it.copy(status = status) } },
                            label = { Text(text = stringResource(status.labelRes())) },
                        )
                    }
                }

                ProjectPickerSection(
                    selectedProjectId = form.projectId,
                    projects = projects,
                    onSelectProject = { pid -> onUpdate { it.copy(projectId = pid) } },
                )

                if (saveError) {
                    Text(
                        text = stringResource(R.string.checklists_save_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
            DialogSaveButton(isSaving = isSaving, onConfirm = onConfirm)
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !isSaving) {
                Text(text = stringResource(R.string.checklists_cancel))
            }
        },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LaborEditorDialog(
    form: LaborFormState,
    projects: List<ChecklistProjectOption>,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdate: ((LaborFormState) -> LaborFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val isEditing = form.editingId != null
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = {
            Text(
                text = stringResource(
                    if (isEditing) R.string.checklists_labor_edit_title else R.string.checklists_labor_add,
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedTextField(
                    value = form.dateInput,
                    onValueChange = { value -> onUpdate { it.copy(dateInput = value, dateError = false) } },
                    label = { Text(text = stringResource(R.string.checklists_field_date)) },
                    placeholder = { Text(text = stringResource(R.string.checklists_date_hint)) },
                    isError = form.dateError,
                    supportingText = if (form.dateError) {
                        { Text(text = stringResource(R.string.checklists_error_date_invalid)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.workersInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(workersInput = value, workersError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_workers)) },
                        isError = form.workersError,
                        supportingText = if (form.workersError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.hoursInput,
                        onValueChange = { value ->
                            onUpdate { it.copy(hoursInput = value, hoursError = false) }
                        },
                        label = { Text(text = stringResource(R.string.checklists_field_hours)) },
                        isError = form.hoursError,
                        supportingText = if (form.hoursError) {
                            { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                        } else null,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Decimal,
                            imeAction = ImeAction.Next,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                }
                OutlinedTextField(
                    value = form.unitRateInput,
                    onValueChange = { value ->
                        onUpdate { it.copy(unitRateInput = value, unitRateError = false) }
                    },
                    label = { Text(text = stringResource(R.string.checklists_field_unit_rate_optional)) },
                    isError = form.unitRateError,
                    supportingText = if (form.unitRateError) {
                        { Text(text = stringResource(R.string.checklists_error_non_negative)) }
                    } else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Decimal,
                        imeAction = ImeAction.Next,
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )

                Text(
                    text = stringResource(R.string.checklists_field_workload_unit),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (form.workloadUnit == LaborWorkloadUnit.LEGACY_UNSPECIFIED) {
                    StatusChip(
                        label = stringResource(R.string.checklists_labor_unit_legacy_hint),
                        tone = StatusTone.WARNING,
                    )
                }
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    listOf(LaborWorkloadUnit.HOUR, LaborWorkloadUnit.WORKDAY).forEach { unit ->
                        FilterChip(
                            selected = form.workloadUnit == unit,
                            onClick = { onUpdate { it.copy(workloadUnit = unit) } },
                            label = { Text(text = stringResource(unit.labelRes())) },
                        )
                    }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = form.workType,
                        onValueChange = { value -> onUpdate { it.copy(workType = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_work_type)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = form.teamName,
                        onValueChange = { value -> onUpdate { it.copy(teamName = value) } },
                        label = { Text(text = stringResource(R.string.checklists_field_team_name)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                        modifier = Modifier.weight(1f),
                    )
                }

                OutlinedTextField(
                    value = form.note,
                    onValueChange = { value -> onUpdate { it.copy(note = value) } },
                    label = { Text(text = stringResource(R.string.checklists_field_notes)) },
                    minLines = 2,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth(),
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(R.string.checklists_field_is_settled),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Switch(
                        checked = form.isSettled,
                        onCheckedChange = { checked -> onUpdate { it.copy(isSettled = checked) } },
                    )
                }

                ProjectPickerSection(
                    selectedProjectId = form.projectId,
                    projects = projects,
                    onSelectProject = { pid -> onUpdate { it.copy(projectId = pid) } },
                )

                if (saveError) {
                    Text(
                        text = stringResource(R.string.checklists_save_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
            DialogSaveButton(isSaving = isSaving, onConfirm = onConfirm)
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !isSaving) {
                Text(text = stringResource(R.string.checklists_cancel))
            }
        },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ProjectPickerSection(
    selectedProjectId: String?,
    projects: List<ChecklistProjectOption>,
    onSelectProject: (String?) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
        Text(
            text = stringResource(R.string.checklists_field_project),
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            FilterChip(
                selected = selectedProjectId == null,
                onClick = { onSelectProject(null) },
                label = { Text(text = stringResource(R.string.checklists_project_none)) },
            )
            projects.forEach { project ->
                FilterChip(
                    selected = selectedProjectId == project.id,
                    onClick = { onSelectProject(project.id) },
                    label = {
                        Text(
                            text = project.name,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                )
            }
        }
    }
}

@Composable
private fun DialogSaveButton(
    isSaving: Boolean,
    onConfirm: () -> Unit,
) {
    Button(
        onClick = onConfirm,
        enabled = !isSaving,
    ) {
        if (isSaving) {
            CircularProgressIndicator(
                modifier = Modifier.size(18.dp),
                strokeWidth = 2.dp,
            )
        } else {
            Text(text = stringResource(R.string.checklists_save))
        }
    }
}

@StringRes
private fun ChecklistTab.labelRes(): Int = when (this) {
    ChecklistTab.MATERIALS -> R.string.checklists_tab_materials
    ChecklistTab.QUOTES -> R.string.checklists_tab_quotes
    ChecklistTab.LABOR -> R.string.checklists_tab_labor
}

@StringRes
private fun MaterialPurchaseStatus.labelRes(): Int = when (this) {
    MaterialPurchaseStatus.NOT_PURCHASED -> R.string.checklists_material_status_not_purchased
    MaterialPurchaseStatus.PURCHASED -> R.string.checklists_material_status_purchased
    MaterialPurchaseStatus.ARRIVED -> R.string.checklists_material_status_arrived
    MaterialPurchaseStatus.USED -> R.string.checklists_material_status_used
}

private fun MaterialPurchaseStatus.tone(): StatusTone = when (this) {
    MaterialPurchaseStatus.NOT_PURCHASED -> StatusTone.NEUTRAL
    MaterialPurchaseStatus.PURCHASED -> StatusTone.INFO
    MaterialPurchaseStatus.ARRIVED -> StatusTone.WARNING
    MaterialPurchaseStatus.USED -> StatusTone.SUCCESS
}

@StringRes
private fun QuoteStatus.labelRes(): Int = when (this) {
    QuoteStatus.DRAFT -> R.string.checklists_quote_status_draft
    QuoteStatus.SENT -> R.string.checklists_quote_status_sent
    QuoteStatus.CONFIRMED -> R.string.checklists_quote_status_confirmed
}

private fun QuoteStatus.tone(): StatusTone = when (this) {
    QuoteStatus.DRAFT -> StatusTone.NEUTRAL
    QuoteStatus.SENT -> StatusTone.INFO
    QuoteStatus.CONFIRMED -> StatusTone.SUCCESS
}

@StringRes
private fun LaborWorkloadUnit.labelRes(): Int = when (this) {
    LaborWorkloadUnit.LEGACY_UNSPECIFIED -> R.string.checklists_labor_unit_unconfirmed
    LaborWorkloadUnit.HOUR -> R.string.checklists_labor_unit_hour
    LaborWorkloadUnit.WORKDAY -> R.string.checklists_labor_unit_workday
}
