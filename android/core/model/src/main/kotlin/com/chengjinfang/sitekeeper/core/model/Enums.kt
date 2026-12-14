package com.chengjinfang.sitekeeper.core.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

interface RawStringEnum {
    val rawValue: String
}

private fun <T> rawStringEnumSerializer(
    serialName: String,
    fromRawOrDefault: (String?) -> T,
): KSerializer<T> where T : Enum<T>, T : RawStringEnum = object : KSerializer<T> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor(serialName, PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: T) {
        encoder.encodeString(value.rawValue)
    }

    override fun deserialize(decoder: Decoder): T {
        val raw = if (decoder is JsonDecoder) {
            when (val element = decoder.decodeJsonElement()) {
                is JsonNull -> null
                is JsonPrimitive -> element.content
                else -> element.toString()
            }
        } else {
            decoder.decodeString()
        }
        return fromRawOrDefault(raw)
    }
}

@Serializable(with = ProjectStatusSerializer::class)
enum class ProjectStatus(override val rawValue: String) : RawStringEnum {
    ACTIVE("进行中"),
    PAUSED("暂停"),
    COMPLETED("已完成"),
    SETTLED("已结算"),
    ARCHIVED("已归档");

    val isActiveOrPaused: Boolean get() = this == ACTIVE || this == PAUSED
    val isArchiveLike: Boolean get() = this == COMPLETED || this == SETTLED || this == ARCHIVED

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectStatus =
            entries.firstOrNull { it.rawValue == raw } ?: ACTIVE
    }
}

object ProjectStatusSerializer : KSerializer<ProjectStatus> by rawStringEnumSerializer(
    "ProjectStatus",
    ProjectStatus::fromRawOrDefault,
)

@Serializable(with = PaymentStatusSerializer::class)
enum class PaymentStatus(override val rawValue: String) : RawStringEnum {
    UNPAID("未收款"),
    PARTIAL("部分收款"),
    PAID("已收款");

    companion object {
        fun fromRawOrDefault(raw: String?): PaymentStatus =
            entries.firstOrNull { it.rawValue == raw } ?: UNPAID
    }
}

object PaymentStatusSerializer : KSerializer<PaymentStatus> by rawStringEnumSerializer(
    "PaymentStatus",
    PaymentStatus::fromRawOrDefault,
)

@Serializable(with = TodoPrioritySerializer::class)
enum class TodoPriority(override val rawValue: String) : RawStringEnum {
    HIGH("高"),
    MEDIUM("中"),
    LOW("低");

    companion object {
        fun fromRawOrDefault(raw: String?): TodoPriority =
            entries.firstOrNull { it.rawValue == raw } ?: MEDIUM
    }
}

object TodoPrioritySerializer : KSerializer<TodoPriority> by rawStringEnumSerializer(
    "TodoPriority",
    TodoPriority::fromRawOrDefault,
)

@Serializable(with = TodoIssueTypeSerializer::class)
enum class TodoIssueType(override val rawValue: String) : RawStringEnum {
    SAFETY("安全"),
    QUALITY("质量"),
    MATERIAL("材料"),
    SCHEDULE("进度"),
    GENERAL("其他");

    companion object {
        fun fromRawOrDefault(raw: String?): TodoIssueType =
            entries.firstOrNull { it.rawValue == raw } ?: GENERAL
    }
}

object TodoIssueTypeSerializer : KSerializer<TodoIssueType> by rawStringEnumSerializer(
    "TodoIssueType",
    TodoIssueType::fromRawOrDefault,
)

@Serializable(with = PhotoTagSerializer::class)
enum class PhotoTag(override val rawValue: String) : RawStringEnum {
    GENERAL("现场"),
    RECTIFICATION_BEFORE("整改前"),
    RECTIFICATION_AFTER("整改后"),
    HIDDEN_WORK("隐蔽工程"),
    MATERIAL_ARRIVAL("材料进场"),
    COMPLETION_ACCEPTANCE("完工验收");

