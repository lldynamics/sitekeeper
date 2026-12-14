package com.chengjinfang.sitekeeper

import android.content.Context
import com.chengjinfang.sitekeeper.core.backup.BackupRestoreJournal
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.DailyLogDao
import com.chengjinfang.sitekeeper.core.database.HistoryRecordRepository
import com.chengjinfang.sitekeeper.core.database.LaborRecordDao
import com.chengjinfang.sitekeeper.core.database.MaterialItemDao
import com.chengjinfang.sitekeeper.core.database.ProgressTaskDao
import com.chengjinfang.sitekeeper.core.database.ProjectContactDao
import com.chengjinfang.sitekeeper.core.database.ProjectDao
import com.chengjinfang.sitekeeper.core.database.ProjectDocumentDao
import com.chengjinfang.sitekeeper.core.database.ProjectDrawingDao
import com.chengjinfang.sitekeeper.core.database.ProjectFinancialRecordDao
import com.chengjinfang.sitekeeper.core.database.QuickNoteDao
import com.chengjinfang.sitekeeper.core.database.QuoteItemDao
import com.chengjinfang.sitekeeper.core.database.SiteTodoDao
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.datastore.UserPreferencesRepository
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class StartupRecovery { CHECKING, READY, PREPARING, APPLYING, REQUIRED }

class AppContainer(context: Context) {
    private val recoveryState = MutableStateFlow(StartupRecovery.CHECKING)
    val startupRecovery = recoveryState.asStateFlow()
    private var cancelPreparation: (() -> Unit)? = null

    fun markRestorePreparing(cancel: () -> Unit): Boolean {
        if (!recoveryState.compareAndSet(StartupRecovery.READY, StartupRecovery.PREPARING)) return false
        cancelPreparation = cancel
        return true
    }

    fun cancelRestorePreparation() {
        if (recoveryState.value == StartupRecovery.PREPARING) cancelPreparation?.invoke()
    }

    fun markRestoreApplying() {
        cancelPreparation = null
        recoveryState.value = StartupRecovery.APPLYING
    }

    fun requireRestoreRecovery() {
        recoveryState.value = StartupRecovery.REQUIRED
    }

    fun beginRecoveryRetry(): Boolean =
        recoveryState.compareAndSet(StartupRecovery.REQUIRED, StartupRecovery.CHECKING)

    fun markRecoveryReady() {
        cancelPreparation = null
        recoveryState.value = StartupRecovery.READY
    }

    private val appContext = context.applicationContext

    val database: SitekeeperDatabase by lazy {
        SitekeeperDatabase.create(appContext)
    }

    val projectDao: ProjectDao by lazy {
        database.projectDao()
    }

    val dailyLogDao: DailyLogDao by lazy {
        database.dailyLogDao()
    }

    val siteTodoDao: SiteTodoDao by lazy {
        database.siteTodoDao()
    }

    val progressTaskDao: ProgressTaskDao by lazy {
        database.progressTaskDao()
    }

    val projectContactDao: ProjectContactDao by lazy {
        database.projectContactDao()
    }

    val projectFinancialRecordDao: ProjectFinancialRecordDao by lazy {
        database.projectFinancialRecordDao()
    }

    val materialItemDao: MaterialItemDao by lazy {
        database.materialItemDao()
    }

    val quoteItemDao: QuoteItemDao by lazy {
        database.quoteItemDao()
    }

    val laborRecordDao: LaborRecordDao by lazy {
        database.laborRecordDao()
    }

    val quickNoteDao: QuickNoteDao by lazy {
        database.quickNoteDao()
    }

    val projectDrawingDao: ProjectDrawingDao by lazy {
        database.projectDrawingDao()
    }

    val projectDocumentDao: ProjectDocumentDao by lazy {
        database.projectDocumentDao()
    }

    val historyRecordRepository: HistoryRecordRepository by lazy {
        HistoryRecordRepository(database)
    }

    val attachmentStorage: AppAttachmentStorage by lazy {
        AppAttachmentStorage(File(appContext.filesDir, "attachments"))
    }

    val userPreferencesRepository: UserPreferencesRepository by lazy {
        UserPreferencesRepository(appContext)
    }

    val backupSnapshotRoomStore: BackupSnapshotRoomStore by lazy {
        BackupSnapshotRoomStore(database)
    }

    val cacheDir: File
        get() = appContext.cacheDir

    suspend fun recoverInterruptedRestoreIfNeeded() = attachmentStorage.withWorkspaceRestore {
        val transactionParent = attachmentStorage.rootDirectory.parentFile ?: cacheDir
        BackupRestoreJournal.cleanRetiredTransactions(transactionParent)
        val txRootDir = File(transactionParent, ".sitekeeper_restore_tx")
        if (!txRootDir.exists()) return@withWorkspaceRestore
        val journalFile = File(txRootDir, "journal.json")
        if (journalFile.exists()) {
            val journal = checkNotNull(BackupRestoreJournal.load(journalFile)) {
                "Restore journal is unreadable"
            }
            if (journal.state != BackupRestoreJournal.State.COMPLETED) {
                val backupAttachmentsDir = File(txRootDir, "backup_attachments")
                val backupSnapshotFile = File(txRootDir, "backup_snapshot.json")
                check(backupAttachmentsDir.isDirectory && backupSnapshotFile.isFile) {
                    "Restore rollback files are incomplete"
                }
                val snapshot = backupSnapshotFile.inputStream().buffered().use(BackupJsonCodec::decodeSnapshot)
                attachmentStorage.restoreAllBucketsFrom(backupAttachmentsDir)
                backupSnapshotRoomStore.importSnapshot(snapshot, replaceExisting = true)
            }
        }
        BackupRestoreJournal.retireTransaction(txRootDir)
    }
}
