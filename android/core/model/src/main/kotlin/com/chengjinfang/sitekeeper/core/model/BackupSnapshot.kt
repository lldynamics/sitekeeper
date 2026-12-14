package com.chengjinfang.sitekeeper.core.model

import java.io.InputStream
import java.util.Locale
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromStream
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject

@Serializable
data class PhotoBackupFile(
    val fileName: String,
    @Serializable(with = Base64ByteArraySerializer::class)
    val data: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (other is PhotoBackupFile && fileName == other.fileName && data.contentEquals(other.data))

    override fun hashCode(): Int = 31 * fileName.hashCode() + data.contentHashCode()
}

@Serializable
data class DrawingBackupFile(
    val fileName: String,
    @Serializable(with = Base64ByteArraySerializer::class)
    val data: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (other is DrawingBackupFile && fileName == other.fileName && data.contentEquals(other.data))

    override fun hashCode(): Int = 31 * fileName.hashCode() + data.contentHashCode()
}

@Serializable
data class ProjectDocumentBackupFile(
    val fileName: String,
    @Serializable(with = Base64ByteArraySerializer::class)
    val data: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (other is ProjectDocumentBackupFile && fileName == other.fileName && data.contentEquals(other.data))

    override fun hashCode(): Int = 31 * fileName.hashCode() + data.contentHashCode()
}

@Serializable
data class QuickNoteAttachmentBackupFile(
    val fileName: String,
    @Serializable(with = Base64ByteArraySerializer::class)
    val data: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (other is QuickNoteAttachmentBackupFile && fileName == other.fileName && data.contentEquals(other.data))

    override fun hashCode(): Int = 31 * fileName.hashCode() + data.contentHashCode()
}

@Serializable
data class LegacyDateProvenance(
    val path: String,
    val originalText: String,
    val interpretation: String,
    val sourceSchemaVersion: Int,
)

object LegacyDateProvenanceCapture {
    private val DATE_FIELDS = setOf(
        "date",
        "arrivalDate",
        "exportDate",
        "createdAt",
        "updatedAt",
        "customerConfirmedDate",
        "startDate",
        "expectedEndDate",
        "dueDate",
        "completedAt",
        "changedAt",
        "formedAt",
        "issuedAt",
        "relatedLogDate",
        "fileAvailabilityCheckedAt",
        "externalOpenFailedAt",
        "importedAt",
        "sourceUpdatedAt",
        "backupCreatedAt",
    )

    private val COLLECTIONS = listOf(
        "materialItems",
        "quoteItems",
        "laborRecords",
        "projects",
        "dailyLogs",
        "historyRecords",
        "progressTasks",
        "siteTodos",
        "projectDrawings",
        "projectFinancialRecords",
        "projectDocuments",
        "quickNotes",
        "projectWarehouseMovements",
        "materialPriceEntries",
        "materialSheetDrafts",
        "supplierProfiles",
        "constructionMethods",
    )

    private val CALENDAR_DAY_REGEX = Regex("""^\d{4}[-/]\d{1,2}[-/]\d{1,2}$""")
    private val LEGACY_UTC_REGEX = Regex("""^\d{4}[-/]\d{1,2}[-/]\d{1,2} \d{2}:\d{2}(:\d{2})?$""")