    companion object {
        fun fromRawOrDefault(raw: String?): PhotoTag =
            entries.firstOrNull { it.rawValue == raw } ?: GENERAL
    }
}

object PhotoTagSerializer : KSerializer<PhotoTag> by rawStringEnumSerializer(
    "PhotoTag",
    PhotoTag::fromRawOrDefault,
)

@Serializable(with = MaterialPurchaseStatusSerializer::class)
enum class MaterialPurchaseStatus(override val rawValue: String) : RawStringEnum {
    NOT_PURCHASED("未采购"),
    PURCHASED("已采购"),
    ARRIVED("已进场"),
    USED("已使用");

    companion object {
        fun fromRawOrDefault(raw: String?): MaterialPurchaseStatus =
            entries.firstOrNull { it.rawValue == raw } ?: NOT_PURCHASED
    }
}

object MaterialPurchaseStatusSerializer : KSerializer<MaterialPurchaseStatus> by rawStringEnumSerializer(
    "MaterialPurchaseStatus",
    MaterialPurchaseStatus::fromRawOrDefault,
)

@Serializable(with = QuoteStatusSerializer::class)
enum class QuoteStatus(override val rawValue: String) : RawStringEnum {
    DRAFT("草稿"),
    SENT("已发送"),
    CONFIRMED("已确认");

    companion object {
        fun fromRawOrDefault(raw: String?): QuoteStatus =
            entries.firstOrNull { it.rawValue == raw } ?: DRAFT
    }
}

object QuoteStatusSerializer : KSerializer<QuoteStatus> by rawStringEnumSerializer(
    "QuoteStatus",
    QuoteStatus::fromRawOrDefault,
)

@Serializable(with = LaborWorkloadUnitSerializer::class)
enum class LaborWorkloadUnit(override val rawValue: String) : RawStringEnum {
    LEGACY_UNSPECIFIED("legacyUnspecified"),
    HOUR("hour"),
    WORKDAY("workday");

    val quoteUnit: String?
        get() = when (this) {
            LEGACY_UNSPECIFIED -> null
            HOUR -> "工时"
            WORKDAY -> "工天"
        }

    companion object {
        fun fromRawOrDefault(raw: String?): LaborWorkloadUnit =
            entries.firstOrNull { it.rawValue == raw } ?: LEGACY_UNSPECIFIED
    }
}

object LaborWorkloadUnitSerializer : KSerializer<LaborWorkloadUnit> by rawStringEnumSerializer(
    "LaborWorkloadUnit",
    LaborWorkloadUnit::fromRawOrDefault,
)

@Serializable(with = ProjectFinancialDirectionSerializer::class)
enum class ProjectFinancialDirection(override val rawValue: String) : RawStringEnum {
    INCOME("收入"),
    EXPENSE("支出");

    val allowedCategories: List<ProjectFinancialCategory>
        get() = when (this) {
            INCOME -> listOf(
                ProjectFinancialCategory.COLLECTION,
                ProjectFinancialCategory.RECEIPT,
                ProjectFinancialCategory.PAYMENT_REQUEST,
                ProjectFinancialCategory.REFUND,
                ProjectFinancialCategory.OTHER,
            )
            EXPENSE -> listOf(
                ProjectFinancialCategory.MATERIAL,
                ProjectFinancialCategory.LABOR,
                ProjectFinancialCategory.REIMBURSEMENT,
                ProjectFinancialCategory.INVOICE,
                ProjectFinancialCategory.RECEIPT,
                ProjectFinancialCategory.REFUND,
                ProjectFinancialCategory.OTHER,
            )
        }

    val defaultCategory: ProjectFinancialCategory
        get() = allowedCategories.first()

    fun supports(category: ProjectFinancialCategory): Boolean = category in allowedCategories

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectFinancialDirection =
            entries.firstOrNull { it.rawValue == raw } ?: EXPENSE
    }
}

