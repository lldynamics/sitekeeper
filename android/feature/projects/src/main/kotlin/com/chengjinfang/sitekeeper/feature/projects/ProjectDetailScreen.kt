package com.chengjinfang.sitekeeper.feature.projects

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Apartment
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ScrollableTabRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.chengjinfang.sitekeeper.core.database.DailyLogDao
import com.chengjinfang.sitekeeper.core.database.ProgressTaskDao
import com.chengjinfang.sitekeeper.core.database.ProjectContactDao
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectDocumentDao
import com.chengjinfang.sitekeeper.core.database.ProjectDrawingDao
import com.chengjinfang.sitekeeper.core.database.ProjectFinancialRecordDao
import com.chengjinfang.sitekeeper.core.database.SiteTodoDao
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.file.ExternalOpenResult
import com.chengjinfang.sitekeeper.core.file.openWithExternalViewer
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.ProjectContact
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialDirection
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewOutcome
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewStatus
import com.chengjinfang.sitekeeper.core.model.nonNegativeBigDecimalOrNull
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import com.chengjinfang.sitekeeper.core.ui.components.AttachmentPreviewDialog
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.labelRes
import com.chengjinfang.sitekeeper.core.ui.components.statusTone
import java.io.File

private val DRAWING_PICKER_MIME_TYPES = arrayOf(
    "application/pdf",
    "application/acad",
    "application/dwg",
    "image/vnd.dwg",
    "application/dxf",
    "image/vnd.dxf",
    "application/octet-stream",
)

private sealed interface AttachmentPreviewTarget {
    data class Drawing(val drawing: ProjectDrawing) : AttachmentPreviewTarget
    data class Document(val document: ProjectDocument) : AttachmentPreviewTarget
    data class Photo(val title: String, val fileName: String) : AttachmentPreviewTarget
}

