package com.chengjinfang.sitekeeper.feature.profile

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.backup.BackupArchiveException
import com.chengjinfang.sitekeeper.core.backup.BackupArchiveLimits
import com.chengjinfang.sitekeeper.core.backup.BackupRestoreJournal
import com.chengjinfang.sitekeeper.core.backup.BackupZipReader
import com.chengjinfang.sitekeeper.core.backup.BackupZipWriter
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.datastore.AppAppearanceMode
import com.chengjinfang.sitekeeper.core.datastore.AppLanguage
import com.chengjinfang.sitekeeper.core.datastore.UserPreferencesRepository
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference

enum class BackupOperation {
    IMPORT,
    EXPORT,
}

enum class BackupErrorReason {
    INVALID_ARCHIVE,
    IO_FAILURE,
    UNKNOWN,
}

sealed interface BackupStatus {
    data object Idle : BackupStatus

    data class InProgress(val operation: BackupOperation) : BackupStatus

    data class ImportSuccess(
        val projectCount: Int,
        val extractedFileCount: Int,
        val importedAttachmentCount: Int,
    ) : BackupStatus

    data class ExportSuccess(
        val projectCount: Int,
        val includedFileCount: Int,
        val missingFileCount: Int,
        val totalBytes: Long,
    ) : BackupStatus

    data class Error(
        val operation: BackupOperation,
        val reason: BackupErrorReason,
        val detail: String? = null,
    ) : BackupStatus
}

@Immutable
data class ProfileUiState(
    val selectedLanguage: AppLanguage? = null,
    val appearanceMode: AppAppearanceMode = AppAppearanceMode.SYSTEM,
    val localProjectCount: Int = 0,
    val hasAnyLocalData: Boolean = localProjectCount > 0,
    val backupStatus: BackupStatus = BackupStatus.Idle,
    val appVersion: String = "",
    val appBuild: String = "",
)

