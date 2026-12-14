package com.chengjinfang.sitekeeper.feature.checklists

import android.content.Context
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.LaborRecord
import com.chengjinfang.sitekeeper.core.model.LaborWorkloadUnit
import com.chengjinfang.sitekeeper.core.model.MaterialItem
import com.chengjinfang.sitekeeper.core.model.MaterialPurchaseStatus
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.QuoteItem
import com.chengjinfang.sitekeeper.core.model.QuoteStatus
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
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class ChecklistsViewModelTest {

    private lateinit var database: SitekeeperDatabase
    private lateinit var mainExecutor: ExecutorService
    private lateinit var viewModelStore: ViewModelStore
    private lateinit var viewModel: ChecklistsViewModel

    @Before
    fun setUp() {
        mainExecutor = Executors.newSingleThreadExecutor()
        Dispatchers.setMain(mainExecutor.asCoroutineDispatcher())
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        viewModelStore = ViewModelStore()
        viewModel = ViewModelProvider(
            viewModelStore,
            ChecklistsViewModel.factory(
                materialItemDao = database.materialItemDao(),
                quoteItemDao = database.quoteItemDao(),
                laborRecordDao = database.laborRecordDao(),
                projectDao = database.projectDao(),
            ),
        )[ChecklistsViewModel::class.java]
    }

    @After
    fun tearDown() {
        viewModelStore.clear()
        database.close()
        Dispatchers.resetMain()
        mainExecutor.shutdownNow()
    }

    private suspend fun awaitState(predicate: (ChecklistsUiState) -> Boolean): ChecklistsUiState =
        withTimeout(5_000) {
            viewModel.uiState.first(predicate)
        }

    @Test
    fun unreadableMaterialsShowFailureAndRetryPreservesSelectionAndDraft() = runBlocking {
        val project = Project(id = "site", name = "Site")
        val material = MaterialItem(id = "material", name = "Cable", projectId = project.id).toEntity()
        database.projectDao().upsert(project.toEntity())
        database.materialItemDao().upsert(material.copy(payloadJson = "{"))

        val failure = awaitState { it.readStatus == ChecklistReadStatus.FAILED }
        assertEquals(ChecklistTab.MATERIALS, failure.selectedTab)
        viewModel.selectTab(ChecklistTab.QUOTES)
        val quotes = awaitState { it.selectedTab == ChecklistTab.QUOTES && it.readStatus == ChecklistReadStatus.READY }
        assertTrue(quotes.quotes.isEmpty())

        viewModel.selectProjectFilter(project.id)
        viewModel.openCreateQuote()
        viewModel.updateQuoteForm { it.copy(name = "Draft to keep") }
        viewModel.selectTab(ChecklistTab.MATERIALS)
        awaitState { it.selectedTab == ChecklistTab.MATERIALS && it.readStatus == ChecklistReadStatus.FAILED }

        database.materialItemDao().upsert(material)
        viewModel.retryRead()

        val recovered = awaitState { it.selectedTab == ChecklistTab.MATERIALS && it.readStatus == ChecklistReadStatus.READY }
        assertEquals(listOf(material.id), recovered.materials.map { it.id })
        assertEquals(project.id, recovered.selectedProjectId)
        assertEquals("Draft to keep", recovered.quoteForm?.name)
    }

    @Test
    fun materialsTabTracksExactBigDecimalSubtotalUnpricedInvalidAndQuickStatus() = runBlocking {
        val projectA = Project(id = "P-A", name = "Site A", startDate = BusinessDateText("2026-03-01"))
        val projectB = Project(id = "P-B", name = "Site B", startDate = BusinessDateText("2026-03-02"))
        database.projectDao().upsertAll(listOf(projectA.toEntity(0), projectB.toEntity(1)))

        // Seed invalid item directly in Room
        database.materialItemDao().upsert(
            MaterialItem(
                id = "MAT-INVALID",
                name = "Broken Legacy Material",
                quantity = DecimalText("-2"),
                unitPrice = DecimalText("10"),
                projectId = "P-A",
            ).toEntity(position = 3),
        )

        // Add exact-decimal material: 0.1 * 0.2 = 0.02
        viewModel.openCreateMaterial()
        viewModel.updateMaterialForm {
            it.copy(
                name = "Copper Wire",
                quantityInput = "0.1",
                unit = "roll",
                unitPriceInput = "0.2",
                projectId = "P-A",
            )
        }
        viewModel.saveMaterial()
        awaitState { it.materialForm == null && it.materials.size == 2 }

        // Add priced material: 3 * 12.50 = 37.50
        viewModel.openCreateMaterial()
        viewModel.updateMaterialForm {
            it.copy(
                name = "Conduit",
                quantityInput = "3",
                unit = "m",
                unitPriceInput = "12.50",
                projectId = "P-A",
            )
        }
        viewModel.saveMaterial()
        awaitState { it.materialForm == null && it.materials.size == 3 }

        // Add unpriced material on Project B
        viewModel.openCreateMaterial()
        viewModel.updateMaterialForm {
            it.copy(
                name = "Switchgear",
                quantityInput = "5",
                unit = "pcs",
                unitPriceInput = "",
                projectId = "P-B",
            )
        }
        viewModel.saveMaterial()

        val allState = awaitState { it.materialForm == null && it.materials.size == 4 }
        assertEquals("37.52", allState.materialSummary.pricedSubtotalText)
        assertEquals(1, allState.materialSummary.unpricedCount)
        assertEquals(1, allState.materialSummary.invalidCount)
        assertNull(allState.materialSummary.totalAmountText)

        // Filter to Project B -> only unpriced Switchgear
        viewModel.selectProjectFilter("P-B")
        val projectBState = awaitState { it.selectedProjectId == "P-B" && it.materials.size == 1 }
        assertEquals("0", projectBState.materialSummary.pricedSubtotalText)
        assertEquals(1, projectBState.materialSummary.unpricedCount)
        assertEquals(0, projectBState.materialSummary.invalidCount)
        assertNull(projectBState.materials.single().lineTotalText)

        // Quick purchase status update preserves all fields
        val switchgearId = projectBState.materials.single().id
        viewModel.updateMaterialStatus(switchgearId, MaterialPurchaseStatus.ARRIVED)
        val updatedState = awaitState { it.materials.single().purchaseStatus == MaterialPurchaseStatus.ARRIVED }
        assertEquals("5", updatedState.materials.single().quantityText)
        assertEquals("Switchgear", updatedState.materials.single().name)

        // Delete invalid item on All Projects
        viewModel.selectProjectFilter(null)
        awaitState { it.selectedProjectId == null && it.materials.size == 4 }
        viewModel.requestDelete(PendingChecklistDelete.Material("MAT-INVALID", "Broken Legacy Material"))
        viewModel.confirmDelete()
        val afterDelete = awaitState { it.pendingDelete == null && it.materials.size == 3 }
        assertEquals(0, afterDelete.materialSummary.invalidCount)
        assertEquals("37.52", afterDelete.materialSummary.pricedSubtotalText)
    }

    @Test
    fun quotesTabComputesExactLineTotalsHandlesInvalidAndPreservesLosslessFields() = runBlocking {
        val seedQuote = QuoteItem(
            id = "Q-1",
            name = "Panel Board",
            quantity = DecimalText("2"),
            unitPrice = DecimalText("100.00"),
            unit = "set",
            taxRate = DecimalText("10"),
            discountRate = DecimalText("0"),
            versionName = "V1",
            status = QuoteStatus.SENT,
            customerConfirmedDate = BusinessDateText("2026-03-05"),
            contractAmount = DecimalText("5000.00"),
        )
        val invalidQuote = QuoteItem(
            id = "Q-BAD",
            name = "Invalid Legacy Quote",
            quantity = DecimalText("bad"),
            unitPrice = DecimalText("50"),
        )
        database.quoteItemDao().upsertAll(listOf(seedQuote.toEntity(4), invalidQuote.toEntity(9)))

        viewModel.selectTab(ChecklistTab.QUOTES)
        val loaded = awaitState { it.selectedTab == ChecklistTab.QUOTES && it.quotes.size == 2 }
        assertNull(loaded.quoteSummary.totalAmountText)
        assertEquals(1, loaded.quoteSummary.invalidCount)

        val validRow = loaded.quotes.first { it.id == "Q-1" }
        // 2 * 100 + 10% tax = 220
        assertEquals("220", validRow.lineTotalText)

        // Edit Q-1: add 15% discount -> 200 + 20 - 30 = 190
        viewModel.openEditQuote("Q-1")
        awaitState { it.quoteForm?.editingId == "Q-1" }
        viewModel.updateQuoteForm {
            it.copy(
                discountRateInput = "15",
                versionName = "V2",
                status = QuoteStatus.CONFIRMED,
            )
        }
        viewModel.saveQuote()
        awaitState { it.quoteForm == null && it.quotes.first { q -> q.id == "Q-1" }.versionName == "V2" }

        // Verify lossless preservation of customerConfirmedDate, contractAmount, and position
        val persistedEntity = database.quoteItemDao().getById("Q-1")
        assertNotNull(persistedEntity)
        assertEquals(4, persistedEntity!!.position)
        val persisted = persistedEntity.toDomain()
        assertEquals(BusinessDateText("2026-03-05"), persisted.customerConfirmedDate)
        assertEquals(DecimalText("5000.00"), persisted.contractAmount)
        assertEquals(QuoteStatus.CONFIRMED, persisted.status)

        // Delete invalid quote -> summary totalAmount becomes exact "190"
        viewModel.requestDelete(PendingChecklistDelete.Quote("Q-BAD", "Invalid Legacy Quote"))
        viewModel.confirmDelete()
        val cleanState = awaitState { it.quotes.size == 1 }
        assertEquals("190", cleanState.quoteSummary.totalAmountText)
        assertEquals(0, cleanState.quoteSummary.invalidCount)
    }

    @Test
    fun laborTabHandlesLegacyUnspecifiedUnitsUnpricedSummaryAndSettledToggle() = runBlocking {
        val legacyRecord = LaborRecord(
            id = "L-LEGACY",
            date = BusinessDateText("2026-03-01"),
            workers = DecimalText.EMPTY, // legacy workload defaults workers=1
            hours = DecimalText("8"),
            unitRate = DecimalText.EMPTY, // unpriced
            workloadUnit = LaborWorkloadUnit.LEGACY_UNSPECIFIED,
            workType = "Wiring",
            teamName = "Team A",
            isSettled = false,
            note = "Old import",
        )
        database.laborRecordDao().upsert(legacyRecord.toEntity(position = 5))

        viewModel.selectTab(ChecklistTab.LABOR)
        val initial = awaitState { it.selectedTab == ChecklistTab.LABOR && it.laborRecords.size == 1 }
        assertEquals(1, initial.laborSummary.unspecifiedUnitCount)
        assertEquals(1, initial.laborSummary.unpricedCount)
        assertNull(initial.laborSummary.totalAmountText)
        assertNull(initial.laborSummary.settledAmountText)
        assertNull(initial.laborSummary.unsettledAmountText)
        assertEquals("8", initial.laborRecords.single().workloadText)
        assertEquals(LaborWorkloadUnit.LEGACY_UNSPECIFIED, initial.laborRecords.single().workloadUnit)

        // Edit note ONLY -> LEGACY_UNSPECIFIED and position MUST be preserved
        viewModel.openEditLabor("L-LEGACY")
        val editLegacyForm = awaitState { it.laborForm?.editingId == "L-LEGACY" }.laborForm!!
        assertEquals(LaborWorkloadUnit.LEGACY_UNSPECIFIED, editLegacyForm.workloadUnit)

        viewModel.updateLaborForm { it.copy(note = "Reviewed note") }
        viewModel.saveLabor()
        awaitState { it.laborForm == null && it.laborRecords.single().note == "Reviewed note" }

        val untouchedEntity = database.laborRecordDao().getById("L-LEGACY")!!
        assertEquals(5, untouchedEntity.position)
        assertEquals(LaborWorkloadUnit.LEGACY_UNSPECIFIED, untouchedEntity.toDomain().workloadUnit)

        // Now set unitRate = 50 and confirm workloadUnit = WORKDAY -> lineAmount = 8 * 50 = 400
        viewModel.openEditLabor("L-LEGACY")
        awaitState { it.laborForm?.editingId == "L-LEGACY" }
        viewModel.updateLaborForm {
            it.copy(
                unitRateInput = "50",
                workloadUnit = LaborWorkloadUnit.WORKDAY,
            )
        }
        viewModel.saveLabor()
        awaitState { it.laborForm == null && it.laborRecords.single().unitRateText == "50" }

        // Add second settled labor record: 2 workers * 3 hours * 100 = 600
        viewModel.openCreateLabor()
        viewModel.updateLaborForm {
            it.copy(
                dateInput = "2026-03-02",
                workersInput = "2",
                hoursInput = "3",
                unitRateInput = "100",
                workloadUnit = LaborWorkloadUnit.HOUR,
                workType = "Commissioning",
                isSettled = true,
            )
        }
        viewModel.saveLabor()

        val complete = awaitState { it.laborForm == null && it.laborRecords.size == 2 }
        assertEquals(0, complete.laborSummary.unspecifiedUnitCount)
        assertEquals(0, complete.laborSummary.unpricedCount)
        assertEquals("1000", complete.laborSummary.totalAmountText)
        assertEquals("600", complete.laborSummary.settledAmountText)
        assertEquals("400", complete.laborSummary.unsettledAmountText)

        // Toggle settled on L-LEGACY
        viewModel.toggleLaborSettled("L-LEGACY")
        val afterToggle = awaitState {
            it.laborRecords.first { r -> r.id == "L-LEGACY" }.isSettled
        }
        assertTrue(afterToggle.laborRecords.first { r -> r.id == "L-LEGACY" }.isSettled)
        assertEquals("1000", afterToggle.laborSummary.settledAmountText)
        assertEquals("0", afterToggle.laborSummary.unsettledAmountText)
        assertFalse(afterToggle.laborSummary.totalAmountText == null)
    }
}
