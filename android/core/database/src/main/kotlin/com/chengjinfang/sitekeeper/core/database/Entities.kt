package com.chengjinfang.sitekeeper.core.database

import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.LaborRecord
import com.chengjinfang.sitekeeper.core.model.MaterialItem
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectContact
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.QuickNote
import com.chengjinfang.sitekeeper.core.model.QuoteItem
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import kotlinx.serialization.KSerializer

private fun <T> encodePayload(serializer: KSerializer<T>, value: T): String =
    BackupJsonCodec.compactJson.encodeToString(serializer, value)

private fun <T> decodePayload(serializer: KSerializer<T>, payloadJson: String): T =
    BackupJsonCodec.compactJson.decodeFromString(serializer, payloadJson)

@Entity(
    tableName = "projects",
    indices = [
        Index(value = ["startDateSortKey", "id"]),
        Index(value = ["statusRaw"]),
        Index(value = ["position"]),
    ],
)
data class ProjectEntity(
    @PrimaryKey val id: String,
    val name: String,
    val location: String,
    val statusRaw: String,
    val customerName: String,
    val customerPhone: String,
    val startDateSortKey: String,
    val expectedEndDateSortKey: String,
    val managerName: String,
    val contractAmountText: String,
    val paidAmountText: String,
    val paymentStatusRaw: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): Project = decodePayload(Project.serializer(), payloadJson)
}

fun Project.toEntity(position: Int = 0): ProjectEntity = ProjectEntity(
    id = id,
    name = name,
    location = location,
    statusRaw = status.rawValue,
    customerName = customerName,
    customerPhone = customerPhone,
    startDateSortKey = startDate.sortKey,
    expectedEndDateSortKey = expectedEndDate.sortKey,
    managerName = managerName,
    contractAmountText = contractAmount.rawText,
    paidAmountText = paidAmount.rawText,
    paymentStatusRaw = paymentStatus.rawValue,
    payloadJson = encodePayload(Project.serializer(), this),
    position = position,
)

@Entity(
    tableName = "daily_logs",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["dateSortKey", "id"]),
    ],
)
data class DailyLogEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val dateSortKey: String,
    val weather: String,
    val content: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): DailyLog = decodePayload(DailyLog.serializer(), payloadJson)
}

fun DailyLog.toEntity(position: Int = 0): DailyLogEntity = DailyLogEntity(
    id = id,
    projectId = projectId,
    dateSortKey = date.sortKey,
    weather = weather,
    content = content,
    payloadJson = encodePayload(DailyLog.serializer(), this),
    position = position,
)

@Entity(
    tableName = "site_todos",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["isDone", "dueDateSortKey"]),
    ],
)
data class SiteTodoEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val title: String,
    val dueDateSortKey: String,
    val priorityRaw: String,
    val issueTypeRaw: String,
    val isDone: Boolean,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): SiteTodo = decodePayload(SiteTodo.serializer(), payloadJson)
}

fun SiteTodo.toEntity(position: Int = 0): SiteTodoEntity = SiteTodoEntity(
    id = id,
    projectId = projectId,
    title = title,
    dueDateSortKey = dueDate.sortKey,
    priorityRaw = priority.rawValue,
    issueTypeRaw = issueType.rawValue,
    isDone = isDone,
    payloadJson = encodePayload(SiteTodo.serializer(), this),
    position = position,
)

@Entity(
    tableName = "progress_tasks",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["dueDateSortKey"]),
    ],
)
data class ProgressTaskEntity(
    @PrimaryKey val id: String,
    val projectId: String,
    val title: String,
    val startDateSortKey: String,
    val dueDateSortKey: String,
    val completion: Double,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): ProgressTask = decodePayload(ProgressTask.serializer(), payloadJson)
}