class ProfileViewModel(
    private val userPreferencesRepository: UserPreferencesRepository,
    private val projectDao: ProjectDao,
    private val backupSnapshotRoomStore: BackupSnapshotRoomStore,
    private val attachmentStorage: AppAttachmentStorage,
    private val cacheDir: File,
    private val appVersion: String,
    private val appBuild: String,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val onRestorePreparing: (() -> Unit) -> Boolean = { true },
    private val onRestoreStarted: () -> Unit = {},
    private val onRestoreFinished: (Boolean) -> Unit = {},
) : ViewModel() {

    private val backupStatusFlow = MutableStateFlow<BackupStatus>(BackupStatus.Idle)

    val uiState: StateFlow<ProfileUiState> = combine(
        userPreferencesRepository.preferences,
        projectDao.observeAll().catch { emit(emptyList()) },
        backupSnapshotRoomStore.observeHasAnyLocalData(),
        backupStatusFlow,
    ) { prefs, projects, hasAnyLocalData, backupStatus ->
        ProfileUiState(
            selectedLanguage = prefs.language,
            appearanceMode = prefs.appearance,
            localProjectCount = projects.size,
            hasAnyLocalData = hasAnyLocalData || projects.isNotEmpty(),
            backupStatus = backupStatus,
            appVersion = appVersion,
            appBuild = appBuild,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = ProfileUiState(
            appVersion = appVersion,
            appBuild = appBuild,
        ),
    )

    fun selectLanguage(
        language: AppLanguage,
        onApplied: (AppLanguage) -> Unit,
    ) {
        viewModelScope.launch {
            userPreferencesRepository.setLanguage(language)
            onApplied(language)
        }
    }

    fun selectAppearance(mode: AppAppearanceMode) {
        viewModelScope.launch {
            userPreferencesRepository.setAppearance(mode)
        }
    }

    fun clearBackupStatus() {
        if (backupStatusFlow.value !is BackupStatus.InProgress) {
            backupStatusFlow.value = BackupStatus.Idle
        }
    }

    private var importTask: Job? = null
    private var cancelImportSource: (() -> Unit)? = null
    private var applyingImport = false
    private var importRevision = 0L

    fun cancelBackupImport() {
        if (applyingImport || backupStatusFlow.value != BackupStatus.InProgress(BackupOperation.IMPORT)) return
        importRevision++
        importTask?.cancel()
        importTask = null
        val cancelSource = cancelImportSource
        cancelImportSource = null
        backupStatusFlow.value = BackupStatus.Idle
        onRestoreFinished(false)
        if (cancelSource != null) viewModelScope.launch(Dispatchers.IO) { runCatching { cancelSource() } }
    }

    fun importBackup(onCancelSource: () -> Unit = {}, openDocument: () -> InputStream) {
        if (backupStatusFlow.value is BackupStatus.InProgress) return
        backupStatusFlow.value = BackupStatus.InProgress(BackupOperation.IMPORT)
        val revision = ++importRevision
        val inputHandle = AtomicReference<InputStream?>()
        cancelImportSource = {
            try { onCancelSource() } finally { inputHandle.getAndSet(null)?.close() }
        }
        if (!onRestorePreparing(::cancelBackupImport)) {
            cancelImportSource = null
            backupStatusFlow.value = BackupStatus.Idle
            return
        }

        importTask = viewModelScope.launch {
            var requiresRecovery = false
            val result = try {
                withContext(ioDispatcher) {
                    val workDir = File(cacheDir, "backup_import_${UUID.randomUUID()}")
                    val tempZip = File(workDir, "import.zip")
                    val stagingDir = File(workDir, "staging")
                    val txRootDir = File(
                        attachmentStorage.rootDirectory.parentFile ?: cacheDir,
                        ".sitekeeper_restore_tx",
                    )
                    try {
                        workDir.mkdirs()
                        stagingDir.mkdirs()

                        val inputBudget = minOf(
                            BackupArchiveLimits.MAXIMUM_SOURCE_BYTES,
                            BackupArchiveLimits.restoreDiskBudget(workDir),
                        )
                        runInterruptible {
                            openDocument().use { input ->
                                inputHandle.set(input)
                                tempZip.outputStream().use { output ->
                                    val buffer = ByteArray(64 * 1024)
                                    var remaining = inputBudget
                                    while (true) {
                                        ensureActive()
                                        val count = input.read(buffer)
                                        if (count < 0) break
                                        if (count == 0) throw IOException("Backup stream did not make progress")
                                        if (count > remaining) {
                                            throw BackupArchiveException.LimitExceeded("Backup source exceeds available import capacity")
                                        }
                                        output.write(buffer, 0, count)
                                        remaining -= count
                                    }
                                }
                            }
                        }
                        inputHandle.set(null)

                        val extracted = BackupZipReader.extract(
                            zipFile = tempZip,
                            stagingDir = stagingDir,
                            checkCancellation = { ensureActive() },
                        )

                        if (!tempZip.delete()) throw IOException("Unable to remove the staged backup archive")
                        attachmentStorage.withWorkspaceRestore {
                            withContext(Dispatchers.Main.immediate) {
                                if (revision != importRevision) throw CancellationException()
                                applyingImport = true
                                onRestoreStarted()
                            }
                            var removeTransaction = false
                            try {
                                if (!txRootDir.mkdirs()) {
                                    requiresRecovery = txRootDir.exists()
                                    throw IOException("A restore is pending recovery or the transaction directory could not be created")
                                }
                                removeTransaction = true
                                val backupSnapshotFile = File(txRootDir, "backup_snapshot.json")
                                val backupAttachmentsDir = File(txRootDir, "backup_attachments")
                                val previousSnapshot = backupSnapshotRoomStore.exportSnapshot(
                                    appVersion = appVersion,
                                    appBuild = appBuild,
                                    backupCreatedAt = BusinessDateText.nowUtcIso().rawText,
                                )
                                val snapshotBytes = BackupJsonCodec.encodeSnapshot(previousSnapshot).toByteArray(Charsets.UTF_8)
                                if (snapshotBytes.size > BackupArchiveLimits.restoreDiskBudget(txRootDir)) {
                                    throw IOException("Insufficient storage for the rollback snapshot")
                                }
                                backupSnapshotFile.writeBytes(snapshotBytes)
                                attachmentStorage.backupAllBucketsTo(backupAttachmentsDir)
                                val incomingBytes = stagingDir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
                                if (incomingBytes > BackupArchiveLimits.restoreDiskBudget(txRootDir)) {
                                    throw IOException("Insufficient storage to install the restored attachments")
                                }

                                val journal = BackupRestoreJournal.begin(
                                    journalFile = File(txRootDir, "journal.json"),
                                    stagingDirName = stagingDir.name,
                                    overwriteExistingFiles = true,
                                )
                                val importedAttachmentCount = try {
                                    journal.markApplyingFiles()
                                    removeTransaction = false
                                    val count = attachmentStorage.replaceAllBucketsFromStage(extracted.stagingDir)
                                    journal.markCommittingDb()
                                    backupSnapshotRoomStore.importSnapshot(
                                        snapshot = extracted.snapshot,
                                        replaceExisting = true,
                                    )
                                    journal.markCompleted()
                                    removeTransaction = true
                                    count
                                } catch (error: Throwable) {
                                    runCatching {
                                        journal.markFailed(error.message ?: error::class.java.simpleName)
                                    }
                                    val restored = withContext(NonCancellable) {
                                        val files = runCatching { attachmentStorage.restoreAllBucketsFrom(backupAttachmentsDir) }
                                        val database = runCatching {
                                            backupSnapshotRoomStore.importSnapshot(previousSnapshot, replaceExisting = true)
                                        }
                                        files.isSuccess && database.isSuccess
                                    }
                                    removeTransaction = restored
                                    requiresRecovery = !restored
                                    throw error
                                }

                                val projectCount = projectDao.count()
                                BackupStatus.ImportSuccess(
                                    projectCount = projectCount,
                                    extractedFileCount = extracted.extractedFileCount,
                                    importedAttachmentCount = importedAttachmentCount,
                                )
                            } finally {
                                if (removeTransaction) {
                                    try {
                                        BackupRestoreJournal.retireTransaction(txRootDir)
                                    } catch (error: IOException) {
                                        requiresRecovery = true
                                    }
                                }
                            }
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: BackupArchiveException) {
                        BackupStatus.Error(
                            operation = BackupOperation.IMPORT,
                            reason = BackupErrorReason.INVALID_ARCHIVE,
                            detail = e.message,
                        )
                    } catch (e: IOException) {
                        BackupStatus.Error(
                            operation = BackupOperation.IMPORT,
                            reason = BackupErrorReason.IO_FAILURE,
                            detail = e.message,
                        )
                    } catch (e: Exception) {
                        BackupStatus.Error(
                            operation = BackupOperation.IMPORT,
                            reason = BackupErrorReason.UNKNOWN,
                            detail = e.message,
                        )
                    } finally {
                        workDir.deleteRecursively()
                    }
                }
            } catch (error: CancellationException) {
                if (revision == importRevision) backupStatusFlow.value = BackupStatus.Idle
                throw error
            } finally {
                if (revision == importRevision) {
                    applyingImport = false
                    cancelImportSource = null
                    onRestoreFinished(requiresRecovery)
                }
            }
            if (revision == importRevision) backupStatusFlow.value = result
        }
    }

    fun exportBackup(
        appName: String,
        writeFileToDocument: (File) -> Unit,
    ) {
        if (backupStatusFlow.value is BackupStatus.InProgress) return
        backupStatusFlow.value = BackupStatus.InProgress(BackupOperation.EXPORT)

        viewModelScope.launch {
            val result = withContext(ioDispatcher) {
                val workDir = File(cacheDir, "backup_export_${UUID.randomUUID()}")
                val tempZip = File(workDir, "export.zip")
                try {
                    workDir.mkdirs()

                    val snapshot = backupSnapshotRoomStore.exportSnapshot(
                        appVersion = appVersion,
                        appBuild = appBuild,
                        backupCreatedAt = BusinessDateText.nowUtcIso().rawText,
                    )
                    val summary = BackupZipWriter.write(
                        snapshot = snapshot,
                        outputFile = tempZip,
                        attachmentDirectories = attachmentStorage.toAttachmentDirectories(),
                        appVersion = appVersion,
                        appBuild = appBuild,
                        appName = appName,
                    )
                    writeFileToDocument(tempZip)
                    val projectCount = projectDao.count()
                    BackupStatus.ExportSuccess(
                        projectCount = projectCount,
                        includedFileCount = summary.includedFileCount,
                        missingFileCount = summary.missingFiles.size,
                        totalBytes = summary.metadataBytes + summary.rawFilesBytes,
                    )
                } catch (e: CancellationException) {
                    throw e
                } catch (e: BackupArchiveException) {
                    BackupStatus.Error(
                        operation = BackupOperation.EXPORT,
                        reason = BackupErrorReason.INVALID_ARCHIVE,
                        detail = e.message,
                    )
                } catch (e: IOException) {
                    BackupStatus.Error(
                        operation = BackupOperation.EXPORT,
                        reason = BackupErrorReason.IO_FAILURE,
                        detail = e.message,
                    )
                } catch (e: Exception) {
                    BackupStatus.Error(
                        operation = BackupOperation.EXPORT,
                        reason = BackupErrorReason.UNKNOWN,
                        detail = e.message,
                    )
                } finally {
                    workDir.deleteRecursively()
                }
            }
            backupStatusFlow.value = result
        }
    }

    companion object {
        fun factory(
            userPreferencesRepository: UserPreferencesRepository,
            projectDao: ProjectDao,
            backupSnapshotRoomStore: BackupSnapshotRoomStore,
            attachmentStorage: AppAttachmentStorage,
            cacheDir: File,
            appVersion: String,
            appBuild: String,
            onRestorePreparing: (() -> Unit) -> Boolean = { true },
            onRestoreStarted: () -> Unit = {},
            onRestoreFinished: (Boolean) -> Unit = {},
        ): ViewModelProvider.Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                require(modelClass.isAssignableFrom(ProfileViewModel::class.java))
                return ProfileViewModel(
                    userPreferencesRepository = userPreferencesRepository,
                    projectDao = projectDao,
                    backupSnapshotRoomStore = backupSnapshotRoomStore,
                    attachmentStorage = attachmentStorage,
                    cacheDir = cacheDir,
                    appVersion = appVersion,
                    appBuild = appBuild,
                    onRestorePreparing = onRestorePreparing,
                    onRestoreStarted = onRestoreStarted,
                    onRestoreFinished = onRestoreFinished,
                ) as T
            }
        }
    }
}
