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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountBalanceWallet
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Engineering
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Phone
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.model.PaymentStatus
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.components.labelRes
import com.chengjinfang.sitekeeper.core.ui.components.statusTone

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun OverviewSectionContent(
    project: Project,
    financialMetrics: ProjectFinancialMetricsSnapshot,
    isSaving: Boolean,
    contentPadding: PaddingValues,
    onQuickStatusChange: (ProjectStatus) -> Unit,
    onEditProject: () -> Unit,
    onRequestDeleteProject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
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
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = stringResource(R.string.projects_detail_overview_status_title),
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Text(
                                text = stringResource(R.string.projects_detail_overview_quick_status_hint),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        StatusChip(
                            label = stringResource(project.status.labelRes()),
                            tone = project.status.statusTone(),
                        )
                    }
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        ProjectsViewModel.supportedStatuses.forEach { status ->
                            FilterChip(
                                selected = project.status == status,
                                enabled = !isSaving,
                                onClick = {
                                    if (project.status != status) {
                                        onQuickStatusChange(status)
                                    }
                                },
                                label = { Text(text = stringResource(status.labelRes())) },
                            )
                        }
                    }
                }
            }
        }

        item {
            FinancialSummaryBannerCard(
                metrics = financialMetrics,
                title = stringResource(R.string.projects_detail_overview_finance_title),
                showContractComparison = true,
            )
        }

        item {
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
                    SectionHeader(
                        title = stringResource(R.string.projects_detail_overview_info_title),
                        actionLabel = stringResource(R.string.projects_detail_overview_edit_action),
                        onActionClick = onEditProject,
                    )
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                    DetailInfoRow(
                        icon = Icons.Outlined.LocationOn,
                        label = stringResource(R.string.projects_field_location),
                        value = project.location,
                    )
                    DetailInfoRow(
                        icon = Icons.Outlined.Person,
                        label = stringResource(R.string.projects_field_customer),
                        value = project.customerName,
                    )
                    DetailInfoRow(
                        icon = Icons.Outlined.Phone,
                        label = stringResource(R.string.projects_detail_field_customer_phone),
                        value = project.customerPhone,
                    )
                    DetailInfoRow(
                        icon = Icons.Outlined.Engineering,
                        label = stringResource(R.string.projects_detail_field_manager),
                        value = project.managerName,
                    )
                    DetailInfoRow(
                        icon = Icons.Outlined.CalendarToday,
                        label = stringResource(R.string.projects_detail_field_start_date),
                        value = project.startDate.rawText,
                    )
                    DetailInfoRow(
                        icon = Icons.Outlined.CalendarToday,
                        label = stringResource(R.string.projects_detail_field_expected_end_date),
                        value = project.expectedEndDate.rawText,
                    )
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                    DetailInfoRow(
                        icon = Icons.Outlined.AccountBalanceWallet,
                        label = stringResource(R.string.projects_field_contract_amount),
                        value = project.contractAmount.rawText,
                    )
                    DetailInfoRow(
                        label = stringResource(R.string.projects_detail_field_paid_amount),
                        value = project.paidAmount.rawText,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = stringResource(R.string.projects_detail_field_payment_status),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        StatusChip(
                            label = stringResource(project.paymentStatus.labelRes()),
                            tone = project.paymentStatus.statusTone(),
                        )
                    }
                    DetailInfoRow(
                        label = stringResource(R.string.projects_detail_field_material_cost),
                        value = project.materialCost.rawText,
                    )
                    DetailInfoRow(
                        label = stringResource(R.string.projects_detail_field_labor_cost),
                        value = project.laborCost.rawText,
                    )

                    if (project.paymentPlans.isNotEmpty() || project.changeOrders.isNotEmpty()) {
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (project.paymentPlans.isNotEmpty()) {
                                StatusChip(
                                    label = stringResource(
                                        R.string.projects_detail_overview_payment_plans_count,
                                        project.paymentPlans.size,
                                    ),
                                    tone = StatusTone.INFO,
                                )
                            }
                            if (project.changeOrders.isNotEmpty()) {
                                StatusChip(
                                    label = stringResource(
                                        R.string.projects_detail_overview_change_orders_count,
                                        project.changeOrders.size,
                                    ),
                                    tone = StatusTone.INFO,
                                )
                            }
                        }
                    }
                }
            }
        }

        item {
            OutlinedButton(
                onClick = onRequestDeleteProject,
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.outlinedButtonColors(
                    contentColor = MaterialTheme.colorScheme.error,
                ),
            ) {
                Icon(
                    imageVector = Icons.Outlined.DeleteOutline,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(modifier = Modifier.width(8.dp))
                Text(text = stringResource(R.string.projects_detail_overview_delete_action))
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun EditProjectDialog(
    form: ProjectEditFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdateForm: ((ProjectEditFormState) -> ProjectEditFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(R.string.projects_detail_edit_dialog_title),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        OutlinedTextField(
            value = form.name,
            onValueChange = { value ->
                onUpdateForm { it.copy(name = value, nameError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_field_name)) },
            isError = form.nameError,
            supportingText = if (form.nameError) {
                { Text(text = stringResource(R.string.projects_field_name_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.location,
            onValueChange = { value -> onUpdateForm { it.copy(location = value) } },
            label = { Text(text = stringResource(R.string.projects_field_location)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.customerName,
            onValueChange = { value -> onUpdateForm { it.copy(customerName = value) } },
            label = { Text(text = stringResource(R.string.projects_field_customer)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.customerPhone,
            onValueChange = { value -> onUpdateForm { it.copy(customerPhone = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_field_customer_phone)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Phone,
                imeAction = ImeAction.Next,
            ),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.managerName,
            onValueChange = { value -> onUpdateForm { it.copy(managerName = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_field_manager)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        DateInputField(
            value = form.startDateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(startDateInput = value, startDateError = false) }
            },
            label = stringResource(R.string.projects_detail_field_start_date),
            isError = form.startDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        DateInputField(
            value = form.expectedEndDateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(expectedEndDateInput = value, expectedEndDateError = false) }
            },
            label = stringResource(R.string.projects_detail_field_expected_end_date),
            isError = form.expectedEndDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        OutlinedTextField(
            value = form.contractAmountInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(contractAmountInput = value, contractAmountError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_field_contract_amount)) },
            isError = form.contractAmountError,
            supportingText = if (form.contractAmountError) {
                { Text(text = stringResource(R.string.projects_detail_amount_invalid)) }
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

        OutlinedTextField(
            value = form.paidAmountInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(paidAmountInput = value, paidAmountError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_field_paid_amount)) },
            isError = form.paidAmountError,
            supportingText = if (form.paidAmountError) {
                { Text(text = stringResource(R.string.projects_detail_amount_invalid)) }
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

        OutlinedTextField(
            value = form.materialCostInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(materialCostInput = value, materialCostError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_field_material_cost)) },
            isError = form.materialCostError,
            supportingText = if (form.materialCostError) {
                { Text(text = stringResource(R.string.projects_detail_amount_invalid)) }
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

        OutlinedTextField(
            value = form.laborCostInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(laborCostInput = value, laborCostError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_field_labor_cost)) },
            isError = form.laborCostError,
            supportingText = if (form.laborCostError) {
                { Text(text = stringResource(R.string.projects_detail_amount_invalid)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Decimal,
                imeAction = ImeAction.Done,
            ),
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
                        selected = form.status == status,
                        onClick = { onUpdateForm { it.copy(status = status) } },
                        label = { Text(text = stringResource(status.labelRes())) },
                    )
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_field_payment_status),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                PaymentStatus.entries.forEach { payStatus ->
                    FilterChip(
                        selected = form.paymentStatus == payStatus,
                        onClick = { onUpdateForm { it.copy(paymentStatus = payStatus) } },
                        label = { Text(text = stringResource(payStatus.labelRes())) },
                    )
                }
            }
        }
    }
}