    fun capture(root: JsonObject): List<LegacyDateProvenance> {
        val result = ArrayList<LegacyDateProvenance>()

        fun visit(element: JsonElement, path: String) {
            when (element) {
                is JsonObject -> {
                    val identifier = (element["id"] as? JsonPrimitive)
                        ?.takeIf { it.isString }
                        ?.content
                    val recordPath = if (identifier != null) "$path/$identifier" else path
                    for (key in element.keys.sorted()) {
                        val value = element[key] ?: continue
                        val text = (value as? JsonPrimitive)?.takeIf { it.isString }?.content
                        if (key in DATE_FIELDS && !text.isNullOrEmpty()) {
                            val interpretation = when {
                                CALENDAR_DAY_REGEX.matches(text) -> "calendar-day-preserved-origin-unverified"
                                LEGACY_UTC_REGEX.matches(text) -> "legacy-UTC"
                                else -> "explicit-zone-or-unrecognized-preserved"
                            }
                            result.add(
                                LegacyDateProvenance(
                                    path = "$recordPath/$key",
                                    originalText = text,
                                    interpretation = interpretation,
                                    sourceSchemaVersion = 2,
                                ),
                            )
                        } else {
                            visit(value, "$recordPath/$key")
                        }
                    }
                }
                is JsonArray -> {
                    for (item in element) {
                        visit(item, path)
                    }
                }
                is JsonPrimitive -> Unit
            }
        }

        for (name in COLLECTIONS) {
            val collectionElement = root[name] ?: continue
            visit(collectionElement, name)
        }

        val backupCreatedAt = (root["backupCreatedAt"] as? JsonPrimitive)
            ?.takeIf { it.isString }
            ?.content
        if (!backupCreatedAt.isNullOrEmpty()) {
            result.add(
                LegacyDateProvenance(
                    path = "snapshot/backupCreatedAt",
                    originalText = backupCreatedAt,
                    interpretation = "legacy-UTC-or-explicit-zone",
                    sourceSchemaVersion = 2,
                ),
            )
        }
        return result
    }
}

@Serializable
data class BackupArchiveManifest(
    val schemaVersion: Int = BackupSnapshot.CURRENT_SCHEMA_VERSION,
    val appVersion: String = "0.1.0",
    val appBuild: String = "1",
    val appName: String = "工地掌柜",
    val exportedAt: String = BusinessDateText.nowUtcIso().rawText,
    val metadataPath: String = BackupSnapshot.DEFAULT_METADATA_PATH,
    val cloudBackupScope: String? = null,
)

