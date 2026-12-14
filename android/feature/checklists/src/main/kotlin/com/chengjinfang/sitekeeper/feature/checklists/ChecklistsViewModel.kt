package com.chengjinfang.sitekeeper.feature.checklists

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.database.LaborRecordDao
import com.chengjinfang.sitekeeper.core.database.MaterialItemDao
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.QuoteItemDao
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.LaborMetrics
import com.chengjinfang.sitekeeper.core.model.LaborRecord
import com.chengjinfang.sitekeeper.core.model.LaborWorkloadUnit
import com.chengjinfang.sitekeeper.core.model.MaterialItem
import com.chengjinfang.sitekeeper.core.model.MaterialMetrics
import com.chengjinfang.sitekeeper.core.model.MaterialPurchaseStatus
import com.chengjinfang.sitekeeper.core.model.QuoteItem
import com.chengjinfang.sitekeeper.core.model.QuoteMetrics
import com.chengjinfang.sitekeeper.core.model.QuoteStatus
import com.chengjinfang.sitekeeper.core.model.nonNegativeBigDecimalOrNull
import com.chengjinfang.sitekeeper.core.model.randomSitekeeperUuid
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class ChecklistTab {
    MATERIALS,
    QUOTES,
    LABOR,
}

enum class ChecklistReadStatus { LOADING, READY, FAILED }

@Immutable
data class ChecklistProjectOption(
    val id: String,
    val name: String,
)

@Immutable
data class MaterialRowUi(
    val id: String,
    val name: String,
    val quantityText: String,
    val unit: String,
    val unitPriceText: String,
    val lineTotalText: String?,
    val specification: String,
    val brand: String,
    val supplier: String,
    val purchaseStatus: MaterialPurchaseStatus,
    val arrivalDateText: String,
    val projectId: String?,
    val projectName: String?,
)

@Immutable
data class MaterialSummaryUi(
    val pricedSubtotalText: String = "0",
    val totalAmountText: String? = "0",
    val unpricedCount: Int = 0,
    val invalidCount: Int = 0,
    val itemCount: Int = 0,
)

@Immutable
data class QuoteRowUi(
    val id: String,
    val name: String,
    val quantityText: String,
    val unit: String,
    val unitPriceText: String,
    val taxRateText: String,
    val discountRateText: String,
    val lineTotalText: String?,
    val versionName: String,
    val status: QuoteStatus,
    val notes: String,
    val projectId: String?,
    val projectName: String?,
)

@Immutable
data class QuoteSummaryUi(
    val totalAmountText: String? = "0",
    val invalidCount: Int = 0,
    val itemCount: Int = 0,
)

@Immutable
data class LaborRowUi(
    val id: String,
    val dateText: String,
    val workersText: String,
    val hoursText: String,
    val workloadText: String?,
    val unitRateText: String,
    val lineAmountText: String?,
    val workloadUnit: LaborWorkloadUnit,
    val workType: String,
    val teamName: String,
    val isSettled: Boolean,
    val note: String,
    val projectId: String?,
    val projectName: String?,
)

@Immutable
data class LaborSummaryUi(
    val totalAmountText: String? = "0",
    val settledAmountText: String? = "0",
    val unsettledAmountText: String? = "0",
    val unpricedCount: Int = 0,
    val unspecifiedUnitCount: Int = 0,
    val invalidCount: Int = 0,
    val itemCount: Int = 0,
)

@Immutable
data class MaterialFormState(
    val editingId: String? = null,
    val name: String = "",
    val quantityInput: String = "",
    val unit: String = "",
    val unitPriceInput: String = "",
    val specification: String = "",
    val brand: String = "",
    val supplier: String = "",
    val purchaseStatus: MaterialPurchaseStatus = MaterialPurchaseStatus.NOT_PURCHASED,
    val arrivalDateInput: String = "",
    val originalArrivalDateRaw: String = "",
    val projectId: String? = null,
    val nameError: Boolean = false,
    val quantityError: Boolean = false,
    val unitPriceError: Boolean = false,
    val arrivalDateError: Boolean = false,
)

