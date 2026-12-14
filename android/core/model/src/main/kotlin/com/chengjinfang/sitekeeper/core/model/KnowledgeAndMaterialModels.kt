package com.chengjinfang.sitekeeper.core.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

@Serializable
data class QuickNoteAttachment(
    val id: String = randomSitekeeperUuid(),
    val kind: String = QuickNoteAttachmentKind.PHOTO.rawValue,
    val fileName: String,
    val originalName: String = "",
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val durationSeconds: Double? = null,
) {
    constructor(
        id: String = randomSitekeeperUuid(),
        kind: QuickNoteAttachmentKind,
        fileName: String,
        originalName: String = "",
        createdAt: BusinessDateText = BusinessDateText.EMPTY,
        durationSeconds: Double? = null,
    ) : this(
        id = id,
        kind = kind.rawValue,
        fileName = fileName,
        originalName = originalName,
        createdAt = createdAt,
        durationSeconds = durationSeconds,
    )

    val attachmentKind: QuickNoteAttachmentKind
        get() = QuickNoteAttachmentKind.fromRawOrDefault(kind)

    val displayName: String
        get() = originalName.ifEmpty { fileName }
}

@Serializable(with = QuickNoteSerializer::class)
data class QuickNote(
    val id: String = randomSitekeeperUuid(),
    val title: String = "",
    val content: String = "",
    val projectId: String? = null,
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val updatedAt: BusinessDateText = createdAt,
    val attachments: List<QuickNoteAttachment> = emptyList(),
)

object QuickNoteSerializer : KSerializer<QuickNote> {
    @Serializable
    private data class Surrogate(
        val id: String = randomSitekeeperUuid(),
        val title: String = "",
        val content: String = "",
        val projectId: String? = null,
        val createdAt: BusinessDateText = BusinessDateText.EMPTY,
        val updatedAt: BusinessDateText? = null,
        val attachments: List<QuickNoteAttachment> = emptyList(),
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): QuickNote {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, Surrogate.serializer())
        return QuickNote(
            id = raw.id,
            title = raw.title,
            content = raw.content,
            projectId = raw.projectId,
            createdAt = raw.createdAt,
            updatedAt = raw.updatedAt ?: raw.createdAt,
            attachments = raw.attachments,
        )
    }

    override fun serialize(encoder: Encoder, value: QuickNote) {
        val surrogate = Surrogate(
            id = value.id,
            title = value.title,
            content = value.content,
            projectId = value.projectId,
            createdAt = value.createdAt,
            updatedAt = value.updatedAt,
            attachments = value.attachments,
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, Surrogate.serializer(), surrogate)
    }
}

@Serializable
data class MaterialPriceEntry(
    val id: String = randomSitekeeperUuid(),
    val name: String = "",
    val specification: String = "",
    val brand: String = "",
    val unit: String = "",
    val referencePrice: DecimalText = DecimalText.EMPTY,
    val supplier: String = "",
    val category: String = "",
    val note: String = "",
    val updatedAt: BusinessDateText = BusinessDateText.EMPTY,
)

@Serializable
data class MaterialSheetDraftItem(
    val id: String = randomSitekeeperUuid(),
    val name: String = "",
    val specification: String = "",
    val unit: String = "",
    val quantity: DecimalText = DecimalText.EMPTY,
    val unitPrice: DecimalText = DecimalText.EMPTY,
    val laborCost: DecimalText = DecimalText.EMPTY,
    val supplier: String = "",
    val usageLocation: String = "",
    val note: String = "",
    @Serializable(with = Base64ByteArraySerializer::class)
    val attachmentData: ByteArray? = null,
    val attachmentFileName: String? = null,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is MaterialSheetDraftItem) return false
        return id == other.id &&
            name == other.name &&
            specification == other.specification &&
            unit == other.unit &&
            quantity == other.quantity &&
            unitPrice == other.unitPrice &&
            laborCost == other.laborCost &&
            supplier == other.supplier &&
            usageLocation == other.usageLocation &&
            note == other.note &&
            attachmentData.contentEquals(other.attachmentData) &&
            attachmentFileName == other.attachmentFileName
    }

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + name.hashCode()
        result = 31 * result + specification.hashCode()
        result = 31 * result + unit.hashCode()
        result = 31 * result + quantity.hashCode()
        result = 31 * result + unitPrice.hashCode()
        result = 31 * result + laborCost.hashCode()
        result = 31 * result + supplier.hashCode()
        result = 31 * result + usageLocation.hashCode()
        result = 31 * result + note.hashCode()
        result = 31 * result + (attachmentData?.contentHashCode() ?: 0)
        result = 31 * result + (attachmentFileName?.hashCode() ?: 0)
        return result
    }
}

