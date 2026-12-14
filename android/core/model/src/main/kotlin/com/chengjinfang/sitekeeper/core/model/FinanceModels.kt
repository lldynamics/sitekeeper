package com.chengjinfang.sitekeeper.core.model

import java.math.BigDecimal
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

@Serializable
data class MaterialItem(
    val id: String = randomSitekeeperUuid(),
    val name: String,
    val quantity: DecimalText = DecimalText.EMPTY,
    val unit: String = "",
    val unitPrice: DecimalText = DecimalText.EMPTY,
    val specification: String = "",
    val brand: String = "",
    val supplier: String = "",
    val purchaseStatus: MaterialPurchaseStatus = MaterialPurchaseStatus.NOT_PURCHASED,
    val arrivalDate: BusinessDateText = BusinessDateText.EMPTY,
    val projectId: String? = null,
)

@Serializable
data class QuoteItem(
    val id: String = randomSitekeeperUuid(),
    val name: String = "",
    val unitPrice: DecimalText = DecimalText.EMPTY,
    val quantity: DecimalText = DecimalText.EMPTY,
    val unit: String = "",
    val notes: String = "",
    val taxRate: DecimalText = DecimalText.ZERO,
    val discountRate: DecimalText = DecimalText.ZERO,
    val versionName: String = "V1",
    val status: QuoteStatus = QuoteStatus.DRAFT,
    val customerConfirmedDate: BusinessDateText = BusinessDateText.EMPTY,
    val contractAmount: DecimalText = DecimalText.EMPTY,
    val projectId: String? = null,
)

@Serializable
data class LaborRecord(
    val id: String = randomSitekeeperUuid(),
    val date: BusinessDateText,
    val workers: DecimalText = DecimalText.EMPTY,
    val hours: DecimalText = DecimalText.EMPTY,
    val unitRate: DecimalText = DecimalText.EMPTY,
    val workloadUnit: LaborWorkloadUnit = LaborWorkloadUnit.LEGACY_UNSPECIFIED,
    val workType: String = "",
    val teamName: String = "",
    val isSettled: Boolean = false,
    val note: String = "",
    val projectId: String? = null,
) {
    /**
     * Missing worker count represents legacy workload (`hours`); an explicit zero stays zero.
     */
    val totalWorkload: DecimalText
        get() {
            if (workers.isEmpty) return hours
            val workersDec = workers.bigDecimalOrNull() ?: return DecimalText.EMPTY
            val hoursDec = hours.bigDecimalOrNull() ?: return DecimalText.EMPTY
            val product = workersDec.multiply(hoursDec)
            val text = if (product.compareTo(BigDecimal.ZERO) == 0) {
                "0"
            } else {
                product.stripTrailingZeros().toPlainString()
            }
            return DecimalText(text)
        }
}

@Serializable
data class BusinessRecordOrigin(
    val materialItemID: String? = null,
    val warehouseMovementID: String? = null,
    val unitPrice: DecimalText? = null,
)

@Serializable
data class ProjectPaymentInstallment(
    val id: String = randomSitekeeperUuid(),
    val title: String,
    val dueDate: BusinessDateText,
    val amount: DecimalText,
    val isRetention: Boolean = false,
)

@Serializable
data class ProjectPaymentPlan(
    val id: String = randomSitekeeperUuid(),
    val title: String,
    val direction: ProjectFinancialDirection,
    val counterparty: String,
    val installments: List<ProjectPaymentInstallment> = emptyList(),
    val isArchived: Boolean = false,
    val remindersEnabled: Boolean = false,
    val createdAt: BusinessDateText = BusinessDateText.EMPTY,
)

@Serializable
data class ProjectPaymentAllocation(
    val planID: String,
    val installmentID: String,
)

