package com.chengjinfang.sitekeeper.core.file

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertThrows
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class AppAttachmentStorageTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun restoreWaitsForActiveDeletionAndRejectsQueuedOldWorkspaceOperations() = runTest {
        val storage = AppAttachmentStorage(tempFolder.newFolder("workspace"))
        storage.ensureDirectories()
        val photo = storage.photoFile("shared.jpg").apply { writeText("before") }
        val mayDelete = CompletableDeferred<Unit>()
        val deletion = launch {
            storage.withWorkspaceMutation {
                mayDelete.await()
                storage.cleanUnreferencedFiles { storage.deleteFile(AttachmentBucket.PHOTO, photo.name) }
            }
        }
        runCurrent()

        val queued = async {
            runCatching { storage.withWorkspaceMutation { photo.delete() } }
        }
        runCurrent()
        val restore = launch { storage.withWorkspaceRestore { photo.writeText("restored") } }
        runCurrent()
        assertEquals("before", photo.readText())
        mayDelete.complete(Unit)
        deletion.join()
        restore.join()
        assertTrue(queued.await().exceptionOrNull() is AppAttachmentStorage.WorkspaceRestoreInProgress)
        assertEquals("restored", photo.readText())
    }

    @Test
    fun incompleteRollbackLeavesLiveAttachmentsAlone() {
        val storage = AppAttachmentStorage(tempFolder.newFolder("live"))
        storage.ensureDirectories()
        val photo = storage.photoFile("existing.jpg").apply { writeText("keep") }
        val rollback = tempFolder.newFolder("rollback")
        File(rollback, AppAttachmentStorage.PHOTOS_DIR).mkdir()

        assertThrows(IOException::class.java) { storage.restoreAllBucketsFrom(rollback) }
        assertEquals("keep", photo.readText())
    }

    @Test
    fun importsStagedFilesRespectingOverwriteAndClearsAll() {
        val storageRoot = tempFolder.newFolder("attachments")
        val storage = AppAttachmentStorage(storageRoot)
        val dirs = storage.toAttachmentDirectories()
        assertTrue(dirs.photosDir.isDirectory)
        assertTrue(dirs.drawingsDir.isDirectory)
        assertTrue(dirs.documentsDir.isDirectory)
        assertTrue(dirs.quickNoteAttachmentsDir.isDirectory)

        File(dirs.photosDir, "existing.jpg").writeBytes(byteArrayOf(1, 2, 3))

        val stage = tempFolder.newFolder("stage")
        File(stage, AppAttachmentStorage.PHOTOS_DIR).apply {
            mkdirs()
            File(this, "existing.jpg").writeBytes(byteArrayOf(9, 9))
            File(this, "new.jpg").writeBytes(byteArrayOf(4, 5))
        }
        File(stage, AppAttachmentStorage.DOCUMENTS_DIR).apply {
            mkdirs()
            File(this, "doc.pdf").writeBytes(byteArrayOf(7, 8))
        }

        val countNoOverwrite = storage.importStagedFiles(stage, overwrite = false)
        assertEquals(2, countNoOverwrite)
        assertArrayEquals(byteArrayOf(1, 2, 3), storage.photoFile("existing.jpg").readBytes())
        assertArrayEquals(byteArrayOf(4, 5), storage.photoFile("new.jpg").readBytes())
        assertArrayEquals(byteArrayOf(7, 8), storage.documentFile("doc.pdf").readBytes())

        val countOverwrite = storage.importStagedFiles(stage, overwrite = true)
        assertEquals(3, countOverwrite)
        assertArrayEquals(byteArrayOf(9, 9), storage.photoFile("existing.jpg").readBytes())

        storage.clearAllAttachments()
        assertFalse(storage.photoFile("existing.jpg").exists())
        assertFalse(storage.documentFile("doc.pdf").exists())
    }

    @Test
    fun importStreamSanitizesExtensionsEnforcesLimitsAndSupportsExistsDelete() {
        val storageRoot = tempFolder.newFolder("stream-attachments")
        val storage = AppAttachmentStorage(storageRoot)

        val drawingPayload = "CAD-DATA-BYTES".toByteArray()
        val importedDwg = storage.importStream(
            bucket = AttachmentBucket.DRAWING,
            inputStream = ByteArrayInputStream(drawingPayload),
            originalName = "../unsafe/Floor Plan_Rev2.DWG",
            mimeType = null,
        )
        assertTrue(importedDwg.fileName.endsWith(".dwg"))
        assertFalse(importedDwg.fileName.contains('/'))
        assertFalse(importedDwg.fileName.contains(".."))
        assertEquals("Floor Plan_Rev2.DWG", importedDwg.originalName)
        assertEquals("dwg", importedDwg.fileExtension)
        assertEquals(drawingPayload.size.toLong(), importedDwg.sizeBytes)
        assertTrue(storage.exists(AttachmentBucket.DRAWING, importedDwg.fileName))
        assertArrayEquals(drawingPayload, storage.fileFor(AttachmentBucket.DRAWING, importedDwg.fileName).readBytes())

        // MIME fallback when originalName has no extension
        val pdfBytes = "%PDF-1.4\n".toByteArray()
        val importedPdf = storage.importStream(
            bucket = AttachmentBucket.DOCUMENT,
            inputStream = ByteArrayInputStream(pdfBytes),
            originalName = "contract",
            mimeType = "application/pdf",
        )
        assertEquals("pdf", importedPdf.fileExtension)
        assertTrue(importedPdf.fileName.endsWith(".pdf"))

        // Reject empty file
        try {
            storage.importStream(
                bucket = AttachmentBucket.PHOTO,
                inputStream = ByteArrayInputStream(ByteArray(0)),
                originalName = "empty.jpg",
            )
            fail("Expected EmptyFile exception")
        } catch (_: AttachmentImportException.EmptyFile) {
            // expected
        }

        // Enforce maxBytes and clean up temp file
        try {
            storage.importStream(
                bucket = AttachmentBucket.QUICK_NOTE,
                inputStream = ByteArrayInputStream(ByteArray(64)),
                originalName = "huge.jpg",
                maxBytes = 16L,
            )
            fail("Expected FileTooLarge exception")
        } catch (e: AttachmentImportException.FileTooLarge) {
            assertEquals(16L, e.maxBytes)
            val leftovers = storage.dirFor(AttachmentBucket.QUICK_NOTE).listFiles().orEmpty()
            assertTrue(leftovers.isEmpty())
        }

        assertTrue(storage.deleteFile(AttachmentBucket.DRAWING, importedDwg.fileName))
        assertFalse(storage.exists(AttachmentBucket.DRAWING, importedDwg.fileName))
    }

    @Test
    fun viewerHelpersIdentifyExtensionsAndMimeTypes() {
        assertTrue(isImageExtension("JPG"))
        assertTrue(isImageExtension(".png"))
        assertFalse(isImageExtension("pdf"))
        assertTrue(isPdfExtension("PDF"))
        assertEquals("application/pdf", inferMimeType("pdf", "file.bin"))
        assertEquals("application/acad", inferMimeType("", "plan.DWG"))
        assertEquals("application/dxf", inferMimeType("dxf", "plan"))
        assertEquals("image/jpeg", inferMimeType("jpg", "photo"))
    }
}