@Serializable(with = BackupSnapshotSerializer::class)
data class BackupSnapshot(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    val appVersion: String = "0.1.0",
    val appBuild: String = "1",
    val backupCreatedAt: String = BusinessDateText.nowUtcIso().rawText,
    val legacyDateProvenance: List<LegacyDateProvenance> = emptyList(),
    val materialItems: List<MaterialItem> = emptyList(),
    val quoteItems: List<QuoteItem> = emptyList(),
    val laborRecords: List<LaborRecord> = emptyList(),
    val projects: List<Project> = emptyList(),
    val dailyLogs: List<DailyLog> = emptyList(),
    val historyRecords: List<HistoryRecord> = emptyList(),
    val progressTasks: List<ProgressTask> = emptyList(),
    val siteTodos: List<SiteTodo> = emptyList(),
    val projectDrawings: List<ProjectDrawing> = emptyList(),
    val projectContacts: List<ProjectContact> = emptyList(),
    val projectFinancialRecords: List<ProjectFinancialRecord> = emptyList(),
    val projectDocuments: List<ProjectDocument> = emptyList(),
    val quickNotes: List<QuickNote> = emptyList(),
    val projectWarehouseMovements: List<ProjectWarehouseMovement> = emptyList(),
    val templates: List<ProjectTemplate> = emptyList(),
    val materialPriceEntries: List<MaterialPriceEntry> = emptyList(),
    val materialSheetDrafts: List<MaterialSheetDraft> = emptyList(),
    val supplierProfiles: List<SupplierProfile> = emptyList(),
    val constructionMethods: List<ConstructionMethod> = emptyList(),
    val favoriteMaterialKeys: List<String> = emptyList(),
    val recentMaterialKeys: List<String> = emptyList(),
    val userMaterials: List<UserMaterial> = emptyList(),
    val deletedUserMaterials: List<UserMaterial> = emptyList(),
    val hiddenPresetKeys: Set<String> = emptySet(),
    val photoFiles: List<PhotoBackupFile> = emptyList(),
    val drawingFiles: List<DrawingBackupFile> = emptyList(),
    val documentFiles: List<ProjectDocumentBackupFile> = emptyList(),
    val quickNoteAttachmentFiles: List<QuickNoteAttachmentBackupFile> = emptyList(),
) {
    fun withoutEmbeddedFiles(): BackupSnapshot = copy(
        photoFiles = emptyList(),
        drawingFiles = emptyList(),
        documentFiles = emptyList(),
        quickNoteAttachmentFiles = emptyList(),
    )

    fun validateRecordIdentifiers() {
        requireUniqueIds(materialItems, "materialItems") { it.id }
        requireUniqueIds(quoteItems, "quoteItems") { it.id }
        requireUniqueIds(laborRecords, "laborRecords") { it.id }
        requireUniqueIds(projects, "projects") { it.id }
        requireUniqueIds(dailyLogs, "dailyLogs") { it.id }
        requireUniqueIds(historyRecords, "historyRecords") { it.id }
        requireUniqueIds(progressTasks, "progressTasks") { it.id }
        requireUniqueIds(siteTodos, "siteTodos") { it.id }
        requireUniqueIds(projectDrawings, "projectDrawings") { it.id }
        requireUniqueIds(projectContacts, "projectContacts") { it.id }
        requireUniqueIds(projectFinancialRecords, "projectFinancialRecords") { it.id }
        requireUniqueIds(projectDocuments, "projectDocuments") { it.id }
        requireUniqueIds(quickNotes, "quickNotes") { it.id }
        requireUniqueIds(projectWarehouseMovements, "projectWarehouseMovements") { it.id }
        requireUniqueIds(templates, "templates") { it.id }
        requireUniqueIds(materialPriceEntries, "materialPriceEntries") { it.id }
        requireUniqueIds(materialSheetDrafts, "materialSheetDrafts") { it.id }
        requireUniqueIds(supplierProfiles, "supplierProfiles") { it.id }
        requireUniqueIds(constructionMethods, "constructionMethods") { it.id }
        requireUniqueIds(userMaterials, "userMaterials") { it.id }
        requireUniqueIds(deletedUserMaterials, "deletedUserMaterials") { it.id }

        for (project in projects) {
            requireUniqueIds(project.paymentPlans, "projects.paymentPlans") { it.id }
            requireUniqueIds(project.changeOrders, "projects.changeOrders") { it.id }
            for (plan in project.paymentPlans) {
                requireUniqueIds(plan.installments, "projects.paymentPlans.installments") { it.id }
            }
        }
        for (log in dailyLogs) {
            requireUniqueIds(log.photos, "dailyLogs.photos") { it.id }
        }
        for (todo in siteTodos) {
            requireUniqueIds(todo.review?.history.orEmpty(), "siteTodos.review.history") { it.id }
        }
        for (document in projectDocuments) {
            requireUniqueIds(document.statusHistory, "projectDocuments.statusHistory") { it.id }
        }
        for (note in quickNotes) {
            requireUniqueIds(note.attachments, "quickNotes.attachments") { it.id }
        }
        for (draft in materialSheetDrafts) {
            requireUniqueIds(draft.items, "materialSheetDrafts.items") { it.id }
        }
        for (method in constructionMethods) {
            requireUniqueIds(method.attachments, "constructionMethods.attachments") { it.id }
            requireUniqueIds(method.tutorialAttachments, "constructionMethods.tutorialAttachments") { it.id }
        }
    }

    private inline fun <T> requireUniqueIds(records: List<T>, collection: String, idSelector: (T) -> String) {
        val seen = HashSet<String>(records.size)
        for (record in records) {
            val rawId = idSelector(record)
            if (rawId.isBlank() || rawId.indexOf('\u0000') >= 0) {
                throw BackupCodecException.InvalidJson("Invalid record identifier in collection '$collection'")
            }
            val normalizedId = rawId.lowercase(Locale.US)
            if (!seen.add(normalizedId)) {
                throw BackupCodecException.DuplicateRecordIdentifier(collection = collection, id = rawId)
            }
        }
    }

    companion object {
        const val CURRENT_SCHEMA_VERSION = 3
        const val DEFAULT_METADATA_PATH = "data/backup.json"
        val SUPPORTED_SCHEMA_VERSIONS = setOf(2, 3)
    }
}