@Serializable(with = ProjectFinancialRecordSerializer::class)
data class ProjectFinancialRecord(
    val id: String = randomSitekeeperUuid(),
    val projectId: String,
    val date: BusinessDateText = BusinessDateText.EMPTY,
    val direction: ProjectFinancialDirection = ProjectFinancialDirection.EXPENSE,
    val category: ProjectFinancialCategory = direction.defaultCategory,
    val amount: DecimalText = DecimalText.EMPTY,
    val counterparty: String = "",
    val invoiceNumber: String = "",
    val linkedDocumentIds: List<String> = emptyList(),
    val status: ProjectFinancialStatus = ProjectFinancialStatus.ACTIVE,
    val dueDate: BusinessDateText = BusinessDateText.EMPTY,
    val reminderStatus: ProjectFinancialReminderStatus = ProjectFinancialReminderStatus.NONE,
    val note: String = "",
    val origin: BusinessRecordOrigin? = null,
    val paymentAllocation: ProjectPaymentAllocation? = null,
)

object ProjectFinancialRecordSerializer : KSerializer<ProjectFinancialRecord> {
    @Serializable
    private data class DecodeSurrogate(
        val id: String = randomSitekeeperUuid(),
        val projectId: String,
        val date: BusinessDateText = BusinessDateText.EMPTY,
        val direction: ProjectFinancialDirection = ProjectFinancialDirection.EXPENSE,
        val category: ProjectFinancialCategory? = null,
        val amount: DecimalText = DecimalText.EMPTY,
        val counterparty: String = "",
        val invoiceNumber: String = "",
        val linkedDocumentIds: List<String>? = null,
        val linkedDocumentId: String? = null,
        val status: ProjectFinancialStatus = ProjectFinancialStatus.ACTIVE,
        val dueDate: BusinessDateText = BusinessDateText.EMPTY,
        val reminderStatus: ProjectFinancialReminderStatus = ProjectFinancialReminderStatus.NONE,
        val note: String = "",
        val origin: BusinessRecordOrigin? = null,
        val paymentAllocation: ProjectPaymentAllocation? = null,
    )

    @Serializable
    private data class EncodeSurrogate(
        val id: String,
        val projectId: String,
        val date: BusinessDateText,
        val direction: ProjectFinancialDirection,
        val category: ProjectFinancialCategory,
        val amount: DecimalText,
        val counterparty: String,
        val invoiceNumber: String,
        val linkedDocumentIds: List<String>,
        val status: ProjectFinancialStatus,
        val dueDate: BusinessDateText,
        val reminderStatus: ProjectFinancialReminderStatus,
        val note: String,
        val origin: BusinessRecordOrigin? = null,
        val paymentAllocation: ProjectPaymentAllocation? = null,
    )

    override val descriptor: SerialDescriptor = EncodeSurrogate.serializer().descriptor

    override fun deserialize(decoder: Decoder): ProjectFinancialRecord {
        val raw = BackupJsonCodec.decodeWithSurrogate(decoder, DecodeSurrogate.serializer())
        val normalizedCategory = ProjectFinancialCategory.normalized(
            category = raw.category ?: raw.direction.defaultCategory,
            direction = raw.direction,
        )
        val resolvedLinkedIds = raw.linkedDocumentIds ?: listOfNotNull(raw.linkedDocumentId)
        return ProjectFinancialRecord(
            id = raw.id,
            projectId = raw.projectId,
            date = raw.date,
            direction = raw.direction,
            category = normalizedCategory,
            amount = raw.amount,
            counterparty = raw.counterparty,
            invoiceNumber = raw.invoiceNumber,
            linkedDocumentIds = resolvedLinkedIds,
            status = raw.status,
            dueDate = raw.dueDate,
            reminderStatus = raw.reminderStatus,
            note = raw.note,
            origin = raw.origin,
            paymentAllocation = raw.paymentAllocation,
        )
    }

    override fun serialize(encoder: Encoder, value: ProjectFinancialRecord) {
        val normalizedCategory = ProjectFinancialCategory.normalized(value.category, value.direction)
        val surrogate = EncodeSurrogate(
            id = value.id,
            projectId = value.projectId,
            date = value.date,
            direction = value.direction,
            category = normalizedCategory,
            amount = value.amount,
            counterparty = value.counterparty,
            invoiceNumber = value.invoiceNumber,
            linkedDocumentIds = value.linkedDocumentIds,
            status = value.status,
            dueDate = value.dueDate,
            reminderStatus = value.reminderStatus,
            note = value.note,
            origin = value.origin,
            paymentAllocation = value.paymentAllocation,
        )
        BackupJsonCodec.encodeWithSurrogate(encoder, EncodeSurrogate.serializer(), surrogate)
    }
}
