package com.chengjinfang.sitekeeper.feature.dashboard

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountBalanceWallet
import androidx.compose.material.icons.outlined.AddCircleOutline
import androidx.compose.material.icons.outlined.Apartment
import androidx.compose.material.icons.outlined.Backup
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Engineering
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.viewmodel.compose.viewModel
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectFinancialRecordDao
import com.chengjinfang.sitekeeper.core.database.SiteTodoDao
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.MetricCard
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import com.chengjinfang.sitekeeper.core.ui.components.labelRes
import com.chengjinfang.sitekeeper.core.ui.components.statusTone
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras

@Composable
fun DashboardRoute(
    viewModel: DashboardViewModel,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onOpenProjects: () -> Unit,
    onCreateProject: () -> Unit,
    onOpenCalculators: () -> Unit,
    onOpenProfileBackup: () -> Unit,
    onOpenChecklists: () -> Unit,
    onOpenQuickNotes: (() -> Unit)? = null,
    onProjectClick: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val applicationContext = LocalContext.current.applicationContext
    LifecycleStartEffect(viewModel, applicationContext) {
        val observer = observeDashboardCalendar(applicationContext, viewModel::refreshCalendarDay)
        onStopOrDispose { observer.close() }
    }
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()

    DashboardScreen(
        uiState = uiState,
        contentPadding = contentPadding,
        onOpenProjects = onOpenProjects,
        onCreateProject = onCreateProject,
        onOpenCalculators = onOpenCalculators,
        onOpenProfileBackup = onOpenProfileBackup,
        onOpenChecklists = onOpenChecklists,
        onOpenQuickNotes = onOpenQuickNotes,
        onProjectClick = onProjectClick,
        modifier = modifier,
        onRetryLoad = viewModel::retry,
    )
}

@Composable
fun DashboardRoute(
    projectDao: ProjectDao,
    siteTodoDao: SiteTodoDao,
    projectFinancialRecordDao: ProjectFinancialRecordDao,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onOpenProjects: () -> Unit,
    onCreateProject: () -> Unit,
    onOpenCalculators: () -> Unit,
    onOpenProfileBackup: () -> Unit,
    onOpenChecklists: () -> Unit,
    onOpenQuickNotes: (() -> Unit)? = null,
    onProjectClick: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val viewModel: DashboardViewModel = viewModel(
        factory = DashboardViewModel.factory(
            projectDao = projectDao,
            siteTodoDao = siteTodoDao,
            projectFinancialRecordDao = projectFinancialRecordDao,
        ),
    )
    DashboardRoute(
        viewModel = viewModel,
        contentPadding = contentPadding,
        onOpenProjects = onOpenProjects,
        onCreateProject = onCreateProject,
        onOpenCalculators = onOpenCalculators,
        onOpenProfileBackup = onOpenProfileBackup,
        onOpenChecklists = onOpenChecklists,
        onOpenQuickNotes = onOpenQuickNotes,
        onProjectClick = onProjectClick,
        modifier = modifier,
    )
}