object BackupSnapshotSerializer : KSerializer<BackupSnapshot> {
    @Serializable
    private data class Surrogate(
        val schemaVersion: Int,
        val appVersion: String = "",
        val appBuild: String = "",
        val backupCreatedAt: String = "",
        val legacyDateProvenance: List<LegacyDateProvenance> = emptyList(),
        val materialItems: List<MaterialItem> = emptyList(),
        val quoteItems: List<QuoteItem> = emptyList(),
        val laborRecords: List<LaborRecord> = emptyList(),
        val projects: List<Project> = emptyList(),
        val dailyLogs: List<DailyLog> = emptyList(),
        val historyRecords: List<HistoryRecord> = emptyList(),
        val progressTasks: List<ProgressTask> = emptyList(),
        val siteTodos: List<SiteTodo> = emptyList(),
        val projectDrawings: List<ProjectDrawing> = emptyList(),
        val projectContacts: List<ProjectContact> = emptyList(),
        val projectFinancialRecords: List<ProjectFinancialRecord> = emptyList(),
        val projectDocuments: List<ProjectDocument> = emptyList(),
        val quickNotes: List<QuickNote> = emptyList(),
        val projectWarehouseMovements: List<ProjectWarehouseMovement> = emptyList(),
        val templates: List<ProjectTemplate> = emptyList(),
        val materialPriceEntries: List<MaterialPriceEntry> = emptyList(),
        val materialSheetDrafts: List<MaterialSheetDraft> = emptyList(),
        val supplierProfiles: List<SupplierProfile> = emptyList(),
        val constructionMethods: List<ConstructionMethod> = emptyList(),
        val favoriteMaterialKeys: List<String> = emptyList(),
        val recentMaterialKeys: List<String> = emptyList(),
        val userMaterials: List<UserMaterial> = emptyList(),
        val deletedUserMaterials: List<UserMaterial> = emptyList(),
        val hiddenPresetKeys: Set<String> = emptySet(),
        val photoFiles: List<PhotoBackupFile> = emptyList(),
        val drawingFiles: List<DrawingBackupFile> = emptyList(),
        val documentFiles: List<ProjectDocumentBackupFile> = emptyList(),
        val quickNoteAttachmentFiles: List<QuickNoteAttachmentBackupFile> = emptyList(),
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): BackupSnapshot {
        val rawObj: JsonObject
        val raw: Surrogate
        if (decoder is JsonDecoder) {
            val element = decoder.decodeJsonElement()
            rawObj = element as? JsonObject
                ?: throw BackupCodecException.InvalidJson("Backup metadata root must be a JSON object")
            val versionPrimitive = rawObj["schemaVersion"] as? JsonPrimitive
                ?: throw BackupCodecException.InvalidJson("Missing schemaVersion in backup metadata")
            val version = versionPrimitive.intOrNull
                ?: throw BackupCodecException.InvalidJson("Invalid schemaVersion in backup metadata")
            if (version !in BackupSnapshot.SUPPORTED_SCHEMA_VERSIONS) {
                throw BackupCodecException.UnsupportedSchemaVersion(version)
            }
            raw = BackupJsonCodec.decodingJson(decoder.json).decodeFromJsonElement(Surrogate.serializer(), rawObj)
        } else {
            rawObj = JsonObject(emptyMap())
            raw = decoder.decodeSerializableValue(Surrogate.serializer())
            if (raw.schemaVersion !in BackupSnapshot.SUPPORTED_SCHEMA_VERSIONS) {
                throw BackupCodecException.UnsupportedSchemaVersion(raw.schemaVersion)
            }
        }

        val migratedProvenance = if (raw.schemaVersion == 2 && raw.legacyDateProvenance.isEmpty()) {
            LegacyDateProvenanceCapture.capture(rawObj)
        } else {
            raw.legacyDateProvenance
        }
        val targetSchemaVersion = if (raw.schemaVersion == 2) {
            BackupSnapshot.CURRENT_SCHEMA_VERSION
        } else {
            raw.schemaVersion
        }

        val snapshot = BackupSnapshot(
            schemaVersion = targetSchemaVersion,
            appVersion = raw.appVersion,
            appBuild = raw.appBuild,
            backupCreatedAt = raw.backupCreatedAt,
            legacyDateProvenance = migratedProvenance,
            materialItems = raw.materialItems,
            quoteItems = raw.quoteItems,
            laborRecords = raw.laborRecords,
            projects = raw.projects,
            dailyLogs = raw.dailyLogs,
            historyRecords = raw.historyRecords,
            progressTasks = raw.progressTasks,
            siteTodos = raw.siteTodos,
            projectDrawings = raw.projectDrawings,
            projectContacts = raw.projectContacts,
            projectFinancialRecords = raw.projectFinancialRecords,
            projectDocuments = raw.projectDocuments,
            quickNotes = raw.quickNotes,
            projectWarehouseMovements = raw.projectWarehouseMovements,
            templates = raw.templates,
            materialPriceEntries = raw.materialPriceEntries,
            materialSheetDrafts = raw.materialSheetDrafts,
            supplierProfiles = raw.supplierProfiles,
            constructionMethods = raw.constructionMethods,
            favoriteMaterialKeys = raw.favoriteMaterialKeys,
            recentMaterialKeys = raw.recentMaterialKeys,
            userMaterials = raw.userMaterials,
            deletedUserMaterials = raw.deletedUserMaterials,
            hiddenPresetKeys = raw.hiddenPresetKeys,
            photoFiles = raw.photoFiles,
            drawingFiles = raw.drawingFiles,
            documentFiles = raw.documentFiles,
            quickNoteAttachmentFiles = raw.quickNoteAttachmentFiles,
        )
        snapshot.validateRecordIdentifiers()
        return snapshot
    }

