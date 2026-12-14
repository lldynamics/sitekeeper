package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import java.text.Normalizer
import java.util.Locale

object BackupPathSecurity {
    private const val MAX_ARCHIVE_PATH_UTF8_BYTES = 65_535

    fun validateArchivePath(path: String) {
        if (path.isEmpty() ||
            path.toByteArray(Charsets.UTF_8).size > MAX_ARCHIVE_PATH_UTF8_BYTES ||
            path.indexOf('\u0000') >= 0
        ) {
            throw BackupArchiveException.UnsafePath(path)
        }
        if (path.startsWith("/") || path.contains('\\') || path.contains(':')) {
            throw BackupArchiveException.UnsafePath(path)
        }
        val trimmedTrailing = if (path.endsWith('/')) path.dropLast(1) else path
        if (trimmedTrailing.isEmpty()) {
            throw BackupArchiveException.UnsafePath(path)
        }
        val parts = trimmedTrailing.split('/')
        if (parts.any { it.isEmpty() || it == "." || it == ".." }) {
            throw BackupArchiveException.UnsafePath(path)
        }
    }

    fun isSafeLeaf(name: String): Boolean =
        name.isNotEmpty() &&
            name != "." &&
            name != ".." &&
            !name.contains('/') &&
            !name.contains('\\') &&
            name.indexOf('\u0000') < 0

    fun leafFileName(path: String, prefix: String): String? {
        if (!path.startsWith(prefix)) return null
        val leaf = path.substring(prefix.length)
        return leaf.takeIf { isSafeLeaf(it) }
    }

    fun comparisonKey(name: String): String =
        Normalizer.normalize(name.lowercase(Locale.US), Normalizer.Form.NFC)

    fun validateAttachmentReferences(snapshot: BackupSnapshot) {
        val photoRefs = snapshot.dailyLogs.flatMap { it.allPhotoFileNames } +
            snapshot.siteTodos.mapNotNull { it.rectificationBeforePhotoFileName } +
            snapshot.siteTodos.mapNotNull { it.rectificationAfterPhotoFileName }
        validateNames(photoRefs, allowsEmpty = true)
        validateNames(snapshot.projectDrawings.map { it.fileName }, allowsEmpty = true)
        validateNames(snapshot.projectDocuments.map { it.fileName }, allowsEmpty = true)

        val quickNoteRefs = snapshot.quickNotes.flatMap { note -> note.attachments.map { it.fileName } } +
            snapshot.constructionMethods.flatMap { method -> method.attachments.map { it.fileName } } +
            snapshot.constructionMethods.flatMap { method -> method.tutorialAttachments.map { it.fileName } }
        validateNames(quickNoteRefs, allowsEmpty = true)

        validateNames(snapshot.photoFiles.map { it.fileName }, allowsEmpty = false)
        validateNames(snapshot.drawingFiles.map { it.fileName }, allowsEmpty = false)
        validateNames(snapshot.documentFiles.map { it.fileName }, allowsEmpty = false)
        validateNames(snapshot.quickNoteAttachmentFiles.map { it.fileName }, allowsEmpty = false)
    }

    private fun validateNames(names: List<String>, allowsEmpty: Boolean) {
        for (name in names) {
            if (name.isEmpty() && allowsEmpty) continue
            if (!isSafeLeaf(name)) {
                throw BackupArchiveException.InvalidAttachmentReference(name)
            }
        }
    }
}
