package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupArchiveManifest
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import java.util.zip.Deflater
import org.apache.commons.compress.archivers.zip.Zip64Mode
import org.apache.commons.compress.archivers.zip.ZipArchiveEntry
import org.apache.commons.compress.archivers.zip.ZipArchiveOutputStream

object BackupZipWriter {
    private const val STREAM_BUFFER_BYTES = 64 * 1024

    private data class AttachmentGroupSource(
        val paths: List<String>,
        val prefix: String,
        val displayName: String,
        val directory: File,
    )

    fun write(
        snapshot: BackupSnapshot,
        outputFile: File,
        attachmentDirectories: AttachmentDirectories,
        appVersion: String = "0.1.0",
        appBuild: String = "1",
        appName: String = "工地掌柜",
        limits: BackupArchiveLimits = BackupArchiveLimits.BACKUP,
    ): BackupWriteSummary {
        BackupPathSecurity.validateAttachmentReferences(snapshot)

        val resolvedAppVersion = snapshot.appVersion.ifBlank { appVersion }
        val resolvedAppBuild = snapshot.appBuild.ifBlank { appBuild }
        val resolvedCreatedAt = snapshot.backupCreatedAt.ifBlank { BusinessDateText.nowUtcIso().rawText }

        val metadataSnapshot = snapshot
            .withoutEmbeddedFiles()
            .copy(
                schemaVersion = BackupSnapshot.CURRENT_SCHEMA_VERSION,
                appVersion = resolvedAppVersion,
                appBuild = resolvedAppBuild,
                backupCreatedAt = resolvedCreatedAt,
            )

        val metadataBytes = BackupJsonCodec.encodeSnapshot(metadataSnapshot).toByteArray(Charsets.UTF_8)
        val manifest = BackupArchiveManifest(
            schemaVersion = BackupSnapshot.CURRENT_SCHEMA_VERSION,
            appVersion = resolvedAppVersion,
            appBuild = resolvedAppBuild,
            appName = appName,
            exportedAt = resolvedCreatedAt,
            metadataPath = BackupArchiveConstants.METADATA_PATH,
        )
        val manifestBytes = BackupJsonCodec.encodeManifest(manifest).toByteArray(Charsets.UTF_8)
        BackupMetadataBudget.check(manifestBytes)
        BackupMetadataBudget.check(metadataBytes)

        val parentDir = outputFile.absoluteFile.parentFile
            ?: throw BackupArchiveException.InvalidBackup("Invalid output file path: ${outputFile.path}")
        if (!parentDir.exists() && !parentDir.mkdirs()) {
            throw BackupArchiveException.InvalidBackup("Unable to create output directory: ${parentDir.path}")
        }

        val tempFile = File(parentDir, ".${outputFile.name}.${UUID.randomUUID()}.tmp")
        var finished = false
        var includedFileCount = 0
        var rawFilesBytes = 0L
        var archiveEntryCount = 0
        var archiveTotalBytes = 0L
        val missingFiles = ArrayList<String>()

        fun reserveArchiveEntry(path: String, sizeBytes: Long) {
            archiveEntryCount++
            if (archiveEntryCount > limits.maximumEntryCount) {
                throw BackupArchiveException.LimitExceeded("Too many archive entries ($archiveEntryCount)")
            }
            val entryLimit = limits.entryLimitFor(path)
            if (sizeBytes > entryLimit) {
                throw BackupArchiveException.LimitExceeded("Entry $path exceeds limit ($sizeBytes > $entryLimit)")
            }
            archiveTotalBytes = try {
                Math.addExact(archiveTotalBytes, sizeBytes)
            } catch (_: ArithmeticException) {
                throw BackupArchiveException.LimitExceeded("Archive total size overflow")
            }
            if (archiveTotalBytes > limits.maximumTotalBytes) {
                throw BackupArchiveException.LimitExceeded("Archive total size exceeds ${limits.maximumTotalBytes}")
            }
        }

        try {
            ZipArchiveOutputStream(tempFile).use { zos ->
                zos.setUseZip64(Zip64Mode.AsNeeded)
                zos.setLevel(Deflater.DEFAULT_COMPRESSION)

                reserveArchiveEntry(BackupArchiveConstants.MANIFEST_PATH, manifestBytes.size.toLong())
                writeBytesEntry(zos, BackupArchiveConstants.MANIFEST_PATH, manifestBytes)
                reserveArchiveEntry(BackupArchiveConstants.METADATA_PATH, metadataBytes.size.toLong())
                writeBytesEntry(zos, BackupArchiveConstants.METADATA_PATH, metadataBytes)

                val groups = listOf(
                    AttachmentGroupSource(
                        paths = photoFileNames(metadataSnapshot),
                        prefix = BackupArchiveConstants.PHOTO_PREFIX,
                        displayName = "照片",
                        directory = attachmentDirectories.photosDir,
                    ),
                    AttachmentGroupSource(
                        paths = metadataSnapshot.projectDrawings.map { it.fileName },
                        prefix = BackupArchiveConstants.DRAWING_PREFIX,
                        displayName = "图纸",
                        directory = attachmentDirectories.drawingsDir,
                    ),
                    AttachmentGroupSource(
                        paths = metadataSnapshot.projectDocuments.map { it.fileName },
                        prefix = BackupArchiveConstants.DOCUMENT_PREFIX,
                        displayName = "项目资料",
                        directory = attachmentDirectories.documentsDir,
                    ),
                    AttachmentGroupSource(
                        paths = quickNoteAttachmentNames(metadataSnapshot),
                        prefix = BackupArchiveConstants.QUICK_NOTE_PREFIX,
                        displayName = "随手记/工艺附件",
                        directory = attachmentDirectories.quickNoteAttachmentsDir,
                    ),
                )

                for (group in groups) {
                    for (nameGroup in attachmentNameGroups(group.paths)) {
                        val selected = selectSourceFile(nameGroup, group.directory)
                        if (selected == null) {
                            missingFiles.add("${group.displayName} ${nameGroup.first()}")
                            continue
                        }
                        val (fileName, sourceFile) = selected
                        val entryPath = group.prefix + fileName
                        val fileLength = sourceFile.length()
                        reserveArchiveEntry(entryPath, fileLength)
                        writeFileEntry(zos, entryPath, sourceFile)
                        includedFileCount++
                        rawFilesBytes += fileLength
                    }
                }

                val readmeBytes = buildReadme(
                    appName = appName,
                    appVersion = resolvedAppVersion,
                    appBuild = resolvedAppBuild,
                    exportedAt = resolvedCreatedAt,
                    includedFileCount = includedFileCount,
                    missingFiles = missingFiles,
                    metadataBytes = metadataBytes.size.toLong(),
                    rawFilesBytes = rawFilesBytes,
                ).toByteArray(Charsets.UTF_8)
                reserveArchiveEntry(BackupArchiveConstants.README_PATH, readmeBytes.size.toLong())
                writeBytesEntry(zos, BackupArchiveConstants.README_PATH, readmeBytes)

                zos.finish()
            }

            BackupZipIndexBudget.check(tempFile, limits.maximumEntryCount)
            moveReplacing(tempFile, outputFile)
            finished = true
            return BackupWriteSummary(
                outputFile = outputFile,
                includedFileCount = includedFileCount,
                missingFiles = missingFiles,
                metadataBytes = metadataBytes.size.toLong(),
                rawFilesBytes = rawFilesBytes,
            )
        } finally {
            if (!finished) {
                tempFile.delete()
            }
        }
    }

