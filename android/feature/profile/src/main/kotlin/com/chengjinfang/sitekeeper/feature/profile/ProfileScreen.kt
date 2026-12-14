package com.chengjinfang.sitekeeper.feature.profile

import android.net.Uri
import android.os.CancellationSignal
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Backup
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.DarkMode
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.os.LocaleListCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.chengjinfang.sitekeeper.core.datastore.AppAppearanceMode
import com.chengjinfang.sitekeeper.core.datastore.AppLanguage
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.ui.components.SectionHeader
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperThemeExtras
import java.io.IOException

private val IMPORT_ZIP_MIME_TYPES = arrayOf(
    "application/zip",
    "application/x-zip-compressed",
    "application/octet-stream",
)

@Composable
fun ProfileRoute(
    viewModel: ProfileViewModel,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    modifier: Modifier = Modifier,
) {
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val appBrandName = stringResource(R.string.profile_app_brand_name)
    val unreadableMsg = stringResource(R.string.profile_backup_stream_open_failed)
    val unwritableMsg = stringResource(R.string.profile_backup_stream_write_failed)
    var pendingBackupUri by rememberSaveable { mutableStateOf<Uri?>(null) }

    val importLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        pendingBackupUri = uri
    }

    val exportLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        if (uri != null) {
            viewModel.exportBackup(appName = appBrandName) { sourceFile ->
                context.contentResolver.openOutputStream(uri)?.use { output ->
                    sourceFile.inputStream().use { input ->
                        input.copyTo(output)
                    }
                } ?: throw IOException(unwritableMsg)
            }
        }
    }

    val effectiveLanguage = resolveEffectiveLanguage(uiState.selectedLanguage)

    ProfileScreen(
        uiState = uiState,
        effectiveLanguage = effectiveLanguage,
        contentPadding = contentPadding,
        onSelectLanguage = { lang ->
            viewModel.selectLanguage(lang) { applied ->
                AppCompatDelegate.setApplicationLocales(
                    LocaleListCompat.forLanguageTags(applied.tag),
                )
            }
        },
        onSelectAppearance = viewModel::selectAppearance,
        onRequestImportBackup = { importLauncher.launch(IMPORT_ZIP_MIME_TYPES) },
        onRequestExportBackup = {
            val dateStamp = BusinessDateText.today().rawText.ifBlank { "export" }
            exportLauncher.launch("Sitekeeper-Backup-$dateStamp.zip")
        },
        onDismissBackupStatus = viewModel::clearBackupStatus,
        onCancelBackupImport = viewModel::cancelBackupImport,
        modifier = modifier,
    )

    pendingBackupUri?.let { uri ->
        AlertDialog(
            onDismissRequest = { pendingBackupUri = null },
            title = { Text(text = stringResource(R.string.profile_backup_import_confirm_title)) },
            text = {
                Text(
                    text = if (uiState.localProjectCount > 0) {
                        stringResource(
                            R.string.profile_backup_import_confirm_message,
                            uiState.localProjectCount,
                        )
                    } else {
                        stringResource(R.string.profile_backup_import_confirm_general_message)
                    },
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        pendingBackupUri = null
                        val cancellation = CancellationSignal()
                        viewModel.importBackup(onCancelSource = cancellation::cancel) {
                            val source = context.contentResolver.openAssetFileDescriptor(uri, "r", cancellation)
                                ?: throw IOException(unreadableMsg)
                            try {
                                source.createInputStream()
                            } catch (error: IOException) {
                                source.close()
                                throw error
                            }
                        }
                    },
                ) {
                    Text(text = stringResource(R.string.profile_backup_import_confirm_action))
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingBackupUri = null }) {
                    Text(text = stringResource(R.string.profile_cancel))
                }
            },
        )
    }
}

