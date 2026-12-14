package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupArchiveManifest
import com.chengjinfang.sitekeeper.core.model.BackupCodecException
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.CancellationException
import java.util.zip.CRC32
import java.util.zip.CheckedInputStream
import java.util.zip.ZipException
import org.apache.commons.compress.archivers.zip.ZipArchiveEntry
import org.apache.commons.compress.archivers.zip.ZipFile

object BackupZipReader {
    private const val STREAM_BUFFER_BYTES = 64 * 1024

    private enum class AttachmentFamily(val prefix: String, val stageDirName: String) {
        PHOTOS(BackupArchiveConstants.PHOTO_PREFIX, "photos"),
        DRAWINGS(BackupArchiveConstants.DRAWING_PREFIX, "drawings"),
        DOCUMENTS(BackupArchiveConstants.DOCUMENT_PREFIX, "project-documents"),
        QUICK_NOTE_ATTACHMENTS(BackupArchiveConstants.QUICK_NOTE_PREFIX, "quick-note-attachments"),
    }

    private data class ValidatedScan(
        val entries: List<ZipArchiveEntry>,
        val totalHeaderBytes: Long,
    )

    private data class DecodedEnvelope(
        val manifest: BackupArchiveManifest,
        val snapshot: BackupSnapshot,
    )

    fun preview(
        zipFile: File,
        limits: BackupArchiveLimits = BackupArchiveLimits.BACKUP,
    ): BackupPreviewResult {
        ensureReadableZipFile(zipFile)

        var manifestBytes: ByteArray? = null
        var metadataBytes: ByteArray? = null
        val photoNames = ArrayList<String>()
        val drawingNames = ArrayList<String>()
        val documentNames = ArrayList<String>()
        val quickNoteNames = ArrayList<String>()

        openZipFile(zipFile, limits).use { zip ->
            val scan = validateIndex(zip, limits)
            var streamedTotal = 0L

            for (entry in scan.entries) {
                if (entry.isDirectory) continue
                val path = entry.name
                when (path) {
                    BackupArchiveConstants.MANIFEST_PATH -> {
                        val (bytes, newTotal) = readEntryBytes(zip, entry, limits, streamedTotal)
                        streamedTotal = newTotal
                        manifestBytes = bytes
                    }
                    BackupArchiveConstants.METADATA_PATH -> {
                        val (bytes, newTotal) = readEntryBytes(zip, entry, limits, streamedTotal)
                        streamedTotal = newTotal
                        metadataBytes = bytes
                    }
                    else -> {
                        matchAttachmentLeaf(path)?.let { (family, leafName) ->
                            when (family) {
                                AttachmentFamily.PHOTOS -> photoNames.add(leafName)
                                AttachmentFamily.DRAWINGS -> drawingNames.add(leafName)
                                AttachmentFamily.DOCUMENTS -> documentNames.add(leafName)
                                AttachmentFamily.QUICK_NOTE_ATTACHMENTS -> quickNoteNames.add(leafName)
                            }
                        }
                    }
                }
            }
        }

        val envelope = decodeAndValidateEnvelope(manifestBytes, metadataBytes)
        return BackupPreviewResult(
            snapshot = envelope.snapshot.withoutEmbeddedFiles(),
            manifest = envelope.manifest,
            photoFileNames = photoNames,
            drawingFileNames = drawingNames,
            documentFileNames = documentNames,
            quickNoteAttachmentFileNames = quickNoteNames,
        )
    }

