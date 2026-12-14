package com.chengjinfang.sitekeeper.feature.projects

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras
import java.time.Instant
import java.time.ZoneOffset

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DateInputField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    isError: Boolean,
    errorText: String,
    modifier: Modifier = Modifier,
    imeAction: ImeAction = ImeAction.Next,
) {
    var showPicker by remember { mutableStateOf(false) }

    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(text = label) },
        placeholder = { Text(text = stringResource(R.string.projects_detail_date_hint)) },
        isError = isError,
        supportingText = if (isError) {
            { Text(text = errorText) }
        } else {
            null
        },
        trailingIcon = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(
                    onClick = { onValueChange(BusinessDateText.today().rawText) },
                ) {
                    Text(
                        text = stringResource(R.string.projects_detail_date_today),
                        style = MaterialTheme.typography.labelSmall,
                    )
                }
                IconButton(onClick = { showPicker = true }) {
                    Icon(
                        imageVector = Icons.Outlined.CalendarToday,
                        contentDescription = stringResource(R.string.projects_detail_pick_date),
                    )
                }
            }
        },
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = imeAction),
        modifier = modifier.fillMaxWidth(),
    )

    if (showPicker) {
        val initialMillis = remember(value) {
            BusinessDateText(value.trim())
                .toLocalDateOrNull()
                ?.atStartOfDay(ZoneOffset.UTC)
                ?.toInstant()
                ?.toEpochMilli()
        }
        val pickerState = rememberDatePickerState(initialSelectedDateMillis = initialMillis)
        DatePickerDialog(
            onDismissRequest = { showPicker = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        pickerState.selectedDateMillis?.let { millis ->
                            val date = Instant.ofEpochMilli(millis)
                                .atZone(ZoneOffset.UTC)
                                .toLocalDate()
                            onValueChange(BusinessDateText.fromLocalDate(date).rawText)
                        }
                        showPicker = false
                    },
                ) {
                    Text(text = stringResource(R.string.projects_save))
                }
            },
            dismissButton = {
                TextButton(onClick = { showPicker = false }) {
                    Text(text = stringResource(R.string.projects_cancel))
                }
            },
        ) {
            DatePicker(state = pickerState)
        }
    }
}

@Composable
internal fun FormDialogShell(
    title: String,
    isSaving: Boolean,
    saveError: Boolean,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
    confirmLabel: String = stringResource(R.string.projects_save),
    content: @Composable ColumnScope.() -> Unit,
) {
    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = { Text(text = title) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                content()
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
                    Text(text = confirmLabel)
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

@Composable
internal fun DetailInfoRow(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.weight(1f),
        ) {
            if (icon != null) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(16.dp),
                )
                Spacer(modifier = Modifier.width(6.dp))
            }
            Text(
                text = label,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(modifier = Modifier.width(12.dp))
        Text(
            text = value.ifBlank { "—" },
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun FinancialSummaryBannerCard(
    metrics: ProjectFinancialMetricsSnapshot,
    title: String,
    subtitle: String? = null,
    showContractComparison: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val semantic = SitekeeperThemeExtras.semanticColors
    ElevatedCard(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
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
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    if (!subtitle.isNullOrBlank()) {
                        Text(
                            text = subtitle,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                if (metrics.invalidActiveCount > 0) {
                    Surface(
                        shape = RoundedCornerShape(999.dp),
                        color = semantic.warningContainer,
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.WarningAmber,
                                contentDescription = null,
                                tint = semantic.onWarningContainer,
                                modifier = Modifier.size(14.dp),
                            )
                            Text(
                                text = stringResource(
                                    R.string.projects_detail_overview_invalid_records_badge,
                                    metrics.invalidActiveCount,
                                ),
                                style = MaterialTheme.typography.labelSmall,
                                color = semantic.onWarningContainer,
                            )
                        }
                    }
                }
            }

            if (showContractComparison) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    FinancialMetricBox(
                        label = stringResource(R.string.projects_detail_overview_contract),
                        value = metrics.contractText,
                        modifier = Modifier.weight(1f),
                    )
                    FinancialMetricBox(
                        label = stringResource(R.string.projects_detail_overview_effective_paid),
                        value = metrics.effectivePaidText,
                        modifier = Modifier.weight(1f),
                    )
                    FinancialMetricBox(
                        label = stringResource(R.string.projects_detail_overview_unpaid),
                        value = metrics.unpaidText,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FinancialMetricBox(
                    label = stringResource(R.string.projects_detail_overview_income),
                    value = metrics.incomeText,
                    modifier = Modifier.weight(1f),
                )
                FinancialMetricBox(
                    label = stringResource(R.string.projects_detail_overview_expense),
                    value = metrics.expenseText,
                    modifier = Modifier.weight(1f),
                )
                FinancialMetricBox(
                    label = stringResource(R.string.projects_detail_overview_net_balance),
                    value = metrics.balanceText,
                    modifier = Modifier.weight(1f),
                )
            }

            if (!showContractComparison) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_overview_collection),
                    value = metrics.collectionText,
                )
            }
        }
    }
}

