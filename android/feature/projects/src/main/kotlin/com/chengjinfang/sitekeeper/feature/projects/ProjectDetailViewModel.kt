package com.chengjinfang.sitekeeper.feature.projects

import android.content.Context
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.backup.BackupPathSecurity
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.DailyLogDao
import com.chengjinfang.sitekeeper.core.database.ProgressTaskDao
import com.chengjinfang.sitekeeper.core.database.ProjectContactDao
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectDocumentDao
import com.chengjinfang.sitekeeper.core.database.ProjectDrawingDao
import com.chengjinfang.sitekeeper.core.database.ProjectFinancialRecordDao
import com.chengjinfang.sitekeeper.core.database.SiteTodoDao
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.database.toLinkEntities
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.file.AttachmentImportException
import com.chengjinfang.sitekeeper.core.file.ImportedAttachment
import com.chengjinfang.sitekeeper.core.file.isPdfExtension
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.DrawingIssueStatus
import com.chengjinfang.sitekeeper.core.model.LogPhoto
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectContact
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentStatusHistoryEntry
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.ProjectDrawingFileAvailabilityStatus
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialCategory
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialDirection
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialMetrics
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.SiteTodoReview
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewOutcome
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewRecord
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewStatus
import com.chengjinfang.sitekeeper.core.model.nonNegativeBigDecimalOrNull
import com.chengjinfang.sitekeeper.core.model.randomSitekeeperUuid
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import java.io.InputStream
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

private data class ProjectPrimarySnapshot(
    val project: Project?,
    val dailyLogs: List<DailyLog>,
    val siteTodos: List<SiteTodo>,
    val progressTasks: List<ProgressTask>,
)

private data class ProjectSecondarySnapshot(
    val projectContacts: List<ProjectContact>,
    val allContacts: List<ProjectContact>,
    val financialRecords: List<ProjectFinancialRecord>,
    val drawings: List<ProjectDrawing>,
    val documents: List<ProjectDocument>,
)

private data class ProjectDetailControlState(
    val selectedSection: ProjectDetailSection = ProjectDetailSection.OVERVIEW,
    val siteTodoFilter: SiteTodoFilter = SiteTodoFilter.ALL,
    val financialFilter: ProjectFinancialFilter = ProjectFinancialFilter.ALL,
    val isSaving: Boolean = false,
    val isImportingAttachment: Boolean = false,
    val saveError: Boolean = false,
    val attachmentError: AttachmentError? = null,
    val isDeleted: Boolean = false,
    val editProjectForm: ProjectEditFormState? = null,
    val dailyLogForm: DailyLogFormState? = null,
    val siteTodoForm: SiteTodoFormState? = null,
    val siteTodoReviewForm: SiteTodoReviewFormState? = null,
    val progressTaskForm: ProgressTaskFormState? = null,
    val projectContactForm: ProjectContactFormState? = null,
    val isLinkContactDialogOpen: Boolean = false,
    val financialRecordForm: FinancialRecordFormState? = null,
    val drawingForm: ProjectDrawingFormState? = null,
    val documentForm: ProjectDocumentFormState? = null,
    val documentStatusForm: ProjectDocumentStatusFormState? = null,
    val pendingDeleteTarget: ProjectDetailDeleteTarget? = null,
)

private sealed interface DecimalParseResult {
    data object Empty : DecimalParseResult
    data class Valid(val value: DecimalText) : DecimalParseResult
    data object Invalid : DecimalParseResult
}

