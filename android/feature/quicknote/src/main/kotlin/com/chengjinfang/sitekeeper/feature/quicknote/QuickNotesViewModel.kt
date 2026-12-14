package com.chengjinfang.sitekeeper.feature.quicknote

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.backup.BackupPathSecurity
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.QuickNoteDao
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.file.AttachmentImportException
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.QuickNote
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachment
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachmentKind
import com.chengjinfang.sitekeeper.core.model.randomSitekeeperUuid
import java.io.File
import java.time.ZoneId
import java.time.format.DateTimeFormatter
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

@Immutable
data class QuickNoteProjectOption(
    val id: String,
    val name: String,
)

@Immutable
data class QuickNoteItemUi(
    val id: String,
    val title: String,
    val content: String,
    val projectId: String?,
    val projectName: String?,
    val createdAtText: String,
    val updatedAtText: String,
    val attachments: List<QuickNoteAttachment> = emptyList(),
    val attachmentCount: Int = attachments.size,
)

enum class QuickNoteAttachmentError {
    EMPTY_FILE,
    FILE_TOO_LARGE,
    UNREADABLE_SOURCE,
    IMPORT_FAILED,
}

@Immutable
data class QuickNoteEditorState(
    val sessionId: Long = 0L,
    val editingNoteId: String? = null,
    val title: String = "",
    val content: String = "",
    val projectId: String? = null,
    val attachments: List<QuickNoteAttachment> = emptyList(),
    val initialAttachmentFileNames: Set<String> = emptySet(),
    val pendingAddedFileNames: Set<String> = emptySet(),
    val pendingRemovedFileNames: Set<String> = emptySet(),
    val isImportingAttachment: Boolean = false,
    val attachmentError: QuickNoteAttachmentError? = null,
    val bodyError: Boolean = false,
) {
    val existingAttachmentCount: Int
        get() = attachments.size
}

@Immutable
data class QuickNotesUiState(
    val notes: List<QuickNoteItemUi> = emptyList(),
    val projects: List<QuickNoteProjectOption> = emptyList(),
    val totalCount: Int = 0,
    val searchQuery: String = "",
    val selectedProjectId: String? = null,
    val isEditorOpen: Boolean = false,
    val editorState: QuickNoteEditorState = QuickNoteEditorState(),
    val isSaving: Boolean = false,
    val saveError: Boolean = false,
    val pendingDeleteNote: QuickNoteItemUi? = null,
)

private data class QuickNotesControlState(
    val searchQuery: String = "",
    val selectedProjectId: String? = null,
    val isEditorOpen: Boolean = false,
    val editorState: QuickNoteEditorState = QuickNoteEditorState(),
    val isSaving: Boolean = false,
    val saveError: Boolean = false,
    val pendingDeleteNote: QuickNoteItemUi? = null,
)

