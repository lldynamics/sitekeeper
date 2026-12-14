package com.chengjinfang.sitekeeper.feature.projects

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.FactCheck
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.file.isImageExtension
import com.chengjinfang.sitekeeper.core.model.DrawingIssueStatus
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentCategory
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentSubmissionStatus
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentVersionState
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.nonNegativeBigDecimalOrNull
import com.chengjinfang.sitekeeper.core.model.toCleanPlainString
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.LocalPhotoThumbnail
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import java.io.File
import java.util.Locale

// region Drawings

@Composable
internal fun DrawingsSectionContent(
    drawings: List<ProjectDrawing>,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    contentPadding: PaddingValues,
    onAddDrawing: () -> Unit,
    onPreviewDrawing: (ProjectDrawing) -> Unit,
    onCheckDrawingFile: (ProjectDrawing) -> Unit,
    onEditDrawing: (ProjectDrawing) -> Unit,
    onDeleteDrawing: (ProjectDrawing) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 88.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (drawings.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.Layers,
                    title = stringResource(R.string.projects_detail_drawings_empty_title),
                    message = stringResource(R.string.projects_detail_drawings_empty_message),
                    actionLabel = stringResource(R.string.projects_detail_drawings_add),
                    onActionClick = onAddDrawing,
                )
            }
        } else {
            items(drawings, key = { it.id }) { drawing ->
                ProjectDrawingCard(
                    drawing = drawing,
                    attachmentFile = drawing.fileName
                        .takeIf { it.isNotBlank() }
                        ?.let { resolveAttachmentFile(AttachmentBucket.DRAWING, it) },
                    onPreview = { onPreviewDrawing(drawing) },
                    onCheckFile = { onCheckDrawingFile(drawing) },
                    onEdit = { onEditDrawing(drawing) },
                    onDelete = { onDeleteDrawing(drawing) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ProjectDrawingCard(
    drawing: ProjectDrawing,
    attachmentFile: File?,
    onPreview: () -> Unit,
    onCheckFile: () -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    val hasAttachment = drawing.fileName.isNotBlank()

    ElevatedCard(
        onClick = { if (hasAttachment) onPreview() else onEdit() },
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
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = drawing.name.ifBlank { drawing.fileName.ifBlank { "—" } },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (drawing.drawingNumber.isNotBlank()) {
                        Text(
                            text = drawing.drawingNumber,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                Spacer(modifier = Modifier.width(8.dp))
                StatusChip(
                    label = stringResource(drawing.issueStatus.labelRes()),
                    tone = drawing.issueStatus.statusTone(),
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                val versionText = drawing.version.ifBlank { "V1" }
                val versionLabel = if (drawing.isCurrentVersion) {
                    "$versionText · ${stringResource(R.string.projects_detail_drawing_current_version)}"
                } else {
                    versionText
                }
                StatusChip(
                    label = versionLabel,
                    tone = if (drawing.isCurrentVersion) StatusTone.INFO else StatusTone.NEUTRAL,
                )
                if (drawing.fileType.isNotBlank()) {
                    StatusChip(
                        label = drawing.fileType.uppercase(Locale.US),
                        tone = StatusTone.NEUTRAL,
                    )
                }
                StatusChip(
                    label = stringResource(drawing.fileAvailabilityStatus.labelRes()),
                    tone = drawing.fileAvailabilityStatus.statusTone(),
                )
            }

            if (hasAttachment) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerLow,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(onClick = onPreview),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (attachmentFile != null && isImageExtension(drawing.fileType)) {
                            LocalPhotoThumbnail(
                                file = attachmentFile,
                                contentDescription = drawing.name,
                                modifier = Modifier.size(48.dp),
                                onClick = onPreview,
                            )
                        } else {
                            Surface(
                                shape = RoundedCornerShape(10.dp),
                                color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.6f),
                                modifier = Modifier.size(44.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.Description,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(10.dp),
                                )
                            }
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = drawing.fileName,
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (!drawing.fileAvailabilityCheckedAt.isEmpty) {
                                Text(
                                    text = stringResource(
                                        R.string.projects_detail_drawing_file_checked_at,
                                        drawing.fileAvailabilityCheckedAt.rawText,
                                    ),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }

            if (drawing.externalOpenFailureReason.isNotBlank()) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = MaterialTheme.colorScheme.errorContainer,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.WarningAmber,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onErrorContainer,
                            modifier = Modifier.size(16.dp),
                        )
                        Text(
                            text = if (!drawing.externalOpenFailedAt.isEmpty) {
                                stringResource(
                                    R.string.projects_detail_drawing_external_fail_badge,
                                    drawing.externalOpenFailedAt.rawText,
                                    drawing.externalOpenFailureReason,
                                )
                            } else {
                                stringResource(
                                    R.string.projects_detail_drawing_external_fail_short,
                                    drawing.externalOpenFailureReason,
                                )
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onErrorContainer,
                        )
                    }
                }
            }

            if (drawing.discipline.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_drawing_discipline),
                    value = drawing.discipline,
                )
            }
            if (drawing.floorArea.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_drawing_floor_area),
                    value = drawing.floorArea,
                )
            }
            if (drawing.receiver.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Person,
                    label = stringResource(R.string.projects_detail_drawing_receiver),
                    value = drawing.receiver,
                )
            }
            if (drawing.issueNote.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_drawing_issue_note),
                    value = drawing.issueNote,
                )
            }
            if (drawing.note.isNotBlank()) {
                Text(
                    text = drawing.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                FlowRow(
                    modifier = Modifier.weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (hasAttachment) {
                        TextButton(onClick = onPreview) {
                            Icon(
                                imageVector = Icons.Outlined.Visibility,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(text = stringResource(R.string.projects_attachment_preview))
                        }
                        TextButton(onClick = onCheckFile) {
                            Icon(
                                imageVector = Icons.Outlined.FactCheck,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(text = stringResource(R.string.projects_detail_drawing_check_file))
                        }
                    }
                }
                Row {
                    IconButton(onClick = onEdit) {
                        Icon(
                            imageVector = Icons.Outlined.Edit,
                            contentDescription = stringResource(R.string.projects_detail_edit),
                        )
                    }
                    IconButton(onClick = onDelete) {
                        Icon(
                            imageVector = Icons.Outlined.DeleteOutline,
                            contentDescription = stringResource(R.string.projects_detail_delete),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProjectDrawingFormDialog(
    form: ProjectDrawingFormState,
    isSaving: Boolean,
    isImportingAttachment: Boolean,
    saveError: Boolean,
    attachmentError: AttachmentError?,
    onDismissAttachmentError: () -> Unit,
    onPickFile: () -> Unit,
    onClearFile: () -> Unit,
    onUpdateForm: ((ProjectDrawingFormState) -> ProjectDrawingFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) {
                R.string.projects_detail_drawings_add
            } else {
                R.string.projects_detail_drawings_edit
            },
        ),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        if (attachmentError != null) {
            AttachmentErrorBanner(
                error = attachmentError,
                onDismiss = onDismissAttachmentError,
            )
        }

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_drawing_attachment_label),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedCard(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (form.fileName.isNotBlank()) {
                        Text(
                            text = form.originalFileDisplayName.ifBlank { form.fileName },
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            if (form.fileType.isNotBlank()) {
                                StatusChip(
                                    label = form.fileType.uppercase(Locale.US),
                                    tone = StatusTone.INFO,
                                )
                            }
                            StatusChip(
                                label = stringResource(form.fileAvailabilityStatus.labelRes()),
                                tone = form.fileAvailabilityStatus.statusTone(),
                            )
                        }
                    } else {
                        Text(
                            text = stringResource(R.string.projects_attachment_none),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }

                    if (isImportingAttachment) {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        OutlinedButton(
                            onClick = onPickFile,
                            enabled = !isSaving && !isImportingAttachment,
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.AttachFile,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = stringResource(
                                    if (form.fileName.isNotBlank()) {
                                        R.string.projects_detail_drawing_replace_file
                                    } else {
                                        R.string.projects_detail_drawing_pick_file
                                    },
                                ),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (form.fileName.isNotBlank()) {
                            TextButton(
                                onClick = onClearFile,
                                enabled = !isSaving && !isImportingAttachment,
                            ) {
                                Text(text = stringResource(R.string.projects_attachment_clear))
                            }
                        }
                    }
                }
            }
        }

        OutlinedTextField(
            value = form.name,
            onValueChange = { value -> onUpdateForm { it.copy(name = value, nameError = false) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_name)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_drawing_name_hint)) },
            isError = form.nameError,
            supportingText = if (form.nameError) {
                { Text(text = stringResource(R.string.projects_detail_drawing_name_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.drawingNumber,
            onValueChange = { value -> onUpdateForm { it.copy(drawingNumber = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_number)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.discipline,
            onValueChange = { value -> onUpdateForm { it.copy(discipline = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_discipline)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.floorArea,
            onValueChange = { value -> onUpdateForm { it.copy(floorArea = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_floor_area)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.version,
            onValueChange = { value -> onUpdateForm { it.copy(version = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_version)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = stringResource(R.string.projects_detail_drawing_current_version),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.weight(1f),
            )
            Spacer(modifier = Modifier.width(8.dp))
            Switch(
                checked = form.isCurrentVersion,
                onCheckedChange = { checked ->
                    onUpdateForm { it.copy(isCurrentVersion = checked) }
                },
            )
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_drawing_issue_status),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                DrawingIssueStatus.entries.forEach { issueStatus ->
                    FilterChip(
                        selected = form.issueStatus == issueStatus,
                        onClick = { onUpdateForm { it.copy(issueStatus = issueStatus) } },
                        label = { Text(text = stringResource(issueStatus.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.issueNote,
            onValueChange = { value -> onUpdateForm { it.copy(issueNote = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_issue_note)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.receiver,
            onValueChange = { value -> onUpdateForm { it.copy(receiver = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_receiver)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_drawing_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

// endregion

// region Documents

@Composable
internal fun DocumentsSectionContent(
    documents: List<ProjectDocument>,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    contentPadding: PaddingValues,
    onAddDocument: () -> Unit,
    onPreviewDocument: (ProjectDocument) -> Unit,
    onOpenStatusDialog: (ProjectDocument) -> Unit,
    onEditDocument: (ProjectDocument) -> Unit,
    onDeleteDocument: (ProjectDocument) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = contentPadding.calculateBottomPadding() + 88.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (documents.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.FolderOpen,
                    title = stringResource(R.string.projects_detail_documents_empty_title),
                    message = stringResource(R.string.projects_detail_documents_empty_message),
                    actionLabel = stringResource(R.string.projects_detail_documents_add),
                    onActionClick = onAddDocument,
                )
            }
        } else {
            items(documents, key = { it.id }) { document ->
                ProjectDocumentCard(
                    document = document,
                    attachmentFile = document.fileName
                        .takeIf { it.isNotBlank() }
                        ?.let { resolveAttachmentFile(AttachmentBucket.DOCUMENT, it) },
                    onPreview = { onPreviewDocument(document) },
                    onOpenStatusDialog = { onOpenStatusDialog(document) },
                    onEdit = { onEditDocument(document) },
                    onDelete = { onDeleteDocument(document) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ProjectDocumentCard(
    document: ProjectDocument,
    attachmentFile: File?,
    onPreview: () -> Unit,
    onOpenStatusDialog: () -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    val hasAttachment = document.fileName.isNotBlank()
    val amountDisplay = if (document.amount.isEmpty) {
        ""
    } else {
        document.amount.nonNegativeBigDecimalOrNull()?.toCleanPlainString() ?: document.amount.rawText
    }

    ElevatedCard(
        onClick = { if (hasAttachment) onPreview() else onEdit() },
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
                    text = document.title.ifBlank { document.fileName.ifBlank { "—" } },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Spacer(modifier = Modifier.width(8.dp))
                StatusChip(
                    label = stringResource(document.submissionStatus.labelRes()),
                    tone = document.submissionStatus.statusTone(),
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusChip(
                    label = stringResource(document.category.labelRes()),
                    tone = StatusTone.INFO,
                )
                StatusChip(
                    label = "${stringResource(R.string.projects_detail_document_version_badge, document.versionNumber)} · ${
                        stringResource(document.versionState.labelRes())
                    }",
                    tone = document.versionState.statusTone(),
                )
                val typeLabel = document.fileType.uppercase(Locale.US).ifBlank { "FILE" }
                StatusChip(
                    label = "$typeLabel · ${stringResource(R.string.projects_detail_document_pages_badge, document.pageCount)}",
                    tone = StatusTone.NEUTRAL,
                )
            }

            if (hasAttachment) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerLow,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(onClick = onPreview),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (attachmentFile != null && isImageExtension(document.fileType)) {
                            LocalPhotoThumbnail(
                                file = attachmentFile,
                                contentDescription = document.title,
                                modifier = Modifier.size(48.dp),
                                onClick = onPreview,
                            )
                        } else {
                            Surface(
                                shape = RoundedCornerShape(10.dp),
                                color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.6f),
                                modifier = Modifier.size(44.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.Description,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(10.dp),
                                )
                            }
                        }
                        Text(
                            text = document.fileName,
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }

            if (document.archiveNumber.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_document_archive_number),
                    value = document.archiveNumber,
                )
            }
            if (document.workSection.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_document_work_section),
                    value = document.workSection,
                )
            }
            if (document.responsiblePerson.isNotBlank()) {
                DetailInfoRow(
                    icon = Icons.Outlined.Person,
                    label = stringResource(R.string.projects_detail_document_responsible),
                    value = document.responsiblePerson,
                )
            }
            if (amountDisplay.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_document_amount),
                    value = amountDisplay,
                )
            }
            if (document.note.isNotBlank()) {
                Text(
                    text = document.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            if (document.statusHistory.isNotEmpty()) {
                val latest = document.statusHistory.last()
                OutlinedCard(
                    onClick = onOpenStatusDialog,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(10.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = stringResource(
                                R.string.projects_detail_document_history_title,
                                document.statusHistory.size,
                            ),
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = stringResource(
                                R.string.projects_detail_document_history_transition,
                                stringResource(latest.fromStatus.labelRes()),
                                stringResource(latest.toStatus.labelRes()),
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary,
                        )
                        val meta = listOf(latest.operatorName, latest.changedAt.rawText, latest.reason)
                            .filter { it.isNotBlank() }
                            .joinToString(" · ")
                        if (meta.isNotBlank()) {
                            Text(
                                text = meta,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                FlowRow(
                    modifier = Modifier.weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (hasAttachment) {
                        TextButton(onClick = onPreview) {
                            Icon(
                                imageVector = Icons.Outlined.Visibility,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(text = stringResource(R.string.projects_attachment_preview))
                        }
                    }
                    TextButton(onClick = onOpenStatusDialog) {
                        Icon(
                            imageVector = Icons.Outlined.History,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text(text = stringResource(R.string.projects_detail_document_status_action))
                    }
                }
                Row {
                    IconButton(onClick = onEdit) {
                        Icon(
                            imageVector = Icons.Outlined.Edit,
                            contentDescription = stringResource(R.string.projects_detail_edit),
                        )
                    }
                    IconButton(onClick = onDelete) {
                        Icon(
                            imageVector = Icons.Outlined.DeleteOutline,
                            contentDescription = stringResource(R.string.projects_detail_delete),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProjectDocumentFormDialog(
    form: ProjectDocumentFormState,
    isSaving: Boolean,
    isImportingAttachment: Boolean,
    saveError: Boolean,
    attachmentError: AttachmentError?,
    onDismissAttachmentError: () -> Unit,
    onPickFile: () -> Unit,
    onClearFile: () -> Unit,
    onUpdateForm: ((ProjectDocumentFormState) -> ProjectDocumentFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) {
                R.string.projects_detail_documents_add
            } else {
                R.string.projects_detail_documents_edit
            },
        ),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        if (attachmentError != null) {
            AttachmentErrorBanner(
                error = attachmentError,
                onDismiss = onDismissAttachmentError,
            )
        }

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_document_file_label),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedCard(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (form.fileName.isNotBlank()) {
                        Text(
                            text = form.originalFileDisplayName.ifBlank { form.fileName },
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    } else {
                        Text(
                            text = stringResource(R.string.projects_attachment_none),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }

                    if (isImportingAttachment) {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        OutlinedButton(
                            onClick = onPickFile,
                            enabled = !isSaving && !isImportingAttachment,
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.AttachFile,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = stringResource(
                                    if (form.fileName.isNotBlank()) {
                                        R.string.projects_detail_document_replace_file
                                    } else {
                                        R.string.projects_detail_document_pick_file
                                    },
                                ),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (form.fileName.isNotBlank()) {
                            TextButton(
                                onClick = onClearFile,
                                enabled = !isSaving && !isImportingAttachment,
                            ) {
                                Text(text = stringResource(R.string.projects_attachment_clear))
                            }
                        }
                    }
                }
            }
        }

        OutlinedTextField(
            value = form.title,
            onValueChange = { value -> onUpdateForm { it.copy(title = value, titleError = false) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_title)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_document_title_hint)) },
            isError = form.titleError,
            supportingText = if (form.titleError) {
                { Text(text = stringResource(R.string.projects_detail_document_title_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_document_category),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectDocumentCategory.entries.forEach { category ->
                    FilterChip(
                        selected = form.category == category,
                        onClick = { onUpdateForm { it.copy(category = category) } },
                        label = { Text(text = stringResource(category.labelRes())) },
                    )
                }
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            OutlinedTextField(
                value = form.fileType,
                onValueChange = { value -> onUpdateForm { it.copy(fileType = value) } },
                label = { Text(text = stringResource(R.string.projects_detail_document_file_type)) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                modifier = Modifier.weight(1f),
            )
            OutlinedTextField(
                value = form.pageCountInput,
                onValueChange = { value ->
                    onUpdateForm { it.copy(pageCountInput = value, pageCountError = false) }
                },
                label = { Text(text = stringResource(R.string.projects_detail_document_page_count)) },
                isError = form.pageCountError,
                supportingText = if (form.pageCountError) {
                    { Text(text = stringResource(R.string.projects_detail_document_page_count_invalid)) }
                } else {
                    null
                },
                singleLine = true,
                keyboardOptions = KeyboardOptions(
                    keyboardType = KeyboardType.Number,
                    imeAction = ImeAction.Next,
                ),
                modifier = Modifier.weight(1f),
            )
        }

        OutlinedTextField(
            value = form.amountInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(amountInput = value, amountError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_document_amount)) },
            isError = form.amountError,
            supportingText = if (form.amountError) {
                { Text(text = stringResource(R.string.projects_detail_amount_invalid)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Decimal,
                imeAction = ImeAction.Next,
            ),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.responsiblePerson,
            onValueChange = { value -> onUpdateForm { it.copy(responsiblePerson = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_responsible)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.archiveNumber,
            onValueChange = { value -> onUpdateForm { it.copy(archiveNumber = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_archive_number)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.workSection,
            onValueChange = { value -> onUpdateForm { it.copy(workSection = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_work_section)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.versionNumberInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(versionNumberInput = value, versionNumberError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_document_version_number)) },
            isError = form.versionNumberError,
            supportingText = if (form.versionNumberError) {
                { Text(text = stringResource(R.string.projects_detail_document_version_number_invalid)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Number,
                imeAction = ImeAction.Next,
            ),
            modifier = Modifier.fillMaxWidth(),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_document_version_state),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectDocumentVersionState.entries.forEach { state ->
                    FilterChip(
                        selected = form.versionState == state,
                        onClick = { onUpdateForm { it.copy(versionState = state) } },
                        label = { Text(text = stringResource(state.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProjectDocumentStatusDialog(
    form: ProjectDocumentStatusFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdateForm: ((ProjectDocumentStatusFormState) -> ProjectDocumentStatusFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(R.string.projects_detail_document_status_dialog_title),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
        confirmLabel = stringResource(R.string.projects_detail_document_apply_status),
    ) {
        if (form.documentTitle.isNotBlank()) {
            Text(
                text = form.documentTitle,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = stringResource(R.string.projects_detail_document_current_status),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            StatusChip(
                label = stringResource(form.currentStatus.labelRes()),
                tone = form.currentStatus.statusTone(),
            )
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_document_target_status),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ProjectDocumentSubmissionStatus.entries.forEach { status ->
                    FilterChip(
                        selected = form.targetStatus == status,
                        onClick = { onUpdateForm { it.copy(targetStatus = status) } },
                        label = { Text(text = stringResource(status.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.operatorName,
            onValueChange = { value -> onUpdateForm { it.copy(operatorName = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_operator)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_document_operator_hint)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.reason,
            onValueChange = { value -> onUpdateForm { it.copy(reason = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_document_reason)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_document_reason_hint)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )

        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
        Text(
            text = stringResource(
                R.string.projects_detail_document_history_title,
                form.statusHistory.size,
            ),
            style = MaterialTheme.typography.labelLarge,
        )
        if (form.statusHistory.isEmpty()) {
            Text(
                text = stringResource(R.string.projects_detail_document_history_empty),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                form.statusHistory.asReversed().forEach { entry ->
                    OutlinedCard(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(10.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                StatusChip(
                                    label = stringResource(
                                        R.string.projects_detail_document_history_transition,
                                        stringResource(entry.fromStatus.labelRes()),
                                        stringResource(entry.toStatus.labelRes()),
                                    ),
                                    tone = entry.toStatus.statusTone(),
                                )
                                if (!entry.changedAt.isEmpty) {
                                    Text(
                                        text = entry.changedAt.rawText,
                                        style = MaterialTheme.typography.labelSmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                            if (entry.operatorName.isNotBlank()) {
                                Text(
                                    text = entry.operatorName,
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.Medium,
                                )
                            }
                            if (entry.reason.isNotBlank()) {
                                Text(
                                    text = entry.reason,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// endregion