class ProjectDetailViewModel(
    private val projectId: String,
    private val projectDao: ProjectDao,
    private val dailyLogDao: DailyLogDao,
    private val siteTodoDao: SiteTodoDao,
    private val progressTaskDao: ProgressTaskDao,
    private val projectContactDao: ProjectContactDao,
    private val projectFinancialRecordDao: ProjectFinancialRecordDao,
    private val projectDrawingDao: ProjectDrawingDao,
    private val projectDocumentDao: ProjectDocumentDao,
    private val attachmentStorage: AppAttachmentStorage,
    private val backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
) : ViewModel() {

    private val controlState = MutableStateFlow(ProjectDetailControlState())

    private val primarySnapshotFlow = combine(
        projectDao.observeById(projectId).catch { emit(null) },
        dailyLogDao.observeByProject(projectId).catch { emit(emptyList()) },
        siteTodoDao.observeByProject(projectId).catch { emit(emptyList()) },
        progressTaskDao.observeByProject(projectId).catch { emit(emptyList()) },
    ) { projectEntity, logs, todos, tasks ->
        ProjectPrimarySnapshot(
            project = projectEntity?.toDomain(),
            dailyLogs = logs.map { it.toDomain() },
            siteTodos = todos.map { it.toDomain() },
            progressTasks = tasks.map { it.toDomain() },
        )
    }

    private val secondarySnapshotFlow = combine(
        projectContactDao.observeByProject(projectId).catch { emit(emptyList()) },
        projectContactDao.observeAll().catch { emit(emptyList()) },
        projectFinancialRecordDao.observeByProject(projectId).catch { emit(emptyList()) },
        projectDrawingDao.observeByProject(projectId).catch { emit(emptyList()) },
        projectDocumentDao.observeByProject(projectId).catch { emit(emptyList()) },
    ) { projectContacts, allContacts, financialRecords, drawings, documents ->
        ProjectSecondarySnapshot(
            projectContacts = projectContacts.map { it.toDomain() },
            allContacts = allContacts.map { it.toDomain() },
            financialRecords = financialRecords.map { it.toDomain() },
            drawings = drawings.map { it.toDomain() },
            documents = documents.map { it.toDomain() },
        )
    }

    val uiState: StateFlow<ProjectDetailUiState> = combine(
        primarySnapshotFlow,
        secondarySnapshotFlow,
        controlState,
    ) { primary, secondary, control ->
        val filteredTodos = when (control.siteTodoFilter) {
            SiteTodoFilter.ALL -> primary.siteTodos
            SiteTodoFilter.OPEN -> primary.siteTodos.filter { !it.isDone }
            SiteTodoFilter.DONE -> primary.siteTodos.filter { it.isDone }
        }
        val filteredFinancials = when (control.financialFilter) {
            ProjectFinancialFilter.ALL -> secondary.financialRecords
            ProjectFinancialFilter.ACTIVE ->
                secondary.financialRecords.filter { it.status == ProjectFinancialStatus.ACTIVE }
            ProjectFinancialFilter.DRAFT ->
                secondary.financialRecords.filter { it.status == ProjectFinancialStatus.DRAFT }
            ProjectFinancialFilter.ARCHIVED ->
                secondary.financialRecords.filter { it.status == ProjectFinancialStatus.ARCHIVED }
        }
        val linkedContactIds = secondary.projectContacts.mapTo(HashSet()) { it.id }
        val linkableContacts = secondary.allContacts.filter {
            !it.isLinked(projectId) && it.id !in linkedContactIds
        }

        ProjectDetailUiState(
            isLoading = false,
            isDeleted = control.isDeleted,
            isSaving = control.isSaving,
            isImportingAttachment = control.isImportingAttachment,
            saveError = control.saveError,
            attachmentError = control.attachmentError,
            selectedSection = control.selectedSection,
            project = primary.project,
            financialMetrics = computeFinancialMetrics(primary.project, secondary.financialRecords),
            dailyLogs = primary.dailyLogs,
            allSiteTodos = primary.siteTodos,
            filteredSiteTodos = filteredTodos,
            siteTodoFilter = control.siteTodoFilter,
            progressTasks = primary.progressTasks,
            projectContacts = secondary.projectContacts,
            linkableContacts = linkableContacts,
            allFinancialRecords = secondary.financialRecords,
            filteredFinancialRecords = filteredFinancials,
            financialFilter = control.financialFilter,
            drawings = secondary.drawings,
            documents = secondary.documents,
            editProjectForm = control.editProjectForm,
            dailyLogForm = control.dailyLogForm,
            siteTodoForm = control.siteTodoForm,
            siteTodoReviewForm = control.siteTodoReviewForm,
            progressTaskForm = control.progressTaskForm,
            projectContactForm = control.projectContactForm,
            isLinkContactDialogOpen = control.isLinkContactDialogOpen,
            financialRecordForm = control.financialRecordForm,
            drawingForm = control.drawingForm,
            documentForm = control.documentForm,
            documentStatusForm = control.documentStatusForm,
            pendingDeleteTarget = control.pendingDeleteTarget,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = ProjectDetailUiState(isLoading = true),
    )

    fun selectSection(section: ProjectDetailSection) {
        controlState.update { it.copy(selectedSection = section, saveError = false) }
    }

    fun clearAttachmentError() {
        controlState.update { it.copy(attachmentError = null) }
    }

    fun reportAttachmentError(error: AttachmentError) {
        controlState.update { it.copy(attachmentError = error) }
    }

    // region Overview: Status & Edit & Delete

    fun updateProjectStatus(status: ProjectStatus) {
        runSaveMutation {
            val existingEntity = projectDao.getById(projectId) ?: return@runSaveMutation
            val updated = existingEntity.toDomain().copy(status = status)
            projectDao.upsert(updated.toEntity(position = existingEntity.position))
            controlState.update { it.copy(isSaving = false, saveError = false) }
        }
    }

    fun openEditProject() {
        val current = uiState.value.project
        if (current != null) {
            controlState.update {
                it.copy(editProjectForm = current.toEditFormState(), saveError = false)
            }
            return
        }
        viewModelScope.launch {
            val fetched = projectDao.getById(projectId)?.toDomain() ?: return@launch
            controlState.update {
                it.copy(editProjectForm = fetched.toEditFormState(), saveError = false)
            }
        }
    }

    fun dismissEditProject() {
        controlState.update {
            it.copy(editProjectForm = null, isSaving = false, saveError = false)
        }
    }

    fun updateEditProjectForm(transform: (ProjectEditFormState) -> ProjectEditFormState) {
        controlState.update { state ->
            val current = state.editProjectForm ?: return@update state
            state.copy(editProjectForm = transform(current), saveError = false)
        }
    }

    fun saveEditProject() {
        val form = controlState.value.editProjectForm ?: return
        if (controlState.value.isSaving) return

        val trimmedName = form.name.trim()
        val nameError = trimmedName.isEmpty()

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val existingEntity = projectDao.getById(projectId)
                if (existingEntity == null) {
                    controlState.update { it.copy(isSaving = false, saveError = true) }
                    return@launchMutation
                }
                val existing = existingEntity.toDomain()

                val parsedStart = parseDateInput(form.startDateInput, existing.startDate)
                val parsedEnd = parseDateInput(form.expectedEndDateInput, existing.expectedEndDate)
                val parsedContract = parseOptionalNonNegativeDecimal(form.contractAmountInput, existing.contractAmount)
                val parsedPaid = parseOptionalNonNegativeDecimal(form.paidAmountInput, existing.paidAmount)
                val parsedMaterial = parseOptionalNonNegativeDecimal(form.materialCostInput, existing.materialCost)
                val parsedLabor = parseOptionalNonNegativeDecimal(form.laborCostInput, existing.laborCost)

                val startDateError = parsedStart == null
                val expectedEndDateError = parsedEnd == null
                val contractAmountError = parsedContract is DecimalParseResult.Invalid
                val paidAmountError = parsedPaid is DecimalParseResult.Invalid
                val materialCostError = parsedMaterial is DecimalParseResult.Invalid
                val laborCostError = parsedLabor is DecimalParseResult.Invalid

                if (
                    nameError ||
                    startDateError ||
                    expectedEndDateError ||
                    contractAmountError ||
                    paidAmountError ||
                    materialCostError ||
                    laborCostError
                ) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            editProjectForm = state.editProjectForm?.copy(
                                nameError = nameError,
                                startDateError = startDateError,
                                expectedEndDateError = expectedEndDateError,
                                contractAmountError = contractAmountError,
                                paidAmountError = paidAmountError,
                                materialCostError = materialCostError,
                                laborCostError = laborCostError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val updated = existing.copy(
                    name = trimmedName,
                    location = form.location.trim(),
                    status = form.status,
                    customerName = form.customerName.trim(),
                    customerPhone = form.customerPhone.trim(),
                    managerName = form.managerName.trim(),
                    startDate = parsedStart!!,
                    expectedEndDate = parsedEnd!!,
                    contractAmount = (parsedContract as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY,
                    paidAmount = (parsedPaid as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY,
                    paymentStatus = form.paymentStatus,
                    materialCost = (parsedMaterial as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY,
                    laborCost = (parsedLabor as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY,
                )
                projectDao.upsert(updated.toEntity(position = existingEntity.position))
                controlState.update {
                    it.copy(editProjectForm = null, isSaving = false, saveError = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun requestDeleteProject() {
        val project = uiState.value.project
        controlState.update {
            it.copy(
                pendingDeleteTarget = ProjectDetailDeleteTarget.ProjectItem(
                    id = projectId,
                    name = project?.name.orEmpty(),
                ),
            )
        }
    }

    // endregion

    // region Daily Logs

    fun openDailyLogForm(log: DailyLog? = null) {
        val form = if (log == null) {
            DailyLogFormState(dateInput = BusinessDateText.today().rawText)
        } else {
            DailyLogFormState(
                editingId = log.id,
                dateInput = log.date.rawText,
                weather = log.weather,
                workersInput = log.workers.rawText,
                content = log.content,
                safety = log.safety,
                materials = log.materials,
                qualityIssue = log.qualityIssue,
                rectification = log.rectification,
                tomorrowPlan = log.tomorrowPlan,
                confirmer = log.confirmer,
                photos = log.photoAttachments,
            )
        }
        controlState.update { it.copy(dailyLogForm = form, saveError = false, attachmentError = null) }
    }

    fun dismissDailyLogForm() {
        val staged = controlState.value.dailyLogForm?.stagedImportedPhotoFileNames.orEmpty()
        controlState.update {
            it.copy(dailyLogForm = null, isSaving = false, saveError = false, attachmentError = null)
        }
        if (staged.isNotEmpty()) {
            viewModelScope.launch {
                staged.distinct().forEach { deletePhotoIfUnreferenced(it) }
            }
        }
    }

    fun updateDailyLogForm(transform: (DailyLogFormState) -> DailyLogFormState) {
        controlState.update { state ->
            val current = state.dailyLogForm ?: return@update state
            state.copy(dailyLogForm = transform(current), saveError = false)
        }
    }

    fun importDailyLogPhotoFromUri(context: Context, uri: Uri) {
        runAttachmentImport(
            importBlock = {
                attachmentStorage.importUri(
                    context = context,
                    bucket = AttachmentBucket.PHOTO,
                    uri = uri,
                )
            },
            onImported = ::applyImportedDailyLogPhoto,
        )
    }

    fun importDailyLogPhotoFromStream(
        inputStream: InputStream,
        originalName: String?,
        mimeType: String? = null,
    ) {
        runAttachmentImport(
            importBlock = {
                attachmentStorage.importStream(
                    bucket = AttachmentBucket.PHOTO,
                    inputStream = inputStream,
                    originalName = originalName,
                    mimeType = mimeType,
                )
            },
            onImported = ::applyImportedDailyLogPhoto,
        )
    }

    private suspend fun applyImportedDailyLogPhoto(imported: ImportedAttachment) {
        var orphanToCleanup: String? = null
        controlState.update { state ->
            orphanToCleanup = null
            val current = state.dailyLogForm
            if (current == null) {
                orphanToCleanup = imported.fileName
                return@update state.copy(isImportingAttachment = false)
            }
            val appended = LogPhoto(
                fileName = imported.fileName,
                note = current.pendingPhotoNote.trim(),
                tag = current.selectedPhotoTag,
            )
            state.copy(
                isImportingAttachment = false,
                attachmentError = null,
                dailyLogForm = current.copy(
                    photos = current.photos + appended,
                    pendingPhotoNote = "",
                    photosEdited = true,
                    stagedImportedPhotoFileNames = current.stagedImportedPhotoFileNames + imported.fileName,
                ),
            )
        }
        orphanToCleanup?.let { deletePhotoIfUnreferenced(it) }
    }

    fun removeDailyLogPhoto(photoId: String) {
        controlState.update { state ->
            val current = state.dailyLogForm ?: return@update state
            val nextPhotos = current.photos.filterNot { it.id == photoId }
            state.copy(
                dailyLogForm = current.copy(
                    photos = nextPhotos,
                    photosEdited = true,
                ),
                saveError = false,
            )
        }
    }

    fun saveDailyLog() {
        val form = controlState.value.dailyLogForm ?: return
        if (controlState.value.isSaving) return

        val trimmedContent = form.content.trim()
        val contentError = trimmedContent.isEmpty()

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { dailyLogDao.getById(it) }
                val existing = existingEntity?.toDomain()

                val parsedDate = parseDateInput(
                    input = form.dateInput,
                    previous = existing?.date ?: BusinessDateText.EMPTY,
                )?.takeIf { !it.isEmpty }
                val parsedWorkers = parseOptionalNonNegativeDecimal(
                    input = form.workersInput,
                    previous = existing?.workers ?: DecimalText.EMPTY,
                )

                val dateError = parsedDate == null
                val workersError = parsedWorkers is DecimalParseResult.Invalid

                if (contentError || dateError || workersError) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            dailyLogForm = state.dailyLogForm?.copy(
                                dateError = dateError,
                                workersError = workersError,
                                contentError = contentError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val workersDecimal = (parsedWorkers as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY
                val updated = if (existing != null) {
                    val keptLegacyPhoto = existing.photoFileName?.takeIf { legacy ->
                        form.photos.any { it.fileName == legacy }
                    }
                    val nextPhotos = if (form.photosEdited) form.photos else existing.photos
                    existing.copy(
                        date = parsedDate!!,
                        weather = form.weather.trim(),
                        content = trimmedContent,
                        workers = workersDecimal,
                        photoFileName = keptLegacyPhoto,
                        photos = nextPhotos,
                        safety = form.safety.trim(),
                        materials = form.materials.trim(),
                        qualityIssue = form.qualityIssue.trim(),
                        rectification = form.rectification.trim(),
                        tomorrowPlan = form.tomorrowPlan.trim(),
                        confirmer = form.confirmer.trim(),
                        projectId = existing.projectId ?: projectId,
                    )
                } else {
                    DailyLog(
                        id = randomSitekeeperUuid(),
                        date = parsedDate!!,
                        weather = form.weather.trim(),
                        content = trimmedContent,
                        workers = workersDecimal,
                        photos = form.photos,
                        safety = form.safety.trim(),
                        materials = form.materials.trim(),
                        qualityIssue = form.qualityIssue.trim(),
                        rectification = form.rectification.trim(),
                        tomorrowPlan = form.tomorrowPlan.trim(),
                        confirmer = form.confirmer.trim(),
                        projectId = projectId,
                    )
                }
                dailyLogDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                val keptSet = updated.allPhotoFileNames.toSet()
                val candidatesToRemove = (existing?.allPhotoFileNames.orEmpty() + form.stagedImportedPhotoFileNames)
                    .distinct()
                    .filter { it !in keptSet }
                candidatesToRemove.forEach { deletePhotoIfUnreferenced(it) }
                controlState.update { it.copy(dailyLogForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    // endregion

    // region Site Todos & Review

    fun setSiteTodoFilter(filter: SiteTodoFilter) {
        controlState.update { it.copy(siteTodoFilter = filter) }
    }

    fun openSiteTodoForm(todo: SiteTodo? = null) {
        val form = if (todo == null) {
            SiteTodoFormState()
        } else {
            SiteTodoFormState(
                editingId = todo.id,
                title = todo.title,
                owner = todo.owner,
                dueDateInput = todo.dueDate.rawText,
                priority = todo.priority,
                issueType = todo.issueType,
                note = todo.note,
                drawingIssueLocation = todo.drawingIssueLocation,
                drawingIssueLayerOrPage = todo.drawingIssueLayerOrPage,
                drawingIssueMeasurement = todo.drawingIssueMeasurement,
                drawingIssueCloseEvidence = todo.drawingIssueCloseEvidence,
                rectificationBeforePhotoFileName = todo.rectificationBeforePhotoFileName,
                rectificationAfterPhotoFileName = todo.rectificationAfterPhotoFileName,
                enableReviewOnCreate = todo.review != null,
            )
        }
        controlState.update { it.copy(siteTodoForm = form, saveError = false, attachmentError = null) }
    }

    fun dismissSiteTodoForm() {
        val staged = controlState.value.siteTodoForm?.stagedImportedPhotoFileNames.orEmpty()
        controlState.update {
            it.copy(siteTodoForm = null, isSaving = false, saveError = false, attachmentError = null)
        }
        if (staged.isNotEmpty()) {
            viewModelScope.launch {
                staged.distinct().forEach { deletePhotoIfUnreferenced(it) }
            }
        }
    }

    fun updateSiteTodoForm(transform: (SiteTodoFormState) -> SiteTodoFormState) {
        controlState.update { state ->
            val current = state.siteTodoForm ?: return@update state
            state.copy(siteTodoForm = transform(current), saveError = false)
        }
    }

    fun importSiteTodoPhotoFromUri(context: Context, slot: SiteTodoPhotoSlot, uri: Uri) {
        runAttachmentImport(
            importBlock = {
                attachmentStorage.importUri(
                    context = context,
                    bucket = AttachmentBucket.PHOTO,
                    uri = uri,
                )
            },
            onImported = { imported -> applyImportedSiteTodoPhoto(slot, imported) },
        )
    }

    fun importSiteTodoPhotoFromStream(
        slot: SiteTodoPhotoSlot,
        inputStream: InputStream,
        originalName: String?,
        mimeType: String? = null,
    ) {
        runAttachmentImport(
            importBlock = {
                attachmentStorage.importStream(
                    bucket = AttachmentBucket.PHOTO,
                    inputStream = inputStream,
                    originalName = originalName,
                    mimeType = mimeType,
                )
            },
            onImported = { imported -> applyImportedSiteTodoPhoto(slot, imported) },
        )
    }

    private suspend fun applyImportedSiteTodoPhoto(
        slot: SiteTodoPhotoSlot,
        imported: ImportedAttachment,
    ) {
        var orphanToCleanup: String? = null
        controlState.update { state ->
            orphanToCleanup = null
            val current = state.siteTodoForm
            if (current == null) {
                orphanToCleanup = imported.fileName
                return@update state.copy(isImportingAttachment = false)
            }
            val previousSlotFile = when (slot) {
                SiteTodoPhotoSlot.BEFORE -> current.rectificationBeforePhotoFileName
                SiteTodoPhotoSlot.AFTER -> current.rectificationAfterPhotoFileName
            }
            if (previousSlotFile != null &&
                previousSlotFile in current.stagedImportedPhotoFileNames &&
                previousSlotFile != imported.fileName
            ) {
                orphanToCleanup = previousSlotFile
            }
            val nextForm = when (slot) {
                SiteTodoPhotoSlot.BEFORE -> current.copy(
                    rectificationBeforePhotoFileName = imported.fileName,
                    stagedImportedPhotoFileNames =
                        (current.stagedImportedPhotoFileNames - orphanToCleanup.orEmpty()) + imported.fileName,
                )
                SiteTodoPhotoSlot.AFTER -> current.copy(
                    rectificationAfterPhotoFileName = imported.fileName,
                    stagedImportedPhotoFileNames =
                        (current.stagedImportedPhotoFileNames - orphanToCleanup.orEmpty()) + imported.fileName,
                )
            }
            state.copy(
                isImportingAttachment = false,
                attachmentError = null,
                siteTodoForm = nextForm,
            )
        }
        orphanToCleanup?.let { fileName ->
            val stillInOtherSlot = controlState.value.siteTodoForm?.let { form ->
                form.rectificationBeforePhotoFileName == fileName ||
                    form.rectificationAfterPhotoFileName == fileName
            } == true
            if (!stillInOtherSlot) {
                deletePhotoIfUnreferenced(fileName)
            }
        }
    }

    fun clearSiteTodoPhoto(slot: SiteTodoPhotoSlot) {
        controlState.update { state ->
            val current = state.siteTodoForm ?: return@update state
            val updatedForm = when (slot) {
                SiteTodoPhotoSlot.BEFORE -> current.copy(rectificationBeforePhotoFileName = null)
                SiteTodoPhotoSlot.AFTER -> current.copy(rectificationAfterPhotoFileName = null)
            }
            state.copy(siteTodoForm = updatedForm, saveError = false)
        }
    }

    fun saveSiteTodo() {
        val form = controlState.value.siteTodoForm ?: return
        if (controlState.value.isSaving) return

        val trimmedTitle = form.title.trim()
        val titleError = trimmedTitle.isEmpty()

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { siteTodoDao.getById(it) }
                val existing = existingEntity?.toDomain()

                val parsedDueDate = parseDateInput(
                    input = form.dueDateInput,
                    previous = existing?.dueDate ?: BusinessDateText.EMPTY,
                )
                val dueDateError = parsedDueDate == null

                if (titleError || dueDateError) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            siteTodoForm = state.siteTodoForm?.copy(
                                titleError = titleError,
                                dueDateError = dueDateError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val updated = if (existing != null) {
                    existing.copy(
                        title = trimmedTitle,
                        owner = form.owner.trim(),
                        dueDate = parsedDueDate!!,
                        priority = form.priority,
                        issueType = form.issueType,
                        note = form.note.trim(),
                        drawingIssueLocation = form.drawingIssueLocation.trim(),
                        drawingIssueLayerOrPage = form.drawingIssueLayerOrPage.trim(),
                        drawingIssueMeasurement = form.drawingIssueMeasurement.trim(),
                        drawingIssueCloseEvidence = form.drawingIssueCloseEvidence.trim(),
                        rectificationBeforePhotoFileName = form.rectificationBeforePhotoFileName,
                        rectificationAfterPhotoFileName = form.rectificationAfterPhotoFileName,
                        projectId = existing.projectId ?: projectId,
                    ).normalizedReviewCompletion()
                } else {
                    val initialReview = if (form.enableReviewOnCreate) {
                        SiteTodoReview(
                            status = SiteTodoReviewStatus.RECTIFYING,
                            reviewer = form.owner.trim(),
                        )
                    } else {
                        null
                    }
                    SiteTodo(
                        id = randomSitekeeperUuid(),
                        title = trimmedTitle,
                        owner = form.owner.trim(),
                        dueDate = parsedDueDate!!,
                        priority = form.priority,
                        issueType = form.issueType,
                        note = form.note.trim(),
                        drawingIssueLocation = form.drawingIssueLocation.trim(),
                        drawingIssueLayerOrPage = form.drawingIssueLayerOrPage.trim(),
                        drawingIssueMeasurement = form.drawingIssueMeasurement.trim(),
                        drawingIssueCloseEvidence = form.drawingIssueCloseEvidence.trim(),
                        rectificationBeforePhotoFileName = form.rectificationBeforePhotoFileName,
                        rectificationAfterPhotoFileName = form.rectificationAfterPhotoFileName,
                        review = initialReview,
                        projectId = projectId,
                    ).normalizedReviewCompletion()
                }

                siteTodoDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                val keptSet = listOfNotNull(
                    updated.rectificationBeforePhotoFileName,
                    updated.rectificationAfterPhotoFileName,
                ).toSet()
                val candidatesToRemove = (
                    listOfNotNull(
                        existing?.rectificationBeforePhotoFileName,
                        existing?.rectificationAfterPhotoFileName,
                    ) + form.stagedImportedPhotoFileNames
                    ).distinct().filter { it !in keptSet }
                candidatesToRemove.forEach { deletePhotoIfUnreferenced(it) }
                controlState.update { it.copy(siteTodoForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun toggleSiteTodoDone(todoId: String) {
        if (controlState.value.isSaving) return
        launchMutation {
            try {
                val existingEntity = siteTodoDao.getById(todoId) ?: return@launchMutation
                val existing = existingEntity.toDomain()
                val existingReview = existing.review

                if (existingReview != null) {
                    if (existing.isDone) {
                        val reopenedReview = existingReview.copy(status = SiteTodoReviewStatus.RECTIFYING)
                        val updated = existing.copy(review = reopenedReview).normalizedReviewCompletion()
                        siteTodoDao.upsert(updated.toEntity(position = existingEntity.position))
                    } else {
                        openSiteTodoReviewFromDomain(existing)
                    }
                } else {
                    val nextDone = !existing.isDone
                    val updated = existing.copy(
                        isDone = nextDone,
                        completedAt = if (nextDone) BusinessDateText.today() else null,
                    ).normalizedReviewCompletion()
                    siteTodoDao.upsert(updated.toEntity(position = existingEntity.position))
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(saveError = true) }
            }
        }
    }

    fun openSiteTodoReview(todoId: String) {
        val cached = uiState.value.allSiteTodos.firstOrNull { it.id == todoId }
        if (cached != null) {
            openSiteTodoReviewFromDomain(cached)
            return
        }
        viewModelScope.launch {
            val fetched = siteTodoDao.getById(todoId)?.toDomain() ?: return@launch
            openSiteTodoReviewFromDomain(fetched)
        }
    }

    private fun openSiteTodoReviewFromDomain(todo: SiteTodo) {
        val review = todo.review
        val form = SiteTodoReviewFormState(
            todoId = todo.id,
            todoTitle = todo.title,
            isReviewEnabled = true,
            canDisable = review?.canDisable ?: true,
            status = review?.status ?: SiteTodoReviewStatus.RECTIFYING,
            reviewer = review?.reviewer?.ifBlank { todo.owner } ?: todo.owner,
            note = review?.pendingNote.orEmpty(),
            appendRecord = review == null,
            outcome = SiteTodoReviewOutcome.PASSED,
            history = review?.history ?: emptyList(),
            hasValidClosure = review?.hasValidClosure ?: false,
        )
        controlState.update { it.copy(siteTodoReviewForm = form, saveError = false) }
    }

    fun dismissSiteTodoReview() {
        controlState.update { it.copy(siteTodoReviewForm = null, isSaving = false, saveError = false) }
    }

    fun setSiteTodoReviewEnabled(enabled: Boolean) {
        controlState.update { state ->
            val current = state.siteTodoReviewForm ?: return@update state
            if (!enabled && !current.canDisable) return@update state
            state.copy(
                siteTodoReviewForm = current.copy(
                    isReviewEnabled = enabled,
                    reviewerError = false,
                    closureError = false,
                ),
            )
        }
    }

    fun setSiteTodoReviewStatus(status: SiteTodoReviewStatus) {
        controlState.update { state ->
            val current = state.siteTodoReviewForm ?: return@update state
            val hasPassingHistory = hasValidPassingLastRecord(current.history)
            val shouldAutoEnableAppend = status == SiteTodoReviewStatus.CLOSED &&
                !hasPassingHistory &&
                !current.appendRecord
            val nextOutcome = if (shouldAutoEnableAppend) {
                SiteTodoReviewOutcome.PASSED
            } else {
                current.outcome
            }
            state.copy(
                siteTodoReviewForm = current.copy(
                    status = status,
                    appendRecord = current.appendRecord || shouldAutoEnableAppend,
                    outcome = nextOutcome,
                    closureError = false,
                ),
            )
        }
    }

    fun setSiteTodoReviewOutcome(outcome: SiteTodoReviewOutcome) {
        controlState.update { state ->
            val current = state.siteTodoReviewForm ?: return@update state
            state.copy(
                siteTodoReviewForm = current.copy(
                    outcome = outcome,
                    closureError = false,
                ),
            )
        }
    }

    fun setSiteTodoReviewAppendRecord(append: Boolean) {
        controlState.update { state ->
            val current = state.siteTodoReviewForm ?: return@update state
            state.copy(
                siteTodoReviewForm = current.copy(
                    appendRecord = append,
                    reviewerError = false,
                    closureError = false,
                ),
            )
        }
    }

    fun updateSiteTodoReviewForm(transform: (SiteTodoReviewFormState) -> SiteTodoReviewFormState) {
        controlState.update { state ->
            val current = state.siteTodoReviewForm ?: return@update state
            state.copy(siteTodoReviewForm = transform(current), saveError = false)
        }
    }

    fun saveSiteTodoReview() {
        val form = controlState.value.siteTodoReviewForm ?: return
        if (controlState.value.isSaving) return

        val trimmedReviewer = form.reviewer.trim()
        val trimmedNote = form.note.trim()

        if (form.isReviewEnabled) {
            val reviewerRequired = form.appendRecord || form.status == SiteTodoReviewStatus.CLOSED
            val reviewerError = reviewerRequired &&
                trimmedReviewer.isEmpty() &&
                !(form.status == SiteTodoReviewStatus.CLOSED && !form.appendRecord && hasValidPassingLastRecord(form.history))
            val closureError = form.status == SiteTodoReviewStatus.CLOSED && (
                (form.appendRecord && form.outcome != SiteTodoReviewOutcome.PASSED) ||
                    (!form.appendRecord && !hasValidPassingLastRecord(form.history))
                )
            if (reviewerError || closureError) {
                controlState.update { state ->
                    state.copy(
                        siteTodoReviewForm = state.siteTodoReviewForm?.copy(
                            reviewerError = reviewerError,
                            closureError = closureError,
                        ),
                    )
                }
                return
            }
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val existingEntity = siteTodoDao.getById(form.todoId)
                if (existingEntity == null) {
                    controlState.update { it.copy(isSaving = false, saveError = true) }
                    return@launchMutation
                }
                val existing = existingEntity.toDomain()

                if (!form.isReviewEnabled) {
                    if (existing.review?.canDisable == false) {
                        controlState.update { state ->
                            state.copy(
                                isSaving = false,
                                siteTodoReviewForm = state.siteTodoReviewForm?.copy(
                                    isReviewEnabled = true,
                                    canDisable = false,
                                ),
                            )
                        }
                        return@launchMutation
                    }
                    val updated = existing.copy(review = null).normalizedReviewCompletion()
                    siteTodoDao.upsert(updated.toEntity(position = existingEntity.position))
                    controlState.update { it.copy(siteTodoReviewForm = null, isSaving = false, saveError = false) }
                    return@launchMutation
                }

                val existingHistory = existing.review?.history ?: emptyList()
                val updatedHistory = if (form.appendRecord) {
                    existingHistory + SiteTodoReviewRecord(
                        outcome = form.outcome,
                        reviewedAt = BusinessDateText.today(),
                        reviewer = trimmedReviewer,
                        note = trimmedNote,
                    )
                } else {
                    existingHistory
                }

                val nextReview = SiteTodoReview(
                    status = form.status,
                    reviewer = trimmedReviewer.ifBlank { existing.review?.reviewer.orEmpty() },
                    history = updatedHistory,
                    pendingNote = if (form.status == SiteTodoReviewStatus.CLOSED) null else trimmedNote.ifBlank { null },
                )

                if (form.status == SiteTodoReviewStatus.CLOSED && !nextReview.hasValidClosure) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            siteTodoReviewForm = state.siteTodoReviewForm?.copy(closureError = true),
                        )
                    }
                    return@launchMutation
                }

                val updated = existing.copy(review = nextReview).normalizedReviewCompletion()
                siteTodoDao.upsert(updated.toEntity(position = existingEntity.position))
                controlState.update { it.copy(siteTodoReviewForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    private fun hasValidPassingLastRecord(history: List<SiteTodoReviewRecord>): Boolean {
        val last = history.lastOrNull() ?: return false
        return last.outcome == SiteTodoReviewOutcome.PASSED &&
            last.reviewedAt.isResolved &&
            last.reviewer.trim().isNotEmpty()
    }

    // endregion

    // region Progress Tasks

    fun openProgressTaskForm(task: ProgressTask? = null) {
        val form = if (task == null) {
            ProgressTaskFormState(
                startDateInput = BusinessDateText.today().rawText,
                completionPercentInput = "0",
            )
        } else {
            ProgressTaskFormState(
                editingId = task.id,
                title = task.title,
                startDateInput = task.startDate.rawText,
                dueDateInput = task.dueDate.rawText,
                completionPercentInput = (task.clampedCompletion * 100.0).roundToInt().toString(),
                note = task.note,
            )
        }
        controlState.update { it.copy(progressTaskForm = form, saveError = false) }
    }

    fun dismissProgressTaskForm() {
        controlState.update { it.copy(progressTaskForm = null, isSaving = false, saveError = false) }
    }

    fun updateProgressTaskForm(transform: (ProgressTaskFormState) -> ProgressTaskFormState) {
        controlState.update { state ->
            val current = state.progressTaskForm ?: return@update state
            state.copy(progressTaskForm = transform(current), saveError = false)
        }
    }

    fun updateProgressTaskCompletionPercent(percent: Int) {
        val clamped = percent.coerceIn(0, 100)
        updateProgressTaskForm {
            it.copy(completionPercentInput = clamped.toString(), completionError = false)
        }
    }

    fun saveProgressTask() {
        val form = controlState.value.progressTaskForm ?: return
        if (controlState.value.isSaving) return

        val trimmedTitle = form.title.trim()
        val titleError = trimmedTitle.isEmpty()
        val parsedPercent = form.completionPercentInput.trim().toDoubleOrNull()
        val completionError = parsedPercent == null || !parsedPercent.isFinite()

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { progressTaskDao.getById(it) }
                val existing = existingEntity?.toDomain()

                val parsedStart = parseDateInput(
                    input = form.startDateInput,
                    previous = existing?.startDate ?: BusinessDateText.EMPTY,
                )
                val parsedDue = parseDateInput(
                    input = form.dueDateInput,
                    previous = existing?.dueDate ?: BusinessDateText.EMPTY,
                )

                val startDateError = parsedStart == null
                val dueDateError = parsedDue == null

                if (titleError || completionError || startDateError || dueDateError) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            progressTaskForm = state.progressTaskForm?.copy(
                                titleError = titleError,
                                startDateError = startDateError,
                                dueDateError = dueDateError,
                                completionError = completionError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val rawRatio = (parsedPercent!! / 100.0)
                val updated = if (existing != null) {
                    val candidate = existing.copy(
                        title = trimmedTitle,
                        startDate = parsedStart!!,
                        dueDate = parsedDue!!,
                        completion = rawRatio,
                        note = form.note.trim(),
                    )
                    candidate.copy(completion = candidate.clampedCompletion)
                } else {
                    val candidate = ProgressTask(
                        id = randomSitekeeperUuid(),
                        projectId = projectId,
                        title = trimmedTitle,
                        startDate = parsedStart!!,
                        dueDate = parsedDue!!,
                        completion = rawRatio,
                        note = form.note.trim(),
                    )
                    candidate.copy(completion = candidate.clampedCompletion)
                }

                progressTaskDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                controlState.update { it.copy(progressTaskForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    // endregion

    // region Project Contacts

    fun openProjectContactForm(contact: ProjectContact? = null) {
        val form = if (contact == null) {
            ProjectContactFormState()
        } else {
            ProjectContactFormState(
                editingId = contact.id,
                name = contact.name,
                role = contact.role,
                company = contact.company,
                phone = contact.phone,
                note = contact.note,
            )
        }
        controlState.update { it.copy(projectContactForm = form, saveError = false) }
    }

    fun dismissProjectContactForm() {
        controlState.update { it.copy(projectContactForm = null, isSaving = false, saveError = false) }
    }

    fun updateProjectContactForm(transform: (ProjectContactFormState) -> ProjectContactFormState) {
        controlState.update { state ->
            val current = state.projectContactForm ?: return@update state
            state.copy(projectContactForm = transform(current), saveError = false)
        }
    }

    fun saveProjectContact() {
        val form = controlState.value.projectContactForm ?: return
        if (controlState.value.isSaving) return

        val trimmedName = form.name.trim()
        if (trimmedName.isEmpty()) {
            controlState.update { state ->
                state.copy(projectContactForm = state.projectContactForm?.copy(nameError = true))
            }
            return
        }

        runSaveMutation {
            val editingId = form.editingId
            val existingEntity = editingId?.let { projectContactDao.getById(it) }
            val existing = existingEntity?.toDomain()

            val updated = if (existing != null) {
                val ensuredRelated = if (existing.projectId == projectId || projectId in existing.relatedProjectIds) {
                    existing.relatedProjectIds
                } else {
                    existing.relatedProjectIds + projectId
                }
                existing.copy(
                    relatedProjectIds = ensuredRelated,
                    name = trimmedName,
                    role = form.role,
                    company = form.company.trim(),
                    phone = form.phone.trim(),
                    note = form.note.trim(),
                )
            } else {
                ProjectContact(
                    id = randomSitekeeperUuid(),
                    projectId = projectId,
                    relatedProjectIds = listOf(projectId),
                    name = trimmedName,
                    role = form.role,
                    company = form.company.trim(),
                    phone = form.phone.trim(),
                    note = form.note.trim(),
                )
            }

            projectContactDao.upsertWithLinks(
                entity = updated.toEntity(position = existingEntity?.position ?: 0),
                links = updated.toLinkEntities(),
            )
            controlState.update { it.copy(projectContactForm = null, isSaving = false, saveError = false) }
        }
    }

    fun openLinkContactDialog() {
        controlState.update { it.copy(isLinkContactDialogOpen = true, saveError = false) }
    }

    fun dismissLinkContactDialog() {
        controlState.update { it.copy(isLinkContactDialogOpen = false) }
    }

    fun linkExistingContact(contactId: String) {
        runSaveMutation {
            val existingEntity = projectContactDao.getById(contactId) ?: run {
                controlState.update { it.copy(isSaving = false, isLinkContactDialogOpen = false) }
                return@runSaveMutation
            }
            val existing = existingEntity.toDomain()
            val updated = if (existing.isLinked(projectId)) {
                existing
            } else {
                existing.copy(relatedProjectIds = existing.relatedProjectIds + projectId)
            }
            projectContactDao.upsertWithLinks(
                entity = updated.toEntity(position = existingEntity.position),
                links = updated.toLinkEntities(),
            )
            controlState.update {
                it.copy(isLinkContactDialogOpen = false, isSaving = false, saveError = false)
            }
        }
    }

    // endregion

    // region Financials

    fun setFinancialFilter(filter: ProjectFinancialFilter) {
        controlState.update { it.copy(financialFilter = filter) }
    }

    fun openFinancialRecordForm(record: ProjectFinancialRecord? = null) {
        val form = if (record == null) {
            FinancialRecordFormState(
                dateInput = BusinessDateText.today().rawText,
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialDirection.EXPENSE.defaultCategory,
            )
        } else {
            FinancialRecordFormState(
                editingId = record.id,
                dateInput = record.date.rawText,
                direction = record.direction,
                category = ProjectFinancialCategory.normalized(record.category, record.direction),
                amountInput = record.amount.rawText,
                counterparty = record.counterparty,
                invoiceNumber = record.invoiceNumber,
                status = record.status,
                dueDateInput = record.dueDate.rawText,
                reminderStatus = record.reminderStatus,
                note = record.note,
            )
        }
        controlState.update { it.copy(financialRecordForm = form, saveError = false) }
    }

    fun dismissFinancialRecordForm() {
        controlState.update { it.copy(financialRecordForm = null, isSaving = false, saveError = false) }
    }

    fun setFinancialDirection(direction: ProjectFinancialDirection) {
        controlState.update { state ->
            val current = state.financialRecordForm ?: return@update state
            if (current.direction == direction) return@update state
            state.copy(
                financialRecordForm = current.copy(
                    direction = direction,
                    category = direction.defaultCategory,
                ),
            )
        }
    }

    fun updateFinancialRecordForm(transform: (FinancialRecordFormState) -> FinancialRecordFormState) {
        controlState.update { state ->
            val current = state.financialRecordForm ?: return@update state
            state.copy(financialRecordForm = transform(current), saveError = false)
        }
    }

    fun saveFinancialRecord() {
        val form = controlState.value.financialRecordForm ?: return
        if (controlState.value.isSaving) return

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { projectFinancialRecordDao.getById(it) }
                val existing = existingEntity?.toDomain()

                val parsedDate = parseDateInput(
                    input = form.dateInput,
                    previous = existing?.date ?: BusinessDateText.EMPTY,
                )
                val parsedDueDate = parseDateInput(
                    input = form.dueDateInput,
                    previous = existing?.dueDate ?: BusinessDateText.EMPTY,
                )
                val parsedAmount = parseRequiredNonNegativeDecimal(
                    input = form.amountInput,
                    previous = existing?.amount ?: DecimalText.EMPTY,
                )

                val dateError = parsedDate == null
                val dueDateError = parsedDueDate == null
                val amountError = parsedAmount == null

                if (dateError || dueDateError || amountError) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            financialRecordForm = state.financialRecordForm?.copy(
                                dateError = dateError,
                                dueDateError = dueDateError,
                                amountError = amountError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val normalizedCategory = ProjectFinancialCategory.normalized(
                    category = form.category,
                    direction = form.direction,
                )
                val updated = if (existing != null) {
                    existing.copy(
                        date = parsedDate!!,
                        direction = form.direction,
                        category = normalizedCategory,
                        amount = parsedAmount!!,
                        counterparty = form.counterparty.trim(),
                        invoiceNumber = form.invoiceNumber.trim(),
                        status = form.status,
                        dueDate = parsedDueDate!!,
                        reminderStatus = form.reminderStatus,
                        note = form.note.trim(),
                        projectId = existing.projectId,
                    )
                } else {
                    ProjectFinancialRecord(
                        id = randomSitekeeperUuid(),
                        projectId = projectId,
                        date = parsedDate!!,
                        direction = form.direction,
                        category = normalizedCategory,
                        amount = parsedAmount!!,
                        counterparty = form.counterparty.trim(),
                        invoiceNumber = form.invoiceNumber.trim(),
                        status = form.status,
                        dueDate = parsedDueDate!!,
                        reminderStatus = form.reminderStatus,
                        note = form.note.trim(),
                    )
                }

                projectFinancialRecordDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                controlState.update {
                    it.copy(financialRecordForm = null, isSaving = false, saveError = false)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    // endregion

    // region Drawings

    fun openProjectDrawingForm(drawing: ProjectDrawing? = null) {
        val form = if (drawing == null) {
            ProjectDrawingFormState()
        } else {
            ProjectDrawingFormState(
                editingId = drawing.id,
                name = drawing.name,
                drawingNumber = drawing.drawingNumber,
                discipline = drawing.discipline,
                floorArea = drawing.floorArea,
                fileName = drawing.fileName,
                originalFileDisplayName = drawing.fileName,
                fileType = drawing.fileType,
                version = drawing.version,
                isCurrentVersion = drawing.isCurrentVersion,
                issueStatus = drawing.issueStatus,
                issueNote = drawing.issueNote,
                receiver = drawing.receiver,
                note = drawing.note,
                fileAvailabilityStatus = drawing.fileAvailabilityStatus,
                fileAvailabilityCheckedAt = drawing.fileAvailabilityCheckedAt,
            )
        }
        controlState.update { it.copy(drawingForm = form, saveError = false, attachmentError = null) }
    }

    fun dismissProjectDrawingForm() {
        val staged = controlState.value.drawingForm?.stagedImportedFileNames.orEmpty()
        controlState.update {
            it.copy(drawingForm = null, isSaving = false, saveError = false, attachmentError = null)
        }
        if (staged.isNotEmpty()) {
            viewModelScope.launch {
                staged.distinct().forEach { deleteDrawingFileIfUnreferenced(it) }
            }
        }
    }

    fun updateProjectDrawingForm(transform: (ProjectDrawingFormState) -> ProjectDrawingFormState) {
        controlState.update { state ->
            val current = state.drawingForm ?: return@update state
            state.copy(drawingForm = transform(current), saveError = false)
        }
    }

    fun importDrawingFromUri(context: Context, uri: Uri) {
        runAttachmentImport(
            importBlock = {
                val imported = attachmentStorage.importUri(
                    context = context,
                    bucket = AttachmentBucket.DRAWING,
                    uri = uri,
                    maxBytes = DRAWING_MAX_IMPORT_BYTES,
                )
                validateImportedDrawing(imported)
            },
            onImported = ::applyImportedDrawingAttachment,
        )
    }

    fun importDrawingFromStream(
        inputStream: InputStream,
        originalName: String?,
        mimeType: String? = null,
    ) {
        runAttachmentImport(
            importBlock = {
                val imported = attachmentStorage.importStream(
                    bucket = AttachmentBucket.DRAWING,
                    inputStream = inputStream,
                    originalName = originalName,
                    mimeType = mimeType,
                    maxBytes = DRAWING_MAX_IMPORT_BYTES,
                )
                validateImportedDrawing(imported)
            },
            onImported = ::applyImportedDrawingAttachment,
        )
    }

    private suspend fun applyImportedDrawingAttachment(imported: ImportedAttachment) {
        var orphanToCleanup: String? = null
        var previousStagedToCleanup: String? = null
        val checkedAt = BusinessDateText.nowUtcIso()
        val inferredName = imported.originalName.substringBeforeLast('.').ifBlank { imported.originalName }
        controlState.update { state ->
            orphanToCleanup = null
            previousStagedToCleanup = null
            val current = state.drawingForm
            if (current == null) {
                orphanToCleanup = imported.fileName
                return@update state.copy(isImportingAttachment = false)
            }
            if (current.fileName.isNotBlank() &&
                current.fileName in current.stagedImportedFileNames &&
                current.fileName != imported.fileName
            ) {
                previousStagedToCleanup = current.fileName
            }
            state.copy(
                isImportingAttachment = false,
                attachmentError = null,
                drawingForm = current.copy(
                    name = current.name.ifBlank { inferredName },
                    fileName = imported.fileName,
                    originalFileDisplayName = imported.originalName,
                    fileType = imported.fileExtension,
                    fileAvailabilityStatus = ProjectDrawingFileAvailabilityStatus.AVAILABLE,
                    fileAvailabilityCheckedAt = checkedAt,
                    stagedImportedFileNames =
                        (current.stagedImportedFileNames - previousStagedToCleanup.orEmpty()) + imported.fileName,
                    nameError = false,
                ),
            )
        }
        orphanToCleanup?.let { deleteDrawingFileIfUnreferenced(it) }
        previousStagedToCleanup?.let { deleteDrawingFileIfUnreferenced(it) }
    }

    fun clearDrawingFormAttachment() {
        controlState.update { state ->
            val current = state.drawingForm ?: return@update state
            state.copy(
                drawingForm = current.copy(
                    fileName = "",
                    originalFileDisplayName = "",
                    fileType = "",
                    fileAvailabilityStatus = ProjectDrawingFileAvailabilityStatus.UNKNOWN,
                    fileAvailabilityCheckedAt = BusinessDateText.EMPTY,
                ),
                saveError = false,
            )
        }
    }

    fun saveProjectDrawing() {
        val form = controlState.value.drawingForm ?: return
        if (controlState.value.isSaving) return

        val trimmedName = form.name.trim()
        if (trimmedName.isEmpty()) {
            controlState.update { state ->
                state.copy(drawingForm = state.drawingForm?.copy(nameError = true))
            }
            return
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { projectDrawingDao.getById(it) }
                val existing = existingEntity?.toDomain()
                val nowIso = BusinessDateText.nowUtcIso()

                val updated = if (existing != null) {
                    val fileChanged = existing.fileName != form.fileName
                    existing.copy(
                        name = trimmedName,
                        drawingNumber = form.drawingNumber.trim(),
                        discipline = form.discipline.trim(),
                        floorArea = form.floorArea.trim(),
                        fileName = form.fileName,
                        fileType = form.fileType.trim(),
                        version = form.version.trim().ifEmpty { "V1" },
                        isCurrentVersion = form.isCurrentVersion,
                        issueStatus = form.issueStatus,
                        issueNote = form.issueNote.trim(),
                        receiver = form.receiver.trim(),
                        note = form.note.trim(),
                        fileAvailabilityStatus = form.fileAvailabilityStatus,
                        fileAvailabilityCheckedAt = form.fileAvailabilityCheckedAt,
                        importedAt = if (fileChanged && form.fileName.isNotBlank()) nowIso else existing.importedAt,
                        externalOpenFailureReason = if (fileChanged) "" else existing.externalOpenFailureReason,
                        externalOpenFailedAt =
                            if (fileChanged) BusinessDateText.EMPTY else existing.externalOpenFailedAt,
                    )
                } else {
                    ProjectDrawing(
                        id = randomSitekeeperUuid(),
                        projectId = projectId,
                        name = trimmedName,
                        drawingNumber = form.drawingNumber.trim(),
                        discipline = form.discipline.trim(),
                        floorArea = form.floorArea.trim(),
                        fileName = form.fileName,
                        fileType = form.fileType.trim(),
                        version = form.version.trim().ifEmpty { "V1" },
                        isCurrentVersion = form.isCurrentVersion,
                        receiver = form.receiver.trim(),
                        issueStatus = form.issueStatus,
                        issueNote = form.issueNote.trim(),
                        fileAvailabilityStatus = form.fileAvailabilityStatus,
                        fileAvailabilityCheckedAt = form.fileAvailabilityCheckedAt,
                        importedAt = nowIso,
                        note = form.note.trim(),
                    )
                }

                projectDrawingDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                val candidatesToRemove = (listOfNotNull(existing?.fileName) + form.stagedImportedFileNames)
                    .distinct()
                    .filter { it.isNotBlank() && it != updated.fileName }
                candidatesToRemove.forEach { deleteDrawingFileIfUnreferenced(it) }
                controlState.update { it.copy(drawingForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun checkDrawingFileAvailability(drawingId: String) {
        runSaveMutation {
            val existingEntity = projectDrawingDao.getById(drawingId) ?: run {
                controlState.update { it.copy(isSaving = false) }
                return@runSaveMutation
            }
            val existing = existingEntity.toDomain()
            val exists = withContext(Dispatchers.IO) {
                attachmentStorage.exists(AttachmentBucket.DRAWING, existing.fileName)
            }
            val updated = existing.copy(
                fileAvailabilityStatus = if (exists) {
                    ProjectDrawingFileAvailabilityStatus.AVAILABLE
                } else {
                    ProjectDrawingFileAvailabilityStatus.MISSING
                },
                fileAvailabilityCheckedAt = BusinessDateText.nowUtcIso(),
            )
            projectDrawingDao.upsert(updated.toEntity(position = existingEntity.position))
            controlState.update { it.copy(isSaving = false, saveError = false) }
        }
    }

    fun recordDrawingExternalOpenFailure(drawingId: String, reason: String) {
        controlState.update { it.copy(attachmentError = AttachmentError.ExternalOpenFailed(reason)) }
        launchMutation {
            try {
                val existingEntity = projectDrawingDao.getById(drawingId) ?: return@launchMutation
                val updated = existingEntity.toDomain().copy(
                    externalOpenFailureReason = reason,
                    externalOpenFailedAt = BusinessDateText.nowUtcIso(),
                )
                projectDrawingDao.upsert(updated.toEntity(position = existingEntity.position))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(saveError = true) }
            }
        }
    }

    fun clearDrawingExternalOpenFailure(drawingId: String) {
        launchMutation {
            try {
                val existingEntity = projectDrawingDao.getById(drawingId) ?: return@launchMutation
                val existing = existingEntity.toDomain()
                if (existing.externalOpenFailureReason.isBlank() && existing.externalOpenFailedAt.isEmpty) {
                    return@launchMutation
                }
                val updated = existing.copy(
                    externalOpenFailureReason = "",
                    externalOpenFailedAt = BusinessDateText.EMPTY,
                )
                projectDrawingDao.upsert(updated.toEntity(position = existingEntity.position))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Non-critical cleanup failure should not block viewing
            }
        }
    }

    // endregion

    // region Documents

    fun openProjectDocumentForm(document: ProjectDocument? = null) {
        val form = if (document == null) {
            ProjectDocumentFormState()
        } else {
            ProjectDocumentFormState(
                editingId = document.id,
                title = document.title,
                category = document.category,
                fileName = document.fileName,
                originalFileDisplayName = document.fileName,
                fileType = document.fileType,
                pageCountInput = maxOf(1, document.pageCount).toString(),
                amountInput = document.amount.rawText,
                responsiblePerson = document.responsiblePerson,
                archiveNumber = document.archiveNumber,
                workSection = document.workSection,
                versionNumberInput = maxOf(1, document.versionNumber).toString(),
                versionState = document.versionState,
                note = document.note,
            )
        }
        controlState.update { it.copy(documentForm = form, saveError = false, attachmentError = null) }
    }

    fun dismissProjectDocumentForm() {
        val staged = controlState.value.documentForm?.stagedImportedFileNames.orEmpty()
        controlState.update {
            it.copy(documentForm = null, isSaving = false, saveError = false, attachmentError = null)
        }
        if (staged.isNotEmpty()) {
            viewModelScope.launch {
                staged.distinct().forEach { deleteDocumentFileIfUnreferenced(it) }
            }
        }
    }

    fun updateProjectDocumentForm(transform: (ProjectDocumentFormState) -> ProjectDocumentFormState) {
        controlState.update { state ->
            val current = state.documentForm ?: return@update state
            state.copy(documentForm = transform(current), saveError = false)
        }
    }

    fun importDocumentFromUri(context: Context, uri: Uri) {
        runDocumentAttachmentImport {
            val imported = attachmentStorage.importUri(
                context = context,
                bucket = AttachmentBucket.DOCUMENT,
                uri = uri,
                maxBytes = DOCUMENT_MAX_IMPORT_BYTES,
            )
            val pdfPages = if (isPdfExtension(imported.fileExtension)) {
                attachmentStorage.countPdfPages(imported.file) ?: 1
            } else {
                null
            }
            imported to pdfPages
        }
    }

    fun importDocumentFromStream(
        inputStream: InputStream,
        originalName: String?,
        mimeType: String? = null,
    ) {
        runDocumentAttachmentImport {
            val imported = attachmentStorage.importStream(
                bucket = AttachmentBucket.DOCUMENT,
                inputStream = inputStream,
                originalName = originalName,
                mimeType = mimeType,
                maxBytes = DOCUMENT_MAX_IMPORT_BYTES,
            )
            val pdfPages = if (isPdfExtension(imported.fileExtension)) {
                attachmentStorage.countPdfPages(imported.file) ?: 1
            } else {
                null
            }
            imported to pdfPages
        }
    }

    private fun runDocumentAttachmentImport(importBlock: suspend () -> Pair<ImportedAttachment, Int?>) {
        if (controlState.value.isImportingAttachment) return
        controlState.update { it.copy(isImportingAttachment = true, attachmentError = null) }
        launchMutation {
            try {
                val (imported, pdfPageCount) = withContext(Dispatchers.IO) { importBlock() }
                applyImportedDocumentAttachment(imported, pdfPageCount)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                controlState.update {
                    it.copy(
                        isImportingAttachment = false,
                        attachmentError = mapImportException(e),
                    )
                }
            }
        }
    }

    private suspend fun applyImportedDocumentAttachment(
        imported: ImportedAttachment,
        pdfPageCount: Int?,
    ) {
        var orphanToCleanup: String? = null
        var previousStagedToCleanup: String? = null
        val inferredTitle = imported.originalName.substringBeforeLast('.').ifBlank { imported.originalName }
        controlState.update { state ->
            orphanToCleanup = null
            previousStagedToCleanup = null
            val current = state.documentForm
            if (current == null) {
                orphanToCleanup = imported.fileName
                return@update state.copy(isImportingAttachment = false)
            }
            if (current.fileName.isNotBlank() &&
                current.fileName in current.stagedImportedFileNames &&
                current.fileName != imported.fileName
            ) {
                previousStagedToCleanup = current.fileName
            }
            state.copy(
                isImportingAttachment = false,
                attachmentError = null,
                documentForm = current.copy(
                    title = current.title.ifBlank { inferredTitle },
                    fileName = imported.fileName,
                    originalFileDisplayName = imported.originalName,
                    fileType = imported.fileExtension,
                    pageCountInput = pdfPageCount?.toString() ?: current.pageCountInput,
                    stagedImportedFileNames =
                        (current.stagedImportedFileNames - previousStagedToCleanup.orEmpty()) + imported.fileName,
                    titleError = false,
                    pageCountError = false,
                ),
            )
        }
        orphanToCleanup?.let { deleteDocumentFileIfUnreferenced(it) }
        previousStagedToCleanup?.let { deleteDocumentFileIfUnreferenced(it) }
    }

    fun clearDocumentFormAttachment() {
        controlState.update { state ->
            val current = state.documentForm ?: return@update state
            state.copy(
                documentForm = current.copy(
                    fileName = "",
                    originalFileDisplayName = "",
                ),
                saveError = false,
            )
        }
    }

    fun saveProjectDocument() {
        val form = controlState.value.documentForm ?: return
        if (controlState.value.isSaving) return

        val trimmedTitle = form.title.trim()
        val titleError = trimmedTitle.isEmpty()
        val parsedPageCount = form.pageCountInput.trim().toIntOrNull()?.takeIf { it >= 1 }
        val pageCountError = parsedPageCount == null
        val parsedVersionNumber = form.versionNumberInput.trim().toIntOrNull()?.takeIf { it >= 1 }
        val versionNumberError = parsedVersionNumber == null

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val editingId = form.editingId
                val existingEntity = editingId?.let { projectDocumentDao.getById(it) }
                val existing = existingEntity?.toDomain()

                val parsedAmount = parseOptionalNonNegativeDecimal(
                    input = form.amountInput,
                    previous = existing?.amount ?: DecimalText.EMPTY,
                )
                val amountError = parsedAmount is DecimalParseResult.Invalid

                if (titleError || pageCountError || versionNumberError || amountError) {
                    controlState.update { state ->
                        state.copy(
                            isSaving = false,
                            documentForm = state.documentForm?.copy(
                                titleError = titleError,
                                pageCountError = pageCountError,
                                versionNumberError = versionNumberError,
                                amountError = amountError,
                            ),
                        )
                    }
                    return@launchMutation
                }

                val amountDecimal = (parsedAmount as? DecimalParseResult.Valid)?.value ?: DecimalText.EMPTY
                val normalizedFileType = form.fileType.trim().ifEmpty {
                    form.fileName.substringAfterLast('.', "").ifEmpty { existing?.fileType ?: "pdf" }
                }

                val updated = if (existing != null) {
                    existing.copy(
                        title = trimmedTitle,
                        category = form.category,
                        fileName = form.fileName,
                        fileType = normalizedFileType,
                        pageCount = parsedPageCount!!,
                        amount = amountDecimal,
                        responsiblePerson = form.responsiblePerson.trim(),
                        archiveNumber = form.archiveNumber.trim(),
                        workSection = form.workSection.trim(),
                        versionNumber = parsedVersionNumber!!,
                        versionState = form.versionState,
                        note = form.note.trim(),
                    )
                } else {
                    ProjectDocument(
                        id = randomSitekeeperUuid(),
                        projectId = projectId,
                        title = trimmedTitle,
                        category = form.category,
                        fileName = form.fileName,
                        fileType = normalizedFileType,
                        pageCount = parsedPageCount!!,
                        amount = amountDecimal,
                        responsiblePerson = form.responsiblePerson.trim(),
                        archiveNumber = form.archiveNumber.trim(),
                        workSection = form.workSection.trim(),
                        createdAt = BusinessDateText.nowUtcIso(),
                        note = form.note.trim(),
                        versionNumber = parsedVersionNumber!!,
                        versionState = form.versionState,
                    )
                }

                projectDocumentDao.upsert(updated.toEntity(position = existingEntity?.position ?: 0))
                val candidatesToRemove = (listOfNotNull(existing?.fileName) + form.stagedImportedFileNames)
                    .distinct()
                    .filter { it.isNotBlank() && it != updated.fileName }
                candidatesToRemove.forEach { deleteDocumentFileIfUnreferenced(it) }
                controlState.update { it.copy(documentForm = null, isSaving = false, saveError = false) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun openProjectDocumentStatusDialog(document: ProjectDocument) {
        val form = ProjectDocumentStatusFormState(
            documentId = document.id,
            documentTitle = document.title.ifBlank { document.fileName },
            currentStatus = document.submissionStatus,
            targetStatus = document.submissionStatus,
            operatorName = document.responsiblePerson,
            reason = "",
            statusHistory = document.statusHistory,
        )
        controlState.update { it.copy(documentStatusForm = form, saveError = false) }
    }

    fun dismissProjectDocumentStatusDialog() {
        controlState.update { it.copy(documentStatusForm = null, isSaving = false, saveError = false) }
    }

    fun updateProjectDocumentStatusForm(
        transform: (ProjectDocumentStatusFormState) -> ProjectDocumentStatusFormState,
    ) {
        controlState.update { state ->
            val current = state.documentStatusForm ?: return@update state
            state.copy(documentStatusForm = transform(current), saveError = false)
        }
    }

    fun submitProjectDocumentStatusTransition() {
        val form = controlState.value.documentStatusForm ?: return
        runSaveMutation {
            val existingEntity = projectDocumentDao.getById(form.documentId)
            if (existingEntity == null) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
                return@runSaveMutation
            }
            val existing = existingEntity.toDomain()
            val entry = ProjectDocumentStatusHistoryEntry(
                fromStatus = existing.submissionStatus,
                toStatus = form.targetStatus,
                operatorName = form.operatorName.trim(),
                changedAt = BusinessDateText.nowUtcIso(),
                reason = form.reason.trim(),
            )
            val updated = existing.copy(
                submissionStatus = form.targetStatus,
                statusHistory = existing.statusHistory + entry,
            )
            projectDocumentDao.upsert(updated.toEntity(position = existingEntity.position))
            controlState.update { it.copy(documentStatusForm = null, isSaving = false, saveError = false) }
        }
    }

    // endregion

    // region Delete Confirmation

    fun requestDelete(target: ProjectDetailDeleteTarget) {
        controlState.update { it.copy(pendingDeleteTarget = target, saveError = false) }
    }

    fun dismissDeleteDialog() {
        controlState.update { it.copy(pendingDeleteTarget = null) }
    }

    fun confirmDelete(onProjectDeleted: () -> Unit = {}) {
        val target = controlState.value.pendingDeleteTarget ?: return
        if (controlState.value.isSaving) return

        controlState.update { it.copy(isSaving = true, pendingDeleteTarget = null, saveError = false) }
        launchMutation {
            try {
                when (target) {
                    is ProjectDetailDeleteTarget.ProjectItem -> {
                        if (backupSnapshotRoomStore != null) {
                            val deleted = backupSnapshotRoomStore.deleteProjectCascade(target.id)
                            withContext(Dispatchers.IO) {
                                deleted.photoFileNames.forEach {
                                    attachmentStorage.deleteFile(AttachmentBucket.PHOTO, it)
                                }
                                deleted.drawingFileNames.forEach {
                                    attachmentStorage.deleteFile(AttachmentBucket.DRAWING, it)
                                }
                                deleted.documentFileNames.forEach {
                                    attachmentStorage.deleteFile(AttachmentBucket.DOCUMENT, it)
                                }
                                deleted.quickNoteAttachmentFileNames.forEach {
                                    attachmentStorage.deleteFile(AttachmentBucket.QUICK_NOTE, it)
                                }
                            }
                        } else {
                            projectDao.deleteById(target.id)
                        }
                        controlState.update { it.copy(isSaving = false, isDeleted = true) }
                        onProjectDeleted()
                    }
                    is ProjectDetailDeleteTarget.DailyLogItem -> {
                        val existing = dailyLogDao.getById(target.id)?.toDomain()
                        dailyLogDao.deleteById(target.id)
                        existing?.allPhotoFileNames?.distinct()?.forEach { deletePhotoIfUnreferenced(it) }
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.SiteTodoItem -> {
                        val existing = siteTodoDao.getById(target.id)?.toDomain()
                        siteTodoDao.deleteById(target.id)
                        listOfNotNull(
                            existing?.rectificationBeforePhotoFileName,
                            existing?.rectificationAfterPhotoFileName,
                        ).distinct().forEach { deletePhotoIfUnreferenced(it) }
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.ProgressTaskItem -> {
                        progressTaskDao.deleteById(target.id)
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.ContactItem -> {
                        unlinkOrDeleteContact(target.id)
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.FinancialRecordItem -> {
                        projectFinancialRecordDao.deleteById(target.id)
                        unlinkDeletedFinancialRecordLinks(target.id)
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.DrawingItem -> {
                        val existing = projectDrawingDao.getById(target.id)?.toDomain()
                        projectDrawingDao.deleteById(target.id)
                        existing?.fileName?.takeIf { it.isNotBlank() }?.let {
                            deleteDrawingFileIfUnreferenced(it)
                        }
                        controlState.update { it.copy(isSaving = false) }
                    }
                    is ProjectDetailDeleteTarget.DocumentItem -> {
                        val existing = projectDocumentDao.getById(target.id)?.toDomain()
                        projectDocumentDao.deleteById(target.id)
                        unlinkDeletedDocumentLinks(target.id)
                        existing?.fileName?.takeIf { it.isNotBlank() }?.let {
                            deleteDocumentFileIfUnreferenced(it)
                        }
                        controlState.update { it.copy(isSaving = false) }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    private suspend fun unlinkOrDeleteContact(contactId: String) {
        val existingEntity = projectContactDao.getById(contactId) ?: return
        val existing = existingEntity.toDomain()
        val remainingProjectIds = existing.allProjectIDs.filter { it != projectId }
        if (remainingProjectIds.isEmpty()) {
            projectContactDao.deleteWithLinks(contactId)
            return
        }

        val updated = if (existing.projectId == projectId) {
            existing.copy(
                projectId = remainingProjectIds.first(),
                relatedProjectIds = remainingProjectIds.drop(1),
            )
        } else {
            existing.copy(
                relatedProjectIds = existing.relatedProjectIds.filter { it != projectId },
            )
        }
        projectContactDao.upsertWithLinks(
            entity = updated.toEntity(position = existingEntity.position),
            links = updated.toLinkEntities(),
        )
    }

    // endregion

    // region Helpers

    private fun runAttachmentImport(
        importBlock: suspend () -> ImportedAttachment,
        onImported: suspend (ImportedAttachment) -> Unit,
    ) {
        if (controlState.value.isImportingAttachment) return
        controlState.update { it.copy(isImportingAttachment = true, attachmentError = null) }
        launchMutation {
            try {
                val imported = withContext(Dispatchers.IO) { importBlock() }
                onImported(imported)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                controlState.update {
                    it.copy(
                        isImportingAttachment = false,
                        attachmentError = mapImportException(e),
                    )
                }
            }
        }
    }

    private fun launchMutation(action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                attachmentStorage.withWorkspaceMutation(action)
            } catch (_: AppAttachmentStorage.WorkspaceRestoreInProgress) {
                controlState.update {
                    it.copy(isSaving = false, isImportingAttachment = false, saveError = true)
                }
            }
        }
    }

    private fun mapImportException(error: Exception): AttachmentError = when (error) {
        is AttachmentImportException.EmptyFile -> AttachmentError.EmptyFile
        is AttachmentImportException.FileTooLarge ->
            AttachmentError.FileTooLarge((error.maxBytes / (1024L * 1024L)).coerceAtLeast(1L))
        is AttachmentImportException.UnreadableSource -> AttachmentError.UnreadableSource
        else -> AttachmentError.ImportFailed(error.message)
    }

    private fun validateImportedDrawing(imported: ImportedAttachment): ImportedAttachment {
        val ext = imported.fileExtension.trim().lowercase(Locale.US)
        if (ext !in SUPPORTED_DRAWING_EXTENSIONS) {
            attachmentStorage.deleteFile(AttachmentBucket.DRAWING, imported.fileName)
            throw IllegalArgumentException("Unsupported drawing format: ${imported.fileExtension}")
        }
        return imported
    }

    private suspend fun unlinkDeletedDocumentLinks(documentId: String) {
        if (backupSnapshotRoomStore != null) {
            backupSnapshotRoomStore.unlinkDeletedDocument(projectId, documentId)
            return
        }
        val projectEntity = projectDao.getById(projectId)
        if (projectEntity != null) {
            val project = projectEntity.toDomain()
            if (project.changeOrders.any { documentId in it.documentIDs }) {
                val updatedProject = project.copy(
                    changeOrders = project.changeOrders.map { changeOrder ->
                        if (documentId in changeOrder.documentIDs) {
                            changeOrder.copy(documentIDs = changeOrder.documentIDs.filter { it != documentId })
                        } else {
                            changeOrder
                        }
                    },
                )
                projectDao.upsert(updatedProject.toEntity(position = projectEntity.position))
            }
        }
        for (entity in projectFinancialRecordDao.getByProject(projectId)) {
            val record = entity.toDomain()
            if (documentId in record.linkedDocumentIds) {
                projectFinancialRecordDao.upsert(
                    record.copy(
                        linkedDocumentIds = record.linkedDocumentIds.filter { it != documentId },
                    ).toEntity(position = entity.position),
                )
            }
        }
        for (entity in projectDocumentDao.getByProject(projectId)) {
            val document = entity.toDomain()
            if (document.replacesDocumentId == documentId || document.replacedByDocumentId == documentId) {
                projectDocumentDao.upsert(
                    document.copy(
                        replacesDocumentId = document.replacesDocumentId?.takeIf { it != documentId },
                        replacedByDocumentId = document.replacedByDocumentId?.takeIf { it != documentId },
                    ).toEntity(position = entity.position),
                )
            }
        }
    }

    private suspend fun unlinkDeletedFinancialRecordLinks(financialRecordId: String) {
        if (backupSnapshotRoomStore != null) {
            backupSnapshotRoomStore.unlinkDeletedFinancialRecord(projectId, financialRecordId)
            return
        }
        for (entity in projectDocumentDao.getByProject(projectId)) {
            val document = entity.toDomain()
            if (document.linkedFinancialRecordId == financialRecordId) {
                projectDocumentDao.upsert(
                    document.copy(linkedFinancialRecordId = null).toEntity(position = entity.position),
                )
            }
        }
    }

    private suspend fun deleteDrawingFileIfUnreferenced(fileName: String) {
        if (fileName.isBlank()) return
        attachmentStorage.cleanUnreferencedFiles {
            val targetKey = BackupPathSecurity.comparisonKey(fileName)
            val isStillReferenced = projectDrawingDao.getAllOrdered().any {
                val candidate = it.toDomain().fileName
                candidate.isNotBlank() && BackupPathSecurity.comparisonKey(candidate) == targetKey
            }
            if (!isStillReferenced) {
                withContext(Dispatchers.IO) {
                    attachmentStorage.deleteFile(AttachmentBucket.DRAWING, fileName)
                }
            }
        }
    }

    private suspend fun deleteDocumentFileIfUnreferenced(fileName: String) {
        if (fileName.isBlank()) return
        attachmentStorage.cleanUnreferencedFiles {
            val targetKey = BackupPathSecurity.comparisonKey(fileName)
            val isStillReferenced = projectDocumentDao.getAllOrdered().any {
                val candidate = it.toDomain().fileName
                candidate.isNotBlank() && BackupPathSecurity.comparisonKey(candidate) == targetKey
            }
            if (!isStillReferenced) {
                withContext(Dispatchers.IO) {
                    attachmentStorage.deleteFile(AttachmentBucket.DOCUMENT, fileName)
                }
            }
        }
    }

    private suspend fun deletePhotoIfUnreferenced(fileName: String) {
        if (fileName.isBlank()) return
        attachmentStorage.cleanUnreferencedFiles {
            val targetKey = BackupPathSecurity.comparisonKey(fileName)
            val referencedInLogs = dailyLogDao.getAllOrdered().any { entity ->
                entity.toDomain().allPhotoFileNames.any {
                    it.isNotBlank() && BackupPathSecurity.comparisonKey(it) == targetKey
                }
            }
            if (referencedInLogs) return@cleanUnreferencedFiles
            val referencedInTodos = siteTodoDao.getAllOrdered().any { entity ->
                val todo = entity.toDomain()
                todo.rectificationBeforePhotoFileName?.takeIf { it.isNotBlank() }?.let {
                    BackupPathSecurity.comparisonKey(it) == targetKey
                } == true ||
                    todo.rectificationAfterPhotoFileName?.takeIf { it.isNotBlank() }?.let {
                        BackupPathSecurity.comparisonKey(it) == targetKey
                    } == true
            }
            if (!referencedInTodos) {
                withContext(Dispatchers.IO) {
                    attachmentStorage.deleteFile(AttachmentBucket.PHOTO, fileName)
                }
            }
        }
    }

    private fun runSaveMutation(block: suspend () -> Unit) {
        if (controlState.value.isSaving) return
        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    private fun computeFinancialMetrics(
        project: Project?,
        records: List<ProjectFinancialRecord>,
    ): ProjectFinancialMetricsSnapshot {
        val summary = ProjectFinancialMetrics.summarize(records)
        val effectivePaid = project?.let { ProjectFinancialMetrics.effectivePaidAmount(it, records) }
        val unpaid = project?.let { ProjectFinancialMetrics.unpaidAmount(it, records) }
        val contractText = project?.contractAmount
            ?.takeIf { !it.isEmpty }
            ?.nonNegativeBigDecimalOrNull()
            ?.toCleanPlainString()
            ?: "—"

        return ProjectFinancialMetricsSnapshot(
            contractText = contractText,
            effectivePaidText = effectivePaid?.toCleanPlainString() ?: "—",
            unpaidText = unpaid?.toCleanPlainString() ?: "—",
            incomeText = summary.income.toCleanPlainString(),
            expenseText = summary.expense.toCleanPlainString(),
            collectionText = summary.collectionAmount.toCleanPlainString(),
            balanceText = summary.balance.toCleanPlainString(),
            invalidActiveCount = summary.invalidActiveCount,
        )
    }

    private fun Project.toEditFormState(): ProjectEditFormState = ProjectEditFormState(
        name = name,
        location = location,
        status = status,
        customerName = customerName,
        customerPhone = customerPhone,
        managerName = managerName,
        startDateInput = startDate.rawText,
        expectedEndDateInput = expectedEndDate.rawText,
        contractAmountInput = contractAmount.rawText,
        paidAmountInput = paidAmount.rawText,
        paymentStatus = paymentStatus,
        materialCostInput = materialCost.rawText,
        laborCostInput = laborCost.rawText,
    )

    private fun parseDateInput(
        input: String,
        previous: BusinessDateText = BusinessDateText.EMPTY,
    ): BusinessDateText? {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return BusinessDateText.EMPTY
        if (trimmed == previous.rawText.trim() && !previous.isResolved) {
            return previous
        }
        val candidate = BusinessDateText(trimmed)
        return if (candidate.isResolved) candidate else null
    }

    private fun parseOptionalNonNegativeDecimal(
        input: String,
        previous: DecimalText = DecimalText.EMPTY,
    ): DecimalParseResult {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return DecimalParseResult.Empty
        if (trimmed == previous.rawText.trim() && previous.nonNegativeBigDecimalOrNull() == null) {
            return DecimalParseResult.Valid(previous)
        }
        val decimalText = DecimalText.fromUserInput(trimmed)
        return if (decimalText.nonNegativeBigDecimalOrNull() != null) {
            DecimalParseResult.Valid(decimalText)
        } else {
            DecimalParseResult.Invalid
        }
    }

    private fun parseRequiredNonNegativeDecimal(
        input: String,
        previous: DecimalText = DecimalText.EMPTY,
    ): DecimalText? {
        return when (val result = parseOptionalNonNegativeDecimal(input, previous)) {
            DecimalParseResult.Empty -> null
            DecimalParseResult.Invalid -> null
            is DecimalParseResult.Valid -> result.value
        }
    }

    // endregion

    companion object {
        const val DRAWING_MAX_IMPORT_BYTES = 200L * 1024L * 1024L
        const val DOCUMENT_MAX_IMPORT_BYTES = 100L * 1024L * 1024L
        private val SUPPORTED_DRAWING_EXTENSIONS = setOf("pdf", "dwg", "dxf")

        fun factory(
            projectId: String,
            projectDao: ProjectDao,
            dailyLogDao: DailyLogDao,
            siteTodoDao: SiteTodoDao,
            progressTaskDao: ProgressTaskDao,
            projectContactDao: ProjectContactDao,
            projectFinancialRecordDao: ProjectFinancialRecordDao,
            projectDrawingDao: ProjectDrawingDao,
            projectDocumentDao: ProjectDocumentDao,
            attachmentStorage: AppAttachmentStorage,
            backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
        ): ViewModelProvider.Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                require(modelClass.isAssignableFrom(ProjectDetailViewModel::class.java))
                return ProjectDetailViewModel(
                    projectId = projectId,
                    projectDao = projectDao,
                    dailyLogDao = dailyLogDao,
                    siteTodoDao = siteTodoDao,
                    progressTaskDao = progressTaskDao,
                    projectContactDao = projectContactDao,
                    projectFinancialRecordDao = projectFinancialRecordDao,
                    projectDrawingDao = projectDrawingDao,
                    projectDocumentDao = projectDocumentDao,
                    attachmentStorage = attachmentStorage,
                    backupSnapshotRoomStore = backupSnapshotRoomStore,
                ) as T
            }
        }
    }
}