@Serializable
data class MaterialSheetDraft(
    val id: String = randomSitekeeperUuid(),
    val title: String = "",
    val projectId: String? = null,
    val isArchived: Boolean = false,
    val exportProjectName: String = "",
    val exportPreparer: String = "",
    val exportDate: BusinessDateText = BusinessDateText.EMPTY,
    val items: List<MaterialSheetDraftItem> = emptyList(),
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
    val updatedAt: BusinessDateText = BusinessDateText.EMPTY,
)

@Serializable
data class UserMaterial(
    val id: String = randomSitekeeperUuid(),
    val name: String = "",
    val specification: String = "",
    val unit: String = "",
    val category: String = "",
)

@Serializable
data class SupplierProfile(
    val id: String = randomSitekeeperUuid(),
    val name: String = "",
    val category: String = "",
    val contact: String = "",
    val phone: String = "",
    val address: String = "",
    val note: String = "",
    val updatedAt: BusinessDateText = BusinessDateText.EMPTY,
)

@Serializable
data class ConstructionMethodKnowledgeLink(
    val title: String = "",
    val href: String = "",
)

@Serializable(with = ConstructionMethodSerializer::class)
data class ConstructionMethod(
    val id: String = randomSitekeeperUuid(),
    val title: String = "",
    val trade: String = "",
    val versionName: String = "V1",
    val publishStatus: ConstructionMethodPublishStatus = ConstructionMethodPublishStatus.DRAFT,
    val tutorialBody: String = "",
    val tutorialTextSize: ConstructionMethodTutorialTextSize = ConstructionMethodTutorialTextSize.NORMAL,
    val tutorialAttachments: List<QuickNoteAttachment> = emptyList(),
    val procedureSteps: List<String> = emptyList(),
    val qualityChecklist: List<String> = emptyList(),
    val safetyChecklist: List<String> = emptyList(),
    val attachments: List<QuickNoteAttachment> = emptyList(),
    val sourceID: String = "",
    val sourceURL: String = "",
    val sourceVersion: String = "",
    val sourceUpdatedAt: BusinessDateText = BusinessDateText.EMPTY,
    val relatedStandards: List<String> = emptyList(),
    val relatedTemplates: List<ConstructionMethodKnowledgeLink> = emptyList(),
    val relatedArticles: List<ConstructionMethodKnowledgeLink> = emptyList(),
    val updatedAt: BusinessDateText = BusinessDateText.EMPTY,
)

object ConstructionMethodSerializer : KSerializer<ConstructionMethod> {
    private val STEP_PREFIX_REGEX = Regex("""^\d+[.\、)]\s*""")

    @Serializable
    private data class DecodeSurrogate(
        val id: String = randomSitekeeperUuid(),
        val title: String = "",
        val trade: String = "",
        val versionName: String = "V1",
        val publishStatus: ConstructionMethodPublishStatus = ConstructionMethodPublishStatus.DRAFT,
        val tutorialBody: String = "",
        val tutorialTextSize: ConstructionMethodTutorialTextSize = ConstructionMethodTutorialTextSize.NORMAL,
        val tutorialAttachments: List<QuickNoteAttachment> = emptyList(),
        val steps: String = "",
        val qualityStandard: String = "",
        val safetyNotes: String = "",
        val procedureSteps: List<String>? = null,
        val qualityChecklist: List<String>? = null,
        val safetyChecklist: List<String>? = null,
        val attachments: List<QuickNoteAttachment> = emptyList(),
        val sourceID: String = "",
        val sourceURL: String = "",
        val sourceVersion: String = "",
        val sourceUpdatedAt: BusinessDateText = BusinessDateText.EMPTY,
        val relatedStandards: List<String> = emptyList(),
        val relatedTemplates: List<ConstructionMethodKnowledgeLink> = emptyList(),
        val relatedArticles: List<ConstructionMethodKnowledgeLink> = emptyList(),
        val updatedAt: BusinessDateText = BusinessDateText.EMPTY,
    )

