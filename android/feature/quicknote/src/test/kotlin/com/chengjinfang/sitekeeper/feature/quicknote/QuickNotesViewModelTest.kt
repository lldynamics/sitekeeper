package com.chengjinfang.sitekeeper.feature.quicknote

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.QuickNote
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachment
import com.chengjinfang.sitekeeper.core.model.QuickNoteAttachmentKind
import java.io.ByteArrayInputStream
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class QuickNotesViewModelTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private lateinit var context: Context
    private lateinit var database: SitekeeperDatabase
    private lateinit var attachmentStorage: AppAttachmentStorage
    private lateinit var mainExecutor: ExecutorService
    private lateinit var viewModelStore: ViewModelStore
    private lateinit var viewModel: QuickNotesViewModel

    @Before
    fun setUp() {
        mainExecutor = Executors.newSingleThreadExecutor()
        Dispatchers.setMain(mainExecutor.asCoroutineDispatcher())
        context = ApplicationProvider.getApplicationContext()
        database = SitekeeperDatabase.createInMemory(context)
        attachmentStorage = AppAttachmentStorage(tempFolder.newFolder("attachments"))
        TestAttachmentContentProvider.clear()
        Robolectric.setupContentProvider(
            TestAttachmentContentProvider::class.java,
            TestAttachmentContentProvider.AUTHORITY,
        )
        viewModelStore = ViewModelStore()
        viewModel = ViewModelProvider(
            viewModelStore,
            QuickNotesViewModel.factory(
                quickNoteDao = database.quickNoteDao(),
                projectDao = database.projectDao(),
                attachmentStorage = attachmentStorage,
            ),
        )[QuickNotesViewModel::class.java]
    }

    @After
    fun tearDown() {
        TestAttachmentContentProvider.clear()
        viewModelStore.clear()
        database.close()
        Dispatchers.resetMain()
        mainExecutor.shutdownNow()
    }

    private suspend fun awaitState(predicate: (QuickNotesUiState) -> Boolean): QuickNotesUiState =
        withTimeout(15_000) {
            viewModel.uiState.first(predicate)
        }

    private suspend fun awaitCondition(condition: suspend () -> Boolean) {
        withTimeout(15_000) {
            while (!condition()) {
                delay(20)
            }
        }
    }

    private fun registerSourceFile(
        id: String,
        displayName: String,
        mimeType: String?,
        bytes: ByteArray,
    ): Uri {
        val file = File(tempFolder.root, "src-$id-$displayName")
        file.writeBytes(bytes)
        return TestAttachmentContentProvider.register(
            id = id,
            file = file,
            displayName = displayName,
            mimeType = mimeType,
        )
    }

    @Test
    fun createSearchFilterAndDeleteQuickNotesRoundTripThroughRoom() = runBlocking {
        val projectA = Project(id = "P-A", name = "Substation A", startDate = BusinessDateText("2026-03-01"))
        val projectB = Project(id = "P-B", name = "Warehouse B", startDate = BusinessDateText("2026-03-02"))
        database.projectDao().upsertAll(listOf(projectA.toEntity(0), projectB.toEntity(1)))

        val loaded = awaitState { it.projects.size == 2 }
        assertEquals(0, loaded.totalCount)

        // Blank submit sets bodyError
        viewModel.openCreateDialog()
        viewModel.saveNote()
        val errorState = awaitState { it.editorState.bodyError }
        assertTrue(errorState.isEditorOpen)

        // Create note linked to Project A
        viewModel.updateEditorTitle("Main Breaker Sizing")
        viewModel.updateEditorContent("Use 3P 100A breaker for feeder line.")
        viewModel.updateEditorProject("P-A")
        viewModel.saveNote()

        val afterFirst = awaitState { !it.isEditorOpen && it.totalCount == 1 }
        val firstNote = afterFirst.notes.single()
        assertEquals("Main Breaker Sizing", firstNote.title)
        assertEquals("Substation A", firstNote.projectName)
        assertEquals(0, firstNote.attachmentCount)

        // Create general note (no project)
        viewModel.openCreateDialog()
        viewModel.updateEditorTitle("Tool Pickup")
        viewModel.updateEditorContent("Bring crimper tomorrow")
        viewModel.updateEditorProject(null)
        viewModel.saveNote()

        val afterSecond = awaitState { !it.isEditorOpen && it.totalCount == 2 }
        assertEquals(2, afterSecond.notes.size)

        // Filter by Project A
        viewModel.onProjectFilterChange("P-A")
        val filteredByProject = awaitState { it.selectedProjectId == "P-A" && it.notes.size == 1 }
        assertEquals("Main Breaker Sizing", filteredByProject.notes.single().title)

        // Search across all projects by content
        viewModel.onProjectFilterChange(null)
        viewModel.onSearchQueryChange("crimper")
        val searched = awaitState { it.selectedProjectId == null && it.notes.size == 1 }
        assertEquals("Tool Pickup", searched.notes.single().title)

        // Delete note
        viewModel.onSearchQueryChange("")
        val allBeforeDelete = awaitState { it.searchQuery.isEmpty() && it.notes.size == 2 }
        val target = allBeforeDelete.notes.first { it.title == "Tool Pickup" }
        viewModel.requestDeleteNote(target)
        val pendingDelete = awaitState { it.pendingDeleteNote?.id == target.id }
        assertNotNull(pendingDelete.pendingDeleteNote)
        viewModel.confirmDeleteNote()

        val afterDelete = awaitState { it.pendingDeleteNote == null && it.totalCount == 1 }
        assertNull(database.quickNoteDao().getById(target.id))
        assertEquals("Main Breaker Sizing", afterDelete.notes.single().title)
    }

    @Test
    fun editingQuickNotePreservesCreatedAtAttachmentsAndEntityPosition() = runBlocking {
        val project = Project(id = "P-1", name = "West Wing", startDate = BusinessDateText("2026-02-01"))
        database.projectDao().upsert(project.toEntity(0))

        val originalCreatedAt = BusinessDateText("2026-01-10T08:00:00.000Z")
        val originalUpdatedAt = BusinessDateText("2026-01-11T09:30:00.000Z")
        val attachments = listOf(
            QuickNoteAttachment(
                id = "ATT-1",
                kind = QuickNoteAttachmentKind.PHOTO,
                fileName = "panel_photo.jpg",
                originalName = "IMG_001.JPG",
                createdAt = originalCreatedAt,
            ),
            QuickNoteAttachment(
                id = "ATT-2",
                kind = QuickNoteAttachmentKind.AUDIO,
                fileName = "memo.m4a",
                durationSeconds = 12.5,
            ),
        )
        val seedNote = QuickNote(
            id = "NOTE-1",
            title = "Initial Observation",
            content = "Conduit route needs sleeve",
            projectId = "P-1",
            createdAt = originalCreatedAt,
            updatedAt = originalUpdatedAt,
            attachments = attachments,
        )
        database.quickNoteDao().upsert(seedNote.toEntity(position = 7))

        val loaded = awaitState { it.notes.size == 1 && it.projects.size == 1 }
        val item = loaded.notes.single()
        assertEquals(2, item.attachmentCount)
        assertEquals("West Wing", item.projectName)

        viewModel.openEditDialog(item)
        val opened = awaitState { it.isEditorOpen }
        assertEquals(2, opened.editorState.existingAttachmentCount)

        viewModel.updateEditorTitle("Updated Observation")
        viewModel.updateEditorContent("Added 50mm firestop sleeve")
        viewModel.saveNote()

        val savedState = awaitState { !it.isEditorOpen && it.notes.single().title == "Updated Observation" }
        assertEquals(2, savedState.notes.single().attachmentCount)

        val persistedEntity = database.quickNoteDao().getById("NOTE-1")
        assertNotNull(persistedEntity)
        assertEquals(7, persistedEntity!!.position)

        val persisted = persistedEntity.toDomain()
        assertEquals("Updated Observation", persisted.title)
        assertEquals("Added 50mm firestop sleeve", persisted.content)
        assertEquals(originalCreatedAt, persisted.createdAt)
        assertEquals(attachments, persisted.attachments)
        assertNotEquals(originalUpdatedAt, persisted.updatedAt)
        assertTrue(persisted.updatedAt.isResolved)
        assertFalse(persisted.updatedAt.isEmpty)
    }

    @Test
    fun addingPhotoAndFileAttachmentsImportsIntoStorageInfersKindsAndSavesToRoom() = runBlocking {
        val photoUri = registerSourceFile("1", "panel_front.jpg", "image/jpeg", byteArrayOf(1, 2, 3, 4))
        val pdfUri = registerSourceFile("2", "breaker_spec.pdf", "application/pdf", "%PDF-1.4\n".toByteArray())
        val audioUri = registerSourceFile("3", "site_voice.m4a", "audio/mp4", byteArrayOf(5, 6, 7))
        val videoUri = registerSourceFile("4", "walkthrough.mp4", "video/mp4", byteArrayOf(8, 9, 10))
        val drawingUri = registerSourceFile("5", "riser.dwg", "application/acad", byteArrayOf(11, 12, 13))

        viewModel.openCreateDialog()
        awaitState { it.isEditorOpen }

        viewModel.importPhotoAttachment(context, photoUri)
        awaitState { !it.editorState.isImportingAttachment && it.editorState.attachments.size == 1 }

        viewModel.importFileAttachment(context, pdfUri)
        awaitState { !it.editorState.isImportingAttachment && it.editorState.attachments.size == 2 }

        viewModel.importFileAttachment(context, audioUri)
        awaitState { !it.editorState.isImportingAttachment && it.editorState.attachments.size == 3 }

        viewModel.importFileAttachment(context, videoUri)
        awaitState { !it.editorState.isImportingAttachment && it.editorState.attachments.size == 4 }

        viewModel.importFileAttachment(context, drawingUri)
        val editorReady = awaitState {
            !it.editorState.isImportingAttachment && it.editorState.attachments.size == 5
        }

        val attached = editorReady.editorState.attachments
        assertEquals(
            listOf(
                QuickNoteAttachmentKind.PHOTO,
                QuickNoteAttachmentKind.FILE,
                QuickNoteAttachmentKind.AUDIO,
                QuickNoteAttachmentKind.VIDEO,
                QuickNoteAttachmentKind.DRAWING,
            ),
            attached.map { it.attachmentKind },
        )
        assertEquals(
            listOf("panel_front.jpg", "breaker_spec.pdf", "site_voice.m4a", "walkthrough.mp4", "riser.dwg"),
            attached.map { it.originalName },
        )
        attached.forEach { item ->
            assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, item.fileName))
            assertTrue(viewModel.attachmentFileFor(item.fileName).isFile)
        }

        // Note with attachments and no title/content saves cleanly
        viewModel.saveNote()
        val savedUi = awaitState { !it.isEditorOpen && it.totalCount == 1 }
        val cardItem = savedUi.notes.single()
        assertEquals(5, cardItem.attachmentCount)
        assertEquals(attached, cardItem.attachments)

        val persisted = database.quickNoteDao().getById(cardItem.id)!!.toDomain()
        assertEquals(attached, persisted.attachments)
    }

    @Test
    fun cancelAfterRemovingExistingAndAddingTempAttachmentsPreservesExistingAndCleansUpTemp() = runBlocking {
        val existingImported = attachmentStorage.importStream(
            bucket = AttachmentBucket.QUICK_NOTE,
            inputStream = ByteArrayInputStream(byteArrayOf(10, 20, 30)),
            originalName = "existing.jpg",
            mimeType = "image/jpeg",
        )
        val seedNote = QuickNote(
            id = "NOTE-CANCEL",
            title = "Switchgear Check",
            content = "Existing photo attached",
            createdAt = BusinessDateText("2026-04-01T08:00:00.000Z"),
            updatedAt = BusinessDateText("2026-04-01T08:00:00.000Z"),
            attachments = listOf(
                QuickNoteAttachment(
                    id = "ATT-EXISTING",
                    kind = QuickNoteAttachmentKind.PHOTO,
                    fileName = existingImported.fileName,
                    originalName = "existing.jpg",
                ),
            ),
        )
        database.quickNoteDao().upsert(seedNote.toEntity(0))

        val loaded = awaitState { it.notes.size == 1 }
        viewModel.openEditDialog(loaded.notes.single())
        awaitState { it.isEditorOpen && it.editorState.attachments.size == 1 }

        val tempUri = registerSourceFile("temp", "temp_added.png", "image/png", byteArrayOf(1, 2, 3))
        viewModel.importPhotoAttachment(context, tempUri)
        val withTemp = awaitState { !it.editorState.isImportingAttachment && it.editorState.attachments.size == 2 }
        val tempFileName = withTemp.editorState.attachments.last().fileName
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, tempFileName))

        // Remove the existing attachment inside the editor before cancelling
        viewModel.removeEditorAttachment("ATT-EXISTING")
        awaitState { it.editorState.attachments.size == 1 }
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, existingImported.fileName))

        // Cancel editor
        viewModel.dismissEditorDialog()
        awaitState { !it.isEditorOpen }

        // Existing attachment stays in DB and on disk; unsaved temp attachment is cleaned up
        awaitCondition { !attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, tempFileName) }
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, existingImported.fileName))
        val dbNote = database.quickNoteDao().getById("NOTE-CANCEL")!!.toDomain()
        assertEquals(listOf(existingImported.fileName), dbNote.attachments.map { it.fileName })
    }

    @Test
    fun removingAttachmentOnSaveAndDeletingNoteCleansUpOnlyOrphanFiles() = runBlocking {
        val sharedImported = attachmentStorage.importStream(
            bucket = AttachmentBucket.QUICK_NOTE,
            inputStream = ByteArrayInputStream(byteArrayOf(1, 1, 1)),
            originalName = "shared.jpg",
            mimeType = "image/jpeg",
        )
        val uniqueAImported = attachmentStorage.importStream(
            bucket = AttachmentBucket.QUICK_NOTE,
            inputStream = ByteArrayInputStream(byteArrayOf(2, 2, 2)),
            originalName = "unique_a.pdf",
            mimeType = "application/pdf",
        )

        val sharedAttachment = QuickNoteAttachment(
            id = "ATT-SHARED-A",
            kind = QuickNoteAttachmentKind.PHOTO,
            fileName = sharedImported.fileName,
            originalName = "shared.jpg",
        )
        val uniqueAAttachment = QuickNoteAttachment(
            id = "ATT-UNIQUE-A",
            kind = QuickNoteAttachmentKind.FILE,
            fileName = uniqueAImported.fileName,
            originalName = "unique_a.pdf",
        )

        val noteA = QuickNote(
            id = "NOTE-A",
            title = "Note A",
            content = "First note",
            createdAt = BusinessDateText("2026-04-02T08:00:00.000Z"),
            updatedAt = BusinessDateText("2026-04-02T09:00:00.000Z"),
            attachments = listOf(sharedAttachment, uniqueAAttachment),
        )
        val noteB = QuickNote(
            id = "NOTE-B",
            title = "Note B",
            content = "Second note referencing shared file",
            createdAt = BusinessDateText("2026-04-02T07:00:00.000Z"),
            updatedAt = BusinessDateText("2026-04-02T08:00:00.000Z"),
            attachments = listOf(
                sharedAttachment.copy(id = "ATT-SHARED-B"),
            ),
        )
        database.quickNoteDao().upsertAll(listOf(noteA.toEntity(0), noteB.toEntity(1)))

        val loaded = awaitState { it.notes.size == 2 }
        val uiNoteA = loaded.notes.first { it.id == "NOTE-A" }
        viewModel.openEditDialog(uiNoteA)
        awaitState { it.isEditorOpen && it.editorState.attachments.size == 2 }

        // Remove both existing attachments from Note A, add a new file, and save
        viewModel.removeEditorAttachment("ATT-SHARED-A")
        viewModel.removeEditorAttachment("ATT-UNIQUE-A")
        awaitState { it.editorState.attachments.isEmpty() }

        val addedUri = registerSourceFile("added", "added_a.png", "image/png", byteArrayOf(3, 3, 3))
        viewModel.importPhotoAttachment(context, addedUri)
        val beforeSave = awaitState {
            !it.editorState.isImportingAttachment &&
                it.editorState.attachments.singleOrNull()?.originalName == "added_a.png"
        }
        val addedFileName = beforeSave.editorState.attachments.single().fileName

        viewModel.saveNote()
        awaitState { !it.isEditorOpen && it.notes.first { n -> n.id == "NOTE-A" }.attachmentCount == 1 }

        // unique_a.pdf becomes orphaned and is deleted; shared.jpg stays because Note B still references it
        awaitCondition { !attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, uniqueAImported.fileName) }
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, sharedImported.fileName))
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, addedFileName))

        // Delete Note A -> addedFileName deleted, shared.jpg still preserved
        val latest = awaitState { it.notes.size == 2 }
        viewModel.requestDeleteNote(latest.notes.first { it.id == "NOTE-A" })
        viewModel.confirmDeleteNote()
        awaitState { it.totalCount == 1 }
        awaitCondition { !attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, addedFileName) }
        assertTrue(attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, sharedImported.fileName))

        // Delete Note B -> shared.jpg has zero references left and is cleaned up
        val afterA = awaitState { it.totalCount == 1 }
        viewModel.requestDeleteNote(afterA.notes.single())
        viewModel.confirmDeleteNote()
        awaitState { it.totalCount == 0 }
        awaitCondition { !attachmentStorage.exists(AttachmentBucket.QUICK_NOTE, sharedImported.fileName) }
    }

    @Test
    fun importingEmptyFileSurfacesEmptyFileErrorAndDoesNotAttach() = runBlocking {
        val emptyUri = registerSourceFile("empty", "empty.pdf", "application/pdf", ByteArray(0))
        viewModel.openCreateDialog()
        awaitState { it.isEditorOpen }

        viewModel.importFileAttachment(context, emptyUri)
        val state = awaitState {
            !it.editorState.isImportingAttachment && it.editorState.attachmentError != null
        }

        assertEquals(QuickNoteAttachmentError.EMPTY_FILE, state.editorState.attachmentError)
        assertTrue(state.editorState.attachments.isEmpty())
    }

    @Test
    fun inferQuickNoteAttachmentKindMapsExtensionsAccurately() {
        listOf("jpg", "JPEG", "png", "webp", "heic", "heif", "gif", "bmp").forEach { ext ->
            assertEquals(QuickNoteAttachmentKind.PHOTO, QuickNotesViewModel.inferQuickNoteAttachmentKind(ext))
        }
        listOf("mp4", "MOV", "mkv", "avi").forEach { ext ->
            assertEquals(QuickNoteAttachmentKind.VIDEO, QuickNotesViewModel.inferQuickNoteAttachmentKind(ext))
        }
        listOf("m4a", "mp3", "wav", "aac", "ogg").forEach { ext ->
            assertEquals(QuickNoteAttachmentKind.AUDIO, QuickNotesViewModel.inferQuickNoteAttachmentKind(ext))
        }
        listOf("dwg", "DXF").forEach { ext ->
            assertEquals(QuickNoteAttachmentKind.DRAWING, QuickNotesViewModel.inferQuickNoteAttachmentKind(ext))
        }
        listOf("pdf", "txt", "docx", "bin", "").forEach { ext ->
            assertEquals(QuickNoteAttachmentKind.FILE, QuickNotesViewModel.inferQuickNoteAttachmentKind(ext))
        }
    }
}

class TestAttachmentContentProvider : ContentProvider() {

    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val entry = registeredFiles[uri] ?: return null
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val cursor = MatrixCursor(columns)
        val row = Array<Any?>(columns.size) { index ->
            when (columns[index]) {
                OpenableColumns.DISPLAY_NAME -> entry.displayName
                OpenableColumns.SIZE -> entry.file.length()
                else -> null
            }
        }
        cursor.addRow(row)
        return cursor
    }

    override fun getType(uri: Uri): String? = registeredFiles[uri]?.mimeType

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        val entry = registeredFiles[uri] ?: return null
        return ParcelFileDescriptor.open(entry.file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    data class Entry(
        val file: File,
        val displayName: String,
        val mimeType: String?,
    )

    companion object {
        const val AUTHORITY = "com.chengjinfang.sitekeeper.feature.quicknote.testprovider"
        private val registeredFiles = ConcurrentHashMap<Uri, Entry>()

        fun register(id: String, file: File, displayName: String, mimeType: String?): Uri {
            val uri = Uri.parse("content://$AUTHORITY/$id")
            registeredFiles[uri] = Entry(file = file, displayName = displayName, mimeType = mimeType)
            return uri
        }

        fun clear() {
            registeredFiles.clear()
        }
    }
}