@Composable
fun ProjectDetailRoute(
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
    onBackClick: () -> Unit,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val viewModel: ProjectDetailViewModel = viewModel(
        key = "project_detail_$projectId",
        factory = ProjectDetailViewModel.factory(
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
        ),
    )
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()
    var previewTarget by remember { mutableStateOf<AttachmentPreviewTarget?>(null) }

    val drawingFileLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            viewModel.importDrawingFromUri(context, uri)
        }
    }

    val documentFileLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            viewModel.importDocumentFromUri(context, uri)
        }
    }

    val dailyLogPhotoLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            viewModel.importDailyLogPhotoFromUri(context, uri)
        }
    }

    val todoBeforePhotoLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            viewModel.importSiteTodoPhotoFromUri(context, SiteTodoPhotoSlot.BEFORE, uri)
        }
    }

    val todoAfterPhotoLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) {
            viewModel.importSiteTodoPhotoFromUri(context, SiteTodoPhotoSlot.AFTER, uri)
        }
    }

    val resolveAttachmentFile: (AttachmentBucket, String) -> File? = remember(attachmentStorage) {
        { bucket, fileName ->
            if (fileName.isBlank()) {
                null
            } else {
                runCatching { attachmentStorage.fileFor(bucket, fileName) }.getOrNull()
            }
        }
    }

    ProjectDetailScreen(
        uiState = uiState,
        resolveAttachmentFile = resolveAttachmentFile,
        contentPadding = contentPadding,
        onBackClick = onBackClick,
        onSelectSection = viewModel::selectSection,
        onDismissAttachmentError = viewModel::clearAttachmentError,
        onQuickStatusChange = viewModel::updateProjectStatus,
        onOpenEditProject = viewModel::openEditProject,
        onDismissEditProject = viewModel::dismissEditProject,
        onUpdateEditProjectForm = viewModel::updateEditProjectForm,
        onSaveEditProject = viewModel::saveEditProject,
        onRequestDeleteProject = viewModel::requestDeleteProject,
        onOpenDailyLogForm = viewModel::openDailyLogForm,
        onDismissDailyLogForm = viewModel::dismissDailyLogForm,
        onUpdateDailyLogForm = viewModel::updateDailyLogForm,
        onPickDailyLogPhoto = {
            dailyLogPhotoLauncher.launch(
                PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
            )
        },
        onRemoveDailyLogPhoto = viewModel::removeDailyLogPhoto,
        onSaveDailyLog = viewModel::saveDailyLog,
        onSiteTodoFilterChange = viewModel::setSiteTodoFilter,
        onOpenSiteTodoForm = viewModel::openSiteTodoForm,
        onDismissSiteTodoForm = viewModel::dismissSiteTodoForm,
        onUpdateSiteTodoForm = viewModel::updateSiteTodoForm,
        onPickSiteTodoPhoto = { slot ->
            val request = PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
            when (slot) {
                SiteTodoPhotoSlot.BEFORE -> todoBeforePhotoLauncher.launch(request)
                SiteTodoPhotoSlot.AFTER -> todoAfterPhotoLauncher.launch(request)
            }
        },
        onClearSiteTodoPhoto = viewModel::clearSiteTodoPhoto,
        onSaveSiteTodo = viewModel::saveSiteTodo,
        onToggleSiteTodoDone = { todo -> viewModel.toggleSiteTodoDone(todo.id) },
        onOpenSiteTodoReview = { todo -> viewModel.openSiteTodoReview(todo.id) },
        onDismissSiteTodoReview = viewModel::dismissSiteTodoReview,
        onSetSiteTodoReviewEnabled = viewModel::setSiteTodoReviewEnabled,
        onSetSiteTodoReviewStatus = viewModel::setSiteTodoReviewStatus,
        onSetSiteTodoReviewOutcome = viewModel::setSiteTodoReviewOutcome,
        onSetSiteTodoReviewAppendRecord = viewModel::setSiteTodoReviewAppendRecord,
        onUpdateSiteTodoReviewForm = viewModel::updateSiteTodoReviewForm,
        onSaveSiteTodoReview = viewModel::saveSiteTodoReview,
        onOpenProgressTaskForm = viewModel::openProgressTaskForm,
        onDismissProgressTaskForm = viewModel::dismissProgressTaskForm,
        onUpdateProgressTaskForm = viewModel::updateProgressTaskForm,
        onSetProgressTaskPercent = viewModel::updateProgressTaskCompletionPercent,
        onSaveProgressTask = viewModel::saveProgressTask,
        onOpenProjectContactForm = viewModel::openProjectContactForm,
        onDismissProjectContactForm = viewModel::dismissProjectContactForm,
        onUpdateProjectContactForm = viewModel::updateProjectContactForm,
        onSaveProjectContact = viewModel::saveProjectContact,
        onOpenLinkContactDialog = viewModel::openLinkContactDialog,
        onDismissLinkContactDialog = viewModel::dismissLinkContactDialog,
        onLinkExistingContact = viewModel::linkExistingContact,
        onFinancialFilterChange = viewModel::setFinancialFilter,
        onOpenFinancialRecordForm = viewModel::openFinancialRecordForm,
        onDismissFinancialRecordForm = viewModel::dismissFinancialRecordForm,
        onSetFinancialDirection = viewModel::setFinancialDirection,
        onUpdateFinancialRecordForm = viewModel::updateFinancialRecordForm,
        onSaveFinancialRecord = viewModel::saveFinancialRecord,
        onOpenDrawingForm = viewModel::openProjectDrawingForm,
        onDismissDrawingForm = viewModel::dismissProjectDrawingForm,
        onPickDrawingFile = { drawingFileLauncher.launch(DRAWING_PICKER_MIME_TYPES) },
        onClearDrawingFile = viewModel::clearDrawingFormAttachment,
        onUpdateDrawingForm = viewModel::updateProjectDrawingForm,
        onSaveDrawing = viewModel::saveProjectDrawing,
        onCheckDrawingFile = { drawing -> viewModel.checkDrawingFileAvailability(drawing.id) },
        onPreviewDrawing = { drawing ->
            if (drawing.fileName.isNotBlank()) {
                previewTarget = AttachmentPreviewTarget.Drawing(drawing)
            }
        },
        onOpenDocumentForm = viewModel::openProjectDocumentForm,
        onDismissDocumentForm = viewModel::dismissProjectDocumentForm,
        onPickDocumentFile = { documentFileLauncher.launch(arrayOf("*/*")) },
        onClearDocumentFile = viewModel::clearDocumentFormAttachment,
        onUpdateDocumentForm = viewModel::updateProjectDocumentForm,
        onSaveDocument = viewModel::saveProjectDocument,
        onPreviewDocument = { document ->
            if (document.fileName.isNotBlank()) {
                previewTarget = AttachmentPreviewTarget.Document(document)
            }
        },
        onOpenDocumentStatusDialog = viewModel::openProjectDocumentStatusDialog,
        onDismissDocumentStatusDialog = viewModel::dismissProjectDocumentStatusDialog,
        onUpdateDocumentStatusForm = viewModel::updateProjectDocumentStatusForm,
        onSubmitDocumentStatus = viewModel::submitProjectDocumentStatusTransition,
        onPreviewPhoto = { title, fileName ->
            if (fileName.isNotBlank()) {
                previewTarget = AttachmentPreviewTarget.Photo(title = title, fileName = fileName)
            }
        },
        onRequestDelete = viewModel::requestDelete,
        onDismissDelete = viewModel::dismissDeleteDialog,
        onConfirmDelete = { viewModel.confirmDelete(onProjectDeleted = onBackClick) },
        modifier = modifier,
    )

    previewTarget?.let { target ->
        when (target) {
            is AttachmentPreviewTarget.Drawing -> {
                val file = resolveAttachmentFile(AttachmentBucket.DRAWING, target.drawing.fileName)
                if (file == null) {
                    previewTarget = null
                } else {
                    AttachmentPreviewDialog(
                        title = target.drawing.name.ifBlank { target.drawing.fileName },
                        file = file,
                        fileType = target.drawing.fileType,
                        onOpenExternally = {
                            when (
                                val result = openWithExternalViewer(
                                    context = context,
                                    file = file,
                                    fileTypeHint = target.drawing.fileType,
                                )
                            ) {
                                ExternalOpenResult.Opened -> {
                                    viewModel.clearDrawingExternalOpenFailure(target.drawing.id)
                                }
                                is ExternalOpenResult.Failed -> {
                                    viewModel.recordDrawingExternalOpenFailure(
                                        drawingId = target.drawing.id,
                                        reason = result.reason,
                                    )
                                    previewTarget = null
                                }
                            }
                        },
                        onDismiss = { previewTarget = null },
                    )
                }
            }
            is AttachmentPreviewTarget.Document -> {
                val file = resolveAttachmentFile(AttachmentBucket.DOCUMENT, target.document.fileName)
                if (file == null) {
                    previewTarget = null
                } else {
                    AttachmentPreviewDialog(
                        title = target.document.title.ifBlank { target.document.fileName },
                        file = file,
                        fileType = target.document.fileType,
                        onOpenExternally = {
                            when (
                                val result = openWithExternalViewer(
                                    context = context,
                                    file = file,
                                    fileTypeHint = target.document.fileType,
                                )
                            ) {
                                ExternalOpenResult.Opened -> Unit
                                is ExternalOpenResult.Failed -> {
                                    viewModel.reportAttachmentError(
                                        AttachmentError.ExternalOpenFailed(result.reason),
                                    )
                                    previewTarget = null
                                }
                            }
                        },
                        onDismiss = { previewTarget = null },
                    )
                }
            }
            is AttachmentPreviewTarget.Photo -> {
                val file = resolveAttachmentFile(AttachmentBucket.PHOTO, target.fileName)
                if (file == null) {
                    previewTarget = null
                } else {
                    val fileType = target.fileName.substringAfterLast('.', "jpg")
                    AttachmentPreviewDialog(
                        title = target.title,
                        file = file,
                        fileType = fileType,
                        onOpenExternally = {
                            when (
                                val result = openWithExternalViewer(
                                    context = context,
                                    file = file,
                                    fileTypeHint = fileType,
                                )
                            ) {
                                ExternalOpenResult.Opened -> Unit
                                is ExternalOpenResult.Failed -> {
                                    viewModel.reportAttachmentError(
                                        AttachmentError.ExternalOpenFailed(result.reason),
                                    )
                                    previewTarget = null
                                }
                            }
                        },
                        onDismiss = { previewTarget = null },
                    )
                }
            }
        }
    }
}

