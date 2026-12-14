package com.chengjinfang.sitekeeper.core.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject

@Serializable
data class ProjectChangeOrder(
    val id: String = randomSitekeeperUuid(),
    val title: String,
    val detail: String = "",
    val proposedAmount: DecimalText = DecimalText.EMPTY,
    val confirmedAmount: DecimalText = DecimalText.EMPTY,
    val requester: String = "",
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val confirmationState: ProjectChangeOrderConfirmationState = ProjectChangeOrderConfirmationState.DRAFT,
    val confirmedBy: String = "",
    val confirmedAt: BusinessDateText? = null,
    val confirmationNote: String = "",
    val documentIDs: List<String> = emptyList(),
)

@Serializable(with = ProjectSerializer::class)
data class Project(
    val id: String = randomSitekeeperUuid(),
    val name: String,
    val location: String = "",
    val status: ProjectStatus = ProjectStatus.ACTIVE,
    val customerName: String = "",
    val customerPhone: String = "",
    val startDate: BusinessDateText = BusinessDateText.EMPTY,
    val expectedEndDate: BusinessDateText = BusinessDateText.EMPTY,
    val managerName: String = "",
    val contractAmount: DecimalText = DecimalText.EMPTY,
    val paidAmount: DecimalText = DecimalText.EMPTY,
    val paymentStatus: PaymentStatus = PaymentStatus.UNPAID,
    val materialCost: DecimalText = DecimalText.EMPTY,
    val laborCost: DecimalText = DecimalText.EMPTY,
    val requiredDocumentCategories: List<ProjectDocumentCategory> =
        ProjectDocumentCategory.defaultConstructionArchiveRequirements,
    val paymentPlans: List<ProjectPaymentPlan> = emptyList(),
    val changeOrders: List<ProjectChangeOrder> = emptyList(),
    val businessQuoteVersion: String? = null,
)

object ProjectSerializer : KSerializer<Project> {
    @Serializable
    private data class Surrogate(
        val id: String = randomSitekeeperUuid(),
        val name: String,
        val location: String = "",
        val status: ProjectStatus = ProjectStatus.ACTIVE,
        val customerName: String = "",
        val customerPhone: String = "",
        val startDate: BusinessDateText = BusinessDateText.EMPTY,
        val expectedEndDate: BusinessDateText = BusinessDateText.EMPTY,
        val managerName: String = "",
        val contractAmount: DecimalText = DecimalText.EMPTY,
        val paidAmount: DecimalText = DecimalText.EMPTY,
        val paymentStatus: PaymentStatus = PaymentStatus.UNPAID,
        val materialCost: DecimalText = DecimalText.EMPTY,
        val laborCost: DecimalText = DecimalText.EMPTY,
        val requiredDocumentCategories: List<ProjectDocumentCategory> = emptyList(),
        val paymentPlans: List<ProjectPaymentPlan> = emptyList(),
        val changeOrders: List<ProjectChangeOrder> = emptyList(),
        val businessQuoteVersion: String? = null,
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): Project {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, Surrogate.serializer())
        return Project(
            id = raw.id,
            name = raw.name,
            location = raw.location,
            status = raw.status,
            customerName = raw.customerName,
            customerPhone = raw.customerPhone,
            startDate = raw.startDate,
            expectedEndDate = raw.expectedEndDate,
            managerName = raw.managerName,
            contractAmount = raw.contractAmount,
            paidAmount = raw.paidAmount,
            paymentStatus = raw.paymentStatus,
            materialCost = raw.materialCost,
            laborCost = raw.laborCost,
            requiredDocumentCategories = ProjectDocumentCategory.normalizedConstructionArchiveRequirements(
                raw.requiredDocumentCategories,
            ),
            paymentPlans = raw.paymentPlans,
            changeOrders = raw.changeOrders,
            businessQuoteVersion = raw.businessQuoteVersion,
        )
    }

    override fun serialize(encoder: Encoder, value: Project) {
        val surrogate = Surrogate(
            id = value.id,
            name = value.name,
            location = value.location,
            status = value.status,
            customerName = value.customerName,
            customerPhone = value.customerPhone,
            startDate = value.startDate,
            expectedEndDate = value.expectedEndDate,
            managerName = value.managerName,
            contractAmount = value.contractAmount,
            paidAmount = value.paidAmount,
            paymentStatus = value.paymentStatus,
            materialCost = value.materialCost,
            laborCost = value.laborCost,
            requiredDocumentCategories = ProjectDocumentCategory.normalizedConstructionArchiveRequirements(
                value.requiredDocumentCategories,
            ),
            paymentPlans = value.paymentPlans,
            changeOrders = value.changeOrders,
            businessQuoteVersion = value.businessQuoteVersion,
        )
        if (encoder is JsonEncoder) {
            val rawObject = BackupJsonCodec.encodingJson(encoder.json)
                .encodeToJsonElement(Surrogate.serializer(), surrogate).jsonObject
            val filtered = JsonObject(
                rawObject.filterKeys { key ->
                    when (key) {
                        "paymentPlans" -> value.paymentPlans.isNotEmpty()
                        "changeOrders" -> value.changeOrders.isNotEmpty()
                        else -> true
                    }
                },
            )
            encoder.encodeJsonElement(filtered)
        } else {
            encoder.encodeSerializableValue(Surrogate.serializer(), surrogate)
        }
    }
}

