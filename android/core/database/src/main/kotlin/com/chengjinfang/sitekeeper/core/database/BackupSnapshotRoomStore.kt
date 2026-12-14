package com.chengjinfang.sitekeeper.core.database

import androidx.room.withTransaction
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BackupSnapshot
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.ConstructionMethod
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import com.chengjinfang.sitekeeper.core.model.LegacyDateProvenance
import com.chengjinfang.sitekeeper.core.model.MaterialPriceEntry
import com.chengjinfang.sitekeeper.core.model.MaterialSheetDraft
import com.chengjinfang.sitekeeper.core.model.ProjectTemplate
import com.chengjinfang.sitekeeper.core.model.ProjectWarehouseMovement
import com.chengjinfang.sitekeeper.core.model.SupplierProfile
import com.chengjinfang.sitekeeper.core.model.UserMaterial
import java.text.Normalizer
import java.util.Locale
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.SetSerializer
import kotlinx.serialization.builtins.serializer

data class DeletedProjectAttachments(
    val photoFileNames: Set<String> = emptySet(),
    val drawingFileNames: Set<String> = emptySet(),
    val documentFileNames: Set<String> = emptySet(),
    val quickNoteAttachmentFileNames: Set<String> = emptySet(),
)

class BackupSnapshotRoomStore(private val database: SitekeeperDatabase) {