    fun extract(
        zipFile: File,
        stagingDir: File,
        limits: BackupArchiveLimits = BackupArchiveLimits.BACKUP,
        checkCancellation: () -> Unit = {},
    ): BackupExtractedResult {
        checkCancellation()
        ensureReadableZipFile(zipFile)
        prepareStagingDirectories(stagingDir)

        var manifestBytes: ByteArray? = null
        var metadataBytes: ByteArray? = null
        var extractedFileCount = 0
        val stagedAliases = AttachmentFamily.entries.associateWith { HashMap<String, File>() }

        try {
            openZipFile(zipFile, limits).use { zip ->
                val stagingBudget = BackupArchiveLimits.restoreDiskBudget(stagingDir)
                val scan = validateIndex(zip, limits.copy(maximumTotalBytes = minOf(limits.maximumTotalBytes, stagingBudget)))
                var streamedTotal = 0L

                for (entry in scan.entries) {
                    checkCancellation()
                    if (entry.isDirectory) continue
                    val path = entry.name
                    when (path) {
                        BackupArchiveConstants.MANIFEST_PATH -> {
                            val (bytes, newTotal) = readEntryBytes(zip, entry, limits, streamedTotal, checkCancellation)
                            streamedTotal = newTotal
                            manifestBytes = bytes
                        }
                        BackupArchiveConstants.METADATA_PATH -> {
                            val (bytes, newTotal) = readEntryBytes(zip, entry, limits, streamedTotal, checkCancellation)
                            streamedTotal = newTotal
                            metadataBytes = bytes
                        }
                        else -> {
                            val match = matchAttachmentLeaf(path)
                            if (match != null) {
                                val (family, leafName) = match
                                val familyDir = File(stagingDir, family.stageDirName)
                                if (entry.size < 0 || entry.size > BackupArchiveLimits.restoreDiskBudget(familyDir)) {
                                    throw BackupArchiveException.LimitExceeded("Insufficient storage for backup extraction")
                                }
                                val aliasMap = stagedAliases.getValue(family)
                                val aliasKey = BackupPathSecurity.comparisonKey(leafName)
                                val existingFile = aliasMap[aliasKey]
                                if (existingFile != null) {
                                    val tempAliasFile = createTempTargetFile(familyDir)
                                    try {
                                        streamedTotal = writeEntryToFile(zip, entry, tempAliasFile, limits, streamedTotal, checkCancellation)
                                        if (existingFile.length() != tempAliasFile.length() ||
                                            !sha256(existingFile).contentEquals(sha256(tempAliasFile))
                                        ) {
                                            throw BackupArchiveException.DuplicateEntry(path)
                                        }
                                    } finally {
                                        tempAliasFile.delete()
                                    }
                                } else {
                                    val targetFile = resolveContainedFile(familyDir, leafName)
                                    val tempTargetFile = createTempTargetFile(familyDir)
                                    try {
                                        streamedTotal = writeEntryToFile(zip, entry, tempTargetFile, limits, streamedTotal, checkCancellation)
                                        moveReplacing(tempTargetFile, targetFile)
                                    } finally {
                                        tempTargetFile.delete()
                                    }
                                    aliasMap[aliasKey] = targetFile
                                    extractedFileCount++
                                }
                            } else {
                                // Still stream unknown file entries to validate decompression & limits
                                streamedTotal = drainAndVerifyEntry(zip, entry, limits, streamedTotal, checkCancellation)
                            }
                        }
                    }
                }
            }

            checkCancellation()
            val envelope = decodeAndValidateEnvelope(manifestBytes, metadataBytes)
            return BackupExtractedResult(
                snapshot = envelope.snapshot.withoutEmbeddedFiles(),
                manifest = envelope.manifest,
                extractedFileCount = extractedFileCount,
                stagingDir = stagingDir,
            )
        } catch (e: CancellationException) {
            cleanupStagingFamilies(stagingDir)
            throw e
        } catch (e: BackupArchiveException) {
            cleanupStagingFamilies(stagingDir)
            throw e
        } catch (e: Throwable) {
            cleanupStagingFamilies(stagingDir)
            throw BackupArchiveException.InvalidBackup("Failed to extract backup archive", e)
        }
    }

    private fun ensureReadableZipFile(zipFile: File) {
        if (!zipFile.exists() || !zipFile.isFile) {
            throw BackupArchiveException.InvalidBackup("Backup file does not exist: ${zipFile.name}")
        }
        if (zipFile.extension.equals("json", ignoreCase = true)) {
            throw BackupArchiveException.InvalidBackup("Plain JSON backup files are not valid ZIP archives")
        }
        if (Files.isSymbolicLink(zipFile.toPath())) {
            throw BackupArchiveException.UnsafePath(zipFile.name)
        }
    }

    private fun openZipFile(zipFile: File, limits: BackupArchiveLimits): ZipFile = try {
        BackupZipIndexBudget.check(zipFile, limits.maximumEntryCount)
        ZipFile.builder().setFile(zipFile).setIgnoreLocalFileHeader(true).get()
    } catch (e: BackupArchiveException) {
        throw e
    } catch (e: ZipException) {
        throw BackupArchiveException.InvalidBackup("Invalid ZIP archive structure", e)
    } catch (e: IOException) {
        throw BackupArchiveException.InvalidBackup("Unable to read ZIP archive", e)
    }