@Serializable
data class LogPhoto(
    val id: String = randomSitekeeperUuid(),
    val fileName: String,
    val note: String = "",
    val tag: PhotoTag = PhotoTag.GENERAL,
    val sourcePhotoID: String? = null,
)

@Serializable
data class DailyLog(
    val id: String = randomSitekeeperUuid(),
    val date: BusinessDateText,
    val weather: String = "",
    val content: String = "",
    val workers: DecimalText = DecimalText.EMPTY,
    val photoFileName: String? = null,
    val photos: List<LogPhoto> = emptyList(),
    val safety: String = "",
    val materials: String = "",
    val tomorrowPlan: String = "",
    val qualityIssue: String = "",
    val rectification: String = "",
    val confirmer: String = "",
    val linkedConstructionMethodIDs: List<String> = emptyList(),
    val projectId: String? = null,
) {
    val photoAttachments: List<LogPhoto>
        get() {
            val legacy = photoFileName
            if (legacy != null && photos.none { it.fileName == legacy }) {
                return listOf(LogPhoto(fileName = legacy)) + photos
            }
            return photos
        }

    val allPhotoFileNames: List<String>
        get() = photoAttachments.map { it.fileName }
}

@Serializable
data class SiteTodoReviewRecord(
    val id: String = randomSitekeeperUuid(),
    val outcome: SiteTodoReviewOutcome,
    val reviewedAt: BusinessDateText,
    val reviewer: String,
    val note: String,
)

@Serializable
data class SiteTodoReview(
    val status: SiteTodoReviewStatus = SiteTodoReviewStatus.RECTIFYING,
    val reviewer: String = "",
    val history: List<SiteTodoReviewRecord> = emptyList(),
    val pendingNote: String? = null,
) {
    val canDisable: Boolean
        get() = history.isEmpty() && status != SiteTodoReviewStatus.CLOSED

    val hasValidClosure: Boolean
        get() {
            if (status != SiteTodoReviewStatus.CLOSED) return false
            val last = history.lastOrNull() ?: return false
            return last.outcome == SiteTodoReviewOutcome.PASSED &&
                last.reviewedAt.isResolved &&
                last.reviewer.trim().isNotEmpty()
        }
}

@Serializable(with = SiteTodoSerializer::class)
data class SiteTodo(
    val id: String = randomSitekeeperUuid(),
    val title: String = "",
    val owner: String = "",
    val dueDate: BusinessDateText = BusinessDateText.EMPTY,
    val priority: TodoPriority = TodoPriority.MEDIUM,
    val issueType: TodoIssueType = TodoIssueType.GENERAL,
    val drawingIssueLocation: String = "",
    val drawingIssueLayerOrPage: String = "",
    val drawingIssueMeasurement: String = "",
    val drawingIssueCloseEvidence: String = "",
    val rectificationBeforePhotoFileName: String? = null,
    val rectificationAfterPhotoFileName: String? = null,
    val isDone: Boolean = false,
    val completedAt: BusinessDateText? = null,
    val review: SiteTodoReview? = null,
    val note: String = "",
    val linkedConstructionMethodIDs: List<String> = emptyList(),
    val projectId: String? = null,
) {
    fun normalizedReviewCompletion(): SiteTodo {
        val currentReview = review ?: return this
        val validClosure = currentReview.hasValidClosure
        val normalizedStatus = if (currentReview.status == SiteTodoReviewStatus.CLOSED && !validClosure) {
            SiteTodoReviewStatus.RECTIFYING
        } else {
            currentReview.status
        }
        return copy(
            isDone = validClosure,
            completedAt = if (validClosure) currentReview.history.lastOrNull()?.reviewedAt else null,
            review = currentReview.copy(status = normalizedStatus),
        )
    }
}

