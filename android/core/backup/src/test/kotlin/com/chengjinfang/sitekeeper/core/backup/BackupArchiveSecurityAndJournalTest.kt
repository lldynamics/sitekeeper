package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupArchiveManifest
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.apache.commons.compress.archivers.zip.UnixStat
import org.apache.commons.compress.archivers.zip.ZipArchiveEntry
import org.apache.commons.compress.archivers.zip.ZipArchiveOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackupArchiveSecurityAndJournalTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun rejectsZipSlipAndUnsafePaths() {
        val unsafePaths = listOf(
            "../evil.txt",
            "files/../../evil.txt",
            "/abs/path.txt",
            "C:drive.txt",
            "files\\photos\\a.jpg",
        )
        for (badPath in unsafePaths) {
            val zip = File(tempFolder.root, "bad-${badPath.hashCode()}.zip")
            ZipOutputStream(FileOutputStream(zip)).use { zos ->
                zos.putNextEntry(ZipEntry(badPath))
                zos.write("x".toByteArray())
                zos.closeEntry()
            }
            assertThrowsBackupException<BackupArchiveException.UnsafePath> {
                BackupZipReader.preview(zip)
            }
        }
    }

    @Test
    fun rejectsDuplicateEntries() {
        val zip = File(tempFolder.root, "dup.zip")
        ZipArchiveOutputStream(zip).use { zos ->
            val manifest = BackupJsonCodec.encodeManifest(BackupArchiveManifest()).toByteArray()
            zos.putArchiveEntry(ZipArchiveEntry("manifest.json"))
            zos.write(manifest)
            zos.closeArchiveEntry()
            zos.putArchiveEntry(ZipArchiveEntry("manifest.json"))
            zos.write(manifest)
            zos.closeArchiveEntry()
        }
        assertThrowsBackupException<BackupArchiveException.DuplicateEntry> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun rejectsUnixSymlinkEntries() {
        val zip = File(tempFolder.root, "symlink.zip")
        ZipArchiveOutputStream(zip).use { zos ->
            val entry = ZipArchiveEntry("files/photos/link.jpg")
            entry.unixMode = UnixStat.LINK_FLAG or 0b111111111
            zos.putArchiveEntry(entry)
            zos.write("/etc/passwd".toByteArray())
            zos.closeArchiveEntry()
        }
        assertThrowsBackupException<BackupArchiveException.UnsafePath> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun rejectsMissingManifest() {
        val zip = File(tempFolder.root, "no-manifest.zip")
        ZipOutputStream(FileOutputStream(zip)).use { zos ->
            zos.putNextEntry(ZipEntry("data/backup.json"))
            zos.write(BackupJsonCodec.encodeSnapshot(BackupSnapshot()).toByteArray())
            zos.closeEntry()
        }
        assertThrowsBackupException<BackupArchiveException.MissingManifest> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun rejectsMissingMetadata() {
        val zip = File(tempFolder.root, "no-metadata.zip")
        ZipOutputStream(FileOutputStream(zip)).use { zos ->
            zos.putNextEntry(ZipEntry("manifest.json"))
            zos.write(BackupJsonCodec.encodeManifest(BackupArchiveManifest()).toByteArray())
            zos.closeEntry()
        }
        assertThrowsBackupException<BackupArchiveException.MissingMetadata> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun rejectsWrongManifestMetadataPath() {
        val zip = File(tempFolder.root, "wrong-metapath.zip")
        ZipOutputStream(FileOutputStream(zip)).use { zos ->
            val badManifest = BackupArchiveManifest(metadataPath = "data/other.json")
            zos.putNextEntry(ZipEntry("manifest.json"))
            zos.write(BackupJsonCodec.encodeManifest(badManifest).toByteArray())
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("data/backup.json"))
            zos.write(BackupJsonCodec.encodeSnapshot(BackupSnapshot()).toByteArray())
            zos.closeEntry()
        }
        assertThrowsBackupException<BackupArchiveException.InvalidBackup> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun rejectsUnsupportedSchemaVersion() {
        val zip = File(tempFolder.root, "unsupported-schema.zip")
        ZipOutputStream(FileOutputStream(zip)).use { zos ->
            val badManifest = BackupArchiveManifest(schemaVersion = 99)
            zos.putNextEntry(ZipEntry("manifest.json"))
            zos.write(BackupJsonCodec.encodeManifest(badManifest).toByteArray())
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("data/backup.json"))
            zos.write("""{"schemaVersion":99}""".toByteArray())
            zos.closeEntry()
        }
        assertThrowsBackupException<BackupArchiveException.UnsupportedSchemaVersion> {
            BackupZipReader.preview(zip)
        }
    }

    @Test
    fun enforcesArchiveLimitsDuringExtract() {
        val zip = File(tempFolder.root, "too-large.zip")
        val manifest = BackupJsonCodec.encodeManifest(BackupArchiveManifest()).toByteArray()
        val metadata = BackupJsonCodec.encodeSnapshot(BackupSnapshot()).toByteArray()
        val payload = ByteArray(4096) { 0x42 }

        ZipOutputStream(FileOutputStream(zip)).use { zos ->
            zos.putNextEntry(ZipEntry("manifest.json"))
            zos.write(manifest)
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("data/backup.json"))
            zos.write(metadata)
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("files/photos/big.jpg"))
            zos.write(payload)
            zos.closeEntry()
        }

        val tightLimits = BackupArchiveLimits(
            maximumEntryBytes = 2048,
            maximumTotalBytes = 10_000,
            maximumEntryCount = 10,
        )
        val stage = tempFolder.newFolder("tight-stage")
        assertThrowsBackupException<BackupArchiveException.LimitExceeded> {
            BackupZipReader.extract(zip, stage, limits = tightLimits)
        }
    }

    @Test
    fun restoreJournalPersistsStateMachineAndEnforcesValidTransitions() {
        val journalFile = File(tempFolder.root, "restore/journal.json")
        assertNull(BackupRestoreJournal.load(journalFile))

        val journal = BackupRestoreJournal.begin(
            journalFile = journalFile,
            stagingDirName = "stage-123",
            overwriteExistingFiles = true,
        )
        assertEquals(BackupRestoreJournal.State.PREPARED, journal.state)

        journal.markApplyingFiles()
        val reloaded = BackupRestoreJournal.load(journalFile)!!
        assertEquals(BackupRestoreJournal.State.APPLYING_FILES, reloaded.state)
        assertEquals("stage-123", reloaded.record.stagingDirName)
        assertTrue(reloaded.record.overwriteExistingFiles)

        reloaded.markCommittingDb()
        reloaded.markCompleted()
        assertEquals(BackupRestoreJournal.State.COMPLETED, BackupRestoreJournal.load(journalFile)!!.state)

        try {
            reloaded.markFailed("cannot fail after completed")
            fail("Expected IllegalStateException for invalid terminal transition")
        } catch (_: IllegalStateException) {
            // expected
        }
    }

    private inline fun <reified T : BackupArchiveException> assertThrowsBackupException(block: () -> Unit) {
        try {
            block()
            fail("Expected ${T::class.java.simpleName} to be thrown")
        } catch (e: BackupArchiveException) {
            assertTrue(
                "Expected ${T::class.java.simpleName} but got ${e::class.java.simpleName}: ${e.message}",
                e is T,
            )
        }
    }
}
