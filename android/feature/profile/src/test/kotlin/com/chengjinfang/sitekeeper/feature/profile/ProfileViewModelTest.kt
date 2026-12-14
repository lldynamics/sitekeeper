package com.chengjinfang.sitekeeper.feature.profile

import android.content.Context
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.backup.BackupZipReader
import com.chengjinfang.sitekeeper.core.database.BackupSnapshotRoomStore
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.datastore.AppAppearanceMode
import com.chengjinfang.sitekeeper.core.datastore.AppLanguage
import com.chengjinfang.sitekeeper.core.datastore.UserPreferencesRepository
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.LogPhoto
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentCategory
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.QuickNote
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachment
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachmentKind
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.TestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class ProfileViewModelTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private lateinit var testDispatcher: TestDispatcher
    private lateinit var context: Context
    private lateinit var database: SitekeeperDatabase
    private lateinit var backupSnapshotRoomStore: BackupSnapshotRoomStore
    private lateinit var userPreferencesRepository: UserPreferencesRepository
    private lateinit var attachmentStorage: AppAttachmentStorage
    private lateinit var cacheDir: File
    private val viewModels = mutableListOf<ProfileViewModel>()

    @Before
    fun setUp() {
        testDispatcher = UnconfinedTestDispatcher()
        Dispatchers.setMain(testDispatcher)
        context = ApplicationProvider.getApplicationContext()
        database = SitekeeperDatabase.createInMemory(context)
        backupSnapshotRoomStore = BackupSnapshotRoomStore(database)
        userPreferencesRepository = UserPreferencesRepository(context)
        attachmentStorage = AppAttachmentStorage(tempFolder.newFolder("attachments"))
        cacheDir = tempFolder.newFolder("cache")
    }

    @After
    fun tearDown() {
        runBlocking {
            viewModels.forEach { it.viewModelScope.coroutineContext.job.cancelAndJoin() }
        }
        if (::database.isInitialized) database.close()
        Dispatchers.resetMain()
    }

    @Test
    fun `selectLanguage and selectAppearance persist preferences update uiState and invoke callback`() =
        runTest {
            userPreferencesRepository.setLanguage(AppLanguage.CHINESE)
            userPreferencesRepository.setAppearance(AppAppearanceMode.SYSTEM)

            val viewModel = createViewModel()
            startCollecting(viewModel)

            val initial = awaitState(viewModel) {
                it.selectedLanguage == AppLanguage.CHINESE &&
                    it.appearanceMode == AppAppearanceMode.SYSTEM
            }
            assertEquals("1.2.3", initial.appVersion)
            assertEquals("45", initial.appBuild)
            assertEquals(0, initial.localProjectCount)
            assertEquals(BackupStatus.Idle, initial.backupStatus)

            val appliedFirst = CompletableDeferred<AppLanguage>()
            viewModel.selectLanguage(AppLanguage.ENGLISH) { applied ->
                appliedFirst.complete(applied)
            }
            val appliedLanguage = withContext(Dispatchers.Default) {
                withTimeout(5_000L) { appliedFirst.await() }
            }
            assertEquals(AppLanguage.ENGLISH, appliedLanguage)

            val afterLanguage = awaitState(viewModel) { it.selectedLanguage == AppLanguage.ENGLISH }
            assertEquals(AppLanguage.ENGLISH, afterLanguage.selectedLanguage)

            val persistedAfterLang = withContext(Dispatchers.Default) {
                userPreferencesRepository.preferences.first()
            }
            assertEquals(AppLanguage.ENGLISH, persistedAfterLang.language)

            viewModel.selectAppearance(AppAppearanceMode.DARK)
            val afterAppearance = awaitState(viewModel) { it.appearanceMode == AppAppearanceMode.DARK }
            assertEquals(AppAppearanceMode.DARK, afterAppearance.appearanceMode)

            val persistedAfterDark = withContext(Dispatchers.Default) {
                userPreferencesRepository.preferences.first()
            }
            assertEquals(AppLanguage.ENGLISH, persistedAfterDark.language)
            assertEquals(AppAppearanceMode.DARK, persistedAfterDark.appearance)

            // Verify switching back updates state and repository cleanly
            val appliedSecond = CompletableDeferred<AppLanguage>()
            viewModel.selectLanguage(AppLanguage.CHINESE) { applied ->
                appliedSecond.complete(applied)
            }
            viewModel.selectAppearance(AppAppearanceMode.LIGHT)
            val resetLanguage = withContext(Dispatchers.Default) {
                withTimeout(5_000L) { appliedSecond.await() }
            }
            assertEquals(AppLanguage.CHINESE, resetLanguage)
            val afterReset = awaitState(viewModel) {
                it.selectedLanguage == AppLanguage.CHINESE &&
                    it.appearanceMode == AppAppearanceMode.LIGHT
            }
            assertEquals(AppAppearanceMode.LIGHT, afterReset.appearanceMode)
        }

    @Test
    fun `exportBackup writes valid v3 zip preserving room data and attachments while counting missing files`() =
        runTest {
            val project1 = Project(
                id = "P-EXP-1",
                name = "Substation Phase 1",
                location = "North District",
                startDate = BusinessDateText("2026-03-01"),
            )
            val project2 = Project(
                id = "P-EXP-2",
                name = "Control Room Fitout",
                startDate = BusinessDateText("2026-03-10"),
            )
            val dailyLog = DailyLog(
                id = "LOG-EXP-1",
                date = BusinessDateText("2026-03-12"),
                weather = "Sunny",
                content = "Installed main busbar",
                photos = listOf(LogPhoto(id = "PH-1", fileName = "site-photo.jpg", note = "Busbar")),
                projectId = project1.id,
            )
            val drawing = ProjectDrawing(
                id = "DRW-EXP-1",
                projectId = project1.id,
                name = "Single Line Diagram",
                drawingNumber = "E-101",
                fileName = "floor-plan.pdf",
                fileType = "pdf",
            )
            val document = ProjectDocument(
                id = "DOC-EXP-1",
                projectId = project2.id,
                title = "Acceptance Sheet",
                category = ProjectDocumentCategory.COMPLETION_ACCEPTANCE,
                fileName = "acceptance.pdf",
                fileType = "pdf",
            )
            val quickNote = QuickNote(
                id = "QN-EXP-1",
                title = "Conduit Check",
                content = "Check bend radius",
                projectId = project1.id,
                createdAt = BusinessDateText("2026-03-12T08:00:00.000Z"),
                updatedAt = BusinessDateText("2026-03-12T09:00:00.000Z"),
                attachments = listOf(
                    QuickNoteAttachment(
                        id = "ATT-PRESENT",
                        kind = QuickNoteAttachmentKind.AUDIO,
                        fileName = "voice-memo.m4a",
                        originalName = "memo.m4a",
                    ),
                    QuickNoteAttachment(
                        id = "ATT-MISSING",
                        kind = QuickNoteAttachmentKind.PHOTO,
                        fileName = "missing-sketch.jpg",
                        originalName = "sketch.jpg",
                    ),
                ),
            )

            database.projectDao().upsertAll(listOf(project1.toEntity(0), project2.toEntity(1)))
            database.dailyLogDao().upsert(dailyLog.toEntity(0))
            database.projectDrawingDao().upsert(drawing.toEntity(0))
            database.projectDocumentDao().upsert(document.toEntity(0))
            database.quickNoteDao().upsert(quickNote.toEntity(0))

            attachmentStorage.ensureDirectories()
            val photoBytes = "fake-jpeg-bytes".encodeToByteArray()
            val drawingBytes = "%PDF-1.4 drawing".encodeToByteArray()
            val docBytes = "%PDF-1.4 document".encodeToByteArray()
            val noteBytes = byteArrayOf(0x01, 0x02, 0x03, 0x04, 0x05)

            attachmentStorage.photoFile("site-photo.jpg").writeBytes(photoBytes)
            attachmentStorage.drawingFile("floor-plan.pdf").writeBytes(drawingBytes)
            attachmentStorage.documentFile("acceptance.pdf").writeBytes(docBytes)
            attachmentStorage.quickNoteAttachmentFile("voice-memo.m4a").writeBytes(noteBytes)

            val viewModel = createViewModel()
            startCollecting(viewModel)
            awaitState(viewModel) { it.localProjectCount == 2 }

            val exportedZip = File(tempFolder.root, "exported-v3.zip")
            viewModel.exportBackup(appName = "Sitekeeper") { tempZip ->
                tempZip.copyTo(exportedZip, overwrite = true)
            }

            val successState = awaitState(viewModel) { it.backupStatus is BackupStatus.ExportSuccess }
            val exportStatus = successState.backupStatus as BackupStatus.ExportSuccess
            assertEquals(2, exportStatus.projectCount)
            assertEquals(4, exportStatus.includedFileCount)
            assertEquals(1, exportStatus.missingFileCount)

            val expectedRawBytes =
                (photoBytes.size + drawingBytes.size + docBytes.size + noteBytes.size).toLong()
            assertTrue(exportStatus.totalBytes > expectedRawBytes)
            assertTrue(exportedZip.isFile && exportedZip.length() > 0L)
            assertEquals(emptyList<File>(), cacheDir.listFiles()?.toList().orEmpty())

            // Verify exported ZIP is a valid v3 archive with full data and attachment bytes
            val verifyStage = tempFolder.newFolder("verify-export-stage")
            val extracted = BackupZipReader.extract(exportedZip, verifyStage)
            assertEquals(3, extracted.manifest.schemaVersion)
            assertEquals("1.2.3", extracted.manifest.appVersion)
            assertEquals("45", extracted.manifest.appBuild)
            assertEquals("Sitekeeper", extracted.manifest.appName)
            assertEquals(3, extracted.snapshot.schemaVersion)
            assertEquals(4, extracted.extractedFileCount)

            assertEquals(listOf(project1, project2), extracted.snapshot.projects)
            assertEquals(listOf(dailyLog), extracted.snapshot.dailyLogs)
            assertEquals(listOf(drawing), extracted.snapshot.projectDrawings)
            assertEquals(listOf(document), extracted.snapshot.projectDocuments)
            assertEquals(listOf(quickNote), extracted.snapshot.quickNotes)

            assertArrayEquals(photoBytes, File(verifyStage, "photos/site-photo.jpg").readBytes())
            assertArrayEquals(drawingBytes, File(verifyStage, "drawings/floor-plan.pdf").readBytes())
            assertArrayEquals(docBytes, File(verifyStage, "project-documents/acceptance.pdf").readBytes())
            assertArrayEquals(
                noteBytes,
                File(verifyStage, "quick-note-attachments/voice-memo.m4a").readBytes(),
            )
        }

    @Test
    fun `importBackup with golden v3 zip restores room records attachment files and updates count`() =
        runTest {
            val staleProject = Project(
                id = "P-STALE",
                name = "Stale Local Project",
                startDate = BusinessDateText("2026-01-01"),
            )
            database.projectDao().upsert(staleProject.toEntity(0))

            val goldenZip = resolveFixtureFile("v3-full-golden.zip")
            val expectedPreview = BackupZipReader.preview(goldenZip)

            val restoreEvents = mutableListOf<String>()
            val viewModel = createViewModel(
                onRestoreStarted = { restoreEvents += "started" },
                onRestoreFinished = { restoreEvents += if (it) "recovery" else "ready" },
            )
            startCollecting(viewModel)
            awaitState(viewModel) { it.localProjectCount == 1 }

            viewModel.importBackup { goldenZip.inputStream() }

            val result = awaitState(viewModel) {
                it.backupStatus is BackupStatus.ImportSuccess || it.backupStatus is BackupStatus.Error
            }.backupStatus
            val importStatus = checkNotNull(result as? BackupStatus.ImportSuccess) {
                "Unexpected backup import result: $result"
            }
            awaitState(viewModel) { it.localProjectCount == expectedPreview.snapshot.projects.size }
            assertEquals(listOf("started", "ready"), restoreEvents)
            assertEquals(expectedPreview.snapshot.projects.size, importStatus.projectCount)
            assertEquals(4, importStatus.extractedFileCount)
            assertEquals(4, importStatus.importedAttachmentCount)

            // Old project replaced cleanly and full snapshot matches Room export
            assertNull(database.projectDao().getById("P-STALE"))
            val roundTrippedSnapshot = backupSnapshotRoomStore.exportSnapshot(
                appVersion = expectedPreview.snapshot.appVersion,
                appBuild = expectedPreview.snapshot.appBuild,
                backupCreatedAt = expectedPreview.snapshot.backupCreatedAt,
            )
            assertEquals(expectedPreview.snapshot, roundTrippedSnapshot)

            // Verify attachment files restored into AppAttachmentStorage with exact bytes
            val referenceStage = tempFolder.newFolder("golden-reference-stage")
            BackupZipReader.extract(goldenZip, referenceStage)

            assertArrayEquals(
                File(referenceStage, "photos/photo-001.jpg").readBytes(),
                attachmentStorage.photoFile("photo-001.jpg").readBytes(),
            )
            assertArrayEquals(
                File(referenceStage, "drawings/plan-001.pdf").readBytes(),
                attachmentStorage.drawingFile("plan-001.pdf").readBytes(),
            )
            assertArrayEquals(
                File(referenceStage, "project-documents/doc-001.pdf").readBytes(),
                attachmentStorage.documentFile("doc-001.pdf").readBytes(),
            )
            assertArrayEquals(
                File(referenceStage, "quick-note-attachments/note-001.txt").readBytes(),
                attachmentStorage.quickNoteAttachmentFile("note-001.txt").readBytes(),
            )
            assertEquals(emptyList<File>(), cacheDir.listFiles()?.toList().orEmpty())
        }

    @Test
    fun `cancelling a blocked backup source leaves the workspace available`() = runTest {
        val entered = CompletableDeferred<Unit>()
        val providerCancelled = CompletableDeferred<Unit>()
        val unblock = CountDownLatch(1)
        val viewModel = createViewModel(
            ioDispatcher = Dispatchers.IO,
            onRestoreStarted = { error("Archive preparation must finish before the restore gate closes") },
        )
        startCollecting(viewModel)

        try {
            viewModel.importBackup(onCancelSource = { providerCancelled.complete(Unit) }) {
                object : InputStream() {
                    override fun read(): Int {
                        entered.complete(Unit)
                        while (unblock.count != 0L) {
                            try {
                                unblock.await()
                            } catch (_: InterruptedException) {
                                // Model a provider that keeps waiting after thread interruption.
                            }
                        }
                        return -1
                    }
                }
            }
            withContext(Dispatchers.Default) { withTimeout(5_000) { entered.await() } }
            awaitState(viewModel) { it.backupStatus is BackupStatus.InProgress }
            viewModel.cancelBackupImport()
            awaitState(viewModel) { it.backupStatus == BackupStatus.Idle }
            withContext(Dispatchers.Default) { withTimeout(5_000) { providerCancelled.await() } }
            assertEquals(1L, unblock.count)
            unblock.countDown()
            withContext(Dispatchers.Default) {
                withTimeout(5_000) {
                    while (cacheDir.listFiles().orEmpty().isNotEmpty()) delay(10)
                }
            }
        } finally {
            unblock.countDown()
        }
    }

    @Test
    fun `importBackup keeps an existing restore available for startup recovery`() = runTest {
        val existing = Project(id = "P-KEEP", name = "Existing project", startDate = BusinessDateText("2026-01-01"))
        database.projectDao().upsert(existing.toEntity(0))
        val transaction = tempFolder.newFolder(".sitekeeper_restore_tx")
        val rollback = File(transaction, "backup_snapshot.json").apply { writeText("previous snapshot") }
        val backup = resolveFixtureFile("v3-full-golden.zip")
        val recoveryRequired = CompletableDeferred<Boolean>()
        val viewModel = createViewModel(onRestoreFinished = { recoveryRequired.complete(it) })
        startCollecting(viewModel)

        viewModel.importBackup { backup.inputStream() }

        val state = awaitState(viewModel) { it.backupStatus is BackupStatus.Error }
        assertEquals(BackupErrorReason.IO_FAILURE, (state.backupStatus as BackupStatus.Error).reason)
        assertTrue(recoveryRequired.await())
        assertEquals(existing, database.projectDao().getById(existing.id)?.toDomain())
        assertEquals("previous snapshot", rollback.readText())
    }

    @Test
    fun `importBackup with invalid or non-backup zip emits INVALID_ARCHIVE without corrupting existing data`() =
        runTest {
            val existingProject = Project(
                id = "P-KEEP-1",
                name = "Existing Active Site",
                startDate = BusinessDateText("2026-02-15"),
            )
            val existingLog = DailyLog(
                id = "LOG-KEEP-1",
                date = BusinessDateText("2026-02-16"),
                content = "Do not overwrite",
                projectId = existingProject.id,
            )
            database.projectDao().upsert(existingProject.toEntity(0))
            database.dailyLogDao().upsert(existingLog.toEntity(0))
            attachmentStorage.ensureDirectories()
            val existingPhoto = attachmentStorage.photoFile("keep.jpg")
            existingPhoto.writeBytes("keep-bytes".encodeToByteArray())

            val viewModel = createViewModel()
            startCollecting(viewModel)
            awaitState(viewModel) { it.localProjectCount == 1 }

            // 1. Corrupt non-ZIP payload
            val corruptFile = File(tempFolder.root, "not-a-zip.zip").apply {
                writeText("not actually a zip archive", Charsets.UTF_8)
            }
            viewModel.importBackup { corruptFile.inputStream() }
            val invalidZipState = awaitState(viewModel) { it.backupStatus is BackupStatus.Error }
            val invalidZipError = invalidZipState.backupStatus as BackupStatus.Error
            assertEquals(BackupOperation.IMPORT, invalidZipError.operation)
            assertEquals(BackupErrorReason.INVALID_ARCHIVE, invalidZipError.reason)
            assertNotNull(invalidZipError.detail)
            assertEquals(1, invalidZipState.localProjectCount)
            assertEquals(existingProject, database.projectDao().getById("P-KEEP-1")?.toDomain())
            assertEquals(existingLog, database.dailyLogDao().getById("LOG-KEEP-1")?.toDomain())
            assertArrayEquals("keep-bytes".encodeToByteArray(), existingPhoto.readBytes())

            // Reset status and verify valid ZIP missing backup manifest also emits INVALID_ARCHIVE
            viewModel.clearBackupStatus()
            awaitState(viewModel) { it.backupStatus == BackupStatus.Idle }

            val nonBackupZip = File(tempFolder.root, "random.zip")
            ZipOutputStream(nonBackupZip.outputStream()).use { zos ->
                zos.putNextEntry(ZipEntry("readme.txt"))
                zos.write("hello".encodeToByteArray())
                zos.closeEntry()
            }
            viewModel.importBackup { nonBackupZip.inputStream() }
            val missingManifestState = awaitState(viewModel) { it.backupStatus is BackupStatus.Error }
            val missingManifestError = missingManifestState.backupStatus as BackupStatus.Error
            assertEquals(BackupOperation.IMPORT, missingManifestError.operation)
            assertEquals(BackupErrorReason.INVALID_ARCHIVE, missingManifestError.reason)
            assertEquals(1, missingManifestState.localProjectCount)
            assertEquals(existingProject, database.projectDao().getById("P-KEEP-1")?.toDomain())
            assertEquals(emptyList<File>(), cacheDir.listFiles()?.toList().orEmpty())
        }

    @Test
    fun `clearBackupStatus resets success and error states back to Idle and ignores InProgress`() =
        runTest {
            val viewModel = createViewModel()
            startCollecting(viewModel)
            awaitState(viewModel) { it.backupStatus == BackupStatus.Idle }

            // 1. Export success -> clearBackupStatus resets to Idle
            val exportedZip = File(tempFolder.root, "empty-export.zip")
            viewModel.exportBackup(appName = "Sitekeeper") { tempZip ->
                tempZip.copyTo(exportedZip, overwrite = true)
            }
            awaitState(viewModel) { it.backupStatus is BackupStatus.ExportSuccess }

            viewModel.clearBackupStatus()
            val idleAfterSuccess = awaitState(viewModel) { it.backupStatus == BackupStatus.Idle }
            assertEquals(BackupStatus.Idle, idleAfterSuccess.backupStatus)

            // 2. IO error -> clearBackupStatus resets to Idle
            viewModel.importBackup {
                throw IOException("Document stream unreadable")
            }
            val errorState = awaitState(viewModel) { it.backupStatus is BackupStatus.Error }
            val ioError = errorState.backupStatus as BackupStatus.Error
            assertEquals(BackupOperation.IMPORT, ioError.operation)
            assertEquals(BackupErrorReason.IO_FAILURE, ioError.reason)

            viewModel.clearBackupStatus()
            val idleAfterError = awaitState(viewModel) { it.backupStatus == BackupStatus.Idle }
            assertEquals(BackupStatus.Idle, idleAfterError.backupStatus)

            // 3. InProgress ignores clearBackupStatus until operation completes
            val exportGate = CompletableDeferred<Unit>()
            val enteredWrite = CompletableDeferred<Unit>()
            val blockingViewModel = createViewModel(ioDispatcher = Dispatchers.IO)
            val collectJob = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
                blockingViewModel.uiState.collect {}
            }
            try {
                blockingViewModel.exportBackup(appName = "Sitekeeper") {
                    enteredWrite.complete(Unit)
                    kotlinx.coroutines.runBlocking { exportGate.await() }
                }
                withContext(Dispatchers.Default) {
                    withTimeout(5_000L) { enteredWrite.await() }
                }
                val inProgress = awaitState(blockingViewModel) {
                    it.backupStatus == BackupStatus.InProgress(BackupOperation.EXPORT)
                }
                assertEquals(BackupStatus.InProgress(BackupOperation.EXPORT), inProgress.backupStatus)

                blockingViewModel.clearBackupStatus()
                assertEquals(
                    BackupStatus.InProgress(BackupOperation.EXPORT),
                    blockingViewModel.uiState.value.backupStatus,
                )

                exportGate.complete(Unit)
                awaitState(blockingViewModel) { it.backupStatus is BackupStatus.ExportSuccess }
                blockingViewModel.clearBackupStatus()
                awaitState(blockingViewModel) { it.backupStatus == BackupStatus.Idle }
            } finally {
                exportGate.complete(Unit)
                collectJob.cancel()
            }
        }

    @Test
    fun `factory creates ProfileViewModel instance cleanly`() {
        val store = ViewModelStore()
        try {
            val factory = ProfileViewModel.factory(
                userPreferencesRepository = userPreferencesRepository,
                projectDao = database.projectDao(),
                backupSnapshotRoomStore = backupSnapshotRoomStore,
                attachmentStorage = attachmentStorage,
                cacheDir = cacheDir,
                appVersion = "0.1.0",
                appBuild = "1",
            )
            val created = ViewModelProvider(store, factory)[ProfileViewModel::class.java]
            viewModels += created
            assertEquals("0.1.0", created.uiState.value.appVersion)
            assertEquals("1", created.uiState.value.appBuild)
        } finally {
            store.clear()
        }
    }

    private fun createViewModel(
        ioDispatcher: CoroutineDispatcher = testDispatcher,
        onRestoreStarted: () -> Unit = {},
        onRestoreFinished: (Boolean) -> Unit = {},
    ): ProfileViewModel =
        ProfileViewModel(
            userPreferencesRepository = userPreferencesRepository,
            projectDao = database.projectDao(),
            backupSnapshotRoomStore = backupSnapshotRoomStore,
            attachmentStorage = attachmentStorage,
            cacheDir = cacheDir,
            appVersion = "1.2.3",
            appBuild = "45",
            ioDispatcher = ioDispatcher,
            onRestoreStarted = onRestoreStarted,
            onRestoreFinished = onRestoreFinished,
        ).also { viewModels += it }

    private fun TestScope.startCollecting(viewModel: ProfileViewModel) {
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            viewModel.uiState.collect {}
        }
    }

    private suspend fun awaitState(
        viewModel: ProfileViewModel,
        timeoutMs: Long = 5_000L,
        predicate: (ProfileUiState) -> Boolean,
    ): ProfileUiState = withContext(Dispatchers.Default) {
        withTimeout(timeoutMs) {
            viewModel.uiState.first(predicate)
        }
    }

    private fun resolveFixtureFile(name: String): File {
        val contractsProp = System.getProperty("contractsDir")
        val contractsDir = if (!contractsProp.isNullOrBlank()) {
            File(contractsProp)
        } else {
            File("contracts").takeIf { it.exists() }
                ?: File("../../contracts").takeIf { it.exists() }
                ?: File("../../../contracts")
        }
        val file = File(contractsDir, "backup/fixtures/$name")
        assertTrue("Expected fixture at ${file.absolutePath}", file.exists())
        return file
    }
}