@Immutable
data class QuoteFormState(
    val editingId: String? = null,
    val name: String = "",
    val quantityInput: String = "",
    val unit: String = "",
    val unitPriceInput: String = "",
    val taxRateInput: String = "0",
    val discountRateInput: String = "0",
    val versionName: String = "V1",
    val status: QuoteStatus = QuoteStatus.DRAFT,
    val notes: String = "",
    val projectId: String? = null,
    val nameError: Boolean = false,
    val quantityError: Boolean = false,
    val unitPriceError: Boolean = false,
    val taxRateError: Boolean = false,
    val discountRateError: Boolean = false,
)

@Immutable
data class LaborFormState(
    val editingId: String? = null,
    val dateInput: String = "",
    val originalDateRaw: String = "",
    val workersInput: String = "",
    val hoursInput: String = "",
    val unitRateInput: String = "",
    val workloadUnit: LaborWorkloadUnit = LaborWorkloadUnit.WORKDAY,
    val workType: String = "",
    val teamName: String = "",
    val isSettled: Boolean = false,
    val note: String = "",
    val projectId: String? = null,
    val dateError: Boolean = false,
    val workersError: Boolean = false,
    val hoursError: Boolean = false,
    val unitRateError: Boolean = false,
)

sealed interface PendingChecklistDelete {
    val id: String
    val label: String

    data class Material(override val id: String, override val label: String) : PendingChecklistDelete
    data class Quote(override val id: String, override val label: String) : PendingChecklistDelete
    data class Labor(override val id: String, override val label: String) : PendingChecklistDelete
}

@Immutable
data class ChecklistsUiState(
    val selectedTab: ChecklistTab = ChecklistTab.MATERIALS,
    val selectedProjectId: String? = null,
    val projects: List<ChecklistProjectOption> = emptyList(),
    val materials: List<MaterialRowUi> = emptyList(),
    val materialSummary: MaterialSummaryUi = MaterialSummaryUi(),
    val quotes: List<QuoteRowUi> = emptyList(),
    val quoteSummary: QuoteSummaryUi = QuoteSummaryUi(),
    val laborRecords: List<LaborRowUi> = emptyList(),
    val laborSummary: LaborSummaryUi = LaborSummaryUi(),
    val materialForm: MaterialFormState? = null,
    val quoteForm: QuoteFormState? = null,
    val laborForm: LaborFormState? = null,
    val pendingDelete: PendingChecklistDelete? = null,
    val isSaving: Boolean = false,
    val saveError: Boolean = false,
    val readStatus: ChecklistReadStatus = ChecklistReadStatus.LOADING,
)

private data class ChecklistRead<T>(
    val status: ChecklistReadStatus,
    val rows: List<T> = emptyList(),
)

private data class ChecklistsControlState(
    val selectedTab: ChecklistTab = ChecklistTab.MATERIALS,
    val selectedProjectId: String? = null,
    val materialForm: MaterialFormState? = null,
    val quoteForm: QuoteFormState? = null,
    val laborForm: LaborFormState? = null,
    val pendingDelete: PendingChecklistDelete? = null,
    val isSaving: Boolean = false,
    val saveError: Boolean = false,
)

