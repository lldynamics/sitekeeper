package com.chengjinfang.sitekeeper.feature.projects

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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.CheckBox
import androidx.compose.material.icons.outlined.CheckBoxOutlineBlank
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.RateReview
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.WbSunny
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
import androidx.compose.material3.Slider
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
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.LogPhoto
import com.chengjinfang.sitekeeper.core.model.PhotoTag
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewOutcome
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewStatus
import com.chengjinfang.sitekeeper.core.model.TodoIssueType
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import com.chengjinfang.sitekeeper.core.ui.components.EmptyStateCard
import com.chengjinfang.sitekeeper.core.ui.components.LocalPhotoThumbnail
import com.chengjinfang.sitekeeper.core.ui.components.StatusChip
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone
import java.io.File
import java.time.LocalDate
import kotlin.math.roundToInt

// region Daily Logs

@Composable
internal fun DailyLogsSectionContent(
    logs: List<DailyLog>,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    contentPadding: PaddingValues,
    onAddLog: () -> Unit,
    onEditLog: (DailyLog) -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onDeleteLog: (DailyLog) -> Unit,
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
        if (logs.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.EditNote,
                    title = stringResource(R.string.projects_detail_logs_empty_title),
                    message = stringResource(R.string.projects_detail_logs_empty_message),
                    actionLabel = stringResource(R.string.projects_detail_logs_add),
                    onActionClick = onAddLog,
                )
            }
        } else {
            items(logs, key = { it.id }) { log ->
                DailyLogCard(
                    log = log,
                    resolveAttachmentFile = resolveAttachmentFile,
                    onEdit = { onEditLog(log) },
                    onPreviewPhoto = onPreviewPhoto,
                    onDelete = { onDeleteLog(log) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DailyLogCard(
    log: DailyLog,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    onEdit: () -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onDelete: () -> Unit,
) {
    ElevatedCard(
        onClick = onEdit,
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
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.CalendarToday,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = log.date.rawText.ifBlank { "—" },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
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

            if (log.weather.isNotBlank() || !log.workers.isEmpty || log.photoAttachments.isNotEmpty()) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (log.weather.isNotBlank()) {
                        StatusChip(label = log.weather, tone = StatusTone.INFO)
                    }
                    if (!log.workers.isEmpty) {
                        StatusChip(
                            label = stringResource(
                                R.string.projects_detail_log_workers_display,
                                log.workers.rawText,
                            ),
                            tone = StatusTone.NEUTRAL,
                        )
                    }
                    if (log.photoAttachments.isNotEmpty()) {
                        StatusChip(
                            label = stringResource(
                                R.string.projects_detail_log_photos_count,
                                log.photoAttachments.size,
                            ),
                            tone = StatusTone.SUCCESS,
                        )
                    }
                }
            }

            if (log.content.isNotBlank()) {
                Text(
                    text = log.content,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }

            if (log.photoAttachments.isNotEmpty()) {
                LazyRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(log.photoAttachments, key = { "${it.id}_${it.fileName}" }) { photo ->
                        val file = photo.fileName
                            .takeIf { it.isNotBlank() }
                            ?.let { resolveAttachmentFile(AttachmentBucket.PHOTO, it) }
                        if (file != null) {
                            val titleText = photo.note.ifBlank { stringResource(photo.tag.labelRes()) }
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier.width(72.dp),
                            ) {
                                LocalPhotoThumbnail(
                                    file = file,
                                    contentDescription = titleText,
                                    modifier = Modifier.size(68.dp),
                                    onClick = { onPreviewPhoto(titleText, photo.fileName) },
                                )
                                Text(
                                    text = stringResource(photo.tag.labelRes()),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            val extraPairs = buildList {
                if (log.safety.isNotBlank()) add(R.string.projects_detail_log_safety to log.safety)
                if (log.materials.isNotBlank()) add(R.string.projects_detail_log_materials to log.materials)
                if (log.qualityIssue.isNotBlank()) add(R.string.projects_detail_log_quality_issue to log.qualityIssue)
                if (log.rectification.isNotBlank()) add(R.string.projects_detail_log_rectification to log.rectification)
                if (log.tomorrowPlan.isNotBlank()) add(R.string.projects_detail_log_tomorrow_plan to log.tomorrowPlan)
                if (log.confirmer.isNotBlank()) add(R.string.projects_detail_log_confirmer to log.confirmer)
            }

            if (extraPairs.isNotEmpty()) {
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    extraPairs.forEach { (labelRes, value) ->
                        DetailInfoRow(label = stringResource(labelRes), value = value)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DailyLogFormDialog(
    form: DailyLogFormState,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    isSaving: Boolean,
    isImportingAttachment: Boolean,
    saveError: Boolean,
    attachmentError: AttachmentError?,
    onDismissAttachmentError: () -> Unit,
    onPickPhoto: () -> Unit,
    onRemovePhoto: (String) -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onUpdateForm: ((DailyLogFormState) -> DailyLogFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val weatherPresets = listOf(
        stringResource(R.string.projects_detail_weather_sunny),
        stringResource(R.string.projects_detail_weather_cloudy),
        stringResource(R.string.projects_detail_weather_overcast),
        stringResource(R.string.projects_detail_weather_rainy),
    )

    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) R.string.projects_detail_logs_add else R.string.projects_detail_logs_edit,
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
        DateInputField(
            value = form.dateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(dateInput = value, dateError = false) }
            },
            label = stringResource(R.string.projects_detail_log_date),
            isError = form.dateError,
            errorText = stringResource(R.string.projects_detail_log_date_required),
        )

        OutlinedTextField(
            value = form.weather,
            onValueChange = { value -> onUpdateForm { it.copy(weather = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_weather)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_log_weather_hint)) },
            leadingIcon = { Icon(imageVector = Icons.Outlined.WbSunny, contentDescription = null) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            weatherPresets.forEach { preset ->
                FilterChip(
                    selected = form.weather == preset,
                    onClick = { onUpdateForm { it.copy(weather = preset) } },
                    label = { Text(text = preset) },
                )
            }
        }

        OutlinedTextField(
            value = form.workersInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(workersInput = value, workersError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_log_workers)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_log_workers_hint)) },
            leadingIcon = { Icon(imageVector = Icons.Outlined.Group, contentDescription = null) },
            isError = form.workersError,
            supportingText = if (form.workersError) {
                { Text(text = stringResource(R.string.projects_field_contract_invalid)) }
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
            value = form.content,
            onValueChange = { value ->
                onUpdateForm { it.copy(content = value, contentError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_log_content)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_log_content_hint)) },
            isError = form.contentError,
            supportingText = if (form.contentError) {
                { Text(text = stringResource(R.string.projects_detail_log_content_required)) }
            } else {
                null
            },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.safety,
            onValueChange = { value -> onUpdateForm { it.copy(safety = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_safety)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.materials,
            onValueChange = { value -> onUpdateForm { it.copy(materials = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_materials)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.qualityIssue,
            onValueChange = { value -> onUpdateForm { it.copy(qualityIssue = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_quality_issue)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.rectification,
            onValueChange = { value -> onUpdateForm { it.copy(rectification = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_rectification)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.tomorrowPlan,
            onValueChange = { value -> onUpdateForm { it.copy(tomorrowPlan = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_tomorrow_plan)) },
            minLines = 1,
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.confirmer,
            onValueChange = { value -> onUpdateForm { it.copy(confirmer = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_log_confirmer)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            modifier = Modifier.fillMaxWidth(),
        )

        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_log_photos_title, form.photos.size),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                text = stringResource(R.string.projects_detail_log_photo_tag),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                PhotoTag.entries.forEach { tag ->
                    FilterChip(
                        selected = form.selectedPhotoTag == tag,
                        onClick = { onUpdateForm { it.copy(selectedPhotoTag = tag) } },
                        label = { Text(text = stringResource(tag.labelRes())) },
                    )
                }
            }
            OutlinedTextField(
                value = form.pendingPhotoNote,
                onValueChange = { value -> onUpdateForm { it.copy(pendingPhotoNote = value) } },
                label = { Text(text = stringResource(R.string.projects_detail_log_photo_note_hint)) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            if (isImportingAttachment) {
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            }
            OutlinedButton(
                onClick = onPickPhoto,
                enabled = !isSaving && !isImportingAttachment,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(
                    imageVector = Icons.Outlined.AddPhotoAlternate,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(modifier = Modifier.width(6.dp))
                Text(text = stringResource(R.string.projects_detail_log_photo_add))
            }

            if (form.photos.isNotEmpty()) {
                LazyRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(form.photos, key = { "${it.id}_${it.fileName}" }) { photo ->
                        val fallbackTitle = stringResource(photo.tag.labelRes())
                        DailyLogEditorPhotoCard(
                            photo = photo,
                            file = photo.fileName
                                .takeIf { it.isNotBlank() }
                                ?.let { resolveAttachmentFile(AttachmentBucket.PHOTO, it) },
                            enabled = !isSaving,
                            onPreview = {
                                onPreviewPhoto(
                                    photo.note.ifBlank { fallbackTitle },
                                    photo.fileName,
                                )
                            },
                            onRemove = { onRemovePhoto(photo.id) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DailyLogEditorPhotoCard(
    photo: LogPhoto,
    file: File?,
    enabled: Boolean,
    onPreview: () -> Unit,
    onRemove: () -> Unit,
) {
    OutlinedCard(
        shape = RoundedCornerShape(12.dp),
        modifier = Modifier.width(136.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(photo.tag.labelRes()),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                IconButton(
                    onClick = onRemove,
                    enabled = enabled,
                    modifier = Modifier.size(24.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Close,
                        contentDescription = stringResource(R.string.projects_detail_log_photo_remove),
                        modifier = Modifier.size(16.dp),
                    )
                }
            }
            if (file != null) {
                LocalPhotoThumbnail(
                    file = file,
                    contentDescription = photo.note.ifBlank { stringResource(photo.tag.labelRes()) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .size(84.dp),
                    onClick = onPreview,
                )
            }
            if (photo.note.isNotBlank()) {
                Text(
                    text = photo.note,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// endregion

// region Site Todos & Review

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SiteTodosSectionContent(
    allTodos: List<SiteTodo>,
    filteredTodos: List<SiteTodo>,
    selectedFilter: SiteTodoFilter,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    contentPadding: PaddingValues,
    onFilterChange: (SiteTodoFilter) -> Unit,
    onAddTodo: () -> Unit,
    onEditTodo: (SiteTodo) -> Unit,
    onToggleDone: (SiteTodo) -> Unit,
    onOpenReview: (SiteTodo) -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onDeleteTodo: (SiteTodo) -> Unit,
    modifier: Modifier = Modifier,
) {
    val openCount = allTodos.count { !it.isDone }
    val doneCount = allTodos.count { it.isDone }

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
        item {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                FilterChip(
                    selected = selectedFilter == SiteTodoFilter.ALL,
                    onClick = { onFilterChange(SiteTodoFilter.ALL) },
                    label = {
                        Text(text = stringResource(R.string.projects_detail_todos_filter_all, allTodos.size))
                    },
                )
                FilterChip(
                    selected = selectedFilter == SiteTodoFilter.OPEN,
                    onClick = { onFilterChange(SiteTodoFilter.OPEN) },
                    label = {
                        Text(text = stringResource(R.string.projects_detail_todos_filter_open, openCount))
                    },
                )
                FilterChip(
                    selected = selectedFilter == SiteTodoFilter.DONE,
                    onClick = { onFilterChange(SiteTodoFilter.DONE) },
                    label = {
                        Text(text = stringResource(R.string.projects_detail_todos_filter_done, doneCount))
                    },
                )
            }
        }

        if (filteredTodos.isEmpty()) {
            item {
                val hasFilter = selectedFilter != SiteTodoFilter.ALL && allTodos.isNotEmpty()
                EmptyStateCard(
                    icon = Icons.Outlined.Checklist,
                    title = stringResource(
                        if (hasFilter) {
                            R.string.projects_detail_todos_empty_filtered_title
                        } else {
                            R.string.projects_detail_todos_empty_title
                        },
                    ),
                    message = stringResource(
                        if (hasFilter) {
                            R.string.projects_detail_todos_empty_filtered_message
                        } else {
                            R.string.projects_detail_todos_empty_message
                        },
                    ),
                    actionLabel = stringResource(
                        if (hasFilter) R.string.projects_reset_filters else R.string.projects_detail_todos_add,
                    ),
                    onActionClick = {
                        if (hasFilter) onFilterChange(SiteTodoFilter.ALL) else onAddTodo()
                    },
                )
            }
        } else {
            items(filteredTodos, key = { it.id }) { todo ->
                SiteTodoCard(
                    todo = todo,
                    resolveAttachmentFile = resolveAttachmentFile,
                    onToggleDone = { onToggleDone(todo) },
                    onOpenReview = { onOpenReview(todo) },
                    onEdit = { onEditTodo(todo) },
                    onPreviewPhoto = onPreviewPhoto,
                    onDelete = { onDeleteTodo(todo) },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SiteTodoCard(
    todo: SiteTodo,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    onToggleDone: () -> Unit,
    onOpenReview: () -> Unit,
    onEdit: () -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onDelete: () -> Unit,
) {
    ElevatedCard(
        onClick = onEdit,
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
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                IconButton(onClick = onToggleDone) {
                    Icon(
                        imageVector = if (todo.isDone) {
                            Icons.Outlined.CheckBox
                        } else {
                            Icons.Outlined.CheckBoxOutlineBlank
                        },
                        contentDescription = stringResource(
                            if (todo.isDone) {
                                R.string.projects_detail_todo_reopen
                            } else {
                                R.string.projects_detail_todo_toggle_done
                            },
                        ),
                        tint = if (todo.isDone) {
                            MaterialTheme.colorScheme.primary
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                    )
                }
                Text(
                    text = todo.title.ifBlank { "—" },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    textDecoration = if (todo.isDone) TextDecoration.LineThrough else TextDecoration.None,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                StatusChip(
                    label = stringResource(
                        if (todo.isDone) {
                            R.string.projects_detail_todo_status_done
                        } else {
                            R.string.projects_detail_todo_status_open
                        },
                    ),
                    tone = if (todo.isDone) StatusTone.SUCCESS else StatusTone.WARNING,
                )
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusChip(
                    label = stringResource(todo.priority.labelRes()),
                    tone = todo.priority.statusTone(),
                )
                StatusChip(
                    label = stringResource(todo.issueType.labelRes()),
                    tone = StatusTone.INFO,
                )
                todo.review?.let { review ->
                    StatusChip(
                        label = stringResource(review.status.labelRes()),
                        tone = review.status.statusTone(),
                    )
                }
            }

            if (todo.owner.isNotBlank() || !todo.dueDate.isEmpty || todo.completedAt != null) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (todo.owner.isNotBlank()) {
                        DetailInfoRow(
                            icon = Icons.Outlined.Person,
                            label = stringResource(R.string.projects_detail_todo_owner),
                            value = todo.owner,
                        )
                    }
                    if (!todo.dueDate.isEmpty) {
                        DetailInfoRow(
                            icon = Icons.Outlined.CalendarToday,
                            label = stringResource(R.string.projects_detail_todo_due_date),
                            value = todo.dueDate.rawText,
                        )
                    }
                    todo.completedAt?.takeIf { !it.isEmpty }?.let { completedAt ->
                        DetailInfoRow(
                            icon = Icons.Outlined.TaskAlt,
                            label = stringResource(R.string.projects_detail_todo_status_done),
                            value = completedAt.rawText,
                        )
                    }
                }
            }

            if (todo.note.isNotBlank()) {
                Text(
                    text = todo.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            if (todo.drawingIssueLocation.isNotBlank() || todo.drawingIssueLayerOrPage.isNotBlank()) {
                DetailInfoRow(
                    label = stringResource(R.string.projects_detail_todo_drawing_location),
                    value = listOf(todo.drawingIssueLocation, todo.drawingIssueLayerOrPage)
                        .filter { it.isNotBlank() }
                        .joinToString(" · "),
                )
            }

            val beforeName = todo.rectificationBeforePhotoFileName?.takeIf { it.isNotBlank() }
            val beforeFile = beforeName?.let { resolveAttachmentFile(AttachmentBucket.PHOTO, it) }
            val afterName = todo.rectificationAfterPhotoFileName?.takeIf { it.isNotBlank() }
            val afterFile = afterName?.let { resolveAttachmentFile(AttachmentBucket.PHOTO, it) }
            if ((beforeName != null && beforeFile != null) || (afterName != null && afterFile != null)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (beforeName != null && beforeFile != null) {
                        val beforeLabel = stringResource(R.string.projects_detail_todo_before_photo)
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            LocalPhotoThumbnail(
                                file = beforeFile,
                                contentDescription = beforeLabel,
                                modifier = Modifier.size(68.dp),
                                onClick = {
                                    onPreviewPhoto(beforeLabel, beforeName)
                                },
                            )
                            Text(
                                text = beforeLabel,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    if (afterName != null && afterFile != null) {
                        val afterLabel = stringResource(R.string.projects_detail_todo_after_photo)
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            LocalPhotoThumbnail(
                                file = afterFile,
                                contentDescription = afterLabel,
                                modifier = Modifier.size(68.dp),
                                onClick = {
                                    onPreviewPhoto(afterLabel, afterName)
                                },
                            )
                            Text(
                                text = afterLabel,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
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
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = onOpenReview) {
                        Icon(
                            imageVector = Icons.Outlined.RateReview,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text(text = stringResource(R.string.projects_detail_todo_review_action))
                    }
                    if (todo.isDone) {
                        TextButton(onClick = onToggleDone) {
                            Icon(
                                imageVector = Icons.Outlined.Replay,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(text = stringResource(R.string.projects_detail_todo_reopen))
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
internal fun SiteTodoFormDialog(
    form: SiteTodoFormState,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    isSaving: Boolean,
    isImportingAttachment: Boolean,
    saveError: Boolean,
    attachmentError: AttachmentError?,
    onDismissAttachmentError: () -> Unit,
    onPickPhoto: (SiteTodoPhotoSlot) -> Unit,
    onClearPhoto: (SiteTodoPhotoSlot) -> Unit,
    onPreviewPhoto: (title: String, fileName: String) -> Unit,
    onUpdateForm: ((SiteTodoFormState) -> SiteTodoFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) R.string.projects_detail_todos_add else R.string.projects_detail_todos_edit,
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
        OutlinedTextField(
            value = form.title,
            onValueChange = { value -> onUpdateForm { it.copy(title = value, titleError = false) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_title)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_todo_title_hint)) },
            isError = form.titleError,
            supportingText = if (form.titleError) {
                { Text(text = stringResource(R.string.projects_detail_todo_title_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.owner,
            onValueChange = { value -> onUpdateForm { it.copy(owner = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_owner)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        DateInputField(
            value = form.dueDateInput,
            onValueChange = { value -> onUpdateForm { it.copy(dueDateInput = value, dueDateError = false) } },
            label = stringResource(R.string.projects_detail_todo_due_date),
            isError = form.dueDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_todo_priority),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                TodoPriority.entries.forEach { priority ->
                    FilterChip(
                        selected = form.priority == priority,
                        onClick = { onUpdateForm { it.copy(priority = priority) } },
                        label = { Text(text = stringResource(priority.labelRes())) },
                    )
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_todo_issue_type),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                TodoIssueType.entries.forEach { issueType ->
                    FilterChip(
                        selected = form.issueType == issueType,
                        onClick = { onUpdateForm { it.copy(issueType = issueType) } },
                        label = { Text(text = stringResource(issueType.labelRes())) },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.drawingIssueLocation,
            onValueChange = { value -> onUpdateForm { it.copy(drawingIssueLocation = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_drawing_location)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.drawingIssueLayerOrPage,
            onValueChange = { value -> onUpdateForm { it.copy(drawingIssueLayerOrPage = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_drawing_layer)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.drawingIssueMeasurement,
            onValueChange = { value -> onUpdateForm { it.copy(drawingIssueMeasurement = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_drawing_measurement)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        OutlinedTextField(
            value = form.drawingIssueCloseEvidence,
            onValueChange = { value -> onUpdateForm { it.copy(drawingIssueCloseEvidence = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_todo_drawing_evidence)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_todo_photos_title),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (isImportingAttachment) {
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            }
            SiteTodoPhotoSlotEditor(
                label = stringResource(R.string.projects_detail_todo_before_photo),
                pickActionLabel = stringResource(R.string.projects_detail_todo_pick_before_photo),
                fileName = form.rectificationBeforePhotoFileName,
                resolveAttachmentFile = resolveAttachmentFile,
                enabled = !isSaving && !isImportingAttachment,
                onPick = { onPickPhoto(SiteTodoPhotoSlot.BEFORE) },
                onClear = { onClearPhoto(SiteTodoPhotoSlot.BEFORE) },
                onPreview = { title, name -> onPreviewPhoto(title, name) },
            )
            SiteTodoPhotoSlotEditor(
                label = stringResource(R.string.projects_detail_todo_after_photo),
                pickActionLabel = stringResource(R.string.projects_detail_todo_pick_after_photo),
                fileName = form.rectificationAfterPhotoFileName,
                resolveAttachmentFile = resolveAttachmentFile,
                enabled = !isSaving && !isImportingAttachment,
                onPick = { onPickPhoto(SiteTodoPhotoSlot.AFTER) },
                onClear = { onClearPhoto(SiteTodoPhotoSlot.AFTER) },
                onPreview = { title, name -> onPreviewPhoto(title, name) },
            )
        }

        if (form.editingId == null) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.projects_detail_todo_enable_review),
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.weight(1f),
                )
                Spacer(modifier = Modifier.width(8.dp))
                Switch(
                    checked = form.enableReviewOnCreate,
                    onCheckedChange = { checked ->
                        onUpdateForm { it.copy(enableReviewOnCreate = checked) }
                    },
                )
            }
        }
    }
}

@Composable
private fun SiteTodoPhotoSlotEditor(
    label: String,
    pickActionLabel: String,
    fileName: String?,
    resolveAttachmentFile: (AttachmentBucket, String) -> File?,
    enabled: Boolean,
    onPick: () -> Unit,
    onClear: () -> Unit,
    onPreview: (title: String, fileName: String) -> Unit,
) {
    val file = fileName
        ?.takeIf { it.isNotBlank() }
        ?.let { resolveAttachmentFile(AttachmentBucket.PHOTO, it) }

    OutlinedCard(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (file != null && fileName != null) {
                LocalPhotoThumbnail(
                    file = file,
                    contentDescription = label,
                    modifier = Modifier.size(56.dp),
                    onClick = { onPreview(label, fileName) },
                )
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = label,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedButton(
                        onClick = onPick,
                        enabled = enabled,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.AddPhotoAlternate,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text(
                            text = if (fileName != null) {
                                stringResource(R.string.projects_detail_todo_replace_photo)
                            } else {
                                pickActionLabel
                            },
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (fileName != null) {
                        TextButton(
                            onClick = onClear,
                            enabled = enabled,
                        ) {
                            Text(text = stringResource(R.string.projects_attachment_clear))
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SiteTodoReviewDialog(
    form: SiteTodoReviewFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onSetEnabled: (Boolean) -> Unit,
    onSetStatus: (SiteTodoReviewStatus) -> Unit,
    onSetOutcome: (SiteTodoReviewOutcome) -> Unit,
    onSetAppendRecord: (Boolean) -> Unit,
    onUpdateForm: ((SiteTodoReviewFormState) -> SiteTodoReviewFormState) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    FormDialogShell(
        title = stringResource(R.string.projects_detail_review_dialog_title),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        if (form.todoTitle.isNotBlank()) {
            Text(
                text = form.todoTitle,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = stringResource(R.string.projects_detail_review_enabled_label),
                    style = MaterialTheme.typography.bodyMedium,
                )
                if (!form.canDisable) {
                    Text(
                        text = stringResource(R.string.projects_detail_review_disable_locked),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Spacer(modifier = Modifier.width(8.dp))
            Switch(
                checked = form.isReviewEnabled,
                enabled = form.canDisable,
                onCheckedChange = onSetEnabled,
            )
        }

        if (form.hasValidClosure) {
            StatusChip(
                label = stringResource(R.string.projects_detail_review_closure_valid),
                tone = StatusTone.SUCCESS,
            )
        }

        if (form.isReviewEnabled) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = stringResource(R.string.projects_detail_review_status_label),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    SiteTodoReviewStatus.entries.forEach { reviewStatus ->
                        FilterChip(
                            selected = form.status == reviewStatus,
                            onClick = { onSetStatus(reviewStatus) },
                            label = { Text(text = stringResource(reviewStatus.labelRes())) },
                        )
                    }
                }
            }

            OutlinedTextField(
                value = form.reviewer,
                onValueChange = { value ->
                    onUpdateForm { it.copy(reviewer = value, reviewerError = false) }
                },
                label = { Text(text = stringResource(R.string.projects_detail_review_reviewer)) },
                isError = form.reviewerError,
                supportingText = if (form.reviewerError) {
                    { Text(text = stringResource(R.string.projects_detail_review_reviewer_required)) }
                } else {
                    null
                },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.projects_detail_review_append_record),
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.weight(1f),
                )
                Spacer(modifier = Modifier.width(8.dp))
                Switch(
                    checked = form.appendRecord,
                    onCheckedChange = onSetAppendRecord,
                )
            }

            if (form.appendRecord) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = stringResource(R.string.projects_detail_review_outcome_label),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        SiteTodoReviewOutcome.entries.forEach { outcome ->
                            FilterChip(
                                selected = form.outcome == outcome,
                                onClick = { onSetOutcome(outcome) },
                                label = { Text(text = stringResource(outcome.labelRes())) },
                            )
                        }
                    }
                }
            }

            OutlinedTextField(
                value = form.note,
                onValueChange = { value ->
                    onUpdateForm { it.copy(note = value, closureError = false) }
                },
                label = { Text(text = stringResource(R.string.projects_detail_review_note)) },
                minLines = 2,
                maxLines = 4,
                modifier = Modifier.fillMaxWidth(),
            )

            if (form.closureError) {
                Text(
                    text = stringResource(R.string.projects_detail_review_closure_error),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        }

        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
        Text(
            text = stringResource(R.string.projects_detail_review_history_title, form.history.size),
            style = MaterialTheme.typography.labelLarge,
        )
        if (form.history.isEmpty()) {
            Text(
                text = stringResource(R.string.projects_detail_review_history_empty),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                form.history.asReversed().forEach { record ->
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
                                    label = stringResource(record.outcome.labelRes()),
                                    tone = record.outcome.statusTone(),
                                )
                                Text(
                                    text = record.reviewedAt.rawText,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            if (record.reviewer.isNotBlank()) {
                                Text(
                                    text = record.reviewer,
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.Medium,
                                )
                            }
                            if (record.note.isNotBlank()) {
                                Text(
                                    text = record.note,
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

// region Progress Tasks

@Composable
internal fun ProgressTasksSectionContent(
    tasks: List<ProgressTask>,
    contentPadding: PaddingValues,
    onAddTask: () -> Unit,
    onEditTask: (ProgressTask) -> Unit,
    onDeleteTask: (ProgressTask) -> Unit,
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
        if (tasks.isNotEmpty()) {
            item {
                val completedCount = tasks.count { it.clampedCompletion >= 1.0 }
                val avgFraction = (tasks.sumOf { it.clampedCompletion } / tasks.size).toFloat()
                val avgPercent = (avgFraction * 100f).roundToInt()

                ElevatedCard(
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
                        Text(
                            text = stringResource(
                                R.string.projects_detail_progress_summary,
                                completedCount,
                                tasks.size,
                                avgPercent,
                            ),
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                        )
                        LinearProgressIndicator(
                            progress = { avgFraction },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }

        if (tasks.isEmpty()) {
            item {
                EmptyStateCard(
                    icon = Icons.Outlined.Schedule,
                    title = stringResource(R.string.projects_detail_progress_empty_title),
                    message = stringResource(R.string.projects_detail_progress_empty_message),
                    actionLabel = stringResource(R.string.projects_detail_progress_add),
                    onActionClick = onAddTask,
                )
            }
        } else {
            items(tasks, key = { it.id }) { task ->
                ProgressTaskCard(
                    task = task,
                    onEdit = { onEditTask(task) },
                    onDelete = { onDeleteTask(task) },
                )
            }
        }
    }
}

@Composable
private fun ProgressTaskCard(
    task: ProgressTask,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    val clamped = task.clampedCompletion
    val percent = (clamped * 100.0).roundToInt()
    val today = LocalDate.now()
    val dueDate = task.dueDate.toLocalDateOrNull()
    val (statusLabelRes, statusTone) = when {
        clamped >= 1.0 -> R.string.projects_detail_progress_status_completed to StatusTone.SUCCESS
        dueDate != null && dueDate.isBefore(today) ->
            R.string.projects_detail_progress_status_overdue to StatusTone.DANGER
        clamped > 0.0 -> R.string.projects_detail_progress_status_in_progress to StatusTone.INFO
        else -> R.string.projects_detail_progress_status_not_started to StatusTone.NEUTRAL
    }

    ElevatedCard(
        onClick = onEdit,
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
                    text = task.title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Spacer(modifier = Modifier.width(8.dp))
                StatusChip(
                    label = stringResource(statusLabelRes),
                    tone = statusTone,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                LinearProgressIndicator(
                    progress = { clamped.toFloat() },
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = "$percent%",
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Bold,
                )
            }

            if (!task.startDate.isEmpty || !task.dueDate.isEmpty) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.CalendarToday,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(14.dp),
                    )
                    Text(
                        text = stringResource(
                            R.string.projects_detail_progress_date_range,
                            task.startDate.rawText.ifBlank { "—" },
                            task.dueDate.rawText.ifBlank { "—" },
                        ),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            if (task.note.isNotBlank()) {
                Text(
                    text = task.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
            ) {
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

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProgressTaskFormDialog(
    form: ProgressTaskFormState,
    isSaving: Boolean,
    saveError: Boolean,
    onUpdateForm: ((ProgressTaskFormState) -> ProgressTaskFormState) -> Unit,
    onSetCompletionPercent: (Int) -> Unit,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val parsedPercent = (form.completionPercentInput.trim().toDoubleOrNull() ?: 0.0)
        .coerceIn(0.0, 100.0)
    val displayPercent = parsedPercent.roundToInt()

    FormDialogShell(
        title = stringResource(
            if (form.editingId == null) {
                R.string.projects_detail_progress_add
            } else {
                R.string.projects_detail_progress_edit
            },
        ),
        isSaving = isSaving,
        saveError = saveError,
        onDismiss = onDismiss,
        onConfirm = onConfirm,
    ) {
        OutlinedTextField(
            value = form.title,
            onValueChange = { value -> onUpdateForm { it.copy(title = value, titleError = false) } },
            label = { Text(text = stringResource(R.string.projects_detail_progress_title)) },
            placeholder = { Text(text = stringResource(R.string.projects_detail_progress_title_hint)) },
            isError = form.titleError,
            supportingText = if (form.titleError) {
                { Text(text = stringResource(R.string.projects_detail_progress_title_required)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )

        DateInputField(
            value = form.startDateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(startDateInput = value, startDateError = false) }
            },
            label = stringResource(R.string.projects_detail_progress_start_date),
            isError = form.startDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        DateInputField(
            value = form.dueDateInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(dueDateInput = value, dueDateError = false) }
            },
            label = stringResource(R.string.projects_detail_progress_due_date),
            isError = form.dueDateError,
            errorText = stringResource(R.string.projects_detail_date_invalid),
        )

        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = stringResource(R.string.projects_detail_progress_completion_label, displayPercent),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Slider(
                value = parsedPercent.toFloat(),
                onValueChange = { sliderVal ->
                    onSetCompletionPercent(sliderVal.roundToInt())
                },
                valueRange = 0f..100f,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                listOf(0, 25, 50, 75, 100).forEach { preset ->
                    FilterChip(
                        selected = displayPercent == preset,
                        onClick = { onSetCompletionPercent(preset) },
                        label = { Text(text = "$preset%") },
                    )
                }
            }
        }

        OutlinedTextField(
            value = form.completionPercentInput,
            onValueChange = { value ->
                onUpdateForm { it.copy(completionPercentInput = value, completionError = false) }
            },
            label = { Text(text = stringResource(R.string.projects_detail_progress_completion_input)) },
            isError = form.completionError,
            supportingText = if (form.completionError) {
                { Text(text = stringResource(R.string.projects_detail_progress_completion_invalid)) }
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

        OutlinedTextField(
            value = form.note,
            onValueChange = { value -> onUpdateForm { it.copy(note = value) } },
            label = { Text(text = stringResource(R.string.projects_detail_progress_note)) },
            minLines = 2,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

// endregion