fun ProgressTask.toEntity(position: Int = 0): ProgressTaskEntity = ProgressTaskEntity(
    id = id,
    projectId = projectId,
    title = title,
    startDateSortKey = startDate.sortKey,
    dueDateSortKey = dueDate.sortKey,
    completion = completion,
    payloadJson = encodePayload(ProgressTask.serializer(), this),
    position = position,
)

@Entity(
    tableName = "project_contacts",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["roleRaw"]),
    ],
)
data class ProjectContactEntity(
    @PrimaryKey val id: String,
    val projectId: String,
    val name: String,
    val roleRaw: String,
    val company: String,
    val phone: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): ProjectContact = decodePayload(ProjectContact.serializer(), payloadJson)
}

fun ProjectContact.toEntity(position: Int = 0): ProjectContactEntity = ProjectContactEntity(
    id = id,
    projectId = projectId,
    name = name,
    roleRaw = role.rawValue,
    company = company,
    phone = phone,
    payloadJson = encodePayload(ProjectContact.serializer(), this),
    position = position,
)

@Entity(
    tableName = "project_contact_links",
    primaryKeys = ["contactId", "projectId"],
    foreignKeys = [
        ForeignKey(
            entity = ProjectContactEntity::class,
            parentColumns = ["id"],
            childColumns = ["contactId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
    indices = [Index(value = ["projectId"])],
)
data class ProjectContactLinkEntity(
    val contactId: String,
    val projectId: String,
    val isPrimary: Boolean,
    val position: Int,
)

fun ProjectContact.toLinkEntities(): List<ProjectContactLinkEntity> =
    allProjectIDs.mapIndexed { idx, linkedProjectId ->
        ProjectContactLinkEntity(
            contactId = id,
            projectId = linkedProjectId,
            isPrimary = linkedProjectId == projectId,
            position = idx,
        )
    }

@Entity(
    tableName = "project_drawings",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["importedAtSortKey"]),
    ],
)
data class ProjectDrawingEntity(
    @PrimaryKey val id: String,
    val projectId: String,
    val name: String,
    val drawingNumber: String,
    val fileName: String,
    val fileType: String,
    val issueStatusRaw: String,
    val importedAtSortKey: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): ProjectDrawing = decodePayload(ProjectDrawing.serializer(), payloadJson)
}

fun ProjectDrawing.toEntity(position: Int = 0): ProjectDrawingEntity = ProjectDrawingEntity(
    id = id,
    projectId = projectId,
    name = name,
    drawingNumber = drawingNumber,
    fileName = fileName,
    fileType = fileType,
    issueStatusRaw = issueStatus.rawValue,
    importedAtSortKey = importedAt.sortKey,
    payloadJson = encodePayload(ProjectDrawing.serializer(), this),
    position = position,
)

@Entity(
    tableName = "project_documents",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["submissionStatusRaw"]),
        Index(value = ["createdAtSortKey"]),
    ],
)
data class ProjectDocumentEntity(
    @PrimaryKey val id: String,
    val projectId: String,
    val title: String,
    val categoryRaw: String,
    val fileName: String,
    val submissionStatusRaw: String,
    val versionStateRaw: String,
    val createdAtSortKey: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): ProjectDocument = decodePayload(ProjectDocument.serializer(), payloadJson)
}

fun ProjectDocument.toEntity(position: Int = 0): ProjectDocumentEntity = ProjectDocumentEntity(
    id = id,
    projectId = projectId,
    title = title,
    categoryRaw = category.rawValue,
    fileName = fileName,
    submissionStatusRaw = submissionStatus.rawValue,
    versionStateRaw = versionState.rawValue,
    createdAtSortKey = createdAt.sortKey,
    payloadJson = encodePayload(ProjectDocument.serializer(), this),
    position = position,
)