object SiteTodoSerializer : KSerializer<SiteTodo> {
    @Serializable
    private data class Surrogate(
        val id: String = randomSitekeeperUuid(),
        val title: String = "",
        val owner: String = "",
        val dueDate: BusinessDateText = BusinessDateText.EMPTY,
        val priority: TodoPriority = TodoPriority.MEDIUM,
        val issueType: TodoIssueType = TodoIssueType.GENERAL,
        val drawingIssueLocation: String = "",
        val drawingIssueLayerOrPage: String = "",
        val drawingIssueMeasurement: String = "",
        val drawingIssueCloseEvidence: String = "",
        val rectificationBeforePhotoFileName: String? = null,
        val rectificationAfterPhotoFileName: String? = null,
        val isDone: Boolean = false,
        val completedAt: BusinessDateText? = null,
        val review: SiteTodoReview? = null,
        val note: String = "",
        val linkedConstructionMethodIDs: List<String> = emptyList(),
        val projectId: String? = null,
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): SiteTodo {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, Surrogate.serializer())
        return SiteTodo(
            id = raw.id,
            title = raw.title,
            owner = raw.owner,
            dueDate = raw.dueDate,
            priority = raw.priority,
            issueType = raw.issueType,
            drawingIssueLocation = raw.drawingIssueLocation,
            drawingIssueLayerOrPage = raw.drawingIssueLayerOrPage,
            drawingIssueMeasurement = raw.drawingIssueMeasurement,
            drawingIssueCloseEvidence = raw.drawingIssueCloseEvidence,
            rectificationBeforePhotoFileName = raw.rectificationBeforePhotoFileName,
            rectificationAfterPhotoFileName = raw.rectificationAfterPhotoFileName,
            isDone = raw.isDone,
            completedAt = raw.completedAt,
            review = raw.review,
            note = raw.note,
            linkedConstructionMethodIDs = raw.linkedConstructionMethodIDs,
            projectId = raw.projectId,
        ).normalizedReviewCompletion()
    }

    override fun serialize(encoder: Encoder, value: SiteTodo) {
        val normalized = value.normalizedReviewCompletion()
        val surrogate = Surrogate(
            id = normalized.id,
            title = normalized.title,
            owner = normalized.owner,
            dueDate = normalized.dueDate,
            priority = normalized.priority,
            issueType = normalized.issueType,
            drawingIssueLocation = normalized.drawingIssueLocation,
            drawingIssueLayerOrPage = normalized.drawingIssueLayerOrPage,
            drawingIssueMeasurement = normalized.drawingIssueMeasurement,
            drawingIssueCloseEvidence = normalized.drawingIssueCloseEvidence,
            rectificationBeforePhotoFileName = normalized.rectificationBeforePhotoFileName,
            rectificationAfterPhotoFileName = normalized.rectificationAfterPhotoFileName,
            isDone = normalized.isDone,
            completedAt = normalized.completedAt,
            review = normalized.review,
            note = normalized.note,
            linkedConstructionMethodIDs = normalized.linkedConstructionMethodIDs,
            projectId = normalized.projectId,
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, Surrogate.serializer(), surrogate)
    }
}

@Serializable
data class HistoryRecord(
    val id: String = randomSitekeeperUuid(),
    val tool: String = "",
    val input: String = "",
    val result: String = "",
    val date: BusinessDateText = BusinessDateText.EMPTY,
    val projectId: String? = null,
)

@Serializable
data class ProgressTask(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val title: String,
    val startDate: BusinessDateText,
    val dueDate: BusinessDateText,
    val completion: Double,
    val note: String = "",
) {
    val clampedCompletion: Double
        get() = completion.coerceIn(0.0, 1.0)
}