class ChecklistsViewModel(
    private val materialItemDao: MaterialItemDao,
    private val quoteItemDao: QuoteItemDao,
    private val laborRecordDao: LaborRecordDao,
    private val projectDao: ProjectDao,
) : ViewModel() {

    private val controlState = MutableStateFlow(ChecklistsControlState())
    private val readAttempt = MutableStateFlow(0)

    fun retryRead() {
        readAttempt.update { it + 1 }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private fun <T> Flow<List<T>>.withReadStatus(): Flow<ChecklistRead<T>> = readAttempt.flatMapLatest {
        map { ChecklistRead(ChecklistReadStatus.READY, it) }
            .onStart { emit(ChecklistRead(ChecklistReadStatus.LOADING)) }
            .catch { error ->
                if (error !is Exception || error is CancellationException) throw error
                emit(ChecklistRead(ChecklistReadStatus.FAILED))
            }
    }

    @Volatile
    private var latestMaterialsById: Map<String, MaterialItem> = emptyMap()

    @Volatile
    private var latestQuotesById: Map<String, QuoteItem> = emptyMap()

    @Volatile
    private var latestLaborById: Map<String, LaborRecord> = emptyMap()

    val uiState: StateFlow<ChecklistsUiState> = combine(
        materialItemDao.observeAll().map { rows -> rows.map { it.toDomain() } }.withReadStatus(),
        quoteItemDao.observeAll().map { rows -> rows.map { it.toDomain() } }.withReadStatus(),
        laborRecordDao.observeAll().map { rows -> rows.map { it.toDomain() } }.withReadStatus(),
        projectDao.observeAll().map { rows -> rows.map { ChecklistProjectOption(it.id, it.name) } }.withReadStatus(),
        controlState,
    ) { materialRead, quoteRead, laborRead, projectRead, control ->
        val projects = projectRead.rows
        val projectNames = projects.associate { it.id to it.name }
        val allMaterials = materialRead.rows
        val allQuotes = quoteRead.rows
        val allLabor = laborRead.rows
        val tabStatus = when (control.selectedTab) {
            ChecklistTab.MATERIALS -> materialRead.status
            ChecklistTab.QUOTES -> quoteRead.status
            ChecklistTab.LABOR -> laborRead.status
        }
        val readStatus = when {
            tabStatus == ChecklistReadStatus.FAILED || projectRead.status == ChecklistReadStatus.FAILED ->
                ChecklistReadStatus.FAILED
            projectRead.status == ChecklistReadStatus.LOADING -> ChecklistReadStatus.LOADING
            else -> tabStatus
        }

        latestMaterialsById = allMaterials.associateBy { it.id }
        latestQuotesById = allQuotes.associateBy { it.id }
        latestLaborById = allLabor.associateBy { it.id }

        val filterProjectId = control.selectedProjectId

        val filteredMaterials = if (filterProjectId == null) {
            allMaterials
        } else {
            allMaterials.filter { it.projectId == filterProjectId }
        }
        val filteredQuotes = if (filterProjectId == null) {
            allQuotes
        } else {
            allQuotes.filter { it.projectId == filterProjectId }
        }
        val filteredLabor = if (filterProjectId == null) {
            allLabor
        } else {
            allLabor.filter { it.projectId == filterProjectId }
        }

        val matSummary = MaterialMetrics.summarize(filteredMaterials)
        val quoteSummary = QuoteMetrics.summarize(filteredQuotes)
        val laborSummary = LaborMetrics.summarize(filteredLabor)

        ChecklistsUiState(
            selectedTab = control.selectedTab,
            selectedProjectId = control.selectedProjectId,
            projects = projects,
            materials = filteredMaterials.map { item ->
                MaterialRowUi(
                    id = item.id,
                    name = item.name,
                    quantityText = item.quantity.rawText,
                    unit = item.unit,
                    unitPriceText = item.unitPrice.rawText,
                    lineTotalText = MaterialMetrics.lineTotal(item)?.toCleanPlainString(),
                    specification = item.specification,
                    brand = item.brand,
                    supplier = item.supplier,
                    purchaseStatus = item.purchaseStatus,
                    arrivalDateText = item.arrivalDate.rawText,
                    projectId = item.projectId,
                    projectName = item.projectId?.let(projectNames::get),
                )
            },
            materialSummary = MaterialSummaryUi(
                pricedSubtotalText = matSummary.pricedSubtotal.toCleanPlainString(),
                totalAmountText = matSummary.totalAmount?.toCleanPlainString(),
                unpricedCount = matSummary.unpricedCount,
                invalidCount = matSummary.invalidCount,
                itemCount = filteredMaterials.size,
            ),
            quotes = filteredQuotes.map { item ->
                QuoteRowUi(
                    id = item.id,
                    name = item.name,
                    quantityText = item.quantity.rawText,
                    unit = item.unit,
                    unitPriceText = item.unitPrice.rawText,
                    taxRateText = item.taxRate.rawText,
                    discountRateText = item.discountRate.rawText,
                    lineTotalText = QuoteMetrics.lineTotal(item)?.toCleanPlainString(),
                    versionName = item.versionName,
                    status = item.status,
                    notes = item.notes,
                    projectId = item.projectId,
                    projectName = item.projectId?.let(projectNames::get),
                )
            },
            quoteSummary = QuoteSummaryUi(
                totalAmountText = quoteSummary.totalAmount?.toCleanPlainString(),
                invalidCount = quoteSummary.invalidCount,
                itemCount = filteredQuotes.size,
            ),
            laborRecords = filteredLabor.map { record ->
                LaborRowUi(
                    id = record.id,
                    dateText = record.date.rawText,
                    workersText = record.workers.rawText,
                    hoursText = record.hours.rawText,
                    workloadText = LaborMetrics.workload(record)?.toCleanPlainString(),
                    unitRateText = record.unitRate.rawText,
                    lineAmountText = LaborMetrics.lineAmount(record)?.toCleanPlainString(),
                    workloadUnit = record.workloadUnit,
                    workType = record.workType,
                    teamName = record.teamName,
                    isSettled = record.isSettled,
                    note = record.note,
                    projectId = record.projectId,
                    projectName = record.projectId?.let(projectNames::get),
                )
            },
            laborSummary = LaborSummaryUi(
                totalAmountText = laborSummary.totalAmount?.toCleanPlainString(),
                settledAmountText = laborSummary.settledAmount?.toCleanPlainString(),
                unsettledAmountText = laborSummary.unsettledAmount?.toCleanPlainString(),
                unpricedCount = laborSummary.unpricedCount,
                unspecifiedUnitCount = laborSummary.unspecifiedUnitCount,
                invalidCount = laborSummary.invalidCount,
                itemCount = filteredLabor.size,
            ),
            materialForm = control.materialForm,
            quoteForm = control.quoteForm,
            laborForm = control.laborForm,
            pendingDelete = control.pendingDelete,
            isSaving = control.isSaving,
            saveError = control.saveError,
            readStatus = readStatus,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = ChecklistsUiState(),
    )

    fun selectTab(tab: ChecklistTab) {
        controlState.update { it.copy(selectedTab = tab) }
    }

    fun selectProjectFilter(projectId: String?) {
        controlState.update { it.copy(selectedProjectId = projectId) }
    }

    fun openAddForCurrentTab() {
        when (controlState.value.selectedTab) {
            ChecklistTab.MATERIALS -> openCreateMaterial()
            ChecklistTab.QUOTES -> openCreateQuote()
            ChecklistTab.LABOR -> openCreateLabor()
        }
    }

    // --- Materials ---

    fun openCreateMaterial() {
        controlState.update { state ->
            state.copy(
                materialForm = MaterialFormState(projectId = state.selectedProjectId),
                quoteForm = null,
                laborForm = null,
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun openEditMaterial(id: String) {
        val existing = latestMaterialsById[id] ?: return
        controlState.update {
            it.copy(
                materialForm = MaterialFormState(
                    editingId = existing.id,
                    name = existing.name,
                    quantityInput = existing.quantity.rawText,
                    unit = existing.unit,
                    unitPriceInput = existing.unitPrice.rawText,
                    specification = existing.specification,
                    brand = existing.brand,
                    supplier = existing.supplier,
                    purchaseStatus = existing.purchaseStatus,
                    arrivalDateInput = existing.arrivalDate.rawText,
                    originalArrivalDateRaw = existing.arrivalDate.rawText,
                    projectId = existing.projectId,
                ),
                quoteForm = null,
                laborForm = null,
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun updateMaterialForm(transform: (MaterialFormState) -> MaterialFormState) {
        controlState.update { state ->
            val current = state.materialForm ?: return@update state
            state.copy(materialForm = transform(current), saveError = false)
        }
    }

    fun dismissMaterialDialog() {
        controlState.update { it.copy(materialForm = null, isSaving = false, saveError = false) }
    }

    fun saveMaterial() {
        val current = controlState.value
        val form = current.materialForm ?: return
        if (current.isSaving) return

        val trimmedName = form.name.trim()
        val nameError = trimmedName.isEmpty()
        val (quantityDecimal, quantityValid) = parseRequiredNonNegativeDecimal(form.quantityInput)
        val (unitPriceDecimal, unitPriceValid) = parseOptionalNonNegativeDecimal(form.unitPriceInput)

        val trimmedArrival = form.arrivalDateInput.trim()
        val arrivalDateChanged = form.editingId == null || trimmedArrival != form.originalArrivalDateRaw
        val arrivalValid = !arrivalDateChanged ||
            trimmedArrival.isEmpty() ||
            BusinessDateText(trimmedArrival).isResolved

        if (nameError || !quantityValid || !unitPriceValid || !arrivalValid) {
            controlState.update {
                it.copy(
                    materialForm = form.copy(
                        nameError = nameError,
                        quantityError = !quantityValid,
                        unitPriceError = !unitPriceValid,
                        arrivalDateError = !arrivalValid,
                    ),
                )
            }
            return
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        viewModelScope.launch {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { materialItemDao.getById(it) }
                val existingDomain = existingEntity?.toDomain()

                val resolvedArrivalDate = when {
                    existingDomain != null && !arrivalDateChanged -> existingDomain.arrivalDate
                    trimmedArrival.isEmpty() -> BusinessDateText.EMPTY
                    else -> BusinessDateText(trimmedArrival)
                }

                val item = (existingDomain?.copy(
                    name = trimmedName,
                    quantity = quantityDecimal,
                    unit = form.unit.trim(),
                    unitPrice = unitPriceDecimal,
                    specification = form.specification.trim(),
                    brand = form.brand.trim(),
                    supplier = form.supplier.trim(),
                    purchaseStatus = form.purchaseStatus,
                    arrivalDate = resolvedArrivalDate,
                    projectId = form.projectId,
                ) ?: MaterialItem(
                    id = editingId ?: randomSitekeeperUuid(),
                    name = trimmedName,
                    quantity = quantityDecimal,
                    unit = form.unit.trim(),
                    unitPrice = unitPriceDecimal,
                    specification = form.specification.trim(),
                    brand = form.brand.trim(),
                    supplier = form.supplier.trim(),
                    purchaseStatus = form.purchaseStatus,
                    arrivalDate = resolvedArrivalDate,
                    projectId = form.projectId,
                ))

                materialItemDao.upsert(item.toEntity(position = existingEntity?.position ?: 0))
                controlState.update {
                    it.copy(materialForm = null, isSaving = false, saveError = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun updateMaterialStatus(id: String, status: MaterialPurchaseStatus) {
        viewModelScope.launch {
            try {
                val entity = materialItemDao.getById(id) ?: return@launch
                val updated = entity.toDomain().copy(purchaseStatus = status)
                materialItemDao.upsert(updated.toEntity(position = entity.position))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI resilient
            }
        }
    }

    // --- Quotes ---

    fun openCreateQuote() {
        controlState.update { state ->
            state.copy(
                materialForm = null,
                quoteForm = QuoteFormState(projectId = state.selectedProjectId),
                laborForm = null,
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun openEditQuote(id: String) {
        val existing = latestQuotesById[id] ?: return
        controlState.update {
            it.copy(
                materialForm = null,
                quoteForm = QuoteFormState(
                    editingId = existing.id,
                    name = existing.name,
                    quantityInput = existing.quantity.rawText,
                    unit = existing.unit,
                    unitPriceInput = existing.unitPrice.rawText,
                    taxRateInput = existing.taxRate.rawText,
                    discountRateInput = existing.discountRate.rawText,
                    versionName = existing.versionName,
                    status = existing.status,
                    notes = existing.notes,
                    projectId = existing.projectId,
                ),
                laborForm = null,
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun updateQuoteForm(transform: (QuoteFormState) -> QuoteFormState) {
        controlState.update { state ->
            val current = state.quoteForm ?: return@update state
            state.copy(quoteForm = transform(current), saveError = false)
        }
    }

    fun dismissQuoteDialog() {
        controlState.update { it.copy(quoteForm = null, isSaving = false, saveError = false) }
    }

    fun saveQuote() {
        val current = controlState.value
        val form = current.quoteForm ?: return
        if (current.isSaving) return

        val trimmedName = form.name.trim()
        val nameError = trimmedName.isEmpty()
        val (quantityDecimal, quantityValid) = parseRequiredNonNegativeDecimal(form.quantityInput)
        val (unitPriceDecimal, unitPriceValid) = parseRequiredNonNegativeDecimal(form.unitPriceInput)
        val (taxDecimal, taxValid) = parseOptionalNonNegativeDecimal(
            input = form.taxRateInput,
            emptyDefault = DecimalText.ZERO,
        )
        val (discountDecimal, discountValid) = parseOptionalNonNegativeDecimal(
            input = form.discountRateInput,
            emptyDefault = DecimalText.ZERO,
        )

        if (nameError || !quantityValid || !unitPriceValid || !taxValid || !discountValid) {
            controlState.update {
                it.copy(
                    quoteForm = form.copy(
                        nameError = nameError,
                        quantityError = !quantityValid,
                        unitPriceError = !unitPriceValid,
                        taxRateError = !taxValid,
                        discountRateError = !discountValid,
                    ),
                )
            }
            return
        }

        val resolvedVersion = form.versionName.trim().ifEmpty { "V1" }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        viewModelScope.launch {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { quoteItemDao.getById(it) }
                val existingDomain = existingEntity?.toDomain()

                val item = (existingDomain?.copy(
                    name = trimmedName,
                    quantity = quantityDecimal,
                    unit = form.unit.trim(),
                    unitPrice = unitPriceDecimal,
                    taxRate = taxDecimal,
                    discountRate = discountDecimal,
                    versionName = resolvedVersion,
                    status = form.status,
                    notes = form.notes.trim(),
                    projectId = form.projectId,
                ) ?: QuoteItem(
                    id = editingId ?: randomSitekeeperUuid(),
                    name = trimmedName,
                    quantity = quantityDecimal,
                    unit = form.unit.trim(),
                    unitPrice = unitPriceDecimal,
                    taxRate = taxDecimal,
                    discountRate = discountDecimal,
                    versionName = resolvedVersion,
                    status = form.status,
                    notes = form.notes.trim(),
                    projectId = form.projectId,
                ))

                quoteItemDao.upsert(item.toEntity(position = existingEntity?.position ?: 0))
                controlState.update {
                    it.copy(quoteForm = null, isSaving = false, saveError = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun updateQuoteStatus(id: String, status: QuoteStatus) {
        viewModelScope.launch {
            try {
                val entity = quoteItemDao.getById(id) ?: return@launch
                val updated = entity.toDomain().copy(status = status)
                quoteItemDao.upsert(updated.toEntity(position = entity.position))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI resilient
            }
        }
    }

    // --- Labor ---

    fun openCreateLabor() {
        controlState.update { state ->
            state.copy(
                materialForm = null,
                quoteForm = null,
                laborForm = LaborFormState(
                    dateInput = BusinessDateText.today().rawText,
                    workloadUnit = LaborWorkloadUnit.WORKDAY,
                    projectId = state.selectedProjectId,
                ),
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun openEditLabor(id: String) {
        val existing = latestLaborById[id] ?: return
        controlState.update {
            it.copy(
                materialForm = null,
                quoteForm = null,
                laborForm = LaborFormState(
                    editingId = existing.id,
                    dateInput = existing.date.rawText,
                    originalDateRaw = existing.date.rawText,
                    workersInput = existing.workers.rawText,
                    hoursInput = existing.hours.rawText,
                    unitRateInput = existing.unitRate.rawText,
                    workloadUnit = existing.workloadUnit,
                    workType = existing.workType,
                    teamName = existing.teamName,
                    isSettled = existing.isSettled,
                    note = existing.note,
                    projectId = existing.projectId,
                ),
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun updateLaborForm(transform: (LaborFormState) -> LaborFormState) {
        controlState.update { state ->
            val current = state.laborForm ?: return@update state
            state.copy(laborForm = transform(current), saveError = false)
        }
    }

    fun dismissLaborDialog() {
        controlState.update { it.copy(laborForm = null, isSaving = false, saveError = false) }
    }

    fun saveLabor() {
        val current = controlState.value
        val form = current.laborForm ?: return
        if (current.isSaving) return

        val trimmedDate = form.dateInput.trim()
        val dateChanged = form.editingId == null || trimmedDate != form.originalDateRaw
        val dateValid = !dateChanged ||
            (trimmedDate.isNotEmpty() && BusinessDateText(trimmedDate).isResolved)

        val (workersDecimal, workersValid) = parseOptionalNonNegativeDecimal(form.workersInput)
        val (hoursDecimal, hoursValid) = parseRequiredNonNegativeDecimal(form.hoursInput)
        val (unitRateDecimal, unitRateValid) = parseOptionalNonNegativeDecimal(form.unitRateInput)

        if (!dateValid || !workersValid || !hoursValid || !unitRateValid) {
            controlState.update {
                it.copy(
                    laborForm = form.copy(
                        dateError = !dateValid,
                        workersError = !workersValid,
                        hoursError = !hoursValid,
                        unitRateError = !unitRateValid,
                    ),
                )
            }
            return
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        viewModelScope.launch {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { laborRecordDao.getById(it) }
                val existingDomain = existingEntity?.toDomain()

                val resolvedDate = when {
                    existingDomain != null && !dateChanged -> existingDomain.date
                    else -> BusinessDateText(trimmedDate)
                }

                val record = (existingDomain?.copy(
                    date = resolvedDate,
                    workers = workersDecimal,
                    hours = hoursDecimal,
                    unitRate = unitRateDecimal,
                    workloadUnit = form.workloadUnit,
                    workType = form.workType.trim(),
                    teamName = form.teamName.trim(),
                    isSettled = form.isSettled,
                    note = form.note.trim(),
                    projectId = form.projectId,
                ) ?: LaborRecord(
                    id = editingId ?: randomSitekeeperUuid(),
                    date = resolvedDate,
                    workers = workersDecimal,
                    hours = hoursDecimal,
                    unitRate = unitRateDecimal,
                    workloadUnit = form.workloadUnit,
                    workType = form.workType.trim(),
                    teamName = form.teamName.trim(),
                    isSettled = form.isSettled,
                    note = form.note.trim(),
                    projectId = form.projectId,
                ))

                laborRecordDao.upsert(record.toEntity(position = existingEntity?.position ?: 0))
                controlState.update {
                    it.copy(laborForm = null, isSaving = false, saveError = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun toggleLaborSettled(id: String) {
        viewModelScope.launch {
            try {
                val entity = laborRecordDao.getById(id) ?: return@launch
                val existing = entity.toDomain()
                val updated = existing.copy(isSettled = !existing.isSettled)
                laborRecordDao.upsert(updated.toEntity(position = entity.position))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI resilient
            }
        }
    }

    // --- Delete ---

    fun requestDelete(target: PendingChecklistDelete) {
        controlState.update { it.copy(pendingDelete = target) }
    }

    fun dismissDeleteDialog() {
        controlState.update { it.copy(pendingDelete = null) }
    }

    fun confirmDelete() {
        val target = controlState.value.pendingDelete ?: return
        controlState.update { it.copy(pendingDelete = null) }
        viewModelScope.launch {
            try {
                when (target) {
                    is PendingChecklistDelete.Material -> materialItemDao.deleteById(target.id)
                    is PendingChecklistDelete.Quote -> quoteItemDao.deleteById(target.id)
                    is PendingChecklistDelete.Labor -> laborRecordDao.deleteById(target.id)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI resilient
            }
        }
    }

    private fun parseRequiredNonNegativeDecimal(input: String): Pair<DecimalText, Boolean> {
        if (input.trim().isEmpty()) return DecimalText.EMPTY to false
        return parseOptionalNonNegativeDecimal(input)
    }

    private fun parseOptionalNonNegativeDecimal(
        input: String,
        emptyDefault: DecimalText = DecimalText.EMPTY,
    ): Pair<DecimalText, Boolean> {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return emptyDefault to true
        val parsed = DecimalText.fromUserInput(trimmed)
        return if (parsed.nonNegativeBigDecimalOrNull() != null) {
            parsed to true
        } else {
            DecimalText.EMPTY to false
        }
    }

    companion object {
        fun factory(
            materialItemDao: MaterialItemDao,
            quoteItemDao: QuoteItemDao,
            laborRecordDao: LaborRecordDao,
            projectDao: ProjectDao,
        ): ViewModelProvider.Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                require(modelClass.isAssignableFrom(ChecklistsViewModel::class.java))
                return ChecklistsViewModel(
                    materialItemDao = materialItemDao,
                    quoteItemDao = quoteItemDao,
                    laborRecordDao = laborRecordDao,
                    projectDao = projectDao,
                ) as T
            }
        }
    }
}