@Composable
fun DashboardScreen(
    uiState: DashboardUiState,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onOpenProjects: () -> Unit,
    onCreateProject: () -> Unit,
    onOpenCalculators: () -> Unit,
    onOpenProfileBackup: () -> Unit,
    onOpenChecklists: () -> Unit = {},
    onOpenQuickNotes: (() -> Unit)? = null,
    onProjectClick: (String) -> Unit = {},
    modifier: Modifier = Modifier,
    onRetryLoad: (() -> Unit)? = null,
) {
    val semantic = SitekeeperThemeExtras.semanticColors

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = contentPadding.calculateTopPadding() + 16.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(22.dp),
                color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.55f),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(18.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = stringResource(R.string.dashboard_brand_title),
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                    )
                    Text(
                        text = stringResource(R.string.dashboard_brand_subtitle),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.85f),
                    )
                }
            }
        }

        if (uiState.isLoading) {
            item { LinearProgressIndicator(modifier = Modifier.fillMaxWidth()) }
        } else if (uiState.loadFailed) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.Engineering,
                    title = stringResource(R.string.dashboard_load_failed),
                    message = stringResource(R.string.dashboard_load_failed_message),
                    actionLabel = stringResource(R.string.dashboard_retry_load),
                    onActionClick = onRetryLoad,
                )
            }
        } else {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    MetricCard(
                        title = stringResource(R.string.dashboard_metric_active_projects),
                        value = uiState.activeProjects.toString(),
                        icon = Icons.Outlined.Engineering,
                        subtitle = stringResource(
                            R.string.dashboard_metric_projects_subtitle,
                            uiState.totalProjects,
                            uiState.completedOrSettledProjects,
                        ),
                        accentColor = semantic.success,
                        onClick = onOpenProjects,
                        modifier = Modifier.weight(1f),
                    )
                    MetricCard(
                        title = stringResource(R.string.dashboard_metric_open_todos),
                        value = uiState.openTodosCount.toString(),
                        icon = Icons.Outlined.TaskAlt,
                        subtitle = if (uiState.overdueTodosCount > 0) {
                            stringResource(R.string.dashboard_metric_overdue_subtitle, uiState.overdueTodosCount)
                        } else {
                            stringResource(R.string.dashboard_metric_todos_on_track)
                        },
                        accentColor = if (uiState.overdueTodosCount > 0) {
                            MaterialTheme.colorScheme.error
                        } else {
                            semantic.info
                        },
                        onClick = onOpenProjects,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            item { FinancialKpiCard(uiState = uiState) }
        }

        item {
            SectionHeader(
                title = stringResource(R.string.dashboard_quick_actions_title),
                subtitle = stringResource(R.string.dashboard_quick_actions_subtitle),
            )
        }

        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    QuickActionCard(
                        title = stringResource(R.string.dashboard_action_new_project),
                        subtitle = stringResource(R.string.dashboard_action_new_project_desc),
                        icon = Icons.Outlined.AddCircleOutline,
                        onClick = onCreateProject,
                        modifier = Modifier.weight(1f),
                    )
                    QuickActionCard(
                        title = stringResource(R.string.dashboard_action_projects),
                        subtitle = stringResource(R.string.dashboard_action_projects_desc),
                        icon = Icons.Outlined.Apartment,
                        onClick = onOpenProjects,
                        modifier = Modifier.weight(1f),
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    QuickActionCard(
                        title = stringResource(R.string.dashboard_action_calculators),
                        subtitle = stringResource(R.string.dashboard_action_calculators_desc),
                        icon = Icons.Outlined.Calculate,
                        onClick = onOpenCalculators,
                        modifier = Modifier.weight(1f),
                    )
                    QuickActionCard(
                        title = stringResource(R.string.dashboard_action_backup),
                        subtitle = stringResource(R.string.dashboard_action_backup_desc),
                        icon = Icons.Outlined.Backup,
                        onClick = onOpenProfileBackup,
                        modifier = Modifier.weight(1f),
                    )
                }
                QuickActionBanner(
                    title = stringResource(R.string.dashboard_action_checklists),
                    subtitle = stringResource(R.string.dashboard_action_checklists_desc),
                    icon = Icons.Outlined.Checklist,
                    onClick = onOpenChecklists,
                )
                if (onOpenQuickNotes != null) {
                    QuickActionBanner(
                        title = stringResource(R.string.dashboard_action_quicknotes),
                        subtitle = stringResource(R.string.dashboard_action_quicknotes_desc),
                        icon = Icons.Outlined.EditNote,
                        onClick = onOpenQuickNotes,
                    )
                }
            }
        }

        if (uiState.isLoading || uiState.loadFailed) return@LazyColumn

        item {
            SectionHeader(
                title = stringResource(R.string.dashboard_recent_projects_title),
                actionLabel = if (uiState.totalProjects > 0) {
                    stringResource(R.string.dashboard_view_all)
                } else {
                    null
                },
                onActionClick = onOpenProjects,
            )
        }

        if (uiState.recentProjects.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.Apartment,
                    title = stringResource(R.string.dashboard_empty_projects_title),
                    message = stringResource(R.string.dashboard_empty_projects_message),
                    actionLabel = stringResource(R.string.dashboard_action_new_project),
                    onActionClick = onCreateProject,
                )
            }
        } else {
            items(uiState.recentProjects, key = { "project_${it.id}" }) { project ->
                ElevatedCard(
                    onClick = { onProjectClick(project.id) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(16.dp),
                    colors = CardDefaults.elevatedCardColors(
                        containerColor = MaterialTheme.colorScheme.surface,
                    ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = project.name,
                                style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (project.location.isNotBlank()) {
                                Text(
                                    text = project.location,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        StatusChip(
                            label = stringResource(project.status.labelRes()),
                            tone = project.status.statusTone(),
                        )
                    }
                }
            }
        }

        item {
            SectionHeader(
                title = stringResource(R.string.dashboard_todos_preview_title),
                subtitle = if (uiState.overdueTodosCount > 0) {
                    stringResource(R.string.dashboard_metric_overdue_subtitle, uiState.overdueTodosCount)
                } else {
                    stringResource(R.string.dashboard_todos_preview_subtitle, uiState.openTodosCount)
                },
            )
        }

        if (uiState.previewTodos.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.TaskAlt,
                    title = stringResource(R.string.dashboard_empty_todos_title),
                    message = stringResource(R.string.dashboard_empty_todos_message),
                )
            }
        } else {
            items(uiState.previewTodos, key = { "todo_${it.id}" }) { todo ->
                DashboardTodoCard(
                    todo = todo,
                    onClick = {
                        val projectId = todo.projectId
                        if (projectId != null) {
                            onProjectClick(projectId)
                        } else {
                            onOpenProjects()
                        }
                    },
                )
            }
        }
    }
}

