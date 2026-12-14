package com.chengjinfang.sitekeeper.feature.projects

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectEntity
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.PaymentStatus
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.randomSitekeeperUuid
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
import java.math.BigDecimal

@Immutable
data class ProjectListItem(
    val id: String,
    val name: String,
    val location: String,
    val status: ProjectStatus,
    val customerName: String,
    val contractAmountText: String,
    val paidAmountText: String,
    val startDateText: String,
)

@Immutable
data class NewProjectFormState(
    val name: String = "",
    val location: String = "",
    val customerName: String = "",
    val contractAmountInput: String = "",
    val status: ProjectStatus = ProjectStatus.ACTIVE,
    val nameError: Boolean = false,
    val contractAmountError: Boolean = false,
)

@Immutable
data class ProjectsUiState(
    val projects: List<ProjectListItem> = emptyList(),
    val totalCount: Int = 0,
    val searchQuery: String = "",
    val selectedStatus: ProjectStatus? = null,
    val isCreateDialogOpen: Boolean = false,
    val formState: NewProjectFormState = NewProjectFormState(),
    val isSaving: Boolean = false,
    val pendingDeleteProject: ProjectListItem? = null,
    val saveError: Boolean = false,
)

private data class ProjectsControlState(
    val searchQuery: String = "",
    val selectedStatus: ProjectStatus? = null,
    val isCreateDialogOpen: Boolean = false,
    val formState: NewProjectFormState = NewProjectFormState(),
    val isSaving: Boolean = false,
    val pendingDeleteProject: ProjectListItem? = null,
    val saveError: Boolean = false,
)