    @Serializable
    private data class EncodeSurrogate(
        val id: String,
        val title: String,
        val trade: String,
        val versionName: String,
        val publishStatus: ConstructionMethodPublishStatus,
        val tutorialBody: String,
        val tutorialAttachments: List<QuickNoteAttachment>,
        val procedureSteps: List<String>,
        val qualityChecklist: List<String>,
        val safetyChecklist: List<String>,
        val attachments: List<QuickNoteAttachment>,
        val sourceID: String,
        val sourceURL: String,
        val sourceVersion: String,
        val sourceUpdatedAt: BusinessDateText,
        val relatedStandards: List<String>,
        val relatedTemplates: List<ConstructionMethodKnowledgeLink>,
        val relatedArticles: List<ConstructionMethodKnowledgeLink>,
        val updatedAt: BusinessDateText,
    )

    override val descriptor: SerialDescriptor = EncodeSurrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): ConstructionMethod {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, DecodeSurrogate.serializer())
        return ConstructionMethod(
            id = raw.id,
            title = raw.title,
            trade = raw.trade,
            versionName = raw.versionName,
            publishStatus = raw.publishStatus,
            tutorialBody = raw.tutorialBody,
            tutorialTextSize = raw.tutorialTextSize,
            tutorialAttachments = raw.tutorialAttachments,
            procedureSteps = normalizeList(raw.procedureSteps ?: parseLines(raw.steps)),
            qualityChecklist = normalizeList(raw.qualityChecklist ?: parseLines(raw.qualityStandard)),
            safetyChecklist = normalizeList(raw.safetyChecklist ?: parseLines(raw.safetyNotes)),
            attachments = raw.attachments,
            sourceID = raw.sourceID,
            sourceURL = raw.sourceURL,
            sourceVersion = raw.sourceVersion,
            sourceUpdatedAt = raw.sourceUpdatedAt,
            relatedStandards = normalizeList(raw.relatedStandards),
            relatedTemplates = normalizeLinks(raw.relatedTemplates),
            relatedArticles = normalizeLinks(raw.relatedArticles),
            updatedAt = raw.updatedAt,
        )
    }

    override fun serialize(encoder: Encoder, value: ConstructionMethod) {
        val surrogate = EncodeSurrogate(
            id = value.id,
            title = value.title,
            trade = value.trade,
            versionName = value.versionName,
            publishStatus = value.publishStatus,
            tutorialBody = value.tutorialBody,
            tutorialAttachments = value.tutorialAttachments,
            procedureSteps = normalizeList(value.procedureSteps),
            qualityChecklist = normalizeList(value.qualityChecklist),
            safetyChecklist = normalizeList(value.safetyChecklist),
            attachments = value.attachments,
            sourceID = value.sourceID,
            sourceURL = value.sourceURL,
            sourceVersion = value.sourceVersion,
            sourceUpdatedAt = value.sourceUpdatedAt,
            relatedStandards = normalizeList(value.relatedStandards),
            relatedTemplates = normalizeLinks(value.relatedTemplates),
            relatedArticles = normalizeLinks(value.relatedArticles),
            updatedAt = value.updatedAt,
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, EncodeSurrogate.serializer(), surrogate)
    }

    private fun parseLines(raw: String): List<String> =
        raw.lineSequence()
            .map { it.trim().replaceFirst(STEP_PREFIX_REGEX, "") }
            .filter { it.isNotEmpty() }
            .toList()

    private fun normalizeList(list: List<String>): List<String> =
        list.map { it.trim() }.filter { it.isNotEmpty() }

    private fun normalizeLinks(links: List<ConstructionMethodKnowledgeLink>): List<ConstructionMethodKnowledgeLink> {
        val seen = HashSet<String>()
        val result = ArrayList<ConstructionMethodKnowledgeLink>()
        for (link in links) {
            val title = link.title.trim()
            val href = link.href.trim()
            if (href.isEmpty()) continue
            val displayTitle = title.ifEmpty { href }
            val key = "$displayTitle|$href"
            if (seen.add(key)) {
                result.add(ConstructionMethodKnowledgeLink(title = displayTitle, href = href))
            }
        }
        return result
    }
}

@Serializable
data class ProjectTemplate(
    val id: String = randomSitekeeperUuid(),
    val name: String,
    val category: TemplateCategory,
    val content: String,
)