class QuickNotesViewModel(
    private val quickNoteDao: QuickNoteDao,
    private val projectDao: ProjectDao,
    private val attachmentStorage: AppAttachmentStorage,
    private val backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
) : ViewModel() {

    private var nextEditorSessionId = 1L
    private val controlState = MutableStateFlow(QuickNotesControlState())

    val uiState: StateFlow<QuickNotesUiState> = combine(
        quickNoteDao.observeAll().catch { emit(emptyList()) },
        projectDao.observeAll().catch { emit(emptyList()) },
        controlState,
    ) { noteEntities, projectEntities, control ->
        val projects = projectEntities.map { QuickNoteProjectOption(id = it.id, name = it.name) }
        val projectNames = projects.associate { it.id to it.name }

        val allItems = noteEntities.map { entity ->
            val domain = entity.toDomain()
            QuickNoteItemUi(
                id = domain.id,
                title = domain.title,
                content = domain.content,
                projectId = domain.projectId,
                projectName = domain.projectId?.let(projectNames::get),
                createdAtText = formatDisplayTimestamp(domain.createdAt),
                updatedAtText = formatDisplayTimestamp(domain.updatedAt),
                attachments = domain.attachments,
                attachmentCount = domain.attachments.size,
            )
        }

        val trimmedQuery = control.searchQuery.trim()
        val filtered = allItems.filter { note ->
            val projectMatch = control.selectedProjectId == null || note.projectId == control.selectedProjectId
            val queryMatch = trimmedQuery.isEmpty() ||
                note.title.contains(trimmedQuery, ignoreCase = true) ||
                note.content.contains(trimmedQuery, ignoreCase = true)
            projectMatch && queryMatch
        }

        QuickNotesUiState(
            notes = filtered,
            projects = projects,
            totalCount = allItems.size,
            searchQuery = control.searchQuery,
            selectedProjectId = control.selectedProjectId,
            isEditorOpen = control.isEditorOpen,
            editorState = control.editorState,
            isSaving = control.isSaving,
            saveError = control.saveError,
            pendingDeleteNote = control.pendingDeleteNote,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = QuickNotesUiState(),
    )

    fun attachmentFileFor(fileName: String): File =
        runCatching { attachmentStorage.fileFor(AttachmentBucket.QUICK_NOTE, fileName) }
            .getOrElse { File("") }

    fun onSearchQueryChange(query: String) {
        controlState.update { it.copy(searchQuery = query) }
    }

    fun onProjectFilterChange(projectId: String?) {
        controlState.update { it.copy(selectedProjectId = projectId) }
    }

    fun openCreateDialog() {
        val previousPending = controlState.value.editorState.pendingAddedFileNames
        val sessionId = nextEditorSessionId++
        controlState.update { state ->
            state.copy(
                isEditorOpen = true,
                editorState = QuickNoteEditorState(
                    sessionId = sessionId,
                    projectId = state.selectedProjectId,
                ),
                isSaving = false,
                saveError = false,
            )
        }
        if (previousPending.isNotEmpty()) {
            viewModelScope.launch {
                deleteUnreferencedAttachmentFiles(previousPending)
            }
        }
    }

    fun openEditDialog(note: QuickNoteItemUi) {
        val previousPending = controlState.value.editorState.pendingAddedFileNames
        val sessionId = nextEditorSessionId++
        val initialNames = note.attachments.map { it.fileName }.toSet()
        controlState.update {
            it.copy(
                isEditorOpen = true,
                editorState = QuickNoteEditorState(
                    sessionId = sessionId,
                    editingNoteId = note.id,
                    title = note.title,
                    content = note.content,
                    projectId = note.projectId,
                    attachments = note.attachments,
                    initialAttachmentFileNames = initialNames,
                ),
                isSaving = false,
                saveError = false,
            )
        }
        if (previousPending.isNotEmpty()) {
            viewModelScope.launch {
                deleteUnreferencedAttachmentFiles(previousPending)
            }
        }
    }

    fun dismissEditorDialog() {
        val pendingAdded = controlState.value.editorState.pendingAddedFileNames
        controlState.update {
            it.copy(
                isEditorOpen = false,
                editorState = QuickNoteEditorState(),
                isSaving = false,
                saveError = false,
            )
        }
        if (pendingAdded.isNotEmpty()) {
            viewModelScope.launch {
                deleteUnreferencedAttachmentFiles(pendingAdded)
            }
        }
    }

    fun updateEditorTitle(value: String) {
        controlState.update {
            it.copy(
                editorState = it.editorState.copy(title = value, bodyError = false),
                saveError = false,
            )
        }
    }

    fun updateEditorContent(value: String) {
        controlState.update {
            it.copy(
                editorState = it.editorState.copy(content = value, bodyError = false),
                saveError = false,
            )
        }
    }

    fun updateEditorProject(projectId: String?) {
        controlState.update {
            it.copy(editorState = it.editorState.copy(projectId = projectId))
        }
    }

    fun importPhotoAttachment(context: Context, uri: Uri) {
        importAttachmentFromUri(context = context, uri = uri, forcePhotoKind = true)
    }

    fun importFileAttachment(context: Context, uri: Uri) {
        importAttachmentFromUri(context = context, uri = uri, forcePhotoKind = false)
    }

    private fun importAttachmentFromUri(
        context: Context,
        uri: Uri,
        forcePhotoKind: Boolean,
    ) {
        val current = controlState.value
        if (!current.isEditorOpen || current.isSaving) return
        val sessionId = current.editorState.sessionId
        val appContext = context.applicationContext

        controlState.update { state ->
            if (!state.isEditorOpen || state.editorState.sessionId != sessionId) {
                state
            } else {
                state.copy(
                    editorState = state.editorState.copy(
                        isImportingAttachment = true,
                        attachmentError = null,
                    ),
                )
            }
        }

        launchMutation {
            try {
                val imported = withContext(Dispatchers.IO) {
                    attachmentStorage.importUri(
                        context = appContext,
                        bucket = AttachmentBucket.QUICK_NOTE,
                        uri = uri,
                    )
                }
                val kind = if (forcePhotoKind) {
                    QuickNoteAttachmentKind.PHOTO
                } else {
                    inferQuickNoteAttachmentKind(imported.fileExtension)
                }
                val attachment = QuickNoteAttachment(
                    kind = kind,
                    fileName = imported.fileName,
                    originalName = imported.originalName,
                    createdAt = BusinessDateText.nowUtcIso(),
                )

                var accepted = false
                controlState.update { state ->
                    if (state.isEditorOpen && state.editorState.sessionId == sessionId) {
                        accepted = true
                        state.copy(
                            editorState = state.editorState.copy(
                                attachments = state.editorState.attachments + attachment,
                                pendingAddedFileNames = state.editorState.pendingAddedFileNames + imported.fileName,
                                isImportingAttachment = false,
                                attachmentError = null,
                                bodyError = false,
                            ),
                        )
                    } else {
                        state
                    }
                }
                if (!accepted) {
                    deleteUnreferencedAttachmentFiles(setOf(imported.fileName))
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: AttachmentImportException.EmptyFile) {
                setImportError(sessionId, QuickNoteAttachmentError.EMPTY_FILE)
            } catch (_: AttachmentImportException.FileTooLarge) {
                setImportError(sessionId, QuickNoteAttachmentError.FILE_TOO_LARGE)
            } catch (_: AttachmentImportException.UnreadableSource) {
                setImportError(sessionId, QuickNoteAttachmentError.UNREADABLE_SOURCE)
            } catch (_: Exception) {
                setImportError(sessionId, QuickNoteAttachmentError.IMPORT_FAILED)
            }
        }
    }

    private fun setImportError(sessionId: Long, error: QuickNoteAttachmentError) {
        controlState.update { state ->
            if (!state.isEditorOpen || state.editorState.sessionId != sessionId) {
                state
            } else {
                state.copy(
                    editorState = state.editorState.copy(
                        isImportingAttachment = false,
                        attachmentError = error,
                    ),
                )
            }
        }
    }

    fun removeEditorAttachment(attachmentId: String) {
        var immediateCleanupFileName: String? = null
        controlState.update { state ->
            val editor = state.editorState
            val target = editor.attachments.firstOrNull { it.id == attachmentId } ?: return@update state
            val remaining = editor.attachments.filterNot { it.id == attachmentId }
            val stillReferencedInEditor = remaining.any { it.fileName == target.fileName }

            if (!stillReferencedInEditor &&
                target.fileName in editor.pendingAddedFileNames &&
                target.fileName !in editor.initialAttachmentFileNames
            ) {
                immediateCleanupFileName = target.fileName
            }

            val updatedPendingAdded = if (stillReferencedInEditor) {
                editor.pendingAddedFileNames
            } else {
                editor.pendingAddedFileNames - target.fileName
            }
            val updatedPendingRemoved = if (
                !stillReferencedInEditor &&
                target.fileName in editor.initialAttachmentFileNames
            ) {
                editor.pendingRemovedFileNames + target.fileName
            } else {
                editor.pendingRemovedFileNames
            }

            state.copy(
                editorState = editor.copy(
                    attachments = remaining,
                    pendingAddedFileNames = updatedPendingAdded,
                    pendingRemovedFileNames = updatedPendingRemoved,
                    attachmentError = null,
                ),
            )
        }

        val toDelete = immediateCleanupFileName
        if (toDelete != null) {
            viewModelScope.launch {
                deleteUnreferencedAttachmentFiles(setOf(toDelete))
            }
        }
    }

    fun saveNote() {
        val current = controlState.value
        if (current.isSaving || current.editorState.isImportingAttachment) return

        val editor = current.editorState
        val trimmedTitle = editor.title.trim()
        val trimmedContent = editor.content.trim()

        if (trimmedTitle.isEmpty() && trimmedContent.isEmpty() && editor.attachments.isEmpty()) {
            controlState.update {
                it.copy(editorState = it.editorState.copy(bodyError = true))
            }
            return
        }

        controlState.update { it.copy(isSaving = true, saveError = false) }
        launchMutation {
            try {
                val now = BusinessDateText.nowUtcIso()
                val editingId = editor.editingNoteId
                if (editingId == null) {
                    val created = QuickNote(
                        id = randomSitekeeperUuid(),
                        title = trimmedTitle,
                        content = trimmedContent,
                        projectId = editor.projectId,
                        createdAt = now,
                        updatedAt = now,
                        attachments = editor.attachments,
                    )
                    quickNoteDao.upsert(created.toEntity())
                } else {
                    val existingEntity = quickNoteDao.getById(editingId)
                    if (existingEntity != null) {
                        val existing = existingEntity.toDomain()
                        val updated = existing.copy(
                            title = trimmedTitle,
                            content = trimmedContent,
                            projectId = editor.projectId,
                            updatedAt = now,
                            attachments = editor.attachments,
                        )
                        quickNoteDao.upsert(updated.toEntity(position = existingEntity.position))
                    } else {
                        val recreated = QuickNote(
                            id = editingId,
                            title = trimmedTitle,
                            content = trimmedContent,
                            projectId = editor.projectId,
                            createdAt = now,
                            updatedAt = now,
                            attachments = editor.attachments,
                        )
                        quickNoteDao.upsert(recreated.toEntity())
                    }
                }

                val retainedNames = editor.attachments.map { it.fileName }.toSet()
                val orphanedRemoved = editor.pendingRemovedFileNames - retainedNames

                controlState.update {
                    it.copy(
                        isEditorOpen = false,
                        editorState = QuickNoteEditorState(),
                        isSaving = false,
                        saveError = false,
                    )
                }

                if (orphanedRemoved.isNotEmpty()) {
                    deleteUnreferencedAttachmentFiles(orphanedRemoved)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                controlState.update { it.copy(isSaving = false, saveError = true) }
            }
        }
    }

    fun requestDeleteNote(note: QuickNoteItemUi) {
        controlState.update { it.copy(pendingDeleteNote = note) }
    }

    fun dismissDeleteDialog() {
        controlState.update { it.copy(pendingDeleteNote = null) }
    }

    fun confirmDeleteNote() {
        val target = controlState.value.pendingDeleteNote ?: return
        controlState.update { it.copy(pendingDeleteNote = null) }
        launchMutation {
            try {
                val attachmentFileNames = quickNoteDao.getById(target.id)
                    ?.toDomain()
                    ?.attachments
                    ?.map { it.fileName }
                    ?.toSet()
                    ?: target.attachments.map { it.fileName }.toSet()
                quickNoteDao.deleteById(target.id)
                if (attachmentFileNames.isNotEmpty()) {
                    deleteUnreferencedAttachmentFiles(attachmentFileNames)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI safe if deletion fails
            }
        }
    }

    private fun launchMutation(action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                attachmentStorage.withWorkspaceMutation(action)
            } catch (_: AppAttachmentStorage.WorkspaceRestoreInProgress) {
                controlState.update {
                    it.copy(isSaving = false, saveError = true,
                            editorState = it.editorState.copy(isImportingAttachment = false))
                }
            }
        }
    }

    private suspend fun deleteUnreferencedAttachmentFiles(candidateFileNames: Set<String>) {
        if (candidateFileNames.isEmpty()) return
        attachmentStorage.cleanUnreferencedFiles {
            withContext(Dispatchers.IO) {
                val protectedKeys = (
                    quickNoteDao.getAllOrdered()
                        .asSequence()
                        .flatMap { it.toDomain().attachments.asSequence().map { attachment -> attachment.fileName } } +
                        controlState.value.editorState.attachments
                            .asSequence()
                            .map { it.fileName } +
                        backupSnapshotRoomStore?.getConstructionMethodAttachmentFileNames().orEmpty().asSequence()
                    )
                    .filter { it.isNotBlank() }
                    .map { BackupPathSecurity.comparisonKey(it) }
                    .toSet()
                for (fileName in candidateFileNames) {
                    if (fileName.isNotBlank() && BackupPathSecurity.comparisonKey(fileName) !in protectedKeys) {
                        attachmentStorage.deleteFile(AttachmentBucket.QUICK_NOTE, fileName)
                    }
                }
            }
        }
    }

    private fun formatDisplayTimestamp(date: BusinessDateText): String {
        if (date.isEmpty) return ""
        val instant = date.toInstantOrNull()
        if (date.includesTime && instant != null) {
            return TIMESTAMP_FORMATTER.format(instant.atZone(ZoneId.systemDefault()))
        }
        return date.toLocalDateOrNull()?.toString() ?: date.rawText
    }

    companion object {
        private val TIMESTAMP_FORMATTER: DateTimeFormatter =
            DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm", Locale.US)

        internal fun inferQuickNoteAttachmentKind(extension: String): QuickNoteAttachmentKind {
            val normalized = extension.trim().removePrefix(".").lowercase(Locale.US)
            return when (normalized) {
                "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp" -> QuickNoteAttachmentKind.PHOTO
                "mp4", "mov", "mkv", "avi" -> QuickNoteAttachmentKind.VIDEO
                "m4a", "mp3", "wav", "aac", "ogg" -> QuickNoteAttachmentKind.AUDIO
                "dwg", "dxf" -> QuickNoteAttachmentKind.DRAWING
                else -> QuickNoteAttachmentKind.FILE
            }
        }

        fun factory(
            quickNoteDao: QuickNoteDao,
            projectDao: ProjectDao,
            attachmentStorage: AppAttachmentStorage,
            backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
        ): ViewModelProvider.Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                require(modelClass.isAssignableFrom(QuickNotesViewModel::class.java))
                return QuickNotesViewModel(
                    quickNoteDao = quickNoteDao,
                    projectDao = projectDao,
                    attachmentStorage = attachmentStorage,
                    backupSnapshotRoomStore = backupSnapshotRoomStore,
                ) as T
            }
        }
    }
}
