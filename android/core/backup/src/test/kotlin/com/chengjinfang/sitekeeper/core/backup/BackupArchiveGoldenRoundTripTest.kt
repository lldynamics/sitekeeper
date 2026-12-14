package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.ConstructionMethodPublishStatus
import com.chengjinfang.sitekeeper.core.model.LaborWorkloadUnit
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialCategory
import com.chengjinfang.sitekeeper.core.model.QuickNote
import java.io.File
import org.apache.commons.compress.archivers.zip.Zip64Mode
import org.apache.commons.compress.archivers.zip.ZipArchiveEntry
import org.apache.commons.compress.archivers.zip.ZipArchiveOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackupArchiveGoldenRoundTripTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun largeOrdinaryMetadataRoundTripsWithUnicodeNotes() {
        val emptySnapshot = BackupZipReader.preview(fixtureFile("v3-minimal-empty.zip")).snapshot
        val noteBody = "实测记录 12 毫米。\n".repeat(120)
        val notes = List(1_500) { QuickNote(title = "现场记录 ${it + 1}", content = noteBody) }
        val output = File(tempFolder.root, "ordinary-notes.zip")
        val attachments = tempFolder.newFolder("empty-attachments")
        val written = BackupZipWriter.write(
            snapshot = emptySnapshot.copy(quickNotes = notes),
            outputFile = output,
            attachmentDirectories = AttachmentDirectories(attachments, attachments, attachments, attachments),
        )
        assertTrue(written.metadataBytes > 4 * 1024 * 1024)
        assertEquals(notes, BackupZipReader.preview(output).snapshot.quickNotes)
    }

    @Test
    fun metadataBudgetCountsContainersButIgnoresPunctuationInStrings() {
        val sample = """{"note":"[1,2]","records":[{},{}]}""".toByteArray()
        BackupMetadataBudget.check(sample, maximumUnits = 8, maximumDepth = 3)
        assertThrows(BackupArchiveException.LimitExceeded::class.java) {
            BackupMetadataBudget.check(sample, maximumUnits = 7)
        }
        assertThrows(BackupArchiveException.LimitExceeded::class.java) {
            BackupMetadataBudget.check(sample, maximumDepth = 2)
        }
    }

    @Test
    fun zip64IndexAcceptsAnOrdinaryFileWithinTheEntryBudget() {
        val zipFile = tempFolder.newFile("zip64.zip")
        ZipArchiveOutputStream(zipFile).use { zip ->
            zip.setUseZip64(Zip64Mode.Always)
            zip.putArchiveEntry(ZipArchiveEntry("example.txt"))
            zip.write("example".toByteArray())
            zip.closeArchiveEntry()
        }

        BackupZipIndexBudget.check(zipFile, maxEntries = 1)
        assertThrows(BackupArchiveException.LimitExceeded::class.java) {
            BackupZipIndexBudget.check(zipFile, maxEntries = 0)
        }
    }

    @Test
    fun v3MinimalEmptyPreviewAndExtractSucceed() {
        val zipFile = fixtureFile("v3-minimal-empty.zip")
        val preview = BackupZipReader.preview(zipFile)
        assertEquals(3, preview.manifest.schemaVersion)
        assertEquals("data/backup.json", preview.manifest.metadataPath)
        assertEquals(3, preview.snapshot.schemaVersion)
        assertTrue(preview.snapshot.projects.isEmpty())
        assertTrue(preview.photoFileNames.isEmpty())

        val staging = tempFolder.newFolder("staging-minimal")
        val extracted = BackupZipReader.extract(zipFile, staging)
        assertEquals(0, extracted.extractedFileCount)
        assertEquals(preview.snapshot, extracted.snapshot)
    }

    @Test
    fun v3FullGoldenRoundTripPreservesEveryFieldAndAttachmentBytes() {
        val goldenZip = fixtureFile("v3-full-golden.zip")
        val preview = BackupZipReader.preview(goldenZip)
        assertEquals(listOf("photo-001.jpg"), preview.photoFileNames)
        assertEquals(listOf("plan-001.pdf"), preview.drawingFileNames)
        assertEquals(listOf("doc-001.pdf"), preview.documentFileNames)
        assertEquals(listOf("note-001.txt"), preview.quickNoteAttachmentFileNames)

        val stage1 = tempFolder.newFolder("stage-1")
        val firstExtract = BackupZipReader.extract(goldenZip, stage1)
        assertEquals(4, firstExtract.extractedFileCount)
        assertEquals(2, firstExtract.snapshot.projects.size)
        assertEquals(2, firstExtract.snapshot.materialItems.size)
        assertEquals(2, firstExtract.snapshot.quoteItems.size)
        assertEquals(3, firstExtract.snapshot.laborRecords.size)
        assertEquals(1, firstExtract.snapshot.dailyLogs.size)
        assertEquals(2, firstExtract.snapshot.historyRecords.size)
        assertEquals(1, firstExtract.snapshot.progressTasks.size)
        assertEquals(2, firstExtract.snapshot.siteTodos.size)
        assertEquals(1, firstExtract.snapshot.projectDrawings.size)
        assertEquals(2, firstExtract.snapshot.projectContacts.size)
        assertEquals(2, firstExtract.snapshot.projectFinancialRecords.size)
        assertEquals(1, firstExtract.snapshot.projectDocuments.size)
        assertEquals(1, firstExtract.snapshot.quickNotes.size)
        assertEquals(2, firstExtract.snapshot.projectWarehouseMovements.size)
        assertEquals(2, firstExtract.snapshot.templates.size)
        assertEquals(1, firstExtract.snapshot.materialPriceEntries.size)
        assertEquals(1, firstExtract.snapshot.materialSheetDrafts.size)
        assertEquals(1, firstExtract.snapshot.supplierProfiles.size)
        assertEquals(1, firstExtract.snapshot.constructionMethods.size)

        val reExportZip = File(tempFolder.root, "android-reexport.zip")
        val attachmentDirs = AttachmentDirectories(
            photosDir = File(stage1, "photos"),
            drawingsDir = File(stage1, "drawings"),
            documentsDir = File(stage1, "project-documents"),
            quickNoteAttachmentsDir = File(stage1, "quick-note-attachments"),
        )
        val writeSummary = BackupZipWriter.write(
            snapshot = firstExtract.snapshot,
            outputFile = reExportZip,
            attachmentDirectories = attachmentDirs,
        )
        assertEquals(4, writeSummary.includedFileCount)
        assertTrue(writeSummary.missingFiles.isEmpty())

        val stage2 = tempFolder.newFolder("stage-2")
        val secondExtract = BackupZipReader.extract(reExportZip, stage2)
        assertEquals(4, secondExtract.extractedFileCount)

        val expected = firstExtract.snapshot
        val actual = secondExtract.snapshot
        assertEquals(expected.schemaVersion, actual.schemaVersion)
        assertEquals(expected.appVersion, actual.appVersion)
        assertEquals(expected.appBuild, actual.appBuild)
        assertEquals(expected.backupCreatedAt, actual.backupCreatedAt)
        assertEquals(expected.legacyDateProvenance, actual.legacyDateProvenance)
        assertEquals(expected.materialItems, actual.materialItems)
        assertEquals(expected.quoteItems, actual.quoteItems)
        assertEquals(expected.laborRecords, actual.laborRecords)
        assertEquals(expected.projects, actual.projects)
        assertEquals(expected.dailyLogs, actual.dailyLogs)
        assertEquals(expected.historyRecords, actual.historyRecords)
        assertEquals(expected.progressTasks, actual.progressTasks)
        assertEquals(expected.siteTodos, actual.siteTodos)
        assertEquals(expected.projectDrawings, actual.projectDrawings)
        assertEquals(expected.projectContacts, actual.projectContacts)
        assertEquals(expected.projectFinancialRecords, actual.projectFinancialRecords)
        assertEquals(expected.projectDocuments, actual.projectDocuments)
        assertEquals(expected.quickNotes, actual.quickNotes)
        assertEquals(expected.projectWarehouseMovements, actual.projectWarehouseMovements)
        assertEquals(expected.templates, actual.templates)
        assertEquals(expected.materialPriceEntries, actual.materialPriceEntries)
        assertEquals(expected.materialSheetDrafts, actual.materialSheetDrafts)
        assertEquals(expected.supplierProfiles, actual.supplierProfiles)
        assertEquals(expected.constructionMethods, actual.constructionMethods)
        assertEquals(expected.favoriteMaterialKeys, actual.favoriteMaterialKeys)
        assertEquals(expected.recentMaterialKeys, actual.recentMaterialKeys)
        assertEquals(expected.userMaterials, actual.userMaterials)
        assertEquals(expected.deletedUserMaterials, actual.deletedUserMaterials)
        assertEquals(expected.hiddenPresetKeys, actual.hiddenPresetKeys)
        assertEquals(expected, actual)

        assertArrayEquals(
            File(stage1, "photos/photo-001.jpg").readBytes(),
            File(stage2, "photos/photo-001.jpg").readBytes(),
        )
        assertArrayEquals(
            File(stage1, "drawings/plan-001.pdf").readBytes(),
            File(stage2, "drawings/plan-001.pdf").readBytes(),
        )
        assertArrayEquals(
            File(stage1, "project-documents/doc-001.pdf").readBytes(),
            File(stage2, "project-documents/doc-001.pdf").readBytes(),
        )
        assertArrayEquals(
            File(stage1, "quick-note-attachments/note-001.txt").readBytes(),
            File(stage2, "quick-note-attachments/note-001.txt").readBytes(),
        )
    }

    @Test
    fun v2LegacyGoldenMigratesAndPreservesAttachments() {
        val v2Zip = fixtureFile("v2-legacy-golden.zip")
        val staging = tempFolder.newFolder("stage-v2")
        val extracted = BackupZipReader.extract(v2Zip, staging)

        assertEquals(2, extracted.manifest.schemaVersion)
        assertEquals(3, extracted.snapshot.schemaVersion)
        assertEquals(3, extracted.extractedFileCount)

        val snap = extracted.snapshot
        assertEquals(1, snap.projects.size)
        assertEquals(LaborWorkloadUnit.LEGACY_UNSPECIFIED, snap.laborRecords.single().workloadUnit)
        assertEquals(
            listOf("72000000-0000-4000-8000-000000000001"),
            snap.projectFinancialRecords.single().linkedDocumentIds,
        )
        assertEquals(ProjectFinancialCategory.COLLECTION, snap.projectFinancialRecords.single().category)
        assertEquals(
            snap.quickNotes.single().createdAt,
            snap.quickNotes.single().updatedAt,
        )

        val method = snap.constructionMethods.single()
        assertEquals(ConstructionMethodPublishStatus.PUBLISHED, method.publishStatus)
        assertEquals(listOf("弹线定位", "切割机开槽"), method.procedureSteps)
        assertEquals(listOf("横平竖直", "深度一致"), method.qualityChecklist)
        assertEquals(listOf("佩戴护目镜及防尘口罩"), method.safetyChecklist)

        assertTrue(snap.legacyDateProvenance.any {
            it.interpretation == "legacy-UTC" && it.originalText == "2025-11-19 09:15"
        })
        assertTrue(snap.legacyDateProvenance.any {
            it.interpretation == "calendar-day-preserved-origin-unverified" && it.originalText == "2025-11-01"
        })

        assertTrue(File(staging, "photos/legacy-photo.jpg").exists())
        assertTrue(File(staging, "drawings/legacy-plan.pdf").exists())
        assertTrue(File(staging, "project-documents/legacy-doc.pdf").exists())
    }

    private fun fixtureFile(name: String): File {
        val contractsProp = System.getProperty("contractsDir")
        val contractsDir = if (!contractsProp.isNullOrBlank()) {
            File(contractsProp)
        } else {
            File("contracts").takeIf { it.exists() }
                ?: File("../../contracts").takeIf { it.exists() }
                ?: File("../../../contracts")
        }
        val file = File(contractsDir, "backup/fixtures/$name")
        assertTrue("Expected contract fixture at ${file.absolutePath}", file.exists())
        return file
    }
}
