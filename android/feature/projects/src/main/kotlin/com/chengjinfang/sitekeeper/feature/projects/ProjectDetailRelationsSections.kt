package com.chengjinfang.sitekeeper.feature.projects

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.Business
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.Contacts
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Phone
import androidx.compose.material.icons.outlined.RequestQuote
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.model.ProjectContact
import com.chengjinfang.sitekeeper.core.model.ProjectContactRole
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialDirection
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialReminderStatus
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.nonNegativeBigDecimalOrNull
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras

// region Project Contacts

@Composable
internal fun ProjectContactsSectionContent(
    contacts: List<ProjectContact>,
    hasLinkableContacts: Boolean,
    contentPadding: PaddingValues,
    onAddContact: () -> Unit,
    onLinkExistingClick: () -> Unit,
    onEditContact: (ProjectContact) -> Unit,
    onDeleteContact: (ProjectContact) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 88.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (hasLinkableContacts) {
            item {
                OutlinedButton(
                    onClick = onLinkExistingClick,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Link,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(text = stringResource(R.string.projects_detail_contacts_link_existing))
                }
            }
        }

        if (contacts.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.Contacts,
                    title = stringResource(R.string.projects_detail_contacts_empty_title),
                    message = stringResource(R.string.projects_detail_contacts_empty_message),
                    actionLabel = stringResource(R.string.projects_detail_contacts_add),
                    onActionClick = onAddContact,
                )
            }
        } else {
            items(contacts, key = { it.id }) { contact ->
                ProjectContactCard(
                    contact = contact,
                    onEdit = { onEditContact(contact) },
                    onDelete = { onDeleteContact(contact) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ProjectContactCard(
    contact: ProjectContact,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    ElevatedCard(
        onClick = onEdit,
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
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Person,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(20.dp),
                    )
                    Text(
                        text = contact.name.ifBlank { "—" },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                StatusChip(
                    label = stringResource(contact.role.labelRes()),
                    tone = StatusTone.INFO,
                )
            }

            if (contact.allProjectIDs.size > 1) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    StatusChip(
                        label = stringResource(
                            R.string.projects_detail_contact_linked_projects_badge,
                            contact.allProjectIDs.size,
                        ),
                        tone = StatusTone.NEUTRAL,
                    )
                }
            }

            if (contact.company.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Business,
                    label = stringResource(R.string.projects_detail_contact_company),
                    value = contact.company,
                )
            }
            if (contact.phone.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Phone,
                    label = stringResource(R.string.projects_detail_contact_phone),
                    value = contact.phone,
                )
            }
            if (contact.note.isNotBlank()) {
                Text(
                    text = contact.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
            ) {
                IconButton(onClick = onEdit) {
                    Icon(
                        imageVector = Icons.Outlined.Edit,
                        contentDescription = stringResource(R.string.projects_detail_edit),
                    )
                }
                IconButton(onClick = onDelete) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.projects_detail_delete),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProjectContactFormDialog(
    form: ProjectContactFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdateForm: ((ProjectContactFormState) -> ProjectContactFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) {
                R.string.projects_detail_contacts_add
            } else {
                R.string.projects_detail_contacts_edit
            },
        ),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        OutlinedTextField(
            value = form.name,
            onValueChange = { value -> onUpdateForm { it.copy(name = value, nameError = false) } },
            label = { Text(text = stringResource(R.string.projects_detail_contact_name)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_contact_name_hint)) },
            isError = form.nameError,
            supportingText = if (form.nameError) {
                { Text(text = stringResource(R.string.projects_detail_contact_name_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_contact_role),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectContactRole.entries.forEach { role ->
                    FilterChip(
                        selected = form.role == role,
                        onClick = { onUpdateForm { it.copy(role = role) } },
                        label = { Text(text = stringResource(role.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.company,
            onValueChange = { value -> onUpdateForm { it.copy(company = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_contact_company)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.phone,
            onValueChange = { value -> onUpdateForm { it.copy(phone = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_contact_phone)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Phone,
                imeAction = ImeAction.Next,
            ),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_contact_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
internal fun LinkExistingContactDialog(
    linkableContacts: List<ProjectContact>,
    isSaving: Boolean,
    onSelectContact: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = { Text(text = stringResource(R.string.projects_detail_contact_link_dialog_title)) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (linkableContacts.isEmpty()) {
                    Text(
                        text = stringResource(R.string.projects_detail_contact_link_empty),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                } else {
                    linkableContacts.forEach { contact ->
                        OutlinedCard(
                            onClick = { if (!isSaving) onSelectContact(contact.id) },
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(12.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(12.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = contact.name.ifBlank { "—" },
                                        style = MaterialTheme.typography.titleSmall,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                    val meta = listOf(contact.company, contact.phone)
                                        .filter { it.isNotBlank() }
                                        .joinToString(" · ")
                                    if (meta.isNotBlank()) {
                                        Text(
                                            text = meta,
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                                Spacer(modifier = Modifier.width(8.dp))
                                StatusChip(
                                    label = stringResource(contact.role.labelRes()),
                                    tone = StatusTone.INFO,
                                )
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = onDismiss,
                enabled = !isSaving,
            ) {
                Text(text = stringResource(R.string.projects_detail_close))
            }
        },
    )
}

// endregion

// region Financials

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FinancialsSectionContent(
    financialMetrics: ProjectFinancialMetricsSnapshot,
    allRecords: List<ProjectFinancialRecord>,
    filteredRecords: List<ProjectFinancialRecord>,
    selectedFilter: ProjectFinancialFilter,
    contentPadding: PaddingValues,
    onFilterChange: (ProjectFinancialFilter) -> Unit,
    onAddRecord: () -> Unit,
    onEditRecord: (ProjectFinancialRecord) -> Unit,
    onDeleteRecord: (ProjectFinancialRecord) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 88.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            FinancialSummaryBannerCard(
                metrics = financialMetrics,
                title = stringResource(R.string.projects_detail_overview_finance_title),
                subtitle = stringResource(R.string.projects_detail_finance_active_kpi_hint),
                showContractComparison = false,
            )
        }

        item {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                FilterChip(
                    selected = selectedFilter == ProjectFinancialFilter.ALL,
                    onClick = { onFilterChange(ProjectFinancialFilter.ALL) },
                    label = { Text(text = stringResource(R.string.projects_detail_finance_filter_all)) },
                )
                FilterChip(
                    selected = selectedFilter == ProjectFinancialFilter.ACTIVE,
                    onClick = { onFilterChange(ProjectFinancialFilter.ACTIVE) },
                    label = { Text(text = stringResource(ProjectFinancialStatus.ACTIVE.labelRes())) },
                )
                FilterChip(
                    selected = selectedFilter == ProjectFinancialFilter.DRAFT,
                    onClick = { onFilterChange(ProjectFinancialFilter.DRAFT) },
                    label = { Text(text = stringResource(ProjectFinancialStatus.DRAFT.labelRes())) },
                )
                FilterChip(
                    selected = selectedFilter == ProjectFinancialFilter.ARCHIVED,
                    onClick = { onFilterChange(ProjectFinancialFilter.ARCHIVED) },
                    label = { Text(text = stringResource(ProjectFinancialStatus.ARCHIVED.labelRes())) },
                )
            }
        }

        if (filteredRecords.isEmpty()) {
            item {
                val hasFilter = selectedFilter != ProjectFinancialFilter.ALL && allRecords.isNotEmpty()
                EmptyStateCard(
                    icon = Icons.Outlined.RequestQuote,
                    title = stringResource(
                        if (hasFilter) {
                            R.string.projects_detail_finance_empty_filtered_title
                        } else {
                            R.string.projects_detail_finance_empty_title
                        },
                    ),
                    message = stringResource(
                        if (hasFilter) {
                            R.string.projects_detail_finance_empty_filtered_message
                        } else {
                            R.string.projects_detail_finance_empty_message
                        },
                    ),
                    actionLabel = stringResource(
                        if (hasFilter) R.string.projects_reset_filters else R.string.projects_detail_finance_add,
                    ),
                    onActionClick = {
                        if (hasFilter) onFilterChange(ProjectFinancialFilter.ALL) else onAddRecord()
                    },
                )
            }
        } else {
            items(filteredRecords, key = { it.id }) { record ->
                FinancialRecordCard(
                    record = record,
                    onEdit = { onEditRecord(record) },
                    onDelete = { onDeleteRecord(record) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FinancialRecordCard(
    record: ProjectFinancialRecord,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    val amountDisplay = record.amount.nonNegativeBigDecimalOrNull()?.toCleanPlainString()
        ?: record.amount.rawText.ifBlank { "—" }

    ElevatedCard(
        onClick = onEdit,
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
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    StatusChip(
                        label = stringResource(record.direction.labelRes()),
                        tone = record.direction.statusTone(),
                    )
                    Text(
                        text = stringResource(record.category.labelRes()),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = amountDisplay,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = if (record.direction == ProjectFinancialDirection.INCOME) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.onSurface
                    },
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusChip(
                    label = stringResource(record.status.labelRes()),
                    tone = record.status.statusTone(),
                )
                if (record.reminderStatus != ProjectFinancialReminderStatus.NONE) {
                    StatusChip(
                        label = stringResource(record.reminderStatus.labelRes()),
                        tone = StatusTone.INFO,
                    )
                }
                if (record.linkedDocumentIds.isNotEmpty()) {
                    StatusChip(
                        label = stringResource(
                            R.string.projects_detail_finance_linked_docs_chip,
                            record.linkedDocumentIds.size,
                        ),
                        tone = StatusTone.INFO,
                    )
                } else if (record.category.requiresAttachment) {
                    StatusChip(
                        label = stringResource(R.string.projects_detail_finance_attachment_needed_chip),
                        tone = StatusTone.WARNING,
                    )
                }
            }

            if (!record.date.isEmpty) {
                DetailInfoRow(
                    icon = Icons.Outlined.CalendarToday,
                    label = stringResource(R.string.projects_detail_finance_date),
                    value = record.date.rawText,
                )
            }
            if (record.counterparty.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Person,
                    label = stringResource(R.string.projects_detail_finance_counterparty),
                    value = record.counterparty,
                )
            }
            if (record.invoiceNumber.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Description,
                    label = stringResource(R.string.projects_detail_finance_invoice_number),
                    value = record.invoiceNumber,
                )
            }
            if (!record.dueDate.isEmpty) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_finance_due_date),
                    value = record.dueDate.rawText,
                )
            }
            if (record.note.isNotBlank()) {
                Text(
                    text = record.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
            ) {
                IconButton(onClick = onEdit) {
                    Icon(
                        imageVector = Icons.Outlined.Edit,
                        contentDescription = stringResource(R.string.projects_detail_edit),
                    )
                }
                IconButton(onClick = onDelete) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.projects_detail_delete),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun FinancialRecordFormDialog(
    form: FinancialRecordFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onSetDirection: (ProjectFinancialDirection) -> Unit,
    onUpdateForm: ((FinancialRecordFormState) -> FinancialRecordFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val semantic = SitekeeperThemeExtras.semanticColors
    val directions = listOf(
        ProjectFinancialDirection.EXPENSE,
        ProjectFinancialDirection.INCOME,
    )

    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) {
                R.string.projects_detail_finance_add
            } else {
                R.string.projects_detail_finance_edit
            },
        ),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_finance_direction),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                directions.forEachIndexed { index, direction ->
                    SegmentedButton(
                        selected = form.direction == direction,
                        onClick = { onSetDirection(direction) },
                        shape = SegmentedButtonDefaults.itemShape(
                            index = index,
                            count = directions.size,
                        ),
                        label = {
                            Text(
                                text = stringResource(direction.labelRes()),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        },
                    )
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_finance_category),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                form.direction.allowedCategories.forEach { category ->
                    FilterChip(
                        selected = form.category == category,
                        onClick = { onUpdateForm { it.copy(category = category) } },
                        label = { Text(text = stringResource(category.labelRes())) },
                    )
                }
            }
        }

        if (form.category.requiresAttachment) {
            Surface(
                shape = RoundedCornerShape(12.dp),
                color = semantic.warningContainer,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Row(
                    modifier = Modifier.padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.AttachFile,
                        contentDescription = null,
                        tint = semantic.onWarningContainer,
                        modifier = Modifier.size(18.dp),
                    )
                    Text(
                        text = stringResource(R.string.projects_detail_finance_attachment_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = semantic.onWarningContainer,
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.amountInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(amountInput = value, amountError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_finance_amount)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_finance_amount_hint)) },
            isError = form.amountError,
            supportingText = if (form.amountError) {
                { Text(text = stringResource(R.string.projects_detail_finance_amount_invalid)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Decimal,
                imeAction = ImeAction.Next,
            ),
            modifier = Modifier.fillMaxWidth(),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_finance_status),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectFinancialStatus.entries.forEach { status ->
                    FilterChip(
                        selected = form.status == status,
                        onClick = { onUpdateForm { it.copy(status = status) } },
                        label = { Text(text = stringResource(status.labelRes())) },
                    )
                }
            }
        }

        DateInputField(
            value = form.dateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(dateInput = value, dateError = false) }
            },
            label = stringResource(R.string.projects_detail_finance_date),
            isError = form.dateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        OutlinedTextField(
            value = form.counterparty,
            onValueChange = { value -> onUpdateForm { it.copy(counterparty = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_finance_counterparty)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.invoiceNumber,
            onValueChange = { value -> onUpdateForm { it.copy(invoiceNumber = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_finance_invoice_number)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        DateInputField(
            value = form.dueDateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(dueDateInput = value, dueDateError = false) }
            },
            label = stringResource(R.string.projects_detail_finance_due_date),
            isError = form.dueDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_finance_reminder_status),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectFinancialReminderStatus.entries.forEach { reminder ->
                    FilterChip(
                        selected = form.reminderStatus == reminder,
                        onClick = { onUpdateForm { it.copy(reminderStatus = reminder) } },
                        label = { Text(text = stringResource(reminder.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_finance_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

// endregion