    override fun serialize(encoder: Encoder, value: BackupSnapshot) {
        val surrogate = Surrogate(
            schemaVersion = value.schemaVersion,
            appVersion = value.appVersion,
            appBuild = value.appBuild,
            backupCreatedAt = value.backupCreatedAt,
            legacyDateProvenance = value.legacyDateProvenance,
            materialItems = value.materialItems,
            quoteItems = value.quoteItems,
            laborRecords = value.laborRecords,
            projects = value.projects,
            dailyLogs = value.dailyLogs,
            historyRecords = value.historyRecords,
            progressTasks = value.progressTasks,
            siteTodos = value.siteTodos,
            projectDrawings = value.projectDrawings,
            projectContacts = value.projectContacts,
            projectFinancialRecords = value.projectFinancialRecords,
            projectDocuments = value.projectDocuments,
            quickNotes = value.quickNotes,
            projectWarehouseMovements = value.projectWarehouseMovements,
            templates = value.templates,
            materialPriceEntries = value.materialPriceEntries,
            materialSheetDrafts = value.materialSheetDrafts,
            supplierProfiles = value.supplierProfiles,
            constructionMethods = value.constructionMethods,
            favoriteMaterialKeys = value.favoriteMaterialKeys,
            recentMaterialKeys = value.recentMaterialKeys,
            userMaterials = value.userMaterials,
            deletedUserMaterials = value.deletedUserMaterials,
            hiddenPresetKeys = value.hiddenPresetKeys,
            photoFiles = value.photoFiles,
            drawingFiles = value.drawingFiles,
            documentFiles = value.documentFiles,
            quickNoteAttachmentFiles = value.quickNoteAttachmentFiles,
        )
        if (encoder is JsonEncoder) {
            val rawObject = BackupJsonCodec.encodingJson(encoder.json)
                .encodeToJsonElement(Surrogate.serializer(), surrogate).jsonObject
            val filtered = if (value.legacyDateProvenance.isEmpty()) {
                JsonObject(rawObject.filterKeys { it != "legacyDateProvenance" })
            } else {
                rawObject
            }
            encoder.encodeJsonElement(filtered)
        } else {
            encoder.encodeSerializableValue(Surrogate.serializer(), surrogate)
        }
    }
}

