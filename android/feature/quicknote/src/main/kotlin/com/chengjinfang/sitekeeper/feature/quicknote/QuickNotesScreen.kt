package com.chengjinfang.sitekeeper.feature.quicknote

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Architecture
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.AudioFile
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.QuickNoteDao
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.ExternalOpenResult
import com.chengjinfang.sitekeeper.core.file.openWithExternalViewer
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachment
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachmentKind
import com.chengjinfang.sitekeeper.core.ui.components.AttachmentPreviewDialog
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.LocalPhotoThumbnail
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import java.io.File
import kotlinx.coroutines.launch

@Composable
fun QuickNotesRoute(
    quickNoteDao: QuickNoteDao,
    projectDao: ProjectDao,
    attachmentStorage: AppAttachmentStorage,
    backupSnapshotRoomStore: BackupSnapshotRoomStore? = null,
    onBackClick: (() -> Unit)? = null,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    modifier: Modifier = Modifier,
) {
    val viewModel: QuickNotesViewModel = viewModel(
        factory = QuickNotesViewModel.factory(
            quickNoteDao = quickNoteDao,
            projectDao = projectDao,
            attachmentStorage = attachmentStorage,
            backupSnapshotRoomStore = backupSnapshotRoomStore,
        ),
    )
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()
    val context = LocalContext.current

    val photoPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            viewModel.importPhotoAttachment(context, uri)
        }
    }

    val filePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            viewModel.importFileAttachment(context, uri)
        }
    }

    QuickNotesScreen(
        uiState = uiState,
        onBackClick = onBackClick,
        contentPadding = contentPadding,
        onSearchQueryChange = viewModel::onSearchQueryChange,
        onProjectFilterChange = viewModel::onProjectFilterChange,
        onOpenCreateDialog = viewModel::openCreateDialog,
        onOpenEditDialog = viewModel::openEditDialog,
        onDismissEditorDialog = viewModel::dismissEditorDialog,
        onUpdateEditorTitle = viewModel::updateEditorTitle,
        onUpdateEditorContent = viewModel::updateEditorContent,
        onUpdateEditorProject = viewModel::updateEditorProject,
        onSaveNote = viewModel::saveNote,
        onRequestDelete = viewModel::requestDeleteNote,
        onDismissDelete = viewModel::dismissDeleteDialog,
        onConfirmDelete = viewModel::confirmDeleteNote,
        resolveAttachmentFile = viewModel::attachmentFileFor,
        onAddPhotoClick = {
            photoPickerLauncher.launch(
                PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
            )
        },
        onAddFileClick = {
            filePickerLauncher.launch(arrayOf("*/*"))
        },
        onRemoveAttachment = viewModel::removeEditorAttachment,
        modifier = modifier,
    )
}