    suspend fun importSnapshot(snapshot: BackupSnapshot, replaceExisting: Boolean = true) {
        val json = BackupJsonCodec.compactJson
        database.withTransaction {
            val projectDao = database.projectDao()
            val dailyLogDao = database.dailyLogDao()
            val siteTodoDao = database.siteTodoDao()
            val progressTaskDao = database.progressTaskDao()
            val projectContactDao = database.projectContactDao()
            val projectDrawingDao = database.projectDrawingDao()
            val projectDocumentDao = database.projectDocumentDao()
            val projectFinancialRecordDao = database.projectFinancialRecordDao()
            val materialItemDao = database.materialItemDao()
            val quoteItemDao = database.quoteItemDao()
            val laborRecordDao = database.laborRecordDao()
            val quickNoteDao = database.quickNoteDao()
            val opaqueDao = database.backupOpaqueCollectionDao()

            val existingOpaque = if (replaceExisting) {
                projectContactDao.deleteAllLinks()
                projectContactDao.deleteAll()
                projectDao.deleteAll()
                dailyLogDao.deleteAll()
                siteTodoDao.deleteAll()
                progressTaskDao.deleteAll()
                projectDrawingDao.deleteAll()
                projectDocumentDao.deleteAll()
                projectFinancialRecordDao.deleteAll()
                materialItemDao.deleteAll()
                quoteItemDao.deleteAll()
                laborRecordDao.deleteAll()
                quickNoteDao.deleteAll()
                opaqueDao.deleteAll()
                emptyMap()
            } else {
                OpaqueCollectionChunkStore.readAllPayloads(opaqueDao)
            }

            projectDao.upsertAll(snapshot.projects.mapIndexed { idx, item -> item.toEntity(idx) })
            dailyLogDao.upsertAll(snapshot.dailyLogs.mapIndexed { idx, item -> item.toEntity(idx) })
            siteTodoDao.upsertAll(snapshot.siteTodos.mapIndexed { idx, item -> item.toEntity(idx) })
            progressTaskDao.upsertAll(snapshot.progressTasks.mapIndexed { idx, item -> item.toEntity(idx) })

            projectContactDao.upsertAll(snapshot.projectContacts.mapIndexed { idx, item -> item.toEntity(idx) })
            if (!replaceExisting && snapshot.projectContacts.isNotEmpty()) {
                for (chunk in snapshot.projectContacts.map { it.id }.chunked(500)) {
                    projectContactDao.deleteLinksByContactIds(chunk)
                }
            }
            projectContactDao.upsertLinks(snapshot.projectContacts.flatMap { it.toLinkEntities() })

            projectDrawingDao.upsertAll(snapshot.projectDrawings.mapIndexed { idx, item -> item.toEntity(idx) })
            projectDocumentDao.upsertAll(snapshot.projectDocuments.mapIndexed { idx, item -> item.toEntity(idx) })
            projectFinancialRecordDao.upsertAll(
                snapshot.projectFinancialRecords.mapIndexed { idx, item -> item.toEntity(idx) },
            )
            materialItemDao.upsertAll(snapshot.materialItems.mapIndexed { idx, item -> item.toEntity(idx) })
            quoteItemDao.upsertAll(snapshot.quoteItems.mapIndexed { idx, item -> item.toEntity(idx) })
            laborRecordDao.upsertAll(snapshot.laborRecords.mapIndexed { idx, item -> item.toEntity(idx) })
            quickNoteDao.upsertAll(snapshot.quickNotes.mapIndexed { idx, item -> item.toEntity(idx) })

            suspend fun <T> saveOpaqueList(
                key: String,
                serializer: KSerializer<T>,
                incoming: List<T>,
                idSelector: ((T) -> String)? = null,
            ) {
                val listSerializer = ListSerializer(serializer)
                val finalItems = if (replaceExisting) {
                    incoming
                } else {
                    val existing = existingOpaque[key]
                        ?.let { json.decodeFromString(listSerializer, it) }
                        .orEmpty()
                    if (idSelector != null) {
                        mergeById(existing, incoming, idSelector)
                    } else {
                        (existing + incoming).distinct()
                    }
                }
                OpaqueCollectionChunkStore.writePayload(
                    dao = opaqueDao,
                    key = key,
                    payloadJson = json.encodeToString(listSerializer, finalItems),
                )
            }

            val hiddenKeysSerializer = SetSerializer(String.serializer())
            val mergedHiddenKeys = if (replaceExisting) {
                snapshot.hiddenPresetKeys
            } else {
                val existingHidden = existingOpaque[KEY_HIDDEN_PRESET_KEYS]
                    ?.let { json.decodeFromString(hiddenKeysSerializer, it) }
                    .orEmpty()
                existingHidden + snapshot.hiddenPresetKeys
            }

            val mergedProvenance = if (replaceExisting) {
                snapshot.legacyDateProvenance
            } else {
                val provSerializer = ListSerializer(LegacyDateProvenance.serializer())
                val existingProv = existingOpaque[KEY_LEGACY_DATE_PROVENANCE]
                    ?.let { json.decodeFromString(provSerializer, it) }
                    .orEmpty()
                mergeById(existingProv, snapshot.legacyDateProvenance) { "${it.path}|${it.originalText}" }
            }

            saveOpaqueList(KEY_HISTORY_RECORDS, HistoryRecord.serializer(), snapshot.historyRecords) { it.id }
            saveOpaqueList(
                KEY_WAREHOUSE_MOVEMENTS,
                ProjectWarehouseMovement.serializer(),
                snapshot.projectWarehouseMovements,
            ) { it.id }
            saveOpaqueList(KEY_TEMPLATES, ProjectTemplate.serializer(), snapshot.templates) { it.id }
            saveOpaqueList(
                KEY_MATERIAL_PRICE_ENTRIES,
                MaterialPriceEntry.serializer(),
                snapshot.materialPriceEntries,
            ) { it.id }
            saveOpaqueList(
                KEY_MATERIAL_SHEET_DRAFTS,
                MaterialSheetDraft.serializer(),
                snapshot.materialSheetDrafts,
            ) { it.id }
            saveOpaqueList(KEY_SUPPLIER_PROFILES, SupplierProfile.serializer(), snapshot.supplierProfiles) { it.id }
            saveOpaqueList(
                KEY_CONSTRUCTION_METHODS,
                ConstructionMethod.serializer(),
                snapshot.constructionMethods,
            ) { it.id }
            saveOpaqueList(KEY_USER_MATERIALS, UserMaterial.serializer(), snapshot.userMaterials) { it.id }
            saveOpaqueList(
                KEY_DELETED_USER_MATERIALS,
                UserMaterial.serializer(),
                snapshot.deletedUserMaterials,
            ) { it.id }
            saveOpaqueList(KEY_FAVORITE_MATERIAL_KEYS, String.serializer(), snapshot.favoriteMaterialKeys)
            saveOpaqueList(KEY_RECENT_MATERIAL_KEYS, String.serializer(), snapshot.recentMaterialKeys)

            OpaqueCollectionChunkStore.writePayload(
                dao = opaqueDao,
                key = KEY_HIDDEN_PRESET_KEYS,
                payloadJson = json.encodeToString(hiddenKeysSerializer, mergedHiddenKeys),
            )
            OpaqueCollectionChunkStore.writePayload(
                dao = opaqueDao,
                key = KEY_LEGACY_DATE_PROVENANCE,
                payloadJson = json.encodeToString(
                    ListSerializer(LegacyDateProvenance.serializer()),
                    mergedProvenance,
                ),
            )
        }
    }