@Composable
private fun FinancialMetricBox(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .background(
                color = MaterialTheme.colorScheme.surfaceContainerLow,
                shape = RoundedCornerShape(12.dp),
            )
            .padding(horizontal = 10.dp, vertical = 8.dp),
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
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun ProjectDetailDeleteDialog(
    target: ProjectDetailDeleteTarget,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val (title, message, confirmText) = when (target) {
        is ProjectDetailDeleteTarget.ProjectItem -> Triple(
            stringResource(R.string.projects_delete_title),
            stringResource(R.string.projects_delete_message, target.name),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.DailyLogItem -> Triple(
            stringResource(R.string.projects_detail_log_delete_title),
            stringResource(R.string.projects_detail_log_delete_message, target.dateText),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.SiteTodoItem -> Triple(
            stringResource(R.string.projects_detail_todo_delete_title),
            stringResource(R.string.projects_detail_todo_delete_message, target.title),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.ProgressTaskItem -> Triple(
            stringResource(R.string.projects_detail_progress_delete_title),
            stringResource(R.string.projects_detail_progress_delete_message, target.title),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.ContactItem -> {
            val isUnlink = target.linkedProjectCount > 1
            Triple(
                stringResource(R.string.projects_detail_contact_remove_title),
                if (isUnlink) {
                    stringResource(R.string.projects_detail_contact_remove_unlink_message, target.name)
                } else {
                    stringResource(R.string.projects_detail_contact_remove_delete_message, target.name)
                },
                if (isUnlink) {
                    stringResource(R.string.projects_detail_contact_remove_confirm)
                } else {
                    stringResource(R.string.projects_delete_confirm)
                },
            )
        }
        is ProjectDetailDeleteTarget.FinancialRecordItem -> Triple(
            stringResource(R.string.projects_detail_finance_delete_title),
            stringResource(R.string.projects_detail_finance_delete_message, target.label, target.amountText),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.DrawingItem -> Triple(
            stringResource(R.string.projects_detail_drawing_delete_title),
            stringResource(R.string.projects_detail_drawing_delete_message, target.name),
            stringResource(R.string.projects_delete_confirm),
        )
        is ProjectDetailDeleteTarget.DocumentItem -> Triple(
            stringResource(R.string.projects_detail_document_delete_title),
            stringResource(R.string.projects_detail_document_delete_message, target.title),
            stringResource(R.string.projects_delete_confirm),
        )
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(text = title) },
        text = { Text(text = message) },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(
                    text = confirmText,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(text = stringResource(R.string.projects_cancel))
            }
        },
    )
}

@Composable
internal fun AttachmentErrorBanner(
    error: AttachmentError,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val message = when (error) {
        AttachmentError.EmptyFile -> stringResource(R.string.projects_attachment_error_empty)
        is AttachmentError.FileTooLarge ->
            stringResource(R.string.projects_attachment_error_too_large, error.maxMb)
        AttachmentError.UnreadableSource ->
            stringResource(R.string.projects_attachment_error_unreadable)
        is AttachmentError.ImportFailed -> if (error.detail.isNullOrBlank()) {
            stringResource(R.string.projects_attachment_error_generic)
        } else {
            stringResource(R.string.projects_attachment_error_generic_detail, error.detail)
        }
        is AttachmentError.ExternalOpenFailed ->
            stringResource(R.string.projects_attachment_error_open_failed, error.reason)
    }

    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.errorContainer,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                imageVector = Icons.Outlined.ErrorOutline,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onErrorContainer,
                modifier = Modifier.size(18.dp),
            )
            Text(
                text = message,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onErrorContainer,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = onDismiss) {
                Icon(
                    imageVector = Icons.Outlined.Close,
                    contentDescription = stringResource(R.string.projects_attachment_dismiss_error),
                    tint = MaterialTheme.colorScheme.onErrorContainer,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}