object ProjectFinancialDirectionSerializer : KSerializer<ProjectFinancialDirection> by rawStringEnumSerializer(
    "ProjectFinancialDirection",
    ProjectFinancialDirection::fromRawOrDefault,
)

@Serializable(with = ProjectFinancialCategorySerializer::class)
enum class ProjectFinancialCategory(override val rawValue: String) : RawStringEnum {
    COLLECTION("收款"),
    REFUND("退款"),
    REIMBURSEMENT("报销"),
    MATERIAL("材料"),
    LABOR("人工"),
    INVOICE("发票"),
    RECEIPT("收据"),
    PAYMENT_REQUEST("请款"),
    OTHER("其他");

    val requiresAttachment: Boolean
        get() = when (this) {
            MATERIAL, LABOR, REIMBURSEMENT, INVOICE, RECEIPT -> true
            COLLECTION, PAYMENT_REQUEST, REFUND, OTHER -> false
        }

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectFinancialCategory =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER

        fun allowed(direction: ProjectFinancialDirection): List<ProjectFinancialCategory> =
            direction.allowedCategories

        fun normalized(
            category: ProjectFinancialCategory,
            direction: ProjectFinancialDirection,
        ): ProjectFinancialCategory =
            if (direction.supports(category)) category else direction.defaultCategory
    }
}

object ProjectFinancialCategorySerializer : KSerializer<ProjectFinancialCategory> by rawStringEnumSerializer(
    "ProjectFinancialCategory",
    ProjectFinancialCategory::fromRawOrDefault,
)

@Serializable(with = ProjectFinancialStatusSerializer::class)
enum class ProjectFinancialStatus(override val rawValue: String) : RawStringEnum {
    ACTIVE("正式"),
    DRAFT("草稿"),
    ARCHIVED("已归档");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectFinancialStatus =
            entries.firstOrNull { it.rawValue == raw } ?: ACTIVE
    }
}

object ProjectFinancialStatusSerializer : KSerializer<ProjectFinancialStatus> by rawStringEnumSerializer(
    "ProjectFinancialStatus",
    ProjectFinancialStatus::fromRawOrDefault,
)

@Serializable(with = ProjectFinancialReminderStatusSerializer::class)
enum class ProjectFinancialReminderStatus(override val rawValue: String) : RawStringEnum {
    NONE("不提醒"),
    PENDING("待提醒"),
    REMINDED("已提醒"),
    DONE("已处理");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectFinancialReminderStatus =
            entries.firstOrNull { it.rawValue == raw } ?: NONE
    }
}

object ProjectFinancialReminderStatusSerializer : KSerializer<ProjectFinancialReminderStatus> by rawStringEnumSerializer(
    "ProjectFinancialReminderStatus",
    ProjectFinancialReminderStatus::fromRawOrDefault,
)

@Serializable(with = ProjectContactRoleSerializer::class)
enum class ProjectContactRole(override val rawValue: String) : RawStringEnum {
    OWNER("业主"),
    CUSTOMER("客户"),
    SUPERVISOR("监理"),
    SUPPLIER("供应商"),
    TEAM("班组"),
    OTHER("其他");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectContactRole =
            entries.firstOrNull { it.rawValue == raw } ?: OWNER
    }
}

object ProjectContactRoleSerializer : KSerializer<ProjectContactRole> by rawStringEnumSerializer(
    "ProjectContactRole",
    ProjectContactRole::fromRawOrDefault,
)

@Serializable(with = DrawingIssueStatusSerializer::class)
enum class DrawingIssueStatus(override val rawValue: String) : RawStringEnum {
    NONE("无问题"),
    OPEN("待整改"),
    IN_PROGRESS("整改中"),
    CLOSED("已关闭");

    companion object {
        fun fromRawOrDefault(raw: String?): DrawingIssueStatus =
            entries.firstOrNull { it.rawValue == raw } ?: NONE
    }
}

object DrawingIssueStatusSerializer : KSerializer<DrawingIssueStatus> by rawStringEnumSerializer(
    "DrawingIssueStatus",
    DrawingIssueStatus::fromRawOrDefault,
)