    suspend fun exportSnapshot(
        appVersion: String = "0.1.0",
        appBuild: String = "1",
        backupCreatedAt: String = BusinessDateText.nowUtcIso().rawText,
    ): BackupSnapshot = database.withTransaction {
        val json = BackupJsonCodec.compactJson
        val opaqueMap = OpaqueCollectionChunkStore.readAllPayloads(database.backupOpaqueCollectionDao())

        fun <T> decodeList(key: String, serializer: KSerializer<T>): List<T> =
            opaqueMap[key]?.let { json.decodeFromString(ListSerializer(serializer), it) }.orEmpty()

        val hiddenPresetKeys = opaqueMap[KEY_HIDDEN_PRESET_KEYS]
            ?.let { json.decodeFromString(SetSerializer(String.serializer()), it) }
            .orEmpty()

        BackupSnapshot(
            schemaVersion = BackupSnapshot.CURRENT_SCHEMA_VERSION,
            appVersion = appVersion,
            appBuild = appBuild,
            backupCreatedAt = backupCreatedAt,
            legacyDateProvenance = decodeList(KEY_LEGACY_DATE_PROVENANCE, LegacyDateProvenance.serializer()),
            materialItems = database.materialItemDao().getAllOrdered().map { it.toDomain() },
            quoteItems = database.quoteItemDao().getAllOrdered().map { it.toDomain() },
            laborRecords = database.laborRecordDao().getAllOrdered().map { it.toDomain() },
            projects = database.projectDao().getAllOrdered().map { it.toDomain() },
            dailyLogs = database.dailyLogDao().getAllOrdered().map { it.toDomain() },
            historyRecords = decodeList(KEY_HISTORY_RECORDS, HistoryRecord.serializer()),
            progressTasks = database.progressTaskDao().getAllOrdered().map { it.toDomain() },
            siteTodos = database.siteTodoDao().getAllOrdered().map { it.toDomain() },
            projectDrawings = database.projectDrawingDao().getAllOrdered().map { it.toDomain() },
            projectContacts = database.projectContactDao().getAllOrdered().map { it.toDomain() },
            projectFinancialRecords = database.projectFinancialRecordDao().getAllOrdered().map { it.toDomain() },
            projectDocuments = database.projectDocumentDao().getAllOrdered().map { it.toDomain() },
            quickNotes = database.quickNoteDao().getAllOrdered().map { it.toDomain() },
            projectWarehouseMovements = decodeList(
                KEY_WAREHOUSE_MOVEMENTS,
                ProjectWarehouseMovement.serializer(),
            ),
            templates = decodeList(KEY_TEMPLATES, ProjectTemplate.serializer()),
            materialPriceEntries = decodeList(KEY_MATERIAL_PRICE_ENTRIES, MaterialPriceEntry.serializer()),
            materialSheetDrafts = decodeList(KEY_MATERIAL_SHEET_DRAFTS, MaterialSheetDraft.serializer()),
            supplierProfiles = decodeList(KEY_SUPPLIER_PROFILES, SupplierProfile.serializer()),
            constructionMethods = decodeList(KEY_CONSTRUCTION_METHODS, ConstructionMethod.serializer()),
            favoriteMaterialKeys = decodeList(KEY_FAVORITE_MATERIAL_KEYS, String.serializer()),
            recentMaterialKeys = decodeList(KEY_RECENT_MATERIAL_KEYS, String.serializer()),
            userMaterials = decodeList(KEY_USER_MATERIALS, UserMaterial.serializer()),
            deletedUserMaterials = decodeList(KEY_DELETED_USER_MATERIALS, UserMaterial.serializer()),
            hiddenPresetKeys = hiddenPresetKeys,
        )
    }

