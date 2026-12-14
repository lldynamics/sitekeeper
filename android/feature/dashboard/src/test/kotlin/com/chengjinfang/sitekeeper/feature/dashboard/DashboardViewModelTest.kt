package com.chengjinfang.sitekeeper.feature.dashboard

import android.content.Context
import android.content.Intent
import android.os.Looper
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialCategory
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialDirection
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import java.time.LocalDate
import java.util.TimeZone
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class DashboardViewModelTest {

    private lateinit var database: SitekeeperDatabase
    private lateinit var mainExecutor: ExecutorService
    private lateinit var viewModelStore: ViewModelStore
    private lateinit var viewModel: DashboardViewModel

    private val fixedToday: LocalDate = LocalDate.of(2026, 3, 15)
    private val today = AtomicReference(fixedToday)

    @Before
    fun setUp() {
        mainExecutor = Executors.newSingleThreadExecutor()
        Dispatchers.setMain(mainExecutor.asCoroutineDispatcher())
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        viewModelStore = ViewModelStore()
        viewModel = ViewModelProvider(
            viewModelStore,
            DashboardViewModel.factory(
                projectDao = database.projectDao(),
                siteTodoDao = database.siteTodoDao(),
                projectFinancialRecordDao = database.projectFinancialRecordDao(),
                todayProvider = { today.get() },
            ),
        )[DashboardViewModel::class.java]
    }

    @After
    fun tearDown() {
        viewModelStore.clear()
        database.close()
        Dispatchers.resetMain()
        mainExecutor.shutdownNow()
    }

    private suspend fun awaitState(predicate: (DashboardUiState) -> Boolean): DashboardUiState =
        withTimeout(5_000) {
            viewModel.uiState.first(predicate)
        }

    @Test
    @Config(sdk = [35])
    fun midnightBroadcastReclassifiesAnOpenTodoWithoutRoomWrites() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        observeDashboardCalendar(context, viewModel::refreshCalendarDay).use {
            database.siteTodoDao().upsert(
                SiteTodo(id = "today", title = "Inspect today", dueDate = BusinessDateText("2026-03-15")).toEntity(),
            )
            assertFalse(awaitState { it.openTodosCount == 1 }.previewTodos.single().isOverdue)

            today.set(fixedToday.plusDays(1))
            context.sendBroadcast(Intent(Intent.ACTION_DATE_CHANGED))
            shadowOf(Looper.getMainLooper()).idle()

            val updated = awaitState { it.overdueTodosCount == 1 }
            assertEquals(1, updated.openTodosCount)
            assertTrue(updated.previewTodos.single().isOverdue)
        }
    }

    @Test
    @Config(sdk = [35])
    fun timezoneChangeReclassifiesAnInstantEvenOnTheSameLocalDate() = runBlocking {
        val originalZone = TimeZone.getDefault()
        val context = ApplicationProvider.getApplicationContext<Context>()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
            observeDashboardCalendar(context, viewModel::refreshCalendarDay).use {
                database.siteTodoDao().upsert(
                    SiteTodo(
                        id = "instant", title = "Inspect", dueDate = BusinessDateText("2026-03-15T01:00:00Z"),
                    ).toEntity(),
                )
                assertFalse(awaitState { it.openTodosCount == 1 }.previewTodos.single().isOverdue)

                TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"))
                context.sendBroadcast(Intent(Intent.ACTION_TIMEZONE_CHANGED))
                shadowOf(Looper.getMainLooper()).idle()

                assertTrue(awaitState { it.overdueTodosCount == 1 }.previewTodos.single().isOverdue)
            }
        } finally {
            TimeZone.setDefault(originalZone)
        }
    }

    @Test
    fun aFailedReadIsVisibleAndRetryLoadsTheRepairedData() = runBlocking {
        val todo = SiteTodo(
            id = "broken-todo",
            title = "Repairable",
            dueDate = BusinessDateText("2026-03-14"),
        ).toEntity()
        database.siteTodoDao().upsert(todo.copy(payloadJson = "{"))
        val failedState = awaitState { it.loadFailed }
        assertFalse(failedState.isLoading)

        database.siteTodoDao().upsert(todo)
        viewModel.retry()

        val recovered = awaitState { !it.loadFailed && it.openTodosCount == 1 }
        assertEquals(listOf(todo.id), recovered.previewTodos.map { it.id })
        assertEquals(1, recovered.overdueTodosCount)
    }

    @Test
    fun dashboardAggregatesProjectsOverdueTodosAndActiveOnlyFinancialKpis() = runBlocking {
        val projects = listOf(
            Project(
                id = "P-COMPLETED",
                name = "Completed Annex",
                status = ProjectStatus.COMPLETED,
                startDate = BusinessDateText("2026-01-01"),
            ),
            Project(
                id = "P-ACTIVE-1",
                name = "Substation Upgrade",
                location = "East Gate",
                status = ProjectStatus.ACTIVE,
                startDate = BusinessDateText("2026-02-15"),
            ),
            Project(
                id = "P-SETTLED",
                name = "Old Warehouse",
                status = ProjectStatus.SETTLED,
                startDate = BusinessDateText("2026-01-10"),
            ),
        )
        database.projectDao().upsertAll(projects.mapIndexed { idx, p -> p.toEntity(idx) })

        val todos = listOf(
            SiteTodo(
                id = "T-OVERDUE",
                title = "Inspect grounding resistance",
                dueDate = BusinessDateText("2026-03-14"),
                priority = TodoPriority.HIGH,
                isDone = false,
                projectId = "P-ACTIVE-1",
            ),
            SiteTodo(
                id = "T-DUE-TODAY",
                title = "Submit panel test log",
                dueDate = BusinessDateText("2026-03-15"),
                priority = TodoPriority.MEDIUM,
                isDone = false,
                projectId = "P-ACTIVE-1",
            ),
            SiteTodo(
                id = "T-NO-DATE",
                title = "Label spare breakers",
                dueDate = BusinessDateText.EMPTY,
                priority = TodoPriority.LOW,
                isDone = false,
            ),
            SiteTodo(
                id = "T-DONE-OLD",
                title = "Already finished task",
                dueDate = BusinessDateText("2026-03-01"),
                isDone = true,
                projectId = "P-ACTIVE-1",
            ),
        )
        database.siteTodoDao().upsertAll(todos.mapIndexed { idx, t -> t.toEntity(idx) })

        val financialRecords = listOf(
            ProjectFinancialRecord(
                id = "F-INC-1",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.COLLECTION,
                amount = DecimalText("400.50"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "F-INC-2",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.OTHER,
                amount = DecimalText("149.50"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "F-EXP-1",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.MATERIAL,
                amount = DecimalText("120.25"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "F-DRAFT",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.COLLECTION,
                amount = DecimalText("9999.00"),
                status = ProjectFinancialStatus.DRAFT,
            ),
            ProjectFinancialRecord(
                id = "F-ARCHIVED",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.LABOR,
                amount = DecimalText("8888.00"),
                status = ProjectFinancialStatus.ARCHIVED,
            ),
            ProjectFinancialRecord(
                id = "F-INVALID",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.OTHER,
                amount = DecimalText("bad"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
        )
        database.projectFinancialRecordDao().upsertAll(
            financialRecords.mapIndexed { idx, r -> r.toEntity(idx) },
        )

        val state = awaitState {
            it.totalProjects == 3 && it.openTodosCount == 3 && it.financialIncomeText == "550"
        }

        assertEquals(3, state.totalProjects)
        assertEquals(1, state.activeProjects)
        assertEquals(2, state.completedOrSettledProjects)
        // Active project prioritized first in recentProjects
        assertEquals("P-ACTIVE-1", state.recentProjects.first().id)

        assertEquals(3, state.openTodosCount)
        assertEquals(1, state.overdueTodosCount)
        assertEquals("T-OVERDUE", state.previewTodos.first().id)
        assertTrue(state.previewTodos.first().isOverdue)
        assertEquals("Substation Upgrade", state.previewTodos.first().projectName)
        assertFalse(state.previewTodos.first { it.id == "T-DUE-TODAY" }.isOverdue)

        assertEquals("550", state.financialIncomeText)
        assertEquals("120.25", state.financialExpenseText)
        assertEquals("429.75", state.financialBalanceText)
        assertFalse(state.isBalanceNegative)
        assertEquals(1, state.invalidActiveFinancialCount)

        // Add large active expense -> balance becomes negative
        database.projectFinancialRecordDao().upsert(
            ProjectFinancialRecord(
                id = "F-EXP-2",
                projectId = "P-ACTIVE-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.LABOR,
                amount = DecimalText("1000"),
                status = ProjectFinancialStatus.ACTIVE,
            ).toEntity(10),
        )

        val negativeState = awaitState { it.isBalanceNegative }
        assertEquals("550", negativeState.financialIncomeText)
        assertEquals("1120.25", negativeState.financialExpenseText)
        assertEquals("-570.25", negativeState.financialBalanceText)
        assertTrue(negativeState.isBalanceNegative)
    }
}
