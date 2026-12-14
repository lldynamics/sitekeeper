package com.chengjinfang.sitekeeper.core.file

import android.content.Context
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import com.chengjinfang.sitekeeper.core.backup.AttachmentDirectories
import com.chengjinfang.sitekeeper.core.backup.BackupArchiveException
import com.chengjinfang.sitekeeper.core.backup.BackupArchiveLimits
import com.chengjinfang.sitekeeper.core.backup.BackupPathSecurity
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.StandardCopyOption
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

enum class AttachmentBucket {
    PHOTO,
    DRAWING,
    DOCUMENT,
    QUICK_NOTE,
}

sealed class AttachmentImportException(message: String) : IOException(message) {
    class EmptyFile : AttachmentImportException("Selected file is empty")
    class FileTooLarge(val maxBytes: Long) :
        AttachmentImportException("Selected file exceeds limit of $maxBytes bytes")

    class UnreadableSource : AttachmentImportException("Unable to read selected file")
}

data class ImportedAttachment(
    val fileName: String,
    val originalName: String,
    val fileExtension: String,
    val sizeBytes: Long,
    val file: File,
)

class AppAttachmentStorage(private val rootDir: File) {
    private val workspaceLock = Mutex()
    // Odd revisions indicate that a restore is waiting for active writers or running.
    private val workspaceRevision = AtomicLong()

    private class WorkspaceWriter(val storage: AppAttachmentStorage) : AbstractCoroutineContextElement(Key) {
        companion object Key : CoroutineContext.Key<WorkspaceWriter>
    }

    suspend fun <T> withWorkspaceMutation(action: suspend () -> T): T {
        if (coroutineContext[WorkspaceWriter]?.storage === this) return action()
        val revision = workspaceRevision.get()
        if (revision % 2L != 0L) throw WorkspaceRestoreInProgress()
        return workspaceLock.withLock {
            if (workspaceRevision.get() != revision) throw WorkspaceRestoreInProgress()
            withContext(WorkspaceWriter(this)) { action() }
        }
    }

    suspend fun <T> withWorkspaceRestore(action: suspend () -> T): T {
        val revision = workspaceRevision.get()
        if (revision % 2L != 0L || !workspaceRevision.compareAndSet(revision, revision + 1)) {
            throw WorkspaceRestoreInProgress()
        }
        try {
            return workspaceLock.withLock { action() }
        } finally {
            workspaceRevision.incrementAndGet()
        }
    }

    class WorkspaceRestoreInProgress : IOException("The workspace changed during backup restoration")

    suspend fun cleanUnreferencedFiles(action: suspend () -> Unit) {
        try {
            withWorkspaceMutation(action)
        } catch (_: WorkspaceRestoreInProgress) {
            // Drop stale cleanup for the old workspace while restore replaces the buckets.
        }
    }

    val rootDirectory: File get() = rootDir
    val photosDir: File get() = File(rootDir, PHOTOS_DIR)
    val drawingsDir: File get() = File(rootDir, DRAWINGS_DIR)
    val documentsDir: File get() = File(rootDir, DOCUMENTS_DIR)
    val quickNoteAttachmentsDir: File get() = File(rootDir, QUICK_NOTE_ATTACHMENTS_DIR)

    fun ensureDirectories() {
        for (dir in allDirs()) {
            if (dir.exists() && Files.isSymbolicLink(dir.toPath())) {
                throw BackupArchiveException.UnsafePath(dir.name)
            }
            if (!dir.exists() && !dir.mkdirs()) {
                throw IOException("Unable to create attachment directory: ${dir.path}")
            }
        }
    }

    fun toAttachmentDirectories(): AttachmentDirectories {
        ensureDirectories()
        return AttachmentDirectories(
            photosDir = photosDir,
            drawingsDir = drawingsDir,
            documentsDir = documentsDir,
            quickNoteAttachmentsDir = quickNoteAttachmentsDir,
        )
    }