    private fun validateIndex(zip: ZipFile, limits: BackupArchiveLimits): ValidatedScan {
        val seenPaths = HashSet<String>()
        val entries = ArrayList<ZipArchiveEntry>()
        var totalHeaderBytes = 0L
        var hasFileEntry = false

        val enumEntries = zip.entries
        while (enumEntries.hasMoreElements()) {
            val entry = enumEntries.nextElement()
            val path = entry.name
            val rawName = entry.rawName
            // Commons Compress rewrites '\' -> '/' on PLATFORM_FAT entries without '/'; inspect rawName too.
            if (rawName != null && (rawName.contains(92.toByte()) || rawName.contains(0.toByte()))) {
                throw BackupArchiveException.UnsafePath(rawName.toString(Charsets.UTF_8))
            }
            BackupPathSecurity.validateArchivePath(path)
            if (!seenPaths.add(path)) {
                throw BackupArchiveException.DuplicateEntry(path)
            }
            if (entry.isUnixSymlink) {
                throw BackupArchiveException.UnsafePath(path)
            }
            if (entry.generalPurposeBit.usesEncryption() || !zip.canReadEntryData(entry)) {
                throw BackupArchiveException.InvalidBackup("Unsupported or encrypted ZIP entry: $path")
            }

            entries.add(entry)
            if (entries.size > limits.maximumEntryCount) {
                throw BackupArchiveException.LimitExceeded("Too many archive entries (${entries.size})")
            }

            if (!entry.isDirectory) {
                hasFileEntry = true
                val entryLimit = limits.entryLimitFor(path)
                val declaredSize = entry.size
                if (declaredSize > entryLimit) {
                    throw BackupArchiveException.LimitExceeded("Entry $path exceeds limit ($declaredSize > $entryLimit)")
                }
                if (entry.compressedSize > limits.maximumEntryBytes) {
                    throw BackupArchiveException.LimitExceeded("Compressed entry $path exceeds limit")
                }
                if (declaredSize > 0) {
                    val nextTotal = try {
                        Math.addExact(totalHeaderBytes, declaredSize)
                    } catch (_: ArithmeticException) {
                        throw BackupArchiveException.LimitExceeded("Archive total size overflow")
                    }
                    if (nextTotal > limits.maximumTotalBytes) {
                        throw BackupArchiveException.LimitExceeded("Archive total size exceeds ${limits.maximumTotalBytes}")
                    }
                    totalHeaderBytes = nextTotal
                }
            }
        }

        if (!hasFileEntry) {
            throw BackupArchiveException.InvalidBackup("Backup archive contains no file entries")
        }
        return ValidatedScan(entries = entries, totalHeaderBytes = totalHeaderBytes)
    }

    private fun readEntryBytes(
        zip: ZipFile,
        entry: ZipArchiveEntry,
        limits: BackupArchiveLimits,
        currentTotalBytes: Long,
        checkCancellation: () -> Unit = {},
    ): Pair<ByteArray, Long> {
        if (entry.size < 0 || entry.size > minOf(limits.entryLimitFor(entry.name), Int.MAX_VALUE.toLong())) {
            throw BackupArchiveException.LimitExceeded("Backup metadata entry exceeds its byte budget")
        }
        val bytes = ByteArray(entry.size.toInt())
        var offset = 0
        val updatedTotal = streamEntryVerified(zip, entry, limits, currentTotalBytes, checkCancellation) { buffer, length ->
            buffer.copyInto(bytes, destinationOffset = offset, endIndex = length)
            offset += length
        }
        return bytes to updatedTotal
    }

    private fun writeEntryToFile(
        zip: ZipFile,
        entry: ZipArchiveEntry,
        destination: File,
        limits: BackupArchiveLimits,
        currentTotalBytes: Long,
        checkCancellation: () -> Unit = {},
    ): Long {
        destination.outputStream().use { output ->
            return streamEntryVerified(zip, entry, limits, currentTotalBytes, checkCancellation) { buffer, length ->
                output.write(buffer, 0, length)
            }
        }
    }

    private fun drainAndVerifyEntry(
        zip: ZipFile,
        entry: ZipArchiveEntry,
        limits: BackupArchiveLimits,
        currentTotalBytes: Long,
        checkCancellation: () -> Unit = {},
    ): Long = streamEntryVerified(zip, entry, limits, currentTotalBytes, checkCancellation) { _, _ -> }

    private inline fun streamEntryVerified(
        zip: ZipFile,
        entry: ZipArchiveEntry,
        limits: BackupArchiveLimits,
        currentTotalBytes: Long,
        checkCancellation: () -> Unit = {},
        onChunk: (ByteArray, Int) -> Unit,
    ): Long {
        val path = entry.name
        val entryLimit = limits.entryLimitFor(path)
        var entryBytes = 0L
        var runningTotal = currentTotalBytes
        val crc = CRC32()
        val hasCrc = entry.crc >= 0L
        val buffer = ByteArray(STREAM_BUFFER_BYTES)

        val rawStream: InputStream = try {
            zip.getInputStream(entry)
        } catch (e: IOException) {
            throw BackupArchiveException.InvalidBackup("Unable to open ZIP entry: $path", e)
        }

        val input: InputStream = if (hasCrc) CheckedInputStream(rawStream, crc) else rawStream
        input.use { stream ->
            while (true) {
                checkCancellation()
                val read = try {
                    stream.read(buffer)
                } catch (e: IOException) {
                    throw BackupArchiveException.InvalidBackup("Corrupted ZIP entry stream: $path", e)
                }
                if (read < 0) break
                if (read == 0) continue

                entryBytes += read
                if (entry.size >= 0L && entryBytes > entry.size) {
                    throw BackupArchiveException.InvalidBackup("Entry $path exceeded its declared size")
                }
                if (entryBytes > entryLimit) {
                    throw BackupArchiveException.LimitExceeded("Entry $path exceeds limit ($entryLimit bytes)")
                }
                runningTotal = try {
                    Math.addExact(runningTotal, read.toLong())
                } catch (_: ArithmeticException) {
                    throw BackupArchiveException.LimitExceeded("Archive total size overflow")
                }
                if (runningTotal > limits.maximumTotalBytes) {
                    throw BackupArchiveException.LimitExceeded("Archive total size exceeds ${limits.maximumTotalBytes}")
                }
                onChunk(buffer, read)
            }
        }

        if (entry.size >= 0L && entryBytes != entry.size) {
            throw BackupArchiveException.InvalidBackup(
                "Entry $path actual size ($entryBytes) does not match header size (${entry.size})",
            )
        }
        if (hasCrc && crc.value != entry.crc) {
            throw BackupArchiveException.InvalidBackup("CRC mismatch for archive entry: $path")
        }
        return runningTotal
    }

