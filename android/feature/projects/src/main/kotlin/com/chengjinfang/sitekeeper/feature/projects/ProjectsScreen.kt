package com.chengjinfang.sitekeeper.feature.projects

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Apartment
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.labelRes
import com.chengjinfang.sitekeeper.core.ui.components.statusTone

@Composable
fun ProjectsRoute(
    viewModel: ProjectsViewModel,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    openCreateOnStart: Boolean = false,
    onProjectClick: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()

    LaunchedEffect(openCreateOnStart) {
        if (openCreateOnStart) {
            viewModel.openCreateDialog()
        }
    }

    ProjectsScreen(
        uiState = uiState,
        contentPadding = contentPadding,
        onProjectClick = onProjectClick,
        onSearchQueryChange = viewModel::onSearchQueryChange,
        onStatusFilterChange = viewModel::onStatusFilterChange,
        onOpenCreateDialog = viewModel::openCreateDialog,
        onDismissCreateDialog = viewModel::dismissCreateDialog,
        onUpdateFormName = viewModel::updateFormName,
        onUpdateFormLocation = viewModel::updateFormLocation,
        onUpdateFormCustomer = viewModel::updateFormCustomer,
        onUpdateFormContractAmount = viewModel::updateFormContractAmount,
        onUpdateFormStatus = viewModel::updateFormStatus,
        onCreateProject = viewModel::createProject,
        onRequestDelete = viewModel::requestDeleteProject,
        onDismissDelete = viewModel::dismissDeleteDialog,
        onConfirmDelete = viewModel::confirmDeleteProject,
        modifier = modifier,
    )
}

@Composable
fun ProjectsScreen(
    uiState: ProjectsUiState,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onProjectClick: (String) -> Unit = {},
    onSearchQueryChange: (String) -> Unit,
    onStatusFilterChange: (ProjectStatus?) -> Unit,
    onOpenCreateDialog: () -> Unit,
    onDismissCreateDialog: () -> Unit,
    onUpdateFormName: (String) -> Unit,
    onUpdateFormLocation: (String) -> Unit,
    onUpdateFormCustomer: (String) -> Unit,
    onUpdateFormContractAmount: (String) -> Unit,
    onUpdateFormStatus: (ProjectStatus) -> Unit,
    onCreateProject: () -> Unit,
    onRequestDelete: (ProjectListItem) -> Unit,
    onDismissDelete: () -> Unit,
    onConfirmDelete: () -> Unit,
    modifier: Modifier = Modifier,
) {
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
                SectionHeader(
                    title = stringResource(R.string.projects_title),
                    subtitle = stringResource(R.string.projects_count_subtitle, uiState.totalCount),
                    actionLabel = stringResource(R.string.projects_new_action),
                    onActionClick = onOpenCreateDialog,
                )
            }

            item {
                OutlinedTextField(
                    value = uiState.searchQuery,
                    onValueChange = onSearchQueryChange,
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    placeholder = { Text(text = stringResource(R.string.projects_search_hint)) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.Outlined.Search,
                            contentDescription = null,
                        )
                    },
                    trailingIcon = {
                        if (uiState.searchQuery.isNotEmpty()) {
                            IconButton(onClick = { onSearchQueryChange("") }) {
                                Icon(
                                    imageVector = Icons.Outlined.Close,
                                    contentDescription = stringResource(R.string.projects_clear_search),
                                )
                            }
                        }
                    },
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                )
            }

            item {
                LazyRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    item {
                        FilterChip(
                            selected = uiState.selectedStatus == null,
                            onClick = { onStatusFilterChange(null) },
                            label = { Text(text = stringResource(R.string.projects_filter_all)) },
                        )
                    }
                    items(ProjectsViewModel.supportedStatuses, key = { it.name }) { status ->
                        FilterChip(
                            selected = uiState.selectedStatus == status,
                            onClick = {
                                val next = if (uiState.selectedStatus == status) null else status
                                onStatusFilterChange(next)
                            },
                            label = { Text(text = stringResource(status.labelRes())) },
                        )
                    }
                }
            }

            if (uiState.projects.isEmpty()) {
                item {
                    val hasFilter = uiState.searchQuery.isNotBlank() || uiState.selectedStatus != null
                    EmptyStateCard(
                        icon = Icons.Outlined.Apartment,
                        title = stringResource(
                            if (hasFilter) R.string.projects_empty_filtered_title else R.string.projects_empty_title,
                        ),
                        message = stringResource(
                            if (hasFilter) R.string.projects_empty_filtered_message else R.string.projects_empty_message,
                        ),
                        actionLabel = stringResource(
                            if (hasFilter) R.string.projects_reset_filters else R.string.projects_new_action,
                        ),
                        onActionClick = {
                            if (hasFilter) {
                                onSearchQueryChange("")
                                onStatusFilterChange(null)
                            } else {
                                onOpenCreateDialog()
                            }
                        },
                    )
                }
            } else {
                items(uiState.projects, key = { it.id }) { project ->
                    ProjectCard(
                        project = project,
                        onClick = { onProjectClick(project.id) },
                        onDeleteClick = { onRequestDelete(project) },
                    )
                }
            }
        }

        FloatingActionButton(
            onClick = onOpenCreateDialog,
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
                contentDescription = stringResource(R.string.projects_new_action),
            )
        }
    }

    if (uiState.isCreateDialogOpen) {
        NewProjectDialog(
            formState = uiState.formState,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onDismiss = onDismissCreateDialog,
            onNameChange = onUpdateFormName,
            onLocationChange = onUpdateFormLocation,
            onCustomerChange = onUpdateFormCustomer,
            onContractAmountChange = onUpdateFormContractAmount,
            onStatusChange = onUpdateFormStatus,
            onConfirm = onCreateProject,
        )
    }

    val pendingDelete = uiState.pendingDeleteProject
    if (pendingDelete != null) {
        AlertDialog(
            onDismissRequest = onDismissDelete,
            title = { Text(text = stringResource(R.string.projects_delete_title)) },
            text = { Text(text = stringResource(R.string.projects_delete_message, pendingDelete.name)) },
            confirmButton = {
                TextButton(onClick = onConfirmDelete) {
                    Text(
                        text = stringResource(R.string.projects_delete_confirm),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissDelete) {
                    Text(text = stringResource(R.string.projects_cancel))
                }
            },
        )
    }
}