    suspend fun deleteProjectCascade(projectId: String): DeletedProjectAttachments = database.withTransaction {
        val projectDao = database.projectDao()
        val dailyLogDao = database.dailyLogDao()
        val siteTodoDao = database.siteTodoDao()
        val progressTaskDao = database.progressTaskDao()
        val projectContactDao = database.projectContactDao()
        val projectDrawingDao = database.projectDrawingDao()
        val projectDocumentDao = database.projectDocumentDao()
        val projectFinancialRecordDao = database.projectFinancialRecordDao()
        val materialItemDao = database.materialItemDao()
        val quoteItemDao = database.quoteItemDao()
        val laborRecordDao = database.laborRecordDao()
        val quickNoteDao = database.quickNoteDao()
        val opaqueDao = database.backupOpaqueCollectionDao()

        val allLogs = dailyLogDao.getAllOrdered()
        val allTodos = siteTodoDao.getAllOrdered()
        val allDrawings = projectDrawingDao.getAllOrdered()
        val allDocuments = projectDocumentDao.getAllOrdered()
        val allQuickNotes = quickNoteDao.getAllOrdered()

        val candidatePhotos = (
            allLogs.asSequence()
                .filter { it.projectId == projectId }
                .flatMap { it.toDomain().allPhotoFileNames.asSequence() } +
                allTodos.asSequence()
                    .filter { it.projectId == projectId }
                    .flatMap { entity ->
                        val todo = entity.toDomain()
                        listOfNotNull(
                            todo.rectificationBeforePhotoFileName,
                            todo.rectificationAfterPhotoFileName,
                        ).asSequence()
                    }
            ).filter { it.isNotBlank() }.toList()
        val survivingPhotoKeys = (
            allLogs.asSequence()
                .filter { it.projectId != projectId }
                .flatMap { it.toDomain().allPhotoFileNames.asSequence() } +
                allTodos.asSequence()
                    .filter { it.projectId != projectId }
                    .flatMap { entity ->
                        val todo = entity.toDomain()
                        listOfNotNull(
                            todo.rectificationBeforePhotoFileName,
                            todo.rectificationAfterPhotoFileName,
                        ).asSequence()
                    }
            ).filter { it.isNotBlank() }.mapTo(HashSet()) { comparisonKey(it) }

        val candidateDrawings = allDrawings
            .asSequence()
            .filter { it.projectId == projectId }
            .map { it.toDomain().fileName }
            .filter { it.isNotBlank() }
            .toList()
        val survivingDrawingKeys = allDrawings
            .asSequence()
            .filter { it.projectId != projectId }
            .map { it.toDomain().fileName }
            .filter { it.isNotBlank() }
            .mapTo(HashSet()) { comparisonKey(it) }

        val candidateDocuments = allDocuments
            .asSequence()
            .filter { it.projectId == projectId }
            .map { it.toDomain().fileName }
            .filter { it.isNotBlank() }
            .toList()
        val survivingDocumentKeys = allDocuments
            .asSequence()
            .filter { it.projectId != projectId }
            .map { it.toDomain().fileName }
            .filter { it.isNotBlank() }
            .mapTo(HashSet()) { comparisonKey(it) }

        val methodAttachments = readConstructionMethods(opaqueDao)
            .flatMap { method -> (method.attachments + method.tutorialAttachments).map { it.fileName } }
        val candidateQuickNoteFiles = allQuickNotes
            .asSequence()
            .filter { it.projectId == projectId }
            .flatMap { it.toDomain().attachments.asSequence().map { attachment -> attachment.fileName } }
            .filter { it.isNotBlank() }
            .toList()
        val survivingQuickNoteKeys = (
            allQuickNotes.asSequence()
                .filter { it.projectId != projectId }
                .flatMap { it.toDomain().attachments.asSequence().map { attachment -> attachment.fileName } } +
                methodAttachments.asSequence()
            ).filter { it.isNotBlank() }.mapTo(HashSet()) { comparisonKey(it) }

        dailyLogDao.deleteByProject(projectId)
        siteTodoDao.deleteByProject(projectId)
        progressTaskDao.deleteByProject(projectId)
        projectDrawingDao.deleteByProject(projectId)
        projectDocumentDao.deleteByProject(projectId)
        projectFinancialRecordDao.deleteByProject(projectId)
        materialItemDao.deleteByProject(projectId)
        quoteItemDao.deleteByProject(projectId)
        laborRecordDao.deleteByProject(projectId)
        quickNoteDao.deleteByProject(projectId)

        for (contactEntity in projectContactDao.getAllOrdered()) {
            val contact = contactEntity.toDomain()
            if (contact.projectId == projectId) {
                projectContactDao.deleteWithLinks(contactEntity.id)
            } else if (projectId in contact.relatedProjectIds) {
                val updated = contact.copy(
                    relatedProjectIds = contact.relatedProjectIds.filter { it != projectId },
                )
                projectContactDao.upsertWithLinks(
                    entity = updated.toEntity(position = contactEntity.position),
                    links = updated.toLinkEntities(),
                )
            }
        }
        projectContactDao.deleteLinksByProject(projectId)

        filterOpaqueProjectList(
            opaqueDao = opaqueDao,
            key = KEY_HISTORY_RECORDS,
            serializer = HistoryRecord.serializer(),
            keep = { it.projectId != projectId },
        )
        filterOpaqueProjectList(
            opaqueDao = opaqueDao,
            key = KEY_WAREHOUSE_MOVEMENTS,
            serializer = ProjectWarehouseMovement.serializer(),
            keep = { it.projectId != projectId },
        )
        filterOpaqueProjectList(
            opaqueDao = opaqueDao,
            key = KEY_MATERIAL_SHEET_DRAFTS,
            serializer = MaterialSheetDraft.serializer(),
            keep = { it.projectId != projectId },
        )

        projectDao.deleteById(projectId)

        DeletedProjectAttachments(
            photoFileNames = candidatePhotos.filter { comparisonKey(it) !in survivingPhotoKeys }.toSet(),
            drawingFileNames = candidateDrawings.filter { comparisonKey(it) !in survivingDrawingKeys }.toSet(),
            documentFileNames = candidateDocuments.filter { comparisonKey(it) !in survivingDocumentKeys }.toSet(),
            quickNoteAttachmentFileNames = candidateQuickNoteFiles
                .filter { comparisonKey(it) !in survivingQuickNoteKeys }
                .toSet(),
        )
    }