    private fun decodeAndValidateEnvelope(
        manifestBytes: ByteArray?,
        metadataBytes: ByteArray?,
    ): DecodedEnvelope {
        if (manifestBytes == null) {
            throw BackupArchiveException.MissingManifest()
        }
        if (metadataBytes == null) {
            throw BackupArchiveException.MissingMetadata()
        }

        BackupMetadataBudget.check(manifestBytes)
        BackupMetadataBudget.check(metadataBytes)
        val manifest = try {
            BackupJsonCodec.decodeManifest(manifestBytes.toString(Charsets.UTF_8))
        } catch (e: BackupCodecException.UnsupportedSchemaVersion) {
            throw BackupArchiveException.UnsupportedSchemaVersion(e.version)
        } catch (e: BackupCodecException) {
            throw BackupArchiveException.InvalidBackup(e.message ?: "Invalid manifest.json", e)
        }

        val snapshot = try {
            metadataBytes.inputStream().use(BackupJsonCodec::decodeSnapshot)
        } catch (e: BackupCodecException.UnsupportedSchemaVersion) {
            throw BackupArchiveException.UnsupportedSchemaVersion(e.version)
        } catch (e: BackupCodecException) {
            throw BackupArchiveException.InvalidBackup(e.message ?: "Invalid data/backup.json", e)
        }

        BackupPathSecurity.validateAttachmentReferences(snapshot)
        return DecodedEnvelope(manifest = manifest, snapshot = snapshot)
    }

    private fun matchAttachmentLeaf(path: String): Pair<AttachmentFamily, String>? {
        for (family in AttachmentFamily.entries) {
            val leaf = BackupPathSecurity.leafFileName(path, family.prefix)
            if (leaf != null) return family to leaf
        }
        return null
    }

    private fun prepareStagingDirectories(stagingDir: File) {
        if (stagingDir.exists() && Files.isSymbolicLink(stagingDir.toPath())) {
            throw BackupArchiveException.UnsafePath(stagingDir.name)
        }
        if (!stagingDir.exists() && !stagingDir.mkdirs()) {
            throw BackupArchiveException.InvalidBackup("Unable to create staging directory")
        }
        for (family in AttachmentFamily.entries) {
            val dir = File(stagingDir, family.stageDirName)
            if (dir.exists() && Files.isSymbolicLink(dir.toPath())) {
                throw BackupArchiveException.UnsafePath(dir.name)
            }
            if (!dir.exists() && !dir.mkdirs()) {
                throw BackupArchiveException.InvalidBackup("Unable to create staging family directory: ${family.stageDirName}")
            }
        }
    }

    private fun cleanupStagingFamilies(stagingDir: File) {
        for (family in AttachmentFamily.entries) {
            File(stagingDir, family.stageDirName).deleteRecursively()
        }
    }

    private fun resolveContainedFile(familyDir: File, leafName: String): File {
        if (!BackupPathSecurity.isSafeLeaf(leafName)) {
            throw BackupArchiveException.UnsafePath(leafName)
        }
        val target = File(familyDir, leafName)
        val familyCanonical = familyDir.canonicalFile.toPath()
        val targetCanonical = target.canonicalFile.toPath()
        if (!targetCanonical.startsWith(familyCanonical)) {
            throw BackupArchiveException.UnsafePath(leafName)
        }
        return target
    }

    private fun createTempTargetFile(familyDir: File): File =
        File(familyDir, ".zip-extract-${UUID.randomUUID()}.tmp")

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

    private fun sha256(file: File): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(STREAM_BUFFER_BYTES)
        file.inputStream().use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) digest.update(buffer, 0, read)
            }
        }
        return digest.digest()
    }
}