@Serializable(with = ProjectContactSerializer::class)
data class ProjectContact(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val relatedProjectIds: List<String> = emptyList(),
    val name: String = "",
    val role: ProjectContactRole = ProjectContactRole.OWNER,
    val company: String = "",
    val phone: String = "",
    val note: String = "",
) {
    val allProjectIDs: List<String>
        get() = listOf(projectId) + relatedProjectIds.filter { it != projectId }

    fun isLinked(projectId: String): Boolean =
        this.projectId == projectId || projectId in relatedProjectIds
}

object ProjectContactSerializer : KSerializer<ProjectContact> {
    @Serializable
    private data class Surrogate(
        val id: String = randomSitekeeperUuid(),
        val projectId: String,
        val relatedProjectIds: List<String> = emptyList(),
        val name: String = "",
        val role: ProjectContactRole = ProjectContactRole.OWNER,
        val company: String = "",
        val phone: String = "",
        val note: String = "",
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): ProjectContact {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, Surrogate.serializer())
        return ProjectContact(
            id = raw.id,
            projectId = raw.projectId,
            relatedProjectIds = normalizeRelatedIds(raw.relatedProjectIds, raw.projectId),
            name = raw.name,
            role = raw.role,
            company = raw.company,
            phone = raw.phone,
            note = raw.note,
        )
    }

    override fun serialize(encoder: Encoder, value: ProjectContact) {
        val surrogate = Surrogate(
            id = value.id,
            projectId = value.projectId,
            relatedProjectIds = normalizeRelatedIds(value.relatedProjectIds, value.projectId),
            name = value.name,
            role = value.role,
            company = value.company,
            phone = value.phone,
            note = value.note,
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, Surrogate.serializer(), surrogate)
    }

    private fun normalizeRelatedIds(ids: List<String>, primaryProjectId: String): List<String> {
        val seen = LinkedHashSet<String>()
        for (id in ids) {
            if (id != primaryProjectId) {
                seen.add(id)
            }
        }
        return seen.toList()
    }
}

@Serializable
data class ProjectDrawing(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val name: String = "",
    val drawingNumber: String = "",
    val discipline: String = "",
    val floorArea: String = "",
    val fileName: String = "",
    val fileType: String = "",
    val version: String = "V1",
    val isCurrentVersion: Boolean = true,
    val issuedAt: BusinessDateText = BusinessDateText.EMPTY,
    val receiver: String = "",
    val relatedLogDate: BusinessDateText = BusinessDateText.EMPTY,
    val linkedTodoIDs: List<String> = emptyList(),
    val linkedLogIDs: List<String> = emptyList(),
    val linkedDocumentIDs: List<String> = emptyList(),
    val issueStatus: DrawingIssueStatus = DrawingIssueStatus.NONE,
    val issueNote: String = "",
    val fileAvailabilityStatus: ProjectDrawingFileAvailabilityStatus =
        ProjectDrawingFileAvailabilityStatus.UNKNOWN,
    val fileAvailabilityCheckedAt: BusinessDateText = BusinessDateText.EMPTY,
    val externalOpenFailureReason: String = "",
    val externalOpenFailedAt: BusinessDateText = BusinessDateText.EMPTY,
    val importedAt: BusinessDateText = BusinessDateText.EMPTY,
    val note: String = "",
)

@Serializable
data class ProjectDocumentStatusHistoryEntry(
    val id: String = randomSitekeeperUuid(),
    val fromStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
    val toStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
    val operatorName: String = "",
    val changedAt: BusinessDateText = BusinessDateText.EMPTY,
    val reason: String = "",
)

@Serializable(with = ProjectDocumentSerializer::class)
data class ProjectDocument(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val title: String = "",
    val category: ProjectDocumentCategory = ProjectDocumentCategory.CONSTRUCTION,
    val fileName: String = "",
    val fileType: String = "pdf",
    val pageCount: Int = 1,
    val amount: DecimalText = DecimalText.EMPTY,
    val linkedFinancialRecordId: String? = null,
    val linkedConstructionMethodIDs: List<String> = emptyList(),
    val submissionStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
    val responsiblePerson: String = "",
    val formedAt: BusinessDateText = BusinessDateText.EMPTY,
    val archiveNumber: String = "",
    val workSection: String = "",
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val note: String = "",
    val statusHistory: List<ProjectDocumentStatusHistoryEntry> = emptyList(),
    val versionNumber: Int = 1,
    val versionState: ProjectDocumentVersionState = ProjectDocumentVersionState.CURRENT,
    val replacesDocumentId: String? = null,
    val replacedByDocumentId: String? = null,
)