@Composable
fun QuickNotesScreen(
    uiState: QuickNotesUiState,
    onBackClick: (() -> Unit)? = null,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onSearchQueryChange: (String) -> Unit,
    onProjectFilterChange: (String?) -> Unit,
    onOpenCreateDialog: () -> Unit,
    onOpenEditDialog: (QuickNoteItemUi) -> Unit,
    onDismissEditorDialog: () -> Unit,
    onUpdateEditorTitle: (String) -> Unit,
    onUpdateEditorContent: (String) -> Unit,
    onUpdateEditorProject: (String?) -> Unit,
    onSaveNote: () -> Unit,
    onRequestDelete: (QuickNoteItemUi) -> Unit,
    onDismissDelete: () -> Unit,
    onConfirmDelete: () -> Unit,
    resolveAttachmentFile: (String) -> File = { File("") },
    onAddPhotoClick: () -> Unit = {},
    onAddFileClick: () -> Unit = {},
    onRemoveAttachment: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    val snackbarHostState = remember { SnackbarHostState() }
    var previewAttachment by remember { mutableStateOf<QuickNoteAttachment?>(null) }

    Box(modifier = modifier.fillMaxSize()) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = 16.dp,
                end = 16.dp,
                top = contentPadding.calculateTopPadding() + 16.dp,
                bottom = contentPadding.calculateBottomPadding() + 88.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (onBackClick != null) {
                        IconButton(onClick = onBackClick) {
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                                contentDescription = stringResource(R.string.quicknote_back),
                            )
                        }
                    }
                    SectionHeader(
                        title = stringResource(R.string.quicknote_title),
                        subtitle = stringResource(R.string.quicknote_count_subtitle, uiState.totalCount),
                        actionLabel = stringResource(R.string.quicknote_new_action),
                        onActionClick = onOpenCreateDialog,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            item {
                OutlinedTextField(
                    value = uiState.searchQuery,
                    onValueChange = onSearchQueryChange,
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    placeholder = { Text(text = stringResource(R.string.quicknote_search_hint)) },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.Outlined.Search,
                            contentDescription = null,
                        )
                    },
                    trailingIcon = {
                        if (uiState.searchQuery.isNotEmpty()) {
                            IconButton(onClick = { onSearchQueryChange("") }) {
                                Icon(
                                    imageVector = Icons.Outlined.Close,
                                    contentDescription = stringResource(R.string.quicknote_clear_search),
                                )
                            }
                        }
                    },
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                )
            }

            if (uiState.projects.isNotEmpty()) {
                item {
                    LazyRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        item {
                            FilterChip(
                                selected = uiState.selectedProjectId == null,
                                onClick = { onProjectFilterChange(null) },
                                label = { Text(text = stringResource(R.string.quicknote_filter_all_projects)) },
                            )
                        }
                        items(uiState.projects, key = { it.id }) { project ->
                            FilterChip(
                                selected = uiState.selectedProjectId == project.id,
                                onClick = {
                                    val next = if (uiState.selectedProjectId == project.id) null else project.id
                                    onProjectFilterChange(next)
                                },
                                label = {
                                    Text(
                                        text = project.name,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                }
            }

            if (uiState.notes.isEmpty()) {
                item {
                    val hasFilter = uiState.searchQuery.isNotBlank() || uiState.selectedProjectId != null
                    EmptyStateCard(
                        icon = Icons.Outlined.EditNote,
                        title = stringResource(
                            if (hasFilter) R.string.quicknote_empty_filtered_title else R.string.quicknote_empty_title,
                        ),
                        message = stringResource(
                            if (hasFilter) R.string.quicknote_empty_filtered_message else R.string.quicknote_empty_message,
                        ),
                        actionLabel = stringResource(
                            if (hasFilter) R.string.quicknote_reset_filters else R.string.quicknote_new_action,
                        ),
                        onActionClick = {
                            if (hasFilter) {
                                onSearchQueryChange("")
                                onProjectFilterChange(null)
                            } else {
                                onOpenCreateDialog()
                            }
                        },
                    )
                }
            } else {
                items(uiState.notes, key = { it.id }) { note ->
                    QuickNoteCard(
                        note = note,
                        resolveAttachmentFile = resolveAttachmentFile,
                        onPreviewAttachment = { previewAttachment = it },
                        onClick = { onOpenEditDialog(note) },
                        onDeleteClick = { onRequestDelete(note) },
                    )
                }
            }
        }

        FloatingActionButton(
            onClick = onOpenCreateDialog,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(
                    end = 16.dp,
                    bottom = contentPadding.calculateBottomPadding() + 16.dp,
                ),
            containerColor = MaterialTheme.colorScheme.primary,
            contentColor = MaterialTheme.colorScheme.onPrimary,
        ) {
            Icon(
                imageVector = Icons.Outlined.Add,
                contentDescription = stringResource(R.string.quicknote_new_action),
            )
        }

        SnackbarHost(
            hostState = snackbarHostState,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(
                    start = 16.dp,
                    end = 16.dp,
                    bottom = contentPadding.calculateBottomPadding() + 80.dp,
                ),
        )
    }

    if (uiState.isEditorOpen) {
        QuickNoteEditorDialog(
            editorState = uiState.editorState,
            projects = uiState.projects,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            resolveAttachmentFile = resolveAttachmentFile,
            onAddPhotoClick = onAddPhotoClick,
            onAddFileClick = onAddFileClick,
            onPreviewAttachment = { previewAttachment = it },
            onRemoveAttachment = onRemoveAttachment,
            onDismiss = onDismissEditorDialog,
            onTitleChange = onUpdateEditorTitle,
            onContentChange = onUpdateEditorContent,
            onProjectChange = onUpdateEditorProject,
            onConfirm = onSaveNote,
        )
    }

    val pendingDelete = uiState.pendingDeleteNote
    if (pendingDelete != null) {
        val displayTitle = pendingDelete.title.ifBlank { stringResource(R.string.quicknote_untitled) }
        AlertDialog(
            onDismissRequest = onDismissDelete,
            title = { Text(text = stringResource(R.string.quicknote_delete_title)) },
            text = { Text(text = stringResource(R.string.quicknote_delete_message, displayTitle)) },
            confirmButton = {
                TextButton(onClick = onConfirmDelete) {
                    Text(
                        text = stringResource(R.string.quicknote_delete_confirm),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissDelete) {
                    Text(text = stringResource(R.string.quicknote_cancel))
                }
            },
        )
    }

    val activePreview = previewAttachment
    if (activePreview != null) {
        val attachmentFile = resolveAttachmentFile(activePreview.fileName)
        val fileType = activePreview.fileName.substringAfterLast('.', "")
        AttachmentPreviewDialog(
            title = activePreview.displayName,
            file = attachmentFile,
            fileType = fileType,
            onOpenExternally = {
                val result = openWithExternalViewer(
                    context = context,
                    file = attachmentFile,
                    fileTypeHint = fileType,
                )
                if (result is ExternalOpenResult.Failed) {
                    coroutineScope.launch {
                        snackbarHostState.showSnackbar(
                            context.getString(R.string.quicknote_external_open_failed, result.reason),
                        )
                    }
                }
            },
            onDismiss = { previewAttachment = null },
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuickNoteCard(
    note: QuickNoteItemUi,
    resolveAttachmentFile: (String) -> File,
    onPreviewAttachment: (QuickNoteAttachment) -> Unit,
    onClick: () -> Unit,
    onDeleteClick: () -> Unit,
) {
    ElevatedCard(
        onClick = onClick,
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
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = note.title.ifBlank { stringResource(R.string.quicknote_untitled) },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = onDeleteClick) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = stringResource(R.string.quicknote_delete_action),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            if (note.content.isNotBlank()) {
                Text(
                    text = note.content,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (note.attachments.isNotEmpty()) {
                val previewItems = note.attachments.take(3)
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    previewItems.forEach { attachment ->
                        if (attachment.attachmentKind == QuickNoteAttachmentKind.PHOTO) {
                            LocalPhotoThumbnail(
                                file = resolveAttachmentFile(attachment.fileName),
                                contentDescription = attachment.displayName,
                                modifier = Modifier
                                    .size(64.dp)
                                    .align(Alignment.CenterVertically),
                                onClick = { onPreviewAttachment(attachment) },
                            )
                        } else {
                            AttachmentFileChip(
                                attachment = attachment,
                                onClick = { onPreviewAttachment(attachment) },
                                modifier = Modifier.align(Alignment.CenterVertically),
                            )
                        }
                    }
                    if (note.attachments.size > 3) {
                        StatusChip(
                            label = stringResource(
                                R.string.quicknote_attachments_more,
                                note.attachments.size - 3,
                            ),
                            tone = StatusTone.NEUTRAL,
                            modifier = Modifier.align(Alignment.CenterVertically),
                        )
                    }
                }
            }

            FlowRow(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (!note.projectName.isNullOrBlank()) {
                    StatusChip(
                        label = note.projectName,
                        tone = StatusTone.INFO,
                        modifier = Modifier.align(Alignment.CenterVertically),
                    )
                }
                if (note.attachmentCount > 0) {
                    StatusChip(
                        label = stringResource(R.string.quicknote_attachments_count, note.attachmentCount),
                        tone = StatusTone.NEUTRAL,
                        modifier = Modifier.align(Alignment.CenterVertically),
                    )
                }
                if (note.updatedAtText.isNotBlank()) {
                    Row(
                        modifier = Modifier.align(Alignment.CenterVertically),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Schedule,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.size(13.dp),
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text(
                            text = note.updatedAtText,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuickNoteEditorDialog(
    editorState: QuickNoteEditorState,
    projects: List<QuickNoteProjectOption>,
    isSaving: Boolean,
    saveError: Boolean,
    resolveAttachmentFile: (String) -> File,
    onAddPhotoClick: () -> Unit,
    onAddFileClick: () -> Unit,
    onPreviewAttachment: (QuickNoteAttachment) -> Unit,
    onRemoveAttachment: (String) -> Unit,
    onDismiss: () -> Unit,
    onTitleChange: (String) -> Unit,
    onContentChange: (String) -> Unit,
    onProjectChange: (String?) -> Unit,
    onConfirm: () -> Unit,
) {
    val isEditing = editorState.editingNoteId != null
    val isBusy = isSaving || editorState.isImportingAttachment

    AlertDialog(
        onDismissRequest = { if (!isSaving) onDismiss() },
        title = {
            Text(
                text = stringResource(
                    if (isEditing) R.string.quicknote_dialog_edit_title else R.string.quicknote_dialog_new_title,
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                OutlinedTextField(
                    value = editorState.title,
                    onValueChange = onTitleChange,
                    label = { Text(text = stringResource(R.string.quicknote_field_title)) },
                    placeholder = { Text(text = stringResource(R.string.quicknote_field_title_hint)) },
                    isError = editorState.bodyError,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    modifier = Modifier.fillMaxWidth(),
                )

                OutlinedTextField(
                    value = editorState.content,
                    onValueChange = onContentChange,
                    label = { Text(text = stringResource(R.string.quicknote_field_content)) },
                    placeholder = { Text(text = stringResource(R.string.quicknote_field_content_hint)) },
                    isError = editorState.bodyError,
                    supportingText = if (editorState.bodyError) {
                        { Text(text = stringResource(R.string.quicknote_field_body_required)) }
                    } else {
                        null
                    },
                    minLines = 4,
                    maxLines = 8,
                    modifier = Modifier.fillMaxWidth(),
                )

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = stringResource(R.string.quicknote_field_project),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        FilterChip(
                            selected = editorState.projectId == null,
                            onClick = { onProjectChange(null) },
                            label = { Text(text = stringResource(R.string.quicknote_project_none)) },
                        )
                        projects.forEach { project ->
                            FilterChip(
                                selected = editorState.projectId == project.id,
                                onClick = { onProjectChange(project.id) },
                                label = {
                                    Text(
                                        text = project.name,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = stringResource(R.string.quicknote_attachments_section),
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        if (editorState.attachments.isNotEmpty()) {
                            StatusChip(
                                label = stringResource(
                                    R.string.quicknote_attachments_count,
                                    editorState.attachments.size,
                                ),
                                tone = StatusTone.NEUTRAL,
                            )
                        }
                    }

                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        OutlinedButton(
                            onClick = onAddPhotoClick,
                            enabled = !isBusy,
                            modifier = Modifier.align(Alignment.CenterVertically),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.AddPhotoAlternate,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(text = stringResource(R.string.quicknote_add_photo))
                        }
                        OutlinedButton(
                            onClick = onAddFileClick,
                            enabled = !isBusy,
                            modifier = Modifier.align(Alignment.CenterVertically),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.AttachFile,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(text = stringResource(R.string.quicknote_add_file))
                        }
                    }

                    if (editorState.isImportingAttachment) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(16.dp),
                                strokeWidth = 2.dp,
                            )
                            Text(
                                text = stringResource(R.string.quicknote_importing_attachment),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }

                    editorState.attachmentError?.let { error ->
                        val errorText = when (error) {
                            QuickNoteAttachmentError.EMPTY_FILE ->
                                stringResource(R.string.quicknote_attachment_error_empty)
                            QuickNoteAttachmentError.FILE_TOO_LARGE ->
                                stringResource(R.string.quicknote_attachment_error_too_large)
                            QuickNoteAttachmentError.UNREADABLE_SOURCE ->
                                stringResource(R.string.quicknote_attachment_error_unreadable)
                            QuickNoteAttachmentError.IMPORT_FAILED ->
                                stringResource(R.string.quicknote_attachment_error_failed)
                        }
                        Text(
                            text = errorText,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                    }

                    if (editorState.attachments.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            editorState.attachments.forEach { attachment ->
                                EditorAttachmentRow(
                                    attachment = attachment,
                                    file = resolveAttachmentFile(attachment.fileName),
                                    removeEnabled = !isSaving,
                                    onPreview = { onPreviewAttachment(attachment) },
                                    onRemove = { onRemoveAttachment(attachment.id) },
                                )
                            }
                        }
                    }
                }

                if (saveError) {
                    Text(
                        text = stringResource(R.string.quicknote_save_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        },
        confirmButton = {
            Button(
                onClick = onConfirm,
                enabled = !isBusy,
            ) {
                if (isSaving) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                    )
                } else {
                    Text(text = stringResource(R.string.quicknote_save))
                }
            }
        },
        dismissButton = {
            TextButton(
                onClick = onDismiss,
                enabled = !isSaving,
            ) {
                Text(text = stringResource(R.string.quicknote_cancel))
            }
        },
    )
}

@Composable
private fun EditorAttachmentRow(
    attachment: QuickNoteAttachment,
    file: File,
    removeEnabled: Boolean,
    onPreview: () -> Unit,
    onRemove: () -> Unit,
) {
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (attachment.attachmentKind == QuickNoteAttachmentKind.PHOTO) {
                LocalPhotoThumbnail(
                    file = file,
                    contentDescription = attachment.displayName,
                    modifier = Modifier.size(48.dp),
                    onClick = onPreview,
                )
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clickable(onClick = onPreview),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = attachment.displayName,
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = attachmentKindLabel(attachment.attachmentKind),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            } else {
                AttachmentFileChip(
                    attachment = attachment,
                    onClick = onPreview,
                    modifier = Modifier.weight(1f),
                )
            }

            IconButton(
                onClick = onRemove,
                enabled = removeEnabled,
            ) {
                Icon(
                    imageVector = Icons.Outlined.Close,
                    contentDescription = stringResource(R.string.quicknote_remove_attachment),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun AttachmentFileChip(
    attachment: QuickNoteAttachment,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(999.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = modifier,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                imageVector = attachmentKindIcon(attachment.attachmentKind),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(16.dp),
            )
            Text(
                text = attachment.displayName,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 170.dp),
            )
        }
    }
}

private fun attachmentKindIcon(kind: QuickNoteAttachmentKind): ImageVector = when (kind) {
    QuickNoteAttachmentKind.PHOTO -> Icons.Outlined.Photo
    QuickNoteAttachmentKind.VIDEO -> Icons.Outlined.Videocam
    QuickNoteAttachmentKind.AUDIO -> Icons.Outlined.AudioFile
    QuickNoteAttachmentKind.DRAWING -> Icons.Outlined.Architecture
    QuickNoteAttachmentKind.FILE -> Icons.Outlined.Description
}

@Composable
private fun attachmentKindLabel(kind: QuickNoteAttachmentKind): String = when (kind) {
    QuickNoteAttachmentKind.PHOTO -> stringResource(R.string.quicknote_attachment_kind_photo)
    QuickNoteAttachmentKind.VIDEO -> stringResource(R.string.quicknote_attachment_kind_video)
    QuickNoteAttachmentKind.AUDIO -> stringResource(R.string.quicknote_attachment_kind_audio)
    QuickNoteAttachmentKind.DRAWING -> stringResource(R.string.quicknote_attachment_kind_drawing)
    QuickNoteAttachmentKind.FILE -> stringResource(R.string.quicknote_attachment_kind_file)
}