@Composable
private fun FinancialKpiCard(uiState: DashboardUiState) {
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
            verticalArrangement = Arrangement.spacedBy(12.dp),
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
                        imageVector = Icons.Outlined.AccountBalanceWallet,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(20.dp),
                    )
                    Column {
                        Text(
                            text = stringResource(R.string.dashboard_finance_title),
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Text(
                            text = stringResource(R.string.dashboard_finance_active_only_hint),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                if (uiState.invalidActiveFinancialCount > 0) {
                    StatusChip(
                        label = stringResource(
                            R.string.dashboard_finance_invalid_warning,
                            uiState.invalidActiveFinancialCount,
                        ),
                        tone = StatusTone.WARNING,
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                FinancialFigureTile(
                    label = stringResource(R.string.dashboard_finance_income),
                    value = uiState.financialIncomeText,
                    valueColor = semantic.success,
                    modifier = Modifier.weight(1f),
                )
                FinancialFigureTile(
                    label = stringResource(R.string.dashboard_finance_expense),
                    value = uiState.financialExpenseText,
                    valueColor = semantic.warning,
                    modifier = Modifier.weight(1f),
                )
                FinancialFigureTile(
                    label = stringResource(R.string.dashboard_finance_balance),
                    value = uiState.financialBalanceText,
                    valueColor = if (uiState.isBalanceNegative) {
                        MaterialTheme.colorScheme.error
                    } else {
                        MaterialTheme.colorScheme.primary
                    },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun FinancialFigureTile(
    label: String,
    value: String,
    valueColor: Color,
    modifier: Modifier = Modifier,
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
private fun DashboardTodoCard(
    todo: DashboardTodoPreview,
    onClick: () -> Unit,
) {
    ElevatedCard(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = todo.title.ifBlank { stringResource(R.string.dashboard_todo_untitled) },
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (todo.isOverdue) {
                    StatusChip(
                        label = stringResource(R.string.dashboard_todo_overdue_badge),
                        tone = StatusTone.DANGER,
                    )
                }
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusChip(
                    label = stringResource(todo.priority.labelRes()),
                    tone = todo.priority.tone(),
                    modifier = Modifier.align(Alignment.CenterVertically),
                )
                if (!todo.projectName.isNullOrBlank()) {
                    StatusChip(
                        label = todo.projectName,
                        tone = StatusTone.INFO,
                        modifier = Modifier.align(Alignment.CenterVertically),
                    )
                }
                if (todo.dueDateText.isNotBlank()) {
                    Text(
                        text = stringResource(R.string.dashboard_todo_due_label, todo.dueDateText),
                        style = MaterialTheme.typography.labelSmall,
                        color = if (todo.isOverdue) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        modifier = Modifier.align(Alignment.CenterVertically),
                    )
                }
            }
        }
    }
}

@StringRes
private fun TodoPriority.labelRes(): Int = when (this) {
    TodoPriority.HIGH -> R.string.dashboard_todo_priority_high
    TodoPriority.MEDIUM -> R.string.dashboard_todo_priority_medium
    TodoPriority.LOW -> R.string.dashboard_todo_priority_low
}

private fun TodoPriority.tone(): StatusTone = when (this) {
    TodoPriority.HIGH -> StatusTone.DANGER
    TodoPriority.MEDIUM -> StatusTone.WARNING
    TodoPriority.LOW -> StatusTone.NEUTRAL
}

@Composable
private fun QuickActionCard(
    title: String,
    subtitle: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ElevatedCard(
        onClick = onClick,
        modifier = modifier,
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.elevatedCardColors(
            containerColor = MaterialTheme.colorScheme.surface,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(24.dp),
            )
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                minLines = 2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun QuickActionBanner(
    title: String,
    subtitle: String,
    icon: ImageVector,
    onClick: () -> Unit,
) {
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
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(24.dp),
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Spacer(modifier = Modifier.height(2.dp))
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}