    private fun selectSourceFile(nameGroup: List<String>, directory: File): Pair<String, File>? {
        var selected: Pair<String, File>? = null
        val canonicalDir = directory.canonicalFile.toPath()
        val directoryEntries = directory.takeIf { it.isDirectory }?.listFiles()?.toList().orEmpty()
        for (name in nameGroup) {
            if (!BackupPathSecurity.isSafeLeaf(name)) {
                throw BackupArchiveException.InvalidAttachmentReference(name)
            }
            val exactCandidate = File(directory, name)
            val resolvedCandidate = when {
                Files.isSymbolicLink(exactCandidate.toPath()) -> throw BackupArchiveException.UnsafePath(name)
                exactCandidate.exists() && exactCandidate.isFile -> exactCandidate
                else -> {
                    val targetKey = BackupPathSecurity.comparisonKey(name)
                    val matchingFiles = directoryEntries.filter { entry ->
                        !entry.name.startsWith(".") &&
                            !Files.isSymbolicLink(entry.toPath()) &&
                            entry.isFile &&
                            BackupPathSecurity.comparisonKey(entry.name) == targetKey
                    }
                    when (matchingFiles.size) {
                        0 -> continue
                        1 -> matchingFiles.first()
                        else -> throw BackupArchiveException.InvalidAttachmentReference(name)
                    }
                }
            }
            if (!resolvedCandidate.canonicalFile.toPath().startsWith(canonicalDir)) {
                throw BackupArchiveException.UnsafePath(name)
            }

            val existing = selected
            if (existing != null) {
                if (!Files.isSameFile(existing.second.toPath(), resolvedCandidate.toPath())) {
                    throw BackupArchiveException.InvalidAttachmentReference(name)
                }
            } else {
                selected = name to resolvedCandidate
            }
        }
        return selected
    }