    suspend fun getConstructionMethodAttachmentFileNames(): Set<String> = database.withTransaction {
        readConstructionMethods(database.backupOpaqueCollectionDao())
            .flatMap { method -> (method.attachments + method.tutorialAttachments).map { it.fileName } }
            .filter { it.isNotBlank() }
            .toSet()
    }

    suspend fun unlinkDeletedDocument(projectId: String, documentId: String) = database.withTransaction {
        val projectDao = database.projectDao()
        val projectEntity = projectDao.getById(projectId)
        if (projectEntity != null) {
            val project = projectEntity.toDomain()
            if (project.changeOrders.any { documentId in it.documentIDs }) {
                val updatedProject = project.copy(
                    changeOrders = project.changeOrders.map { changeOrder ->
                        if (documentId in changeOrder.documentIDs) {
                            changeOrder.copy(documentIDs = changeOrder.documentIDs.filter { it != documentId })
                        } else {
                            changeOrder
                        }
                    },
                )
                projectDao.upsert(updatedProject.toEntity(position = projectEntity.position))
            }
        }

        val financialDao = database.projectFinancialRecordDao()
        for (entity in financialDao.getByProject(projectId)) {
            val record = entity.toDomain()
            if (documentId in record.linkedDocumentIds) {
                val updated = record.copy(
                    linkedDocumentIds = record.linkedDocumentIds.filter { it != documentId },
                )
                financialDao.upsert(updated.toEntity(position = entity.position))
            }
        }

        val documentDao = database.projectDocumentDao()
        for (entity in documentDao.getByProject(projectId)) {
            val document = entity.toDomain()
            if (document.replacesDocumentId == documentId || document.replacedByDocumentId == documentId) {
                val updated = document.copy(
                    replacesDocumentId = document.replacesDocumentId?.takeIf { it != documentId },
                    replacedByDocumentId = document.replacedByDocumentId?.takeIf { it != documentId },
                )
                documentDao.upsert(updated.toEntity(position = entity.position))
            }
        }

        val opaqueDao = database.backupOpaqueCollectionDao()
        val rawMovements = OpaqueCollectionChunkStore.readPayload(opaqueDao, KEY_WAREHOUSE_MOVEMENTS)
        if (!rawMovements.isNullOrBlank()) {
            val serializer = ListSerializer(ProjectWarehouseMovement.serializer())
            val movements = runCatching {
                BackupJsonCodec.compactJson.decodeFromString(serializer, rawMovements)
            }.getOrNull()
            if (movements != null && movements.any { documentId in it.linkedDocumentIds }) {
                val updatedMovements = movements.map { movement ->
                    if (documentId in movement.linkedDocumentIds) {
                        movement.copy(
                            linkedDocumentIds = movement.linkedDocumentIds.filter { it != documentId },
                        )
                    } else {
                        movement
                    }
                }
                OpaqueCollectionChunkStore.writePayload(
                    dao = opaqueDao,
                    key = KEY_WAREHOUSE_MOVEMENTS,
                    payloadJson = BackupJsonCodec.compactJson.encodeToString(serializer, updatedMovements),
                )
            }
        }
    }