@Serializable(with = ProjectDrawingFileAvailabilityStatusSerializer::class)
enum class ProjectDrawingFileAvailabilityStatus(override val rawValue: String) : RawStringEnum {
    UNKNOWN("unknown"),
    AVAILABLE("available"),
    MISSING("missing");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectDrawingFileAvailabilityStatus =
            entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

object ProjectDrawingFileAvailabilityStatusSerializer :
    KSerializer<ProjectDrawingFileAvailabilityStatus> by rawStringEnumSerializer(
        "ProjectDrawingFileAvailabilityStatus",
        ProjectDrawingFileAvailabilityStatus::fromRawOrDefault,
    )

@Serializable(with = ProjectDocumentCategorySerializer::class)
enum class ProjectDocumentCategory(override val rawValue: String) : RawStringEnum {
    PAYMENT_REQUEST("请款资料"),
    CONSTRUCTION("施工资料"),
    CONSTRUCTION_TECHNICAL("施工技术"),
    CONSTRUCTION_MATERIAL("施工物资"),
    CONSTRUCTION_SURVEY("施工测量"),
    CONSTRUCTION_RECORD("施工记录"),
    CONSTRUCTION_TEST("施工试验"),
    CONSTRUCTION_MANAGEMENT("施工管理"),
    PROCESS_ACCEPTANCE("过程验收"),
    COMPLETION_ACCEPTANCE("竣工验收"),
    INVOICE("发票"),
    RECEIPT("收据"),
    CONTRACT("合同"),
    ACCEPTANCE("验收资料"),
    OTHER("其他资料");

    val isConstructionArchive: Boolean
        get() = when (this) {
            CONSTRUCTION,
            CONSTRUCTION_TECHNICAL,
            CONSTRUCTION_MATERIAL,
            CONSTRUCTION_SURVEY,
            CONSTRUCTION_RECORD,
            CONSTRUCTION_TEST,
            CONSTRUCTION_MANAGEMENT,
            PROCESS_ACCEPTANCE,
            COMPLETION_ACCEPTANCE,
            ACCEPTANCE -> true
            PAYMENT_REQUEST, INVOICE, RECEIPT, CONTRACT, OTHER -> false
        }

    val isBusinessArchive: Boolean
        get() = when (this) {
            PAYMENT_REQUEST, INVOICE, RECEIPT, CONTRACT -> true
            CONSTRUCTION,
            CONSTRUCTION_TECHNICAL,
            CONSTRUCTION_MATERIAL,
            CONSTRUCTION_SURVEY,
            CONSTRUCTION_RECORD,
            CONSTRUCTION_TEST,
            CONSTRUCTION_MANAGEMENT,
            PROCESS_ACCEPTANCE,
            COMPLETION_ACCEPTANCE,
            ACCEPTANCE,
            OTHER -> false
        }

    companion object {
        val defaultConstructionArchiveRequirements: List<ProjectDocumentCategory> = listOf(
            CONSTRUCTION_TECHNICAL,
            CONSTRUCTION_MATERIAL,
            CONSTRUCTION_SURVEY,
            CONSTRUCTION_RECORD,
            CONSTRUCTION_TEST,
            CONSTRUCTION_MANAGEMENT,
            PROCESS_ACCEPTANCE,
            COMPLETION_ACCEPTANCE,
        )

        private val archiveRequirementOrder: Map<ProjectDocumentCategory, Int> =
            defaultConstructionArchiveRequirements.withIndex().associate { it.value to it.index }

        fun fromRawOrDefault(raw: String?): ProjectDocumentCategory =
            entries.firstOrNull { it.rawValue == raw } ?: CONSTRUCTION

        fun normalizedConstructionArchiveRequirements(
            categories: List<ProjectDocumentCategory>,
        ): List<ProjectDocumentCategory> {
            val allowed = archiveRequirementOrder.keys
            val seen = LinkedHashSet<ProjectDocumentCategory>()
            for (category in categories) {
                if (category in allowed) {
                    seen.add(category)
                }
            }
            if (seen.isEmpty()) return defaultConstructionArchiveRequirements
            return seen.sortedBy { archiveRequirementOrder[it] ?: Int.MAX_VALUE }
        }
    }
}

object ProjectDocumentCategorySerializer : KSerializer<ProjectDocumentCategory> by rawStringEnumSerializer(
    "ProjectDocumentCategory",
    ProjectDocumentCategory::fromRawOrDefault,
)

@Serializable(with = ProjectDocumentSubmissionStatusSerializer::class)
enum class ProjectDocumentSubmissionStatus(override val rawValue: String) : RawStringEnum {
    NOT_SUBMITTED("未报验"),
    PENDING("待报验"),
    SUBMITTED("已报验"),
    RETURNED("退回修改"),
    CONFIRMED("已确认"),
    ARCHIVED("已归档");