    private fun writeBytesEntry(zos: ZipArchiveOutputStream, path: String, bytes: ByteArray) {
        BackupPathSecurity.validateArchivePath(path)
        val entry = ZipArchiveEntry(path).apply {
            size = bytes.size.toLong()
        }
        zos.putArchiveEntry(entry)
        zos.write(bytes)
        zos.closeArchiveEntry()
    }

    private fun writeFileEntry(zos: ZipArchiveOutputStream, path: String, file: File) {
        BackupPathSecurity.validateArchivePath(path)
        val entry = ZipArchiveEntry(path).apply {
            size = file.length()
        }
        zos.putArchiveEntry(entry)
        val buffer = ByteArray(STREAM_BUFFER_BYTES)
        file.inputStream().use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) zos.write(buffer, 0, read)
            }
        }
        zos.closeArchiveEntry()
    }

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

    private fun photoFileNames(snapshot: BackupSnapshot): List<String> =
        snapshot.dailyLogs.flatMap { it.allPhotoFileNames } +
            snapshot.siteTodos.mapNotNull { it.rectificationBeforePhotoFileName } +
            snapshot.siteTodos.mapNotNull { it.rectificationAfterPhotoFileName }

    private fun quickNoteAttachmentNames(snapshot: BackupSnapshot): List<String> =
        snapshot.quickNotes.flatMap { note -> note.attachments.map { it.fileName } } +
            snapshot.constructionMethods.flatMap { method -> method.attachments.map { it.fileName } } +
            snapshot.constructionMethods.flatMap { method -> method.tutorialAttachments.map { it.fileName } }

    private fun attachmentNameGroups(paths: List<String>): List<List<String>> {
        val groups = ArrayList<MutableList<String>>()
        val indices = HashMap<String, Int>()
        for (name in paths) {
            if (name.isEmpty()) continue
            val key = BackupPathSecurity.comparisonKey(name)
            val existingIndex = indices[key]
            if (existingIndex != null) {
                val group = groups[existingIndex]
                if (!group.contains(name)) {
                    group.add(name)
                }
            } else {
                indices[key] = groups.size
                groups.add(mutableListOf(name))
            }
        }
        return groups
    }

    private fun buildReadme(
        appName: String,
        appVersion: String,
        appBuild: String,
        exportedAt: String,
        includedFileCount: Int,
        missingFiles: List<String>,
        metadataBytes: Long,
        rawFilesBytes: Long,
    ): String {
        val missingSection = if (missingFiles.isEmpty()) {
            "未发现缺失原文件。"
        } else {
            "缺失原文件:\n" + missingFiles.joinToString("\n")
        }
        return listOf(
            "$appName 备份包",
            "生成时间: $exportedAt",
            "备份格式: schema ${BackupSnapshot.CURRENT_SCHEMA_VERSION}",
            "应用版本: $appVersion ($appBuild)",
            "清单文件: ${BackupArchiveConstants.MANIFEST_PATH}",
            "数据索引: ${BackupArchiveConstants.METADATA_PATH}",
            "原文件数量: $includedFileCount",
            "数据索引大小: $metadataBytes B",
            "原文件大小: $rawFilesBytes B",
            "缺失文件: ${missingFiles.size}",
            "",
            "目录:",
            "${BackupArchiveConstants.PHOTO_PREFIX} 现场照片和整改照片",
            "${BackupArchiveConstants.DRAWING_PREFIX} DWG/DXF/PDF 图纸",
            "${BackupArchiveConstants.DOCUMENT_PREFIX} 票据和项目资料",
            "${BackupArchiveConstants.QUICK_NOTE_PREFIX} 随手记媒体与工艺教程附件",
            "",
            missingSection,
        ).joinToString("\n") + "\n"
    }
}