sealed class BackupCodecException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    class InvalidJson(message: String, cause: Throwable? = null) : BackupCodecException(message, cause)
    class InvalidManifest(message: String) : BackupCodecException(message)
    class UnsupportedSchemaVersion(val version: Int) :
        BackupCodecException("Unsupported backup schema version: $version")

    class DuplicateRecordIdentifier(val collection: String, val id: String) :
        BackupCodecException("Duplicate record identifier '$id' in collection '$collection'")
}

object BackupJsonCodec {
    @OptIn(ExperimentalSerializationApi::class)
    val json: Json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
        prettyPrint = true
    }

    @OptIn(ExperimentalSerializationApi::class)
    val compactJson: Json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
        prettyPrint = false
    }

    internal fun decodingJson(source: Json): Json =
        if (source.configuration.ignoreUnknownKeys) source else compactJson

    @OptIn(ExperimentalSerializationApi::class)
    internal fun encodingJson(source: Json): Json =
        if (source.configuration.encodeDefaults && !source.configuration.explicitNulls) {
            source
        } else {
            compactJson
        }

    internal fun <T> decodeWithSurrogate(decoder: Decoder, serializer: KSerializer<T>): T =
        if (decoder is JsonDecoder) {
            decodingJson(decoder.json).decodeFromJsonElement(serializer, decoder.decodeJsonElement())
        } else {
            decoder.decodeSerializableValue(serializer)
        }

    internal fun <T> encodeWithSurrogate(encoder: Encoder, serializer: KSerializer<T>, value: T) {
        if (encoder is JsonEncoder) {
            val element = encodingJson(encoder.json).encodeToJsonElement(serializer, value)
            encoder.encodeJsonElement(element)
        } else {
            encoder.encodeSerializableValue(serializer, value)
        }
    }

    fun decodeManifest(json: String): BackupArchiveManifest {
        val manifest = try {
            this.json.decodeFromString(BackupArchiveManifest.serializer(), json)
        } catch (e: SerializationException) {
            throw BackupCodecException.InvalidJson("Invalid backup manifest JSON", e)
        } catch (e: IllegalArgumentException) {
            throw BackupCodecException.InvalidJson("Invalid backup manifest JSON", e)
        }
        if (manifest.schemaVersion !in BackupSnapshot.SUPPORTED_SCHEMA_VERSIONS) {
            throw BackupCodecException.UnsupportedSchemaVersion(manifest.schemaVersion)
        }
        if (manifest.metadataPath != BackupSnapshot.DEFAULT_METADATA_PATH) {
            throw BackupCodecException.InvalidManifest(
                "Unexpected manifest metadataPath '${manifest.metadataPath}', expected '${BackupSnapshot.DEFAULT_METADATA_PATH}'",
            )
        }
        return manifest
    }

    fun encodeManifest(manifest: BackupArchiveManifest): String =
        json.encodeToString(BackupArchiveManifest.serializer(), manifest)

    fun decodeSnapshot(json: String): BackupSnapshot = decodeSnapshot {
        this.json.decodeFromString(BackupSnapshot.serializer(), json)
    }

    @OptIn(ExperimentalSerializationApi::class)
    fun decodeSnapshot(input: InputStream): BackupSnapshot = decodeSnapshot {
        json.decodeFromStream(BackupSnapshot.serializer(), input)
    }

    private inline fun decodeSnapshot(readSnapshot: () -> BackupSnapshot): BackupSnapshot {
        return try {
            readSnapshot()
        } catch (e: BackupCodecException) {
            throw e
        } catch (e: SerializationException) {
            throw BackupCodecException.InvalidJson("Invalid backup snapshot JSON", e)
        } catch (e: IllegalArgumentException) {
            throw BackupCodecException.InvalidJson("Invalid backup snapshot JSON", e)
        }
    }

    fun encodeSnapshot(snapshot: BackupSnapshot): String =
        json.encodeToString(BackupSnapshot.serializer(), snapshot)
}