    fun importStagedFiles(stagingDir: File, overwrite: Boolean): Int {
        ensureDirectories()
        var importedCount = 0
        val mappings = listOf(
            PHOTOS_DIR to photosDir,
            DRAWINGS_DIR to drawingsDir,
            DOCUMENTS_DIR to documentsDir,
            QUICK_NOTE_ATTACHMENTS_DIR to quickNoteAttachmentsDir,
        )

        for ((subDirName, targetDir) in mappings) {
            val stagedSubDir = File(stagingDir, subDirName)
            if (!stagedSubDir.exists() || !stagedSubDir.isDirectory) continue
            if (Files.isSymbolicLink(stagedSubDir.toPath())) {
                throw BackupArchiveException.UnsafePath(subDirName)
            }

            val targetCanonical = targetDir.canonicalFile.toPath()
            val stagedCanonical = stagedSubDir.canonicalFile.toPath()
            val files = stagedSubDir.listFiles()?.sortedBy { it.name }.orEmpty()

            for (sourceFile in files) {
                val leafName = sourceFile.name
                if (leafName.startsWith(".")) continue
                if (!BackupPathSecurity.isSafeLeaf(leafName)) {
                    throw BackupArchiveException.UnsafePath(leafName)
                }
                if (Files.isSymbolicLink(sourceFile.toPath()) || !sourceFile.isFile) {
                    throw BackupArchiveException.UnsafePath(leafName)
                }
                if (!sourceFile.canonicalFile.toPath().startsWith(stagedCanonical)) {
                    throw BackupArchiveException.UnsafePath(leafName)
                }

                val targetFile = File(targetDir, leafName)
                if (!targetFile.canonicalFile.toPath().startsWith(targetCanonical)) {
                    throw BackupArchiveException.UnsafePath(leafName)
                }
                if (Files.isSymbolicLink(targetFile.toPath())) {
                    throw BackupArchiveException.UnsafePath(leafName)
                }
                if (targetFile.exists() && !overwrite) {
                    continue
                }

                val tempTarget = File(targetDir, ".import-${UUID.randomUUID()}.tmp")
                try {
                    sourceFile.inputStream().use { input ->
                        tempTarget.outputStream().use { output ->
                            input.copyTo(output)
                        }
                    }
                    moveReplacing(tempTarget, targetFile)
                } finally {
                    tempTarget.delete()
                }
                importedCount++
            }
        }
        return importedCount
    }

    fun clearAllAttachments() {
        for (dir in allDirs()) {
            if (dir.exists()) {
                dir.deleteRecursively()
            }
        }
    }