@Entity(
    tableName = "project_financial_records",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["dateSortKey", "id"]),
        Index(value = ["statusRaw"]),
    ],
)
data class ProjectFinancialRecordEntity(
    @PrimaryKey val id: String,
    val projectId: String,
    val dateSortKey: String,
    val directionRaw: String,
    val categoryRaw: String,
    val amountText: String,
    val statusRaw: String,
    val dueDateSortKey: String,
    val reminderStatusRaw: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): ProjectFinancialRecord = decodePayload(ProjectFinancialRecord.serializer(), payloadJson)
}

fun ProjectFinancialRecord.toEntity(position: Int = 0): ProjectFinancialRecordEntity =
    ProjectFinancialRecordEntity(
        id = id,
        projectId = projectId,
        dateSortKey = date.sortKey,
        directionRaw = direction.rawValue,
        categoryRaw = category.rawValue,
        amountText = amount.rawText,
        statusRaw = status.rawValue,
        dueDateSortKey = dueDate.sortKey,
        reminderStatusRaw = reminderStatus.rawValue,
        payloadJson = encodePayload(ProjectFinancialRecord.serializer(), this),
        position = position,
    )

@Entity(
    tableName = "material_items",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["purchaseStatusRaw"]),
    ],
)
data class MaterialItemEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val name: String,
    val purchaseStatusRaw: String,
    val arrivalDateSortKey: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): MaterialItem = decodePayload(MaterialItem.serializer(), payloadJson)
}

fun MaterialItem.toEntity(position: Int = 0): MaterialItemEntity = MaterialItemEntity(
    id = id,
    projectId = projectId,
    name = name,
    purchaseStatusRaw = purchaseStatus.rawValue,
    arrivalDateSortKey = arrivalDate.sortKey,
    payloadJson = encodePayload(MaterialItem.serializer(), this),
    position = position,
)

@Entity(
    tableName = "quote_items",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["statusRaw"]),
    ],
)
data class QuoteItemEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val name: String,
    val versionName: String,
    val statusRaw: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): QuoteItem = decodePayload(QuoteItem.serializer(), payloadJson)
}

fun QuoteItem.toEntity(position: Int = 0): QuoteItemEntity = QuoteItemEntity(
    id = id,
    projectId = projectId,
    name = name,
    versionName = versionName,
    statusRaw = status.rawValue,
    payloadJson = encodePayload(QuoteItem.serializer(), this),
    position = position,
)

@Entity(
    tableName = "labor_records",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["dateSortKey", "id"]),
    ],
)
data class LaborRecordEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val dateSortKey: String,
    val workType: String,
    val teamName: String,
    val isSettled: Boolean,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): LaborRecord = decodePayload(LaborRecord.serializer(), payloadJson)
}

fun LaborRecord.toEntity(position: Int = 0): LaborRecordEntity = LaborRecordEntity(
    id = id,
    projectId = projectId,
    dateSortKey = date.sortKey,
    workType = workType,
    teamName = teamName,
    isSettled = isSettled,
    payloadJson = encodePayload(LaborRecord.serializer(), this),
    position = position,
)

@Entity(
    tableName = "quick_notes",
    indices = [
        Index(value = ["projectId"]),
        Index(value = ["updatedAtSortKey"]),
    ],
)
data class QuickNoteEntity(
    @PrimaryKey val id: String,
    val projectId: String?,
    val title: String,
    val content: String,
    val createdAtSortKey: String,
    val updatedAtSortKey: String,
    val payloadJson: String,
    val position: Int,
) {
    fun toDomain(): QuickNote = decodePayload(QuickNote.serializer(), payloadJson)
}

fun QuickNote.toEntity(position: Int = 0): QuickNoteEntity = QuickNoteEntity(
    id = id,
    projectId = projectId,
    title = title,
    content = content,
    createdAtSortKey = createdAt.sortKey,
    updatedAtSortKey = updatedAt.sortKey,
    payloadJson = encodePayload(QuickNote.serializer(), this),
    position = position,
)

@Entity(tableName = "backup_opaque_collections")
data class BackupOpaqueCollectionEntity(
    @PrimaryKey val collectionKey: String,
    val payloadJson: String,
)