    val requiresArchiveAttention: Boolean
        get() = this == NOT_SUBMITTED || this == PENDING || this == RETURNED

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectDocumentSubmissionStatus =
            entries.firstOrNull { it.rawValue == raw } ?: NOT_SUBMITTED
    }
}

object ProjectDocumentSubmissionStatusSerializer :
    KSerializer<ProjectDocumentSubmissionStatus> by rawStringEnumSerializer(
        "ProjectDocumentSubmissionStatus",
        ProjectDocumentSubmissionStatus::fromRawOrDefault,
    )

@Serializable(with = ProjectDocumentVersionStateSerializer::class)
enum class ProjectDocumentVersionState(override val rawValue: String) : RawStringEnum {
    CURRENT("当前版"),
    SUPERSEDED("已替换"),
    VOIDED("已作废");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectDocumentVersionState =
            entries.firstOrNull { it.rawValue == raw } ?: CURRENT
    }
}

object ProjectDocumentVersionStateSerializer :
    KSerializer<ProjectDocumentVersionState> by rawStringEnumSerializer(
        "ProjectDocumentVersionState",
        ProjectDocumentVersionState::fromRawOrDefault,
    )

@Serializable(with = WarehouseMovementTypeSerializer::class)
enum class WarehouseMovementType(override val rawValue: String) : RawStringEnum {
    INBOUND("入库"),
    OUTBOUND("出库");

    companion object {
        fun fromRawOrDefault(raw: String?): WarehouseMovementType =
            entries.firstOrNull { it.rawValue == raw } ?: INBOUND
    }
}

object WarehouseMovementTypeSerializer : KSerializer<WarehouseMovementType> by rawStringEnumSerializer(
    "WarehouseMovementType",
    WarehouseMovementType::fromRawOrDefault,
)

@Serializable(with = TemplateCategorySerializer::class)
enum class TemplateCategory(override val rawValue: String) : RawStringEnum {
    QUOTATION("报价模板"),
    DAILY_LOG("日志模板"),
    MATERIAL("材料模板"),
    PROJECT_DOCUMENT_CHECKLIST("资料清单模板");

    companion object {
        fun fromRawOrDefault(raw: String?): TemplateCategory =
            entries.firstOrNull { it.rawValue == raw } ?: QUOTATION
    }
}

object TemplateCategorySerializer : KSerializer<TemplateCategory> by rawStringEnumSerializer(
    "TemplateCategory",
    TemplateCategory::fromRawOrDefault,
)

@Serializable(with = QuickNoteAttachmentKindSerializer::class)
enum class QuickNoteAttachmentKind(override val rawValue: String) : RawStringEnum {
    PHOTO("photo"),
    VIDEO("video"),
    AUDIO("audio"),
    DRAWING("drawing"),
    FILE("file");

    companion object {
        fun fromRawOrDefault(raw: String?): QuickNoteAttachmentKind =
            entries.firstOrNull { it.rawValue == raw } ?: PHOTO
    }
}