    suspend fun unlinkDeletedFinancialRecord(projectId: String, financialRecordId: String) = database.withTransaction {
        val documentDao = database.projectDocumentDao()
        for (entity in documentDao.getByProject(projectId)) {
            val document = entity.toDomain()
            if (document.linkedFinancialRecordId == financialRecordId) {
                val updated = document.copy(linkedFinancialRecordId = null)
                documentDao.upsert(updated.toEntity(position = entity.position))
            }
        }
    }

    fun observeHasAnyLocalData(): Flow<Boolean> {
        val primaryTablesHasData = combine(
            database.projectDao().observeCount(),
            database.dailyLogDao().observeCount(),
            database.siteTodoDao().observeCount(),
            database.progressTaskDao().observeCount(),
            database.projectContactDao().observeCount(),
        ) { projects, logs, todos, tasks, contacts ->
            projects > 0 || logs > 0 || todos > 0 || tasks > 0 || contacts > 0
        }
        val secondaryTablesHasData = combine(
            database.projectDrawingDao().observeCount(),
            database.projectDocumentDao().observeCount(),
            database.projectFinancialRecordDao().observeCount(),
            database.materialItemDao().observeCount(),
            database.quoteItemDao().observeCount(),
        ) { drawings, documents, financials, materials, quotes ->
            drawings > 0 || documents > 0 || financials > 0 || materials > 0 || quotes > 0
        }
        val trailingTablesHasData = combine(
            database.laborRecordDao().observeCount(),
            database.quickNoteDao().observeCount(),
        ) { labor, quickNotes ->
            labor > 0 || quickNotes > 0
        }
        val opaqueDao = database.backupOpaqueCollectionDao()
        val opaqueHasData = opaqueDao.observeAllKeys().map { keys ->
            if (keys.isEmpty()) return@map false
            val grouped = keys.groupBy { OpaqueCollectionChunkStore.primaryKeyFor(it) }
            grouped.any { (primaryKey, keysForGroup) ->
                if (primaryKey == KEY_LEGACY_DATE_PROVENANCE) {
                    false
                } else if (keysForGroup.any { it.startsWith("$primaryKey#chunk:") }) {
                    true
                } else {
                    val raw = opaqueDao.getByKey(primaryKey)?.payloadJson?.trim().orEmpty()
                    raw.isNotEmpty() && raw != "[]" && raw != "{}"
                }
            }
        }
        return combine(
            primaryTablesHasData,
            secondaryTablesHasData,
            trailingTablesHasData,
            opaqueHasData,
        ) { primary, secondary, trailing, opaque ->
            primary || secondary || trailing || opaque
        }.catch {
            emit(false)
        }
    }