object ProjectDocumentSerializer : KSerializer<ProjectDocument> {
    @Serializable
    private data class Surrogate(
        val id: String = randomSitekeeperUuid(),
        val projectId: String,
        val title: String = "",
        val category: ProjectDocumentCategory = ProjectDocumentCategory.CONSTRUCTION,
        val fileName: String = "",
        val fileType: String = "pdf",
        val pageCount: Int = 1,
        val amount: DecimalText = DecimalText.EMPTY,
        val linkedFinancialRecordId: String? = null,
        val linkedConstructionMethodIDs: List<String> = emptyList(),
        val submissionStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
        val responsiblePerson: String = "",
        val formedAt: BusinessDateText = BusinessDateText.EMPTY,
        val archiveNumber: String = "",
        val workSection: String = "",
        val createdAt: BusinessDateText = BusinessDateText.EMPTY,
        val note: String = "",
        val statusHistory: List<ProjectDocumentStatusHistoryEntry> = emptyList(),
        val versionNumber: Int = 1,
        val versionState: ProjectDocumentVersionState = ProjectDocumentVersionState.CURRENT,
        val replacesDocumentId: String? = null,
        val replacedByDocumentId: String? = null,
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): ProjectDocument {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, Surrogate.serializer())
        return ProjectDocument(
            id = raw.id,
            projectId = raw.projectId,
            title = raw.title,
            category = raw.category,
            fileName = raw.fileName,
            fileType = raw.fileType,
            pageCount = raw.pageCount,
            amount = raw.amount,
            linkedFinancialRecordId = raw.linkedFinancialRecordId,
            linkedConstructionMethodIDs = raw.linkedConstructionMethodIDs,
            submissionStatus = raw.submissionStatus,
            responsiblePerson = raw.responsiblePerson,
            formedAt = raw.formedAt,
            archiveNumber = raw.archiveNumber,
            workSection = raw.workSection,
            createdAt = raw.createdAt,
            note = raw.note,
            statusHistory = raw.statusHistory,
            versionNumber = maxOf(1, raw.versionNumber),
            versionState = raw.versionState,
            replacesDocumentId = raw.replacesDocumentId?.takeIf { it != raw.id },
            replacedByDocumentId = raw.replacedByDocumentId?.takeIf { it != raw.id },
        )
    }

    override fun serialize(encoder: Encoder, value: ProjectDocument) {
        val surrogate = Surrogate(
            id = value.id,
            projectId = value.projectId,
            title = value.title,
            category = value.category,
            fileName = value.fileName,
            fileType = value.fileType,
            pageCount = value.pageCount,
            amount = value.amount,
            linkedFinancialRecordId = value.linkedFinancialRecordId,
            linkedConstructionMethodIDs = value.linkedConstructionMethodIDs,
            submissionStatus = value.submissionStatus,
            responsiblePerson = value.responsiblePerson,
            formedAt = value.formedAt,
            archiveNumber = value.archiveNumber,
            workSection = value.workSection,
            createdAt = value.createdAt,
            note = value.note,
            statusHistory = value.statusHistory,
            versionNumber = maxOf(1, value.versionNumber),
            versionState = value.versionState,
            replacesDocumentId = value.replacesDocumentId?.takeIf { it != value.id },
            replacedByDocumentId = value.replacedByDocumentId?.takeIf { it != value.id },
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, Surrogate.serializer(), surrogate)
    }
}

@Serializable
data class ProjectWarehouseMovement(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val date: BusinessDateText = BusinessDateText.EMPTY,
    val movementType: WarehouseMovementType = WarehouseMovementType.INBOUND,
    val materialName: String = "",
    val specification: String = "",
    val unit: String = "",
    val quantity: DecimalText = DecimalText.EMPTY,
    val counterparty: String = "",
    val handler: String = "",
    val note: String = "",
    val linkedDocumentIds: List<String> = emptyList(),
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val origin: BusinessRecordOrigin? = null,
)