object QuickNoteAttachmentKindSerializer : KSerializer<QuickNoteAttachmentKind> by rawStringEnumSerializer(
    "QuickNoteAttachmentKind",
    QuickNoteAttachmentKind::fromRawOrDefault,
)

@Serializable(with = ProjectChangeOrderConfirmationStateSerializer::class)
enum class ProjectChangeOrderConfirmationState(override val rawValue: String) : RawStringEnum {
    DRAFT("draft"),
    PENDING_CONFIRMATION("pendingConfirmation"),
    CONFIRMED("confirmed"),
    DECLINED("declined");

    companion object {
        fun fromRawOrDefault(raw: String?): ProjectChangeOrderConfirmationState =
            entries.firstOrNull { it.rawValue == raw } ?: DRAFT
    }
}

object ProjectChangeOrderConfirmationStateSerializer :
    KSerializer<ProjectChangeOrderConfirmationState> by rawStringEnumSerializer(
        "ProjectChangeOrderConfirmationState",
        ProjectChangeOrderConfirmationState::fromRawOrDefault,
    )

@Serializable(with = SiteTodoReviewStatusSerializer::class)
enum class SiteTodoReviewStatus(override val rawValue: String) : RawStringEnum {
    RECTIFYING("rectifying"),
    AWAITING_REVIEW("awaitingReview"),
    CLOSED("closed");

    companion object {
        fun fromRawOrDefault(raw: String?): SiteTodoReviewStatus =
            entries.firstOrNull { it.rawValue == raw } ?: RECTIFYING
    }
}

object SiteTodoReviewStatusSerializer : KSerializer<SiteTodoReviewStatus> by rawStringEnumSerializer(
    "SiteTodoReviewStatus",
    SiteTodoReviewStatus::fromRawOrDefault,
)

@Serializable(with = SiteTodoReviewOutcomeSerializer::class)
enum class SiteTodoReviewOutcome(override val rawValue: String) : RawStringEnum {
    PASSED("passed"),
    RETURNED("returned");

    companion object {
        fun fromRawOrDefault(raw: String?): SiteTodoReviewOutcome =
            entries.firstOrNull { it.rawValue == raw } ?: RETURNED
    }
}

object SiteTodoReviewOutcomeSerializer : KSerializer<SiteTodoReviewOutcome> by rawStringEnumSerializer(
    "SiteTodoReviewOutcome",
    SiteTodoReviewOutcome::fromRawOrDefault,
)

@Serializable(with = ConstructionMethodPublishStatusSerializer::class)
enum class ConstructionMethodPublishStatus(override val rawValue: String) : RawStringEnum {
    DRAFT("草稿"),
    PUBLISHED("已发布"),
    DEPRECATED("已废止");

    companion object {
        fun fromRawOrDefault(raw: String?): ConstructionMethodPublishStatus =
            entries.firstOrNull { it.rawValue == raw } ?: DRAFT
    }
}

object ConstructionMethodPublishStatusSerializer :
    KSerializer<ConstructionMethodPublishStatus> by rawStringEnumSerializer(
        "ConstructionMethodPublishStatus",
        ConstructionMethodPublishStatus::fromRawOrDefault,
    )

@Serializable(with = ConstructionMethodTutorialTextSizeSerializer::class)
enum class ConstructionMethodTutorialTextSize(override val rawValue: String) : RawStringEnum {
    SMALL("small"),
    NORMAL("normal"),
    LARGE("large"),
    EXTRA_LARGE("extraLarge");

    companion object {
        fun fromRawOrDefault(raw: String?): ConstructionMethodTutorialTextSize =
            entries.firstOrNull { it.rawValue == raw } ?: NORMAL
    }
}

object ConstructionMethodTutorialTextSizeSerializer :
    KSerializer<ConstructionMethodTutorialTextSize> by rawStringEnumSerializer(
        "ConstructionMethodTutorialTextSize",
        ConstructionMethodTutorialTextSize::fromRawOrDefault,
    )