    private suspend fun readConstructionMethods(opaqueDao: BackupOpaqueCollectionDao): List<ConstructionMethod> {
        val raw = OpaqueCollectionChunkStore.readPayload(opaqueDao, KEY_CONSTRUCTION_METHODS) ?: return emptyList()
        if (raw.isBlank()) return emptyList()
        return runCatching {
            BackupJsonCodec.compactJson.decodeFromString(ListSerializer(ConstructionMethod.serializer()), raw)
        }.getOrDefault(emptyList())
    }

    private suspend fun <T> filterOpaqueProjectList(
        opaqueDao: BackupOpaqueCollectionDao,
        key: String,
        serializer: KSerializer<T>,
        keep: (T) -> Boolean,
    ) {
        val raw = OpaqueCollectionChunkStore.readPayload(opaqueDao, key) ?: return
        if (raw.isBlank()) return
        val listSerializer = ListSerializer(serializer)
        val items = runCatching {
            BackupJsonCodec.compactJson.decodeFromString(listSerializer, raw)
        }.getOrNull() ?: return
        val filtered = items.filter(keep)
        if (filtered.size != items.size) {
            OpaqueCollectionChunkStore.writePayload(
                dao = opaqueDao,
                key = key,
                payloadJson = BackupJsonCodec.compactJson.encodeToString(listSerializer, filtered),
            )
        }
    }

    private fun comparisonKey(name: String): String =
        Normalizer.normalize(name.lowercase(Locale.US), Normalizer.Form.NFC)

    private fun <T> mergeById(
        existing: List<T>,
        incoming: List<T>,
        idSelector: (T) -> String,
    ): List<T> {
        val merged = LinkedHashMap<String, T>()
        for (item in existing) {
            merged[idSelector(item).lowercase(Locale.US)] = item
        }
        for (item in incoming) {
            merged[idSelector(item).lowercase(Locale.US)] = item
        }
        return merged.values.toList()
    }

    private companion object {
        const val KEY_HISTORY_RECORDS = "historyRecords"
        const val KEY_WAREHOUSE_MOVEMENTS = "projectWarehouseMovements"
        const val KEY_TEMPLATES = "templates"
        const val KEY_MATERIAL_PRICE_ENTRIES = "materialPriceEntries"
        const val KEY_MATERIAL_SHEET_DRAFTS = "materialSheetDrafts"
        const val KEY_SUPPLIER_PROFILES = "supplierProfiles"
        const val KEY_CONSTRUCTION_METHODS = "constructionMethods"
        const val KEY_USER_MATERIALS = "userMaterials"
        const val KEY_DELETED_USER_MATERIALS = "deletedUserMaterials"
        const val KEY_FAVORITE_MATERIAL_KEYS = "favoriteMaterialKeys"
        const val KEY_RECENT_MATERIAL_KEYS = "recentMaterialKeys"
        const val KEY_HIDDEN_PRESET_KEYS = "hiddenPresetKeys"
        const val KEY_LEGACY_DATE_PROVENANCE = "legacyDateProvenance"
    }
}
