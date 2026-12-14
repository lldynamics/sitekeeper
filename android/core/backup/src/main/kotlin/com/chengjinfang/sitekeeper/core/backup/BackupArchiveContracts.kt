package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupArchiveManifest
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import java.io.File

internal object BackupMetadataBudget {
    fun check(bytes: ByteArray, maximumUnits: Int = 200_000, maximumDepth: Int = 48) {
        var quoted = false
        var escaped = false
        var depth = 0
        var remaining = maximumUnits
        for (byte in bytes) {
            val value = byte.toInt()
            if (value == 0) throw BackupArchiveException.InvalidBackup("Invalid JSON text encoding")
            if (quoted) {
                if (escaped) escaped = false
                else if (value == 0x5c) escaped = true
                else if (value == 0x22) quoted = false
                continue
            }
            when (value) {
                0x22 -> quoted = true
                0x7b, 0x5b -> {
                    depth++
                    remaining--
                    if (depth > maximumDepth) limit()
                }
                0x7d, 0x5d -> {
                    depth--
                    if (depth < 0) throw BackupArchiveException.InvalidBackup("Invalid JSON structure")
                }
                0x2c, 0x3a -> remaining--
            }
            if (remaining < 0) limit()
        }
        if (quoted || depth != 0) throw BackupArchiveException.InvalidBackup("Invalid JSON structure")
    }

    private fun limit(): Nothing =
        throw BackupArchiveException.LimitExceeded("Backup metadata exceeds its JSON structure budget")
}

object BackupArchiveConstants {
    const val MANIFEST_PATH = "manifest.json"
    const val METADATA_PATH = "data/backup.json"
    const val README_PATH = "README.txt"
    const val PHOTO_PREFIX = "files/photos/"
    const val DRAWING_PREFIX = "files/drawings/"
    const val DOCUMENT_PREFIX = "files/project-documents/"
    const val QUICK_NOTE_PREFIX = "files/quick-note-attachments/"
}

data class BackupArchiveLimits(
    val maximumEntryBytes: Long,
    val maximumTotalBytes: Long,
    val maximumEntryCount: Int,
    val maximumMetadataBytes: Long = 16L * 1024L * 1024L,
    val maximumManifestBytes: Long = 1024L * 1024L,
) {
    fun entryLimitFor(path: String): Long = when (path) {
        BackupArchiveConstants.METADATA_PATH -> minOf(maximumEntryBytes, maximumMetadataBytes)
        BackupArchiveConstants.MANIFEST_PATH -> minOf(maximumEntryBytes, maximumManifestBytes)
        else -> maximumEntryBytes
    }

    companion object {
        const val MAXIMUM_SOURCE_BYTES = 33L * 1024L * 1024L * 1024L
        private const val DISK_RESERVE_BYTES = 256L * 1024L * 1024L

        fun restoreDiskBudget(directory: File): Long =
            (directory.usableSpace - DISK_RESERVE_BYTES).coerceAtLeast(0L)

        val BACKUP = BackupArchiveLimits(
            maximumEntryBytes = 1024L * 1024L * 1024L,
            maximumTotalBytes = 32L * 1024L * 1024L * 1024L,
            maximumEntryCount = 100_000,
        )

        val IN_MEMORY = BackupArchiveLimits(
            maximumEntryBytes = 500L * 1024L * 1024L,
            maximumTotalBytes = 500L * 1024L * 1024L,
            maximumEntryCount = 20_000,
        )
    }
}

data class AttachmentDirectories(
    val photosDir: File,
    val drawingsDir: File,
    val documentsDir: File,
    val quickNoteAttachmentsDir: File,
)

data class BackupPreviewResult(
    val snapshot: BackupSnapshot,
    val manifest: BackupArchiveManifest,
    val photoFileNames: List<String>,
    val drawingFileNames: List<String>,
    val documentFileNames: List<String>,
    val quickNoteAttachmentFileNames: List<String>,
)

data class BackupExtractedResult(
    val snapshot: BackupSnapshot,
    val manifest: BackupArchiveManifest,
    val extractedFileCount: Int,
    val stagingDir: File,
)

data class BackupWriteSummary(
    val outputFile: File,
    val includedFileCount: Int,
    val missingFiles: List<String>,
    val metadataBytes: Long,
    val rawFilesBytes: Long,
)

sealed class BackupArchiveException(message: String, cause: Throwable? = null) :
    Exception(message, cause) {
    class InvalidBackup(message: String, cause: Throwable? = null) :
        BackupArchiveException(message, cause)

    class MissingManifest(message: String = "Backup archive is missing manifest.json") :
        BackupArchiveException(message)

    class MissingMetadata(message: String = "Backup archive is missing data/backup.json") :
        BackupArchiveException(message)

    class UnsupportedSchemaVersion(val version: Int) :
        BackupArchiveException("Unsupported backup schema version: $version")

    class UnsafePath(val path: String) :
        BackupArchiveException("Unsafe archive path: $path")

    class DuplicateEntry(val path: String) :
        BackupArchiveException("Duplicate archive entry: $path")

    class LimitExceeded(val reason: String) :
        BackupArchiveException("Backup archive limit exceeded: $reason")

    class InvalidAttachmentReference(val name: String) :
        BackupArchiveException("Invalid attachment reference: $name")
}
