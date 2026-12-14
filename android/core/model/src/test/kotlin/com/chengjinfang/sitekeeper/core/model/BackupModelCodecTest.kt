package com.chengjinfang.sitekeeper.core.model

import java.io.File
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BackupModelCodecTest {

    @Test
    fun allEnumsMatchCanonicalContractRawValues() {
        val contractsDir = resolveContractsDir()
        val enumFile = File(contractsDir, "enums/canonical-raw-values.json")
        if (!enumFile.exists()) return

        val root = BackupJsonCodec.json.parseToJsonElement(enumFile.readText()).jsonObject
        val enums = root.getValue("enums").jsonObject

        fun verify(contractName: String, values: List<RawStringEnum>) {
            val cases = enums.getValue(contractName).jsonObject.getValue("cases").jsonObject
            val expectedRawValues = cases.values.map { it.jsonPrimitive.content }.toSet()
            assertEquals("Mismatch for $contractName", expectedRawValues, values.map { it.rawValue }.toSet())
        }

        verify("ProjectStatus", ProjectStatus.entries)
        verify("PaymentStatus", PaymentStatus.entries)
        verify("TodoPriority", TodoPriority.entries)
        verify("TodoIssueType", TodoIssueType.entries)
        verify("PhotoTag", PhotoTag.entries)
        verify("MaterialPurchaseStatus", MaterialPurchaseStatus.entries)
        verify("QuoteStatus", QuoteStatus.entries)
        verify("LaborWorkloadUnit", LaborWorkloadUnit.entries)
        verify("ProjectFinancialDirection", ProjectFinancialDirection.entries)
        verify("ProjectFinancialCategory", ProjectFinancialCategory.entries)
        verify("ProjectFinancialStatus", ProjectFinancialStatus.entries)
        verify("ProjectFinancialReminderStatus", ProjectFinancialReminderStatus.entries)
        verify("ProjectContactRole", ProjectContactRole.entries)
        verify("DrawingIssueStatus", DrawingIssueStatus.entries)
        verify("ProjectDrawingFileAvailabilityStatus", ProjectDrawingFileAvailabilityStatus.entries)
        verify("ProjectDocumentCategory", ProjectDocumentCategory.entries)
        verify("ProjectDocumentSubmissionStatus", ProjectDocumentSubmissionStatus.entries)
        verify("ProjectDocumentVersionState", ProjectDocumentVersionState.entries)
        verify("WarehouseMovementType", WarehouseMovementType.entries)
        verify("TemplateCategory", TemplateCategory.entries)
        verify("QuickNoteAttachmentKind", QuickNoteAttachmentKind.entries)
        verify("ProjectChangeOrderConfirmationState", ProjectChangeOrderConfirmationState.entries)
        verify("SiteTodoReviewStatus", SiteTodoReviewStatus.entries)
        verify("SiteTodoReviewOutcome", SiteTodoReviewOutcome.entries)
        verify("ConstructionMethodPublishStatus", ConstructionMethodPublishStatus.entries)
        verify("ConstructionMethodTutorialTextSize", ConstructionMethodTutorialTextSize.entries)
    }

    @Test
    fun decodeManifestValidatesSchemaAndMetadataPath() {
        val valid = BackupArchiveManifest(
            schemaVersion = 3,
            appVersion = "1.0.4",
            appBuild = "104",
            appName = "工地掌柜",
            exportedAt = "2026-06-15 08:30:00Z",
            metadataPath = "data/backup.json",
            cloudBackupScope = "complete",
        )
        val encoded = BackupJsonCodec.encodeManifest(valid)
        val decoded = BackupJsonCodec.decodeManifest(encoded)
        assertEquals(valid, decoded)
    }

    @Test(expected = BackupCodecException.InvalidManifest::class)
    fun decodeManifestRejectsUnexpectedMetadataPath() {
        val json = """
            {
              "schemaVersion": 3,
              "appVersion": "1.0",
              "appBuild": "1",
              "appName": "工地掌柜",
              "exportedAt": "2026-06-15 08:30:00Z",
              "metadataPath": "data/other.json"
            }
        """.trimIndent()
        BackupJsonCodec.decodeManifest(json)
    }

    @Test(expected = BackupCodecException.UnsupportedSchemaVersion::class)
    fun decodeSnapshotRejectsUnsupportedSchemaVersion() {
        BackupJsonCodec.decodeSnapshot("""{"schemaVersion":4}""")
    }

    @Test(expected = BackupCodecException.InvalidJson::class)
    fun decodeSnapshotRejectsMissingSchemaVersion() {
        BackupJsonCodec.decodeSnapshot("""{"projects":[]}""")
    }

    @Test
    fun legacyV2SnapshotMigratesToV3AndNormalizesAllSpecialCases() {
        val projId = "70000000-0000-4000-8000-000000000001"
        val docId = "72000000-0000-4000-8000-000000000001"
        val finId = "73000000-0000-4000-8000-000000000001"
        val laborId = "71000000-0000-4000-8000-000000000001"
        val quoteId = "30000000-0000-4000-8000-000000000001"
        val todoId = "80000000-0000-4000-8000-000000000001"
        val methodId = "75000000-0000-4000-8000-000000000001"
        val noteId = "77000000-0000-4000-8000-000000000001"
        val contactId = "A0000000-0000-4000-8000-000000000001"

        val v2Json = """
            {
              "schemaVersion": 2,
              "appVersion": "1.0.0",
              "appBuild": "50",
              "backupCreatedAt": "2025-11-20 14:30",
              "futureTopLevel": {"ok": true},
              "projects": [
                {
                  "id": "$projId",
                  "name": "旧版项目",
                  "status": "未知状态",
                  "startDate": "2025-11-01",
                  "requiredDocumentCategories": []
                }
              ],
              "laborRecords": [
                {
                  "id": "$laborId",
                  "date": "2025-11-19 09:15",
                  "workers": "2",
                  "hours": "8",
                  "projectId": "$projId"
                }
              ],
              "quoteItems": [
                {
                  "id": "$quoteId",
                  "name": "报价测试"
                }
              ],
              "projectDocuments": [
                {
                  "id": "$docId",
                  "projectId": "$projId",
                  "title": "资料",
                  "fileName": "a.pdf",
                  "versionNumber": 0,
                  "replacesDocumentId": "$docId",
                  "replacedByDocumentId": "$docId"
                }
              ],
              "projectFinancialRecords": [
                {
                  "id": "$finId",
                  "projectId": "$projId",
                  "date": "2025-11-19 11:00",
                  "direction": "收入",
                  "category": "材料",
                  "linkedDocumentId": "$docId"
                }
              ],
              "projectContacts": [
                {
                  "id": "$contactId",
                  "projectId": "$projId",
                  "relatedProjectIds": ["$projId", "70000000-0000-4000-8000-000000000002", "70000000-0000-4000-8000-000000000002"],
                  "name": "张工"
                }
              ],
              "siteTodos": [
                {
                  "id": "$todoId",
                  "title": "未闭环待办",
                  "isDone": true,
                  "review": {
                    "status": "closed",
                    "reviewer": "",
                    "history": []
                  }
                }
              ],
              "quickNotes": [
                {
                  "id": "$noteId",
                  "title": "笔记",
                  "createdAt": "2025-11-20 14:25"
                }
              ],
              "constructionMethods": [
                {
                  "id": "$methodId",
                  "title": "开槽",
                  "tutorialTextSize": "large",
                  "steps": "1. 弹线\n2. 切割",
                  "qualityStandard": "横平竖直",
                  "safetyNotes": "1. 戴护目镜"
                }
              ]
            }
        """.trimIndent()

        val snapshot = BackupJsonCodec.decodeSnapshot(v2Json)
        assertEquals(3, snapshot.schemaVersion)
        assertEquals(ProjectStatus.ACTIVE, snapshot.projects[0].status)
        assertEquals(
            ProjectDocumentCategory.defaultConstructionArchiveRequirements,
            snapshot.projects[0].requiredDocumentCategories,
        )
        assertEquals(LaborWorkloadUnit.LEGACY_UNSPECIFIED, snapshot.laborRecords[0].workloadUnit)
        assertEquals(DecimalText.ZERO, snapshot.quoteItems[0].taxRate)
        assertEquals(DecimalText.ZERO, snapshot.quoteItems[0].discountRate)
        assertEquals(1, snapshot.projectDocuments[0].versionNumber)
        assertNull(snapshot.projectDocuments[0].replacesDocumentId)
        assertNull(snapshot.projectDocuments[0].replacedByDocumentId)
        assertEquals(listOf(docId), snapshot.projectFinancialRecords[0].linkedDocumentIds)
        assertEquals(ProjectFinancialCategory.COLLECTION, snapshot.projectFinancialRecords[0].category)
        assertEquals(listOf("70000000-0000-4000-8000-000000000002"), snapshot.projectContacts[0].relatedProjectIds)
        assertFalse(snapshot.siteTodos[0].isDone)
        assertEquals(SiteTodoReviewStatus.RECTIFYING, snapshot.siteTodos[0].review?.status)
        assertEquals("2025-11-20 14:25", snapshot.quickNotes[0].updatedAt.rawText)
        assertEquals(listOf("弹线", "切割"), snapshot.constructionMethods[0].procedureSteps)
        assertEquals(listOf("横平竖直"), snapshot.constructionMethods[0].qualityChecklist)
        assertEquals(listOf("戴护目镜"), snapshot.constructionMethods[0].safetyChecklist)
        assertEquals(ConstructionMethodTutorialTextSize.LARGE, snapshot.constructionMethods[0].tutorialTextSize)

        assertTrue(snapshot.legacyDateProvenance.any {
            it.path == "projects/$projId/startDate" &&
                it.interpretation == "calendar-day-preserved-origin-unverified"
        })
        assertTrue(snapshot.legacyDateProvenance.any {
            it.path == "laborRecords/$laborId/date" && it.interpretation == "legacy-UTC"
        })
        assertTrue(snapshot.legacyDateProvenance.any {
            it.path == "snapshot/backupCreatedAt" && it.interpretation == "legacy-UTC-or-explicit-zone"
        })

        val reencoded = BackupJsonCodec.encodeSnapshot(snapshot)
        assertFalse(reencoded.contains("\"steps\""))
        assertFalse(reencoded.contains("\"qualityStandard\""))
        assertFalse(reencoded.contains("\"safetyNotes\""))
        assertFalse(reencoded.contains("\"tutorialTextSize\""))
        assertFalse(reencoded.contains("\"linkedDocumentId\""))
        assertTrue(reencoded.contains("\"linkedDocumentIds\""))

        val redecoded = BackupJsonCodec.decodeSnapshot(reencoded)
        assertEquals(snapshot.legacyDateProvenance, redecoded.legacyDateProvenance)
    }

    @Test(expected = BackupCodecException.DuplicateRecordIdentifier::class)
    fun decodeSnapshotRejectsDuplicateIdsCaseInsensitively() {
        val json = """
            {
              "schemaVersion": 3,
              "projects": [
                {"id": "10000000-0000-4000-8000-000000000001", "name": "A"},
                {"id": "10000000-0000-4000-8000-000000000001", "name": "B"}
              ]
            }
        """.trimIndent()
        BackupJsonCodec.decodeSnapshot(json)
    }

    @Test(expected = BackupCodecException.DuplicateRecordIdentifier::class)
    fun decodeSnapshotRejectsDuplicateNestedIds() {
        val json = """
            {
              "schemaVersion": 3,
              "projects": [
                {
                  "id": "10000000-0000-4000-8000-000000000001",
                  "name": "A",
                  "changeOrders": [
                    {"id": "20000000-0000-4000-8000-000000000001", "title": "1"},
                    {"id": "20000000-0000-4000-8000-000000000001", "title": "2"}
                  ]
                }
              ]
            }
        """.trimIndent()
        BackupJsonCodec.decodeSnapshot(json)
    }

    private fun resolveContractsDir(): File {
        val prop = System.getProperty("contractsDir")
        if (!prop.isNullOrBlank()) return File(prop)
        return File("contracts").takeIf { it.exists() }
            ?: File("../../contracts").takeIf { it.exists() }
            ?: File("../../../contracts")
    }
}