private fun resolveEffectiveLanguage(stored: AppLanguage?): AppLanguage? {
    val appLocales = AppCompatDelegate.getApplicationLocales()
    if (!appLocales.isEmpty) {
        val primaryTag = appLocales[0]?.toLanguageTag().orEmpty().lowercase()
        if (primaryTag.startsWith("zh")) return AppLanguage.CHINESE
        if (primaryTag.startsWith("en")) return AppLanguage.ENGLISH
    }
    return stored
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ProfileScreen(
    uiState: ProfileUiState,
    effectiveLanguage: AppLanguage?,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    onSelectLanguage: (AppLanguage) -> Unit,
    onSelectAppearance: (AppAppearanceMode) -> Unit,
    onRequestImportBackup: () -> Unit,
    onRequestExportBackup: () -> Unit,
    onDismissBackupStatus: () -> Unit,
    modifier: Modifier = Modifier,
    onCancelBackupImport: () -> Unit = {},
) {
    val isBackupBusy = uiState.backupStatus is BackupStatus.InProgress

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = contentPadding.calculateTopPadding() + 16.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        item {
            SectionHeader(
                title = stringResource(R.string.profile_title),
                subtitle = stringResource(R.string.profile_subtitle),
            )
        }

        // Language Settings
        item {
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
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Language,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                        Column {
                            Text(
                                text = stringResource(R.string.profile_language_title),
                                style = MaterialTheme.typography.titleMedium,
                            )
                            Text(
                                text = stringResource(R.string.profile_language_subtitle),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }

                    val languages = listOf(AppLanguage.CHINESE, AppLanguage.ENGLISH)
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        languages.forEachIndexed { index, language ->
                            SegmentedButton(
                                selected = effectiveLanguage == language,
                                onClick = { onSelectLanguage(language) },
                                shape = SegmentedButtonDefaults.itemShape(
                                    index = index,
                                    count = languages.size,
                                ),
                                label = {
                                    Text(
                                        text = if (language == AppLanguage.CHINESE) {
                                            stringResource(R.string.profile_language_zh)
                                        } else {
                                            stringResource(R.string.profile_language_en)
                                        },
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                }
            }
        }

        // Appearance Settings
        item {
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
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.DarkMode,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                        Column {
                            Text(
                                text = stringResource(R.string.profile_appearance_title),
                                style = MaterialTheme.typography.titleMedium,
                            )
                            Text(
                                text = stringResource(R.string.profile_appearance_subtitle),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }

                    val modes = listOf(
                        AppAppearanceMode.SYSTEM,
                        AppAppearanceMode.LIGHT,
                        AppAppearanceMode.DARK,
                    )
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        modes.forEachIndexed { index, mode ->
                            SegmentedButton(
                                selected = uiState.appearanceMode == mode,
                                onClick = { onSelectAppearance(mode) },
                                shape = SegmentedButtonDefaults.itemShape(
                                    index = index,
                                    count = modes.size,
                                ),
                                label = {
                                    Text(
                                        text = when (mode) {
                                            AppAppearanceMode.SYSTEM -> stringResource(R.string.profile_appearance_system)
                                            AppAppearanceMode.LIGHT -> stringResource(R.string.profile_appearance_light)
                                            AppAppearanceMode.DARK -> stringResource(R.string.profile_appearance_dark)
                                        },
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                }
            }
        }

        // Backup & Restore
        item {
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
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Backup,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = stringResource(R.string.profile_backup_title),
                                style = MaterialTheme.typography.titleMedium,
                            )
                            Text(
                                text = stringResource(
                                    R.string.profile_backup_local_summary,
                                    uiState.localProjectCount,
                                ),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }

                    Text(
                        text = stringResource(R.string.profile_backup_description),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        OutlinedButton(
                            onClick = onRequestImportBackup,
                            enabled = !isBackupBusy,
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.UploadFile,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = stringResource(R.string.profile_backup_import_button),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }

                        Button(
                            onClick = onRequestExportBackup,
                            enabled = !isBackupBusy,
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.Download,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            Text(
                                text = stringResource(R.string.profile_backup_export_button),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    BackupStatusPanel(
                        status = uiState.backupStatus,
                        onDismiss = onDismissBackupStatus,
                        onCancelImport = onCancelBackupImport,
                    )
                }
            }
        }

        // App Info
        item {
            ElevatedCard(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(18.dp),
                colors = CardDefaults.elevatedCardColors(
                    containerColor = MaterialTheme.colorScheme.surface,
                ),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Info,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = stringResource(R.string.profile_about_title),
                            style = MaterialTheme.typography.titleSmall,
                        )
                        Spacer(modifier = Modifier.height(2.dp))
                        Text(
                            text = stringResource(
                                R.string.profile_about_version,
                                uiState.appVersion.ifBlank { "0.1.0" },
                                uiState.appBuild.ifBlank { "1" },
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun BackupStatusPanel(
    status: BackupStatus,
    onDismiss: () -> Unit,
    onCancelImport: () -> Unit,
) {
    val context = LocalContext.current
    val semantic = SitekeeperThemeExtras.semanticColors

    when (status) {
        BackupStatus.Idle -> Unit
        is BackupStatus.InProgress -> {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = MaterialTheme.colorScheme.surfaceContainerLow,
            ) {
                Row(
                    modifier = Modifier.padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(20.dp),
                        strokeWidth = 2.dp,
                    )
                    Text(
                        modifier = Modifier.weight(1f),
                        text = stringResource(
                            if (status.operation == BackupOperation.IMPORT) {
                                R.string.profile_backup_importing
                            } else {
                                R.string.profile_backup_exporting
                            },
                        ),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    if (status.operation == BackupOperation.IMPORT) {
                        TextButton(onClick = onCancelImport) {
                            Text(stringResource(R.string.profile_cancel))
                        }
                    }
                }
            }
        }
        is BackupStatus.ImportSuccess -> {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = semantic.successContainer,
            ) {
                Column(
                    modifier = Modifier.padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.CheckCircleOutline,
                                contentDescription = null,
                                tint = semantic.onSuccessContainer,
                                modifier = Modifier.size(18.dp),
                            )
                            Text(
                                text = stringResource(R.string.profile_backup_import_success_title),
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = semantic.onSuccessContainer,
                            )
                        }
                        TextButton(onClick = onDismiss) {
                            Text(
                                text = stringResource(R.string.profile_dismiss),
                                color = semantic.onSuccessContainer,
                            )
                        }
                    }
                    Text(
                        text = stringResource(
                            R.string.profile_backup_import_success_detail,
                            status.projectCount,
                            status.importedAttachmentCount,
                            status.extractedFileCount,
                        ),
                        style = MaterialTheme.typography.bodySmall,
                        color = semantic.onSuccessContainer,
                    )
                }
            }
        }
        is BackupStatus.ExportSuccess -> {
            val formattedSize = Formatter.formatShortFileSize(context, status.totalBytes)
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = semantic.successContainer,
            ) {
                Column(
                    modifier = Modifier.padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.CheckCircleOutline,
                                contentDescription = null,
                                tint = semantic.onSuccessContainer,
                                modifier = Modifier.size(18.dp),
                            )
                            Text(
                                text = stringResource(R.string.profile_backup_export_success_title),
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = semantic.onSuccessContainer,
                            )
                        }
                        TextButton(onClick = onDismiss) {
                            Text(
                                text = stringResource(R.string.profile_dismiss),
                                color = semantic.onSuccessContainer,
                            )
                        }
                    }
                    Text(
                        text = stringResource(
                            R.string.profile_backup_export_success_detail,
                            status.projectCount,
                            status.includedFileCount,
                            status.missingFileCount,
                            formattedSize,
                        ),
                        style = MaterialTheme.typography.bodySmall,
                        color = semantic.onSuccessContainer,
                    )
                }
            }
        }
        is BackupStatus.Error -> {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = MaterialTheme.colorScheme.errorContainer,
            ) {
                Column(
                    modifier = Modifier.padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.ErrorOutline,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onErrorContainer,
                                modifier = Modifier.size(18.dp),
                            )
                            Text(
                                text = stringResource(
                                    if (status.operation == BackupOperation.IMPORT) {
                                        R.string.profile_backup_import_error_title
                                    } else {
                                        R.string.profile_backup_export_error_title
                                    },
                                ),
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onErrorContainer,
                            )
                        }
                        TextButton(onClick = onDismiss) {
                            Text(
                                text = stringResource(R.string.profile_dismiss),
                                color = MaterialTheme.colorScheme.onErrorContainer,
                            )
                        }
                    }
                    val reasonText = when (status.reason) {
                        BackupErrorReason.INVALID_ARCHIVE -> stringResource(R.string.profile_backup_error_invalid_archive)
                        BackupErrorReason.IO_FAILURE -> stringResource(R.string.profile_backup_error_io)
                        BackupErrorReason.UNKNOWN -> stringResource(R.string.profile_backup_error_unknown)
                    }
                    Text(
                        text = reasonText,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onErrorContainer,
                    )
                    if (!status.detail.isNullOrBlank()) {
                        Text(
                            text = status.detail,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onErrorContainer.copy(alpha = 0.85f),
                        )
                    }
                }
            }
        }
    }
}