class ProjectsViewModel(
    private val projectDao: ProjectDao,
    private val backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
    private val attachmentStorage: AppAttachmentStorage? = null,
) : ViewModel() {

    private val controlState = MutableStateFlow(ProjectsControlState())

    val uiState: StateFlow<ProjectsUiState> = combine(
        projectDao.observeAll().catch { emit(emptyList()) },
        controlState,
    ) { entities, control ->
        val items = entities.map { it.toListItem() }
        val trimmedQuery = control.searchQuery.trim()
        val filtered = items.filter { item ->
            val statusMatch = control.selectedStatus == null || item.status == control.selectedStatus
            val queryMatch = trimmedQuery.isEmpty() ||
                item.name.contains(trimmedQuery, ignoreCase = true) ||
                item.location.contains(trimmedQuery, ignoreCase = true) ||
                item.customerName.contains(trimmedQuery, ignoreCase = true)
            statusMatch && queryMatch
        }
        ProjectsUiState(
            projects = filtered,
            totalCount = items.size,
            searchQuery = control.searchQuery,
            selectedStatus = control.selectedStatus,
            isCreateDialogOpen = control.isCreateDialogOpen,
            formState = control.formState,
            isSaving = control.isSaving,
            pendingDeleteProject = control.pendingDeleteProject,
            saveError = control.saveError,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = ProjectsUiState(),
    )

    fun onSearchQueryChange(query: String) {
        controlState.update { it.copy(searchQuery = query) }
    }

    fun onStatusFilterChange(status: ProjectStatus?) {
        controlState.update { it.copy(selectedStatus = status) }
    }

    fun openCreateDialog() {
        controlState.update {
            it.copy(
                isCreateDialogOpen = true,
                formState = NewProjectFormState(),
                saveError = false,
            )
        }
    }

    fun dismissCreateDialog() {
        controlState.update {
            it.copy(
                isCreateDialogOpen = false,
                isSaving = false,
                saveError = false,
            )
        }
    }

    fun updateFormName(value: String) {
        controlState.update {
            it.copy(
                formState = it.formState.copy(name = value, nameError = false),
                saveError = false,
            )
        }
    }

    fun updateFormLocation(value: String) {
        controlState.update {
            it.copy(formState = it.formState.copy(location = value))
        }
    }

    fun updateFormCustomer(value: String) {
        controlState.update {
            it.copy(formState = it.formState.copy(customerName = value))
        }
    }

    fun updateFormContractAmount(value: String) {
        controlState.update {
            it.copy(
                formState = it.formState.copy(contractAmountInput = value, contractAmountError = false),
                saveError = false,
            )
        }
    }

    fun updateFormStatus(status: ProjectStatus) {
        controlState.update {
            it.copy(formState = it.formState.copy(status = status))
        }
    }

    fun createProject() {
        val current = controlState.value
        if (current.isSaving) return

        val form = current.formState
        val trimmedName = form.name.trim()
        val trimmedAmount = form.contractAmountInput.trim()

        val nameInvalid = trimmedName.isEmpty()
        val parsedAmount = if (trimmedAmount.isEmpty()) {
            null
        } else {
            trimmedAmount.toBigDecimalOrNull()?.takeIf { it >= BigDecimal.ZERO }
        }
        val amountInvalid = trimmedAmount.isNotEmpty() && parsedAmount == null

        if (nameInvalid || amountInvalid) {
            controlState.update {
                it.copy(
                    formState = it.formState.copy(
                        nameError = nameInvalid,
                        contractAmountError = amountInvalid,
                    ),
                )
            }
            return
        }

        val contractDecimal = if (trimmedAmount.isEmpty()) {
            DecimalText.EMPTY
        } else {
            unwrapOrDefault(DecimalText.fromUserInput(trimmedAmount), DecimalText.EMPTY)
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val project = Project(
                    id = randomSitekeeperUuid(),
                    name = trimmedName,
                    location = form.location.trim(),
                    status = form.status,
                    customerName = form.customerName.trim(),
                    startDate = BusinessDateText.today(),
                    contractAmount = contractDecimal,
                    paidAmount = DecimalText.ZERO,
                    paymentStatus = PaymentStatus.UNPAID,
                )
                projectDao.upsert(project.toEntity())
                controlState.update {
                    it.copy(
                        isCreateDialogOpen = false,
                        formState = NewProjectFormState(),
                        isSaving = false,
                        saveError = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun requestDeleteProject(project: ProjectListItem) {
        controlState.update { it.copy(pendingDeleteProject = project) }
    }

    fun dismissDeleteDialog() {
        controlState.update { it.copy(pendingDeleteProject = null) }
    }

    fun confirmDeleteProject() {
        val target = controlState.value.pendingDeleteProject ?: return
        controlState.update { it.copy(pendingDeleteProject = null) }
        launchMutation {
            try {
                if (backupSnapshotRoomStore != null) {
                    val deleted = backupSnapshotRoomStore.deleteProjectCascade(target.id)
                    val storage = attachmentStorage
                    if (storage != null) {
                        withContext(Dispatchers.IO) {
                            deleted.photoFileNames.forEach { storage.deleteFile(AttachmentBucket.PHOTO, it) }
                            deleted.drawingFileNames.forEach { storage.deleteFile(AttachmentBucket.DRAWING, it) }
                            deleted.documentFileNames.forEach { storage.deleteFile(AttachmentBucket.DOCUMENT, it) }
                            deleted.quickNoteAttachmentFileNames.forEach {
                                storage.deleteFile(AttachmentBucket.QUICK_NOTE, it)
                            }
                        }
                    }
                } else {
                    projectDao.deleteById(target.id)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep state safe if deletion fails
            }
        }
    }

    private fun launchMutation(action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                val storage = attachmentStorage
                if (storage == null) action() else storage.withWorkspaceMutation(action)
            } catch (_: AppAttachmentStorage.WorkspaceRestoreInProgress) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    private fun ProjectEntity.toListItem(): ProjectListItem = ProjectListItem(
        id = id,
        name = name,
        location = location,
        status = ProjectStatus.fromRawOrDefault(statusRaw),
        customerName = customerName,
        contractAmountText = contractAmountText,
        paidAmountText = paidAmountText,
        startDateText = startDateSortKey,
    )

    private fun <T : Any> unwrapOrDefault(value: T?, fallback: T): T = value ?: fallback

    companion object {
        val supportedStatuses: List<ProjectStatus> = listOf(
            ProjectStatus.ACTIVE,
            ProjectStatus.PAUSED,
            ProjectStatus.COMPLETED,
            ProjectStatus.SETTLED,
            ProjectStatus.ARCHIVED,
        )

        fun factory(
            projectDao: ProjectDao,
            backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
            attachmentStorage: AppAttachmentStorage? = null,
        ): ViewModelProvider.Factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    require(modelClass.isAssignableFrom(ProjectsViewModel::class.java))
                    return ProjectsViewModel(
                        projectDao = projectDao,
                        backupSnapshotRoomStore = backupSnapshotRoomStore,
                        attachmentStorage = attachmentStorage,
                    ) as T
                }
            }
    }
}