    fun backupAllBucketsTo(backupRoot: File) {
        ensureDirectories()
        if (backupRoot.exists()) {
            backupRoot.deleteRecursively()
        }
        if (!backupRoot.mkdirs()) {
            throw IOException("Unable to create backup staging directory: ${backupRoot.path}")
        }
        var remaining = BackupArchiveLimits.restoreDiskBudget(backupRoot)
        val buffer = ByteArray(64 * 1024)
        for ((subDirName, sourceDir) in bucketDirMappings()) {
            val destDir = File(backupRoot, subDirName)
            if (!destDir.mkdirs()) {
                throw IOException("Unable to create backup bucket directory: ${destDir.path}")
            }
            val files = sourceDir.listFiles()?.sortedBy { it.name }
                ?: throw IOException("Unable to read attachment directory: $subDirName")
            for (sourceFile in files) {
                if (sourceFile.name.startsWith(".") || Files.isSymbolicLink(sourceFile.toPath()) || !sourceFile.isFile) {
                    continue
                }
                if (sourceFile.length() > minOf(remaining, BackupArchiveLimits.restoreDiskBudget(destDir))) {
                    throw IOException("Insufficient storage for the rollback copy")
                }
                val destFile = File(destDir, sourceFile.name)
                sourceFile.inputStream().use { input ->
                    destFile.outputStream().use { output ->
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (count > remaining) throw IOException("Insufficient storage for the rollback copy")
                            output.write(buffer, 0, count)
                            remaining -= count
                        }
                    }
                }
            }
        }
    }

    fun restoreAllBucketsFrom(backupRoot: File) {
        // A rollback prepared by this app always contains all buckets, even empty ones.
        for ((name, _) in bucketDirMappings()) {
            val bucket = File(backupRoot, name)
            val files = if (Files.isDirectory(bucket.toPath(), NOFOLLOW_LINKS)) bucket.listFiles() else null
            if (files == null) {
                throw IOException("Restore rollback bucket is missing or unreadable: $name")
            }
            for (file in files) {
                if (!BackupPathSecurity.isSafeLeaf(file.name) || !Files.isRegularFile(file.toPath(), NOFOLLOW_LINKS) || !file.canRead()) {
                    throw IOException("Restore rollback attachment is unreadable in $name")
                }
            }
        }
        clearAllAttachments()
        ensureDirectories()
        importStagedFiles(stagingDir = backupRoot, overwrite = true)
    }

    fun replaceAllBucketsFromStage(stagingDir: File): Int {
        clearAllAttachments()
        return importStagedFiles(stagingDir = stagingDir, overwrite = true)
    }

    fun photoFile(fileName: String): File = resolveLeafFile(photosDir, fileName)
    fun drawingFile(fileName: String): File = resolveLeafFile(drawingsDir, fileName)
    fun documentFile(fileName: String): File = resolveLeafFile(documentsDir, fileName)
    fun quickNoteAttachmentFile(fileName: String): File = resolveLeafFile(quickNoteAttachmentsDir, fileName)

    fun dirFor(bucket: AttachmentBucket): File = when (bucket) {
        AttachmentBucket.PHOTO -> photosDir
        AttachmentBucket.DRAWING -> drawingsDir
        AttachmentBucket.DOCUMENT -> documentsDir
        AttachmentBucket.QUICK_NOTE -> quickNoteAttachmentsDir
    }

    fun fileFor(bucket: AttachmentBucket, fileName: String): File =
        resolveLeafFile(dirFor(bucket), fileName)

    fun exists(bucket: AttachmentBucket, fileName: String): Boolean =
        fileName.isNotEmpty() && runCatching { fileFor(bucket, fileName).isFile }.getOrDefault(false)

    fun deleteFile(bucket: AttachmentBucket, fileName: String): Boolean =
        fileName.isNotEmpty() && runCatching {
            val file = fileFor(bucket, fileName)
            file.exists() && file.delete()
        }.getOrDefault(false)

    fun importUri(
        context: Context,
        bucket: AttachmentBucket,
        uri: Uri,
        maxBytes: Long = DEFAULT_MAX_IMPORT_BYTES,
    ): ImportedAttachment {
        val resolver = context.contentResolver
        val displayName = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        }.getOrNull()
        val mimeType = runCatching { resolver.getType(uri) }.getOrNull()
        val stream = runCatching { resolver.openInputStream(uri) }.getOrNull()
            ?: throw AttachmentImportException.UnreadableSource()
        return stream.use { input ->
            importStream(
                bucket = bucket,
                inputStream = input,
                originalName = displayName,
                mimeType = mimeType,
                maxBytes = maxBytes,
            )
        }
    }

    fun importStream(
        bucket: AttachmentBucket,
        inputStream: InputStream,
        originalName: String?,
        mimeType: String? = null,
        maxBytes: Long = DEFAULT_MAX_IMPORT_BYTES,
    ): ImportedAttachment {
        ensureDirectories()
        val targetDir = dirFor(bucket)
        val extension = resolveExtension(originalName = originalName, mimeType = mimeType)
        val leafName = "${UUID.randomUUID()}.$extension"
        if (!BackupPathSecurity.isSafeLeaf(leafName)) {
            throw BackupArchiveException.InvalidAttachmentReference(leafName)
        }
        val targetFile = File(targetDir, leafName)
        val tempFile = File(targetDir, ".import-${UUID.randomUUID()}.tmp")

        var totalBytes = 0L
        try {
            tempFile.outputStream().use { output ->
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                while (true) {
                    val read = inputStream.read(buffer)
                    if (read < 0) break
                    if (read == 0) continue
                    totalBytes += read
                    if (totalBytes > maxBytes) {
                        throw AttachmentImportException.FileTooLarge(maxBytes)
                    }
                    output.write(buffer, 0, read)
                }
            }
            if (totalBytes == 0L) {
                throw AttachmentImportException.EmptyFile()
            }
            moveReplacing(tempFile, targetFile)
        } finally {
            tempFile.delete()
        }

        val cleanedOriginal = originalName
            ?.trim()
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
            .orEmpty()
            .ifEmpty { leafName }

        return ImportedAttachment(
            fileName = leafName,
            originalName = cleanedOriginal,
            fileExtension = extension,
            sizeBytes = totalBytes,
            file = targetFile,
        )
    }

    fun countPdfPages(file: File): Int? {
        if (!file.isFile) return null
        return runCatching {
            val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            try {
                val renderer = PdfRenderer(descriptor)
                try {
                    renderer.pageCount.takeIf { it > 0 }
                } finally {
                    renderer.close()
                }
            } finally {
                descriptor.close()
            }
        }.getOrNull()
    }

    private fun resolveExtension(originalName: String?, mimeType: String?): String {
        val rawCandidate = originalName
            ?.trim()
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
            ?.takeIf { '.' in it }
            ?.substringAfterLast('.')
            ?.lowercase(Locale.US)
            ?.takeIf { SAFE_EXTENSION_REGEX.matches(it) }
        if (rawCandidate != null) return rawCandidate

        val normalizedMime = mimeType?.trim()?.lowercase(Locale.US)?.substringBefore(';')
        val mapped = normalizedMime?.let { mime ->
            MIME_EXTENSION_OVERRIDES[mime]
                ?: runCatching { MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) }.getOrNull()
                    ?.lowercase(Locale.US)
                    ?.takeIf { SAFE_EXTENSION_REGEX.matches(it) }
        }
        return mapped ?: "bin"
    }

    private fun resolveLeafFile(dir: File, fileName: String): File =
        resolveExistingOrTargetFile(dir, fileName)

    private fun resolveExistingOrTargetFile(dir: File, fileName: String): File {
        if (!BackupPathSecurity.isSafeLeaf(fileName)) {
            throw BackupArchiveException.InvalidAttachmentReference(fileName)
        }
        val exact = File(dir, fileName)
        if (exact.exists()) {
            return exact
        }
        val targetKey = BackupPathSecurity.comparisonKey(fileName)
        val matched = dir.listFiles()
            ?.firstOrNull { candidate ->
                !candidate.name.startsWith(".") &&
                    !Files.isSymbolicLink(candidate.toPath()) &&
                    candidate.isFile &&
                    BackupPathSecurity.comparisonKey(candidate.name) == targetKey
            }
        return matched ?: exact
    }

    private fun bucketDirMappings(): List<Pair<String, File>> = listOf(
        PHOTOS_DIR to photosDir,
        DRAWINGS_DIR to drawingsDir,
        DOCUMENTS_DIR to documentsDir,
        QUICK_NOTE_ATTACHMENTS_DIR to quickNoteAttachmentsDir,
    )

    private fun allDirs(): List<File> =
        listOf(photosDir, drawingsDir, documentsDir, quickNoteAttachmentsDir)

    private fun moveReplacing(source: File, target: File) {
        try {
            Files.move(
                source.toPath(),
                target.toPath(),
                StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE,
            )
        } catch (_: IOException) {
            Files.move(source.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
    }

    companion object {
        const val PHOTOS_DIR = "photos"
        const val DRAWINGS_DIR = "drawings"
        const val DOCUMENTS_DIR = "project-documents"
        const val QUICK_NOTE_ATTACHMENTS_DIR = "quick-note-attachments"
        const val DEFAULT_MAX_IMPORT_BYTES = 50L * 1024L * 1024L

        private val SAFE_EXTENSION_REGEX = Regex("""^[a-z0-9]{1,10}$""")
        private val MIME_EXTENSION_OVERRIDES = mapOf(
            "application/pdf" to "pdf",
            "image/jpeg" to "jpg",
            "image/jpg" to "jpg",
            "image/png" to "png",
            "image/webp" to "webp",
            "image/heic" to "heic",
            "image/heif" to "heif",
            "image/gif" to "gif",
            "video/mp4" to "mp4",
            "audio/mp4" to "m4a",
            "audio/m4a" to "m4a",
            "audio/x-m4a" to "m4a",
            "audio/mpeg" to "mp3",
            "text/plain" to "txt",
            "application/msword" to "doc",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document" to "docx",
            "application/vnd.ms-excel" to "xls",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" to "xlsx",
            "application/acad" to "dwg",
            "application/dwg" to "dwg",
            "image/vnd.dwg" to "dwg",
            "application/dxf" to "dxf",
            "image/vnd.dxf" to "dxf",
        )
    }
}
