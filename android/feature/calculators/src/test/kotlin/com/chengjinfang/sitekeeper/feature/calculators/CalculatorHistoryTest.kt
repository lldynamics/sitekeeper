package com.chengjinfang.sitekeeper.feature.calculators

import android.content.Context
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.HistoryRecordRepository
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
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

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class CalculatorHistoryTest {

    private lateinit var database: SitekeeperDatabase
    private lateinit var repository: HistoryRecordRepository
    private lateinit var snapshotStore: BackupSnapshotRoomStore
    private lateinit var mainExecutor: ExecutorService
    private lateinit var viewModelStore: ViewModelStore
    private lateinit var viewModel: CalculatorsViewModel

    @Before
    fun setUp() {
        mainExecutor = Executors.newSingleThreadExecutor()
        Dispatchers.setMain(mainExecutor.asCoroutineDispatcher())
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        repository = HistoryRecordRepository(database)
        snapshotStore = BackupSnapshotRoomStore(database)
        viewModelStore = ViewModelStore()
        viewModel = ViewModelProvider(
            viewModelStore,
            CalculatorsViewModel.factory(repository),
        )[CalculatorsViewModel::class.java]
    }

    @After
    fun tearDown() {
        viewModelStore.clear()
        database.close()
        Dispatchers.resetMain()
        mainExecutor.shutdownNow()
    }

    private suspend fun awaitState(predicate: (CalculatorsUiState) -> Boolean): CalculatorsUiState =
        withTimeout(5_000) {
            viewModel.uiState.first(predicate)
        }

    @Test
    fun savingFromCalculatorsPersistsSortedHistoryAndRoundTripsThroughBackupSnapshot() = runBlocking {
        // Seed an older history entry first
        val olderSeed = HistoryRecord(
            id = "HIST-OLD",
            tool = "Slope & Height",
            input = "10 m · 2 %",
            result = "ΔH 0.2 m · 2% (1:50)",
            date = BusinessDateText("2026-01-05T08:00:00.000Z"),
        )
        repository.append(olderSeed)
        awaitState { it.historyRecords.size == 1 }

        // Save from Current & Breaker
        viewModel.openCalculator(CalculatorMode.CURRENT_BREAKER)
        viewModel.updatePowerKw("22")
        viewModel.saveActiveCalculationToHistory()
        val afterFirstSave = awaitState { it.historySavedEventId == 1L && it.historyRecords.size == 2 }
        assertEquals("Current & Breaker", afterFirstSave.lastSavedHistoryTool)
        assertFalse(afterFirstSave.historySaveError)

        // Save from Concrete
        viewModel.openCalculator(CalculatorMode.CONCRETE)
        viewModel.selectConcreteGrade(ConcreteGrade.C30)
        viewModel.updateConcreteLength("12")
        viewModel.saveActiveCalculationToHistory()
        val afterSecondSave = awaitState { it.historySavedEventId == 2L && it.historyRecords.size == 3 }
        assertEquals("Concrete Volume", afterSecondSave.lastSavedHistoryTool)

        // Verify newest-first ordering (older seed stays at the end)
        val records = afterSecondSave.historyRecords
        assertEquals(3, records.size)
        assertEquals("HIST-OLD", records.last().id)
        assertEquals("Concrete Volume", records.first().tool)
        assertTrue(records.first().input.contains("C30"))
        assertTrue(records.first().result.contains("m³"))
        assertEquals("Current & Breaker", records[1].tool)
        assertTrue(records[1].input.contains("22 kW"))

        // Verify persistence through BackupSnapshotRoomStore
        val exported = snapshotStore.exportSnapshot().historyRecords
        assertEquals(records, exported)
    }

    @Test
    fun savingAllElevenCalculatorModesPersistsThroughBackupSnapshot() = runBlocking {
        for (mode in CalculatorMode.entries) {
            viewModel.openCalculator(mode)
            val expectedBefore = mode.ordinal + 1
            viewModel.saveActiveCalculationToHistory()
            awaitState {
                it.historySavedEventId == expectedBefore.toLong() &&
                    it.historyRecords.size == expectedBefore
            }
        }

        val exported = snapshotStore.exportSnapshot().historyRecords
        assertEquals(CalculatorMode.entries.size, exported.size)
        assertTrue(exported.all { it.tool.isNotBlank() && it.input.isNotBlank() && it.result.isNotBlank() })
        assertTrue(exported.all { it.date.isResolved })
    }

    @Test
    fun savingInvalidCalculatorInputIsIgnoredAndDoesNotPersist() = runBlocking {
        viewModel.openCalculator(CalculatorMode.REBAR)
        viewModel.updateRebarDiameter("bad")
        assertTrue(viewModel.uiState.value.rebar.hasError)

        viewModel.saveActiveCalculationToHistory()
        val state = awaitState { true }
        assertEquals(0L, state.historySavedEventId)
        assertTrue(state.historyRecords.isEmpty())
        assertTrue(repository.getAll().isEmpty())
        assertTrue(snapshotStore.exportSnapshot().historyRecords.isEmpty())
    }

    @Test
    fun deletingSingleRecordAndClearingAllUpdatesUiStateAndBackupSnapshot() = runBlocking {
        viewModel.openCalculator(CalculatorMode.TILE_ESTIMATE)
        viewModel.saveActiveCalculationToHistory()
        awaitState { it.historyRecords.size == 1 }

        viewModel.openCalculator(CalculatorMode.UNIT_CONVERTER)
        viewModel.updateUnitInput("250")
        viewModel.saveActiveCalculationToHistory()
        val withTwo = awaitState { it.historyRecords.size == 2 }

        val targetToDelete = withTwo.historyRecords.first { it.tool == "Tile Quantity" }
        viewModel.deleteHistoryRecord(targetToDelete.id)

        val afterSingleDelete = awaitState { it.historyRecords.size == 1 }
        assertEquals("Unit Converter", afterSingleDelete.historyRecords.single().tool)
        assertEquals(afterSingleDelete.historyRecords, snapshotStore.exportSnapshot().historyRecords)

        viewModel.clearAllHistory()
        val afterClear = awaitState { it.historyRecords.isEmpty() }
        assertTrue(afterClear.historyRecords.isEmpty())
        assertTrue(snapshotStore.exportSnapshot().historyRecords.isEmpty())
    }

    @Test
    fun observingBackupImportSortsRecordsNewestFirstByDate() = runBlocking {
        val oldest = HistoryRecord(
            id = "H-1",
            tool = "Wall Area",
            input = "Perimeter 18 m",
            result = "Net 45.9 m²",
            date = BusinessDateText("2026-01-10T09:00:00.000Z"),
        )
        val middle = HistoryRecord(
            id = "H-2",
            tool = "Rebar Weight",
            input = "Ø16 mm · 9 m × 50",
            result = "711 kg",
            date = BusinessDateText("2026-02-15T12:00:00.000Z"),
        )
        val newest = HistoryRecord(
            id = "H-3",
            tool = "Voltage Drop",
            input = "3-Ph · Cu · 32 A",
            result = "4.2 V (1.1%)",
            date = BusinessDateText("2026-03-20T16:30:00.000Z"),
        )

        // Import deliberately out of chronological order
        snapshotStore.importSnapshot(
            BackupSnapshot(historyRecords = listOf(oldest, newest, middle)),
            replaceExisting = true,
        )

        val observed = awaitState { it.historyRecords.size == 3 }
        assertEquals(listOf("H-3", "H-2", "H-1"), observed.historyRecords.map { it.id })
    }
}