@Composable
private fun ProjectCard(
    project: ProjectListItem,
    onClick: () -> Unit,
    onDeleteClick: () -> Unit,
) {
    ElevatedCard(
        onClick = onClick,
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
                    text = project.name,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Spacer(modifier = Modifier.width(8.dp))
                StatusChip(
                    label = stringResource(project.status.labelRes()),
                    tone = project.status.statusTone(),
                )
            }

            if (project.location.isNotBlank() || project.customerName.isNotBlank()) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (project.location.isNotBlank()) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                imageVector = Icons.Outlined.LocationOn,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = project.location,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    if (project.customerName.isNotBlank()) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                imageVector = Icons.Outlined.Person,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = project.customerName,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    val contractDisplay = project.contractAmountText.ifBlank { "—" }
                    val paidDisplay = project.paidAmountText.ifBlank { "0" }
                    Text(
                        text = stringResource(R.string.projects_contract_paid_summary, contractDisplay, paidDisplay),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        fontWeight = FontWeight.Medium,
                    )
                    if (project.startDateText.isNotBlank()) {
                        Spacer(modifier = Modifier.height(2.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                imageVector = Icons.Outlined.CalendarToday,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(12.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(
                                text = project.startDateText,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }

                IconButton(onClick = onDeleteClick) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.projects_delete_action),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun NewProjectDialog(
    formState: NewProjectFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onDismiss: () -> Unit,
    onNameChange: (String) -> Unit,
    onLocationChange: (String) -> Unit,
    onCustomerChange: (String) -> Unit,
    onContractAmountChange: (String) -> Unit,
    onStatusChange: (ProjectStatus) -> Unit,
    onConfirm: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = { Text(text = stringResource(R.string.projects_dialog_title)) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                OutlinedTextField(
                    value = formState.name,
                    onValueChange = onNameChange,
                    label = { Text(text = stringResource(R.string.projects_field_name)) },
                    placeholder = { Text(text = stringResource(R.string.projects_field_name_hint)) },
                    isError = formState.nameError,
                    supportingText = if (formState.nameError) {
                        { Text(text = stringResource(R.string.projects_field_name_required)) }
                    } else {
                        null
                    },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )

                OutlinedTextField(
                    value = formState.location,
                    onValueChange = onLocationChange,
                    label = { Text(text = stringResource(R.string.projects_field_location)) },
                    placeholder = { Text(text = stringResource(R.string.projects_field_location_hint)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )

                OutlinedTextField(
                    value = formState.customerName,
                    onValueChange = onCustomerChange,
                    label = { Text(text = stringResource(R.string.projects_field_customer)) },
                    placeholder = { Text(text = stringResource(R.string.projects_field_customer_hint)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )

                OutlinedTextField(
                    value = formState.contractAmountInput,
                    onValueChange = onContractAmountChange,
                    label = { Text(text = stringResource(R.string.projects_field_contract_amount)) },
                    placeholder = { Text(text = stringResource(R.string.projects_field_contract_amount_hint)) },
                    isError = formState.contractAmountError,
                    supportingText = if (formState.contractAmountError) {
                        { Text(text = stringResource(R.string.projects_field_contract_invalid)) }
                    } else {
                        null
                    },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Decimal,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(onDone = { onConfirm() }),
                    modifier = Modifier.fillMaxWidth(),
                )

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = stringResource(R.string.projects_field_status),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        ProjectsViewModel.supportedStatuses.forEach { status ->
                            FilterChip(
                                selected = formState.status == status,
                                onClick = { onStatusChange(status) },
                                label = { Text(text = stringResource(status.labelRes())) },
                            )
                        }
                    }
                }

                if (saveError) {
                    Text(
                        text = stringResource(R.string.projects_save_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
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
                    Text(text = stringResource(R.string.projects_save))
                }
            }
        },
        dismissButton = {
            TextButton(
                onClick = onDismiss,
                enabled = !isSaving,
            ) {
                Text(text = stringResource(R.string.projects_cancel))
            }
        },
    )
}