@Composable
fun ProjectDetailScreen(
    uiState: ProjectDetailUiState,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onBackClick: () -> Unit,
    onSelectSection: (ProjectDetailSection) -> Unit,
    onDismissAttachmentError: () -> Unit,
    onQuickStatusChange: (ProjectStatus) -> Unit,
    onOpenEditProject: () -> Unit,
    onDismissEditProject: () -> Unit,
    onUpdateEditProjectForm: ((ProjectEditFormState) -> ProjectEditFormState) -> Unit,
    onSaveEditProject: () -> Unit,
    onRequestDeleteProject: () -> Unit,
    onOpenDailyLogForm: (DailyLog?) -> Unit,
    onDismissDailyLogForm: () -> Unit,
    onUpdateDailyLogForm: ((DailyLogFormState) -> DailyLogFormState) -> Unit,
    onPickDailyLogPhoto: () -> Unit,
    onRemoveDailyLogPhoto: (String) -> Unit,
    onSaveDailyLog: () -> Unit,
    onSiteTodoFilterChange: (SiteTodoFilter) -> Unit,
    onOpenSiteTodoForm: (SiteTodo?) -> Unit,
    onDismissSiteTodoForm: () -> Unit,
    onUpdateSiteTodoForm: ((SiteTodoFormState) -> SiteTodoFormState) -> Unit,
    onPickSiteTodoPhoto: (SiteTodoPhotoSlot) -> Unit,
    onClearSiteTodoPhoto: (SiteTodoPhotoSlot) -> Unit,
    onSaveSiteTodo: () -> Unit,
    onToggleSiteTodoDone: (SiteTodo) -> Unit,
    onOpenSiteTodoReview: (SiteTodo) -> Unit,
    onDismissSiteTodoReview: () -> Unit,
    onSetSiteTodoReviewEnabled: (Boolean) -> Unit,
    onSetSiteTodoReviewStatus: (SiteTodoReviewStatus) -> Unit,
    onSetSiteTodoReviewOutcome: (SiteTodoReviewOutcome) -> Unit,
    onSetSiteTodoReviewAppendRecord: (Boolean) -> Unit,
    onUpdateSiteTodoReviewForm: ((SiteTodoReviewFormState) -> SiteTodoReviewFormState) -> Unit,
    onSaveSiteTodoReview: () -> Unit,
    onOpenProgressTaskForm: (ProgressTask?) -> Unit,
    onDismissProgressTaskForm: () -> Unit,
    onUpdateProgressTaskForm: ((ProgressTaskFormState) -> ProgressTaskFormState) -> Unit,
    onSetProgressTaskPercent: (Int) -> Unit,
    onSaveProgressTask: () -> Unit,
    onOpenProjectContactForm: (ProjectContact?) -> Unit,
    onDismissProjectContactForm: () -> Unit,
    onUpdateProjectContactForm: ((ProjectContactFormState) -> ProjectContactFormState) -> Unit,
    onSaveProjectContact: () -> Unit,
    onOpenLinkContactDialog: () -> Unit,
    onDismissLinkContactDialog: () -> Unit,
    onLinkExistingContact: (String) -> Unit,
    onFinancialFilterChange: (ProjectFinancialFilter) -> Unit,
    onOpenFinancialRecordForm: (ProjectFinancialRecord?) -> Unit,
    onDismissFinancialRecordForm: () -> Unit,
    onSetFinancialDirection: (ProjectFinancialDirection) -> Unit,
    onUpdateFinancialRecordForm: ((FinancialRecordFormState) -> FinancialRecordFormState) -> Unit,
    onSaveFinancialRecord: () -> Unit,
    onOpenDrawingForm: (ProjectDrawing?) -> Unit,
    onDismissDrawingForm: () -> Unit,
    onPickDrawingFile: () -> Unit,
    onClearDrawingFile: () -> Unit,
    onUpdateDrawingForm: ((ProjectDrawingFormState) -> ProjectDrawingFormState) -> Unit,
    onSaveDrawing: () -> Unit,
    onCheckDrawingFile: (ProjectDrawing) -> Unit,
    onPreviewDrawing: (ProjectDrawing) -> Unit,
    onOpenDocumentForm: (ProjectDocument?) -> Unit,
    onDismissDocumentForm: () -> Unit,
    onPickDocumentFile: () -> Unit,
    onClearDocumentFile: () -> Unit,
    onUpdateDocumentForm: ((ProjectDocumentFormState) -> ProjectDocumentFormState) -> Unit,
    onSaveDocument: () -> Unit,
    onPreviewDocument: (ProjectDocument) -> Unit,
    onOpenDocumentStatusDialog: (ProjectDocument) -> Unit,
    onDismissDocumentStatusDialog: () -> Unit,
    onUpdateDocumentStatusForm: ((ProjectDocumentStatusFormState) -> ProjectDocumentStatusFormState) -> Unit,
    onSubmitDocumentStatus: () -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onRequestDelete: (ProjectDetailDeleteTarget) -> Unit,
    onDismissDelete: () -> Unit,
    onConfirmDelete: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val project = uiState.project

    Column(modifier = modifier.fillMaxSize()) {
        Surface(
            color = MaterialTheme.colorScheme.surface,
            tonalElevation = 1.dp,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = contentPadding.calculateTopPadding()),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    IconButton(onClick = onBackClick) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                            contentDescription = stringResource(R.string.projects_detail_back),
                        )
                    }
                    Text(
                        text = project?.name ?: stringResource(R.string.projects_title),
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (project != null) {
                        Spacer(modifier = Modifier.width(6.dp))
                        StatusChip(
                            label = stringResource(project.status.labelRes()),
                            tone = project.status.statusTone(),
                        )
                        IconButton(onClick = onOpenEditProject) {
                            Icon(
                                imageVector = Icons.Outlined.Edit,
                                contentDescription = stringResource(R.string.projects_detail_overview_edit_action),
                            )
                        }
                    }
                }

                if (project != null) {
                    val sections = ProjectDetailSection.entries
                    ScrollableTabRow(
                        selectedTabIndex = sections.indexOf(uiState.selectedSection),
                        edgePadding = 16.dp,
                        containerColor = MaterialTheme.colorScheme.surface,
                    ) {
                        sections.forEach { section ->
                            Tab(
                                selected = uiState.selectedSection == section,
                                onClick = { onSelectSection(section) },
                                text = {
                                    Text(
                                        text = stringResource(section.labelRes),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                } else {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                }
            }
        }

        uiState.attachmentError?.let { error ->
            AttachmentErrorBanner(
                error = error,
                onDismiss = onDismissAttachmentError,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
        }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            when {
                uiState.isDeleted -> {
                    // Navigating back immediately after project deletion
                }
                uiState.isLoading -> {
                    CircularProgressIndicator(
                        modifier = Modifier.align(Alignment.Center),
                    )
                }
                project == null -> {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(16.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        EmptyStateCard(
                            icon = Icons.Outlined.Apartment,
                            title = stringResource(R.string.projects_detail_not_found_title),
                            message = stringResource(R.string.projects_detail_not_found_message),
                            actionLabel = stringResource(R.string.projects_detail_back),
                            onActionClick = onBackClick,
                        )
                    }
                }
                else -> {
                    when (uiState.selectedSection) {
                        ProjectDetailSection.OVERVIEW -> {
                            OverviewSectionContent(
                                project = project,
                                financialMetrics = uiState.financialMetrics,
                                isSaving = uiState.isSaving,
                                contentPadding = contentPadding,
                                onQuickStatusChange = onQuickStatusChange,
                                onEditProject = onOpenEditProject,
                                onRequestDeleteProject = onRequestDeleteProject,
                            )
                        }
                        ProjectDetailSection.DAILY_LOGS -> {
                            DailyLogsSectionContent(
                                logs = uiState.dailyLogs,
                                resolveAttachmentFile = resolveAttachmentFile,
                                contentPadding = contentPadding,
                                onAddLog = { onOpenDailyLogForm(null) },
                                onEditLog = { log -> onOpenDailyLogForm(log) },
                                onPreviewPhoto = onPreviewPhoto,
                                onDeleteLog = { log ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.DailyLogItem(
                                            id = log.id,
                                            dateText = log.date.rawText.ifBlank { "—" },
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.SITE_TODOS -> {
                            SiteTodosSectionContent(
                                allTodos = uiState.allSiteTodos,
                                filteredTodos = uiState.filteredSiteTodos,
                                selectedFilter = uiState.siteTodoFilter,
                                resolveAttachmentFile = resolveAttachmentFile,
                                contentPadding = contentPadding,
                                onFilterChange = onSiteTodoFilterChange,
                                onAddTodo = { onOpenSiteTodoForm(null) },
                                onEditTodo = { todo -> onOpenSiteTodoForm(todo) },
                                onToggleDone = onToggleSiteTodoDone,
                                onOpenReview = onOpenSiteTodoReview,
                                onPreviewPhoto = onPreviewPhoto,
                                onDeleteTodo = { todo ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.SiteTodoItem(
                                            id = todo.id,
                                            title = todo.title.ifBlank { "—" },
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.PROGRESS_TASKS -> {
                            ProgressTasksSectionContent(
                                tasks = uiState.progressTasks,
                                contentPadding = contentPadding,
                                onAddTask = { onOpenProgressTaskForm(null) },
                                onEditTask = { task -> onOpenProgressTaskForm(task) },
                                onDeleteTask = { task ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.ProgressTaskItem(
                                            id = task.id,
                                            title = task.title,
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.PROJECT_CONTACTS -> {
                            ProjectContactsSectionContent(
                                contacts = uiState.projectContacts,
                                hasLinkableContacts = uiState.linkableContacts.isNotEmpty(),
                                contentPadding = contentPadding,
                                onAddContact = { onOpenProjectContactForm(null) },
                                onLinkExistingClick = onOpenLinkContactDialog,
                                onEditContact = { contact -> onOpenProjectContactForm(contact) },
                                onDeleteContact = { contact ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.ContactItem(
                                            id = contact.id,
                                            name = contact.name.ifBlank { "—" },
                                            linkedProjectCount = contact.allProjectIDs.size,
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.FINANCIALS -> {
                            FinancialsSectionContent(
                                financialMetrics = uiState.financialMetrics,
                                allRecords = uiState.allFinancialRecords,
                                filteredRecords = uiState.filteredFinancialRecords,
                                selectedFilter = uiState.financialFilter,
                                contentPadding = contentPadding,
                                onFilterChange = onFinancialFilterChange,
                                onAddRecord = { onOpenFinancialRecordForm(null) },
                                onEditRecord = { record -> onOpenFinancialRecordForm(record) },
                                onDeleteRecord = { record ->
                                    val amountDisplay = record.amount
                                        .nonNegativeBigDecimalOrNull()
                                        ?.toCleanPlainString()
                                        ?: record.amount.rawText.ifBlank { "—" }
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.FinancialRecordItem(
                                            id = record.id,
                                            label = record.counterparty.ifBlank { record.category.rawValue },
                                            amountText = amountDisplay,
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.DRAWINGS -> {
                            DrawingsSectionContent(
                                drawings = uiState.drawings,
                                resolveAttachmentFile = resolveAttachmentFile,
                                contentPadding = contentPadding,
                                onAddDrawing = { onOpenDrawingForm(null) },
                                onPreviewDrawing = onPreviewDrawing,
                                onCheckDrawingFile = onCheckDrawingFile,
                                onEditDrawing = { drawing -> onOpenDrawingForm(drawing) },
                                onDeleteDrawing = { drawing ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.DrawingItem(
                                            id = drawing.id,
                                            name = drawing.name.ifBlank { drawing.fileName.ifBlank { "—" } },
                                        ),
                                    )
                                },
                            )
                        }
                        ProjectDetailSection.DOCUMENTS -> {
                            DocumentsSectionContent(
                                documents = uiState.documents,
                                resolveAttachmentFile = resolveAttachmentFile,
                                contentPadding = contentPadding,
                                onAddDocument = { onOpenDocumentForm(null) },
                                onPreviewDocument = onPreviewDocument,
                                onOpenStatusDialog = onOpenDocumentStatusDialog,
                                onEditDocument = { document -> onOpenDocumentForm(document) },
                                onDeleteDocument = { document ->
                                    onRequestDelete(
                                        ProjectDetailDeleteTarget.DocumentItem(
                                            id = document.id,
                                            title = document.title.ifBlank { document.fileName.ifBlank { "—" } },
                                        ),
                                    )
                                },
                            )
                        }
                    }

                    val fabConfig: Pair<Int, () -> Unit>? = when (uiState.selectedSection) {
                        ProjectDetailSection.OVERVIEW -> null
                        ProjectDetailSection.DAILY_LOGS ->
                            R.string.projects_detail_logs_add to { onOpenDailyLogForm(null) }
                        ProjectDetailSection.SITE_TODOS ->
                            R.string.projects_detail_todos_add to { onOpenSiteTodoForm(null) }
                        ProjectDetailSection.PROGRESS_TASKS ->
                            R.string.projects_detail_progress_add to { onOpenProgressTaskForm(null) }
                        ProjectDetailSection.PROJECT_CONTACTS ->
                            R.string.projects_detail_contacts_add to { onOpenProjectContactForm(null) }
                        ProjectDetailSection.FINANCIALS ->
                            R.string.projects_detail_finance_add to { onOpenFinancialRecordForm(null) }
                        ProjectDetailSection.DRAWINGS ->
                            R.string.projects_detail_drawings_add to { onOpenDrawingForm(null) }
                        ProjectDetailSection.DOCUMENTS ->
                            R.string.projects_detail_documents_add to { onOpenDocumentForm(null) }
                    }

                    if (fabConfig != null) {
                        val (descRes, onFabClick) = fabConfig
                        FloatingActionButton(
                            onClick = onFabClick,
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
                                contentDescription = stringResource(descRes),
                            )
                        }
                    }
                }
            }
        }
    }

    uiState.editProjectForm?.let { form ->
        EditProjectDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdateForm = onUpdateEditProjectForm,
            onDismiss = onDismissEditProject,
            onConfirm = onSaveEditProject,
        )
    }

    uiState.dailyLogForm?.let { form ->
        DailyLogFormDialog(
            form = form,
            resolveAttachmentFile = resolveAttachmentFile,
            isSaving = uiState.isSaving,
            isImportingAttachment = uiState.isImportingAttachment,
            saveError = uiState.saveError,
            attachmentError = uiState.attachmentError,
            onDismissAttachmentError = onDismissAttachmentError,
            onPickPhoto = onPickDailyLogPhoto,
            onRemovePhoto = onRemoveDailyLogPhoto,
            onPreviewPhoto = onPreviewPhoto,
            onUpdateForm = onUpdateDailyLogForm,
            onDismiss = onDismissDailyLogForm,
            onConfirm = onSaveDailyLog,
        )
    }

    uiState.siteTodoForm?.let { form ->
        SiteTodoFormDialog(
            form = form,
            resolveAttachmentFile = resolveAttachmentFile,
            isSaving = uiState.isSaving,
            isImportingAttachment = uiState.isImportingAttachment,
            saveError = uiState.saveError,
            attachmentError = uiState.attachmentError,
            onDismissAttachmentError = onDismissAttachmentError,
            onPickPhoto = onPickSiteTodoPhoto,
            onClearPhoto = onClearSiteTodoPhoto,
            onPreviewPhoto = onPreviewPhoto,
            onUpdateForm = onUpdateSiteTodoForm,
            onDismiss = onDismissSiteTodoForm,
            onConfirm = onSaveSiteTodo,
        )
    }

    uiState.siteTodoReviewForm?.let { form ->
        SiteTodoReviewDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onSetEnabled = onSetSiteTodoReviewEnabled,
            onSetStatus = onSetSiteTodoReviewStatus,
            onSetOutcome = onSetSiteTodoReviewOutcome,
            onSetAppendRecord = onSetSiteTodoReviewAppendRecord,
            onUpdateForm = onUpdateSiteTodoReviewForm,
            onDismiss = onDismissSiteTodoReview,
            onConfirm = onSaveSiteTodoReview,
        )
    }

    uiState.progressTaskForm?.let { form ->
        ProgressTaskFormDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdateForm = onUpdateProgressTaskForm,
            onSetCompletionPercent = onSetProgressTaskPercent,
            onDismiss = onDismissProgressTaskForm,
            onConfirm = onSaveProgressTask,
        )
    }

    uiState.projectContactForm?.let { form ->
        ProjectContactFormDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdateForm = onUpdateProjectContactForm,
            onDismiss = onDismissProjectContactForm,
            onConfirm = onSaveProjectContact,
        )
    }

    if (uiState.isLinkContactDialogOpen) {
        LinkExistingContactDialog(
            linkableContacts = uiState.linkableContacts,
            isSaving = uiState.isSaving,
            onSelectContact = onLinkExistingContact,
            onDismiss = onDismissLinkContactDialog,
        )
    }

    uiState.financialRecordForm?.let { form ->
        FinancialRecordFormDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onSetDirection = onSetFinancialDirection,
            onUpdateForm = onUpdateFinancialRecordForm,
            onDismiss = onDismissFinancialRecordForm,
            onConfirm = onSaveFinancialRecord,
        )
    }

    uiState.drawingForm?.let { form ->
        ProjectDrawingFormDialog(
            form = form,
            isSaving = uiState.isSaving,
            isImportingAttachment = uiState.isImportingAttachment,
            saveError = uiState.saveError,
            attachmentError = uiState.attachmentError,
            onDismissAttachmentError = onDismissAttachmentError,
            onPickFile = onPickDrawingFile,
            onClearFile = onClearDrawingFile,
            onUpdateForm = onUpdateDrawingForm,
            onDismiss = onDismissDrawingForm,
            onConfirm = onSaveDrawing,
        )
    }

    uiState.documentForm?.let { form ->
        ProjectDocumentFormDialog(
            form = form,
            isSaving = uiState.isSaving,
            isImportingAttachment = uiState.isImportingAttachment,
            saveError = uiState.saveError,
            attachmentError = uiState.attachmentError,
            onDismissAttachmentError = onDismissAttachmentError,
            onPickFile = onPickDocumentFile,
            onClearFile = onClearDocumentFile,
            onUpdateForm = onUpdateDocumentForm,
            onDismiss = onDismissDocumentForm,
            onConfirm = onSaveDocument,
        )
    }

    uiState.documentStatusForm?.let { form ->
        ProjectDocumentStatusDialog(
            form = form,
            isSaving = uiState.isSaving,
            saveError = uiState.saveError,
            onUpdateForm = onUpdateDocumentStatusForm,
            onDismiss = onDismissDocumentStatusDialog,
            onConfirm = onSubmitDocumentStatus,
        )
    }

    uiState.pendingDeleteTarget?.let { target ->
        ProjectDetailDeleteDialog(
            target = target,
            onDismiss = onDismissDelete,
            onConfirm = onConfirmDelete,
        )
    }
}
