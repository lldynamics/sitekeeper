package com.chengjinfang.sitekeeper.feature.dashboard

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectFinancialRecordDao
import com.chengjinfang.sitekeeper.core.database.SiteTodoDao
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialMetrics
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.retryWhen
import kotlinx.coroutines.flow.stateIn

private const val PREVIEW_LIMIT = 5

private data class DashboardDay(val date: LocalDate, val zone: ZoneId)

@Immutable
data class DashboardProjectPreview(
    val id: String,
    val name: String,
    val location: String,
    val status: ProjectStatus,
)

@Immutable
data class DashboardTodoPreview(
    val id: String,
    val title: String,
    val projectId: String?,
    val projectName: String?,
    val dueDateText: String,
    val isOverdue: Boolean,
    val priority: TodoPriority,
)

@Immutable
data class DashboardUiState(
    val totalProjects: Int = 0,
    val activeProjects: Int = 0,
    val completedOrSettledProjects: Int = 0,
    val openTodosCount: Int = 0,
    val overdueTodosCount: Int = 0,
    val financialIncomeText: String = "0",
    val financialExpenseText: String = "0",
    val financialBalanceText: String = "0",
    val isBalanceNegative: Boolean = false,
    val invalidActiveFinancialCount: Int = 0,
    val recentProjects: List<DashboardProjectPreview> = emptyList(),
    val previewTodos: List<DashboardTodoPreview> = emptyList(),
    val isLoading: Boolean = false,
    val loadFailed: Boolean = false,
)

class DashboardViewModel(
    projectDao: ProjectDao,
    siteTodoDao: SiteTodoDao,
    projectFinancialRecordDao: ProjectFinancialRecordDao,
    private val todayProvider: (ZoneId) -> LocalDate = { LocalDate.now(it) },
) : ViewModel() {
    private val retryRequests = Channel<Unit>(Channel.CONFLATED)
    private val day = MutableStateFlow(currentDay())

    private fun currentDay(): DashboardDay {
        val zone = ZoneId.systemDefault()
        return DashboardDay(todayProvider(zone), zone)
    }

    internal fun refreshCalendarDay() {
        day.value = currentDay()
    }

    fun retry() {
        retryRequests.trySend(Unit)
    }

    val uiState: StateFlow<DashboardUiState> = combine(
        projectDao.observeAll(),
        siteTodoDao.observeOpen(),
        projectFinancialRecordDao.observeByStatus(ProjectFinancialStatus.ACTIVE.rawValue),
        day,
    ) { projectEntities, todoEntities, financialEntities, currentDay ->
        val projectPreviews = projectEntities.map { entity ->
            DashboardProjectPreview(
                id = entity.id,
                name = entity.name,
                location = entity.location,
                status = ProjectStatus.fromRawOrDefault(entity.statusRaw),
            )
        }
        val projectNames = projectPreviews.associate { it.id to it.name }

        val projectsInOrder = projectPreviews.asSequence()
        val activeFirstProjects = (projectsInOrder.filter { it.status == ProjectStatus.ACTIVE } +
            projectsInOrder.filter { it.status != ProjectStatus.ACTIVE }).take(PREVIEW_LIMIT).toList()

        var openCount = 0
        var overdueCount = 0
        val overduePreviews = ArrayList<DashboardTodoPreview>(PREVIEW_LIMIT)
        val otherPreviews = ArrayList<DashboardTodoPreview>(PREVIEW_LIMIT)
        for (entity in todoEntities) {
            if (entity.projectId != null && entity.projectId !in projectNames) continue
            val todo = entity.toDomain()
            if (todo.isDone) continue
            openCount += 1
            val isOverdue = todo.dueDate.toLocalDateOrNull(currentDay.zone)?.isBefore(currentDay.date) == true
            if (isOverdue) overdueCount += 1
            val previews = if (isOverdue) overduePreviews else otherPreviews
            if (previews.size >= PREVIEW_LIMIT) continue
            previews += DashboardTodoPreview(
                id = todo.id,
                title = todo.title,
                projectId = todo.projectId,
                projectName = todo.projectId?.let(projectNames::get),
                dueDateText = todo.dueDate.rawText,
                isOverdue = isOverdue,
                priority = todo.priority,
            )
        }

        val financialRecords = financialEntities.asSequence()
            .filter { it.projectId in projectNames }
            .map { it.toDomain() }
        val financialSummary = ProjectFinancialMetrics.summarize(financialRecords.asIterable())

        DashboardUiState(
            totalProjects = projectPreviews.size,
            activeProjects = projectPreviews.count { it.status == ProjectStatus.ACTIVE },
            completedOrSettledProjects = projectPreviews.count {
                it.status == ProjectStatus.COMPLETED || it.status == ProjectStatus.SETTLED
            },
            openTodosCount = openCount,
            overdueTodosCount = overdueCount,
            financialIncomeText = financialSummary.income.toCleanPlainString(),
            financialExpenseText = financialSummary.expense.toCleanPlainString(),
            financialBalanceText = financialSummary.balance.toCleanPlainString(),
            isBalanceNegative = financialSummary.balance < BigDecimal.ZERO,
            invalidActiveFinancialCount = financialSummary.invalidActiveCount,
            recentProjects = activeFirstProjects,
            previewTodos = (overduePreviews + otherPreviews).take(PREVIEW_LIMIT),
        )
    }.retryWhen { cause, _ ->
        if (cause !is Exception || cause is CancellationException) return@retryWhen false
        emit(DashboardUiState(loadFailed = true))
        retryRequests.receive()
        emit(DashboardUiState(isLoading = true))
        true
    }.flowOn(Dispatchers.Default).stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = DashboardUiState(isLoading = true),
    )

    companion object {
        fun factory(
            projectDao: ProjectDao,
            siteTodoDao: SiteTodoDao,
            projectFinancialRecordDao: ProjectFinancialRecordDao,
            todayProvider: (ZoneId) -> LocalDate = { LocalDate.now(it) },
        ): ViewModelProvider.Factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    require(modelClass.isAssignableFrom(DashboardViewModel::class.java))
                    return DashboardViewModel(
                        projectDao = projectDao,
                        siteTodoDao = siteTodoDao,
                        projectFinancialRecordDao = projectFinancialRecordDao,
                        todayProvider = todayProvider,
                    ) as T
                }
            }
    }
}
