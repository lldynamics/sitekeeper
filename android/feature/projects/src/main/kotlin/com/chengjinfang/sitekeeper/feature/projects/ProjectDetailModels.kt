package com.chengjinfang.sitekeeper.feature.projects

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.DrawingIssueStatus
import com.chengjinfang.sitekeeper.core.model.LogPhoto
import com.chengjinfang.sitekeeper.core.model.PaymentStatus
import com.chengjinfang.sitekeeper.core.model.PhotoTag
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectContact
import com.chengjinfang.sitekeeper.core.model.ProjectContactRole
import com.chengjinfang.sitekeeper.core.model.ProjectDocument
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentCategory
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentStatusHistoryEntry
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentSubmissionStatus
import com.chengjinfang.sitekeeper.core.model.ProjectDocumentVersionState
import com.chengjinfang.sitekeeper.core.model.ProjectDrawing
import com.chengjinfang.sitekeeper.core.model.ProjectDrawingFileAvailabilityStatus
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialCategory
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialDirection
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialRecord
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialReminderStatus
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewOutcome
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewRecord
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewStatus
import com.chengjinfang.sitekeeper.core.model.TodoIssueType
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import com.chengjinfang.sitekeeper.core.ui.components.StatusTone

enum class ProjectDetailSection(@StringRes val labelRes: Int) {
    OVERVIEW(R.string.projects_detail_tab_overview),
    DAILY_LOGS(R.string.projects_detail_tab_logs),
    SITE_TODOS(R.string.projects_detail_tab_todos),
    PROGRESS_TASKS(R.string.projects_detail_tab_progress),
    PROJECT_CONTACTS(R.string.projects_detail_tab_contacts),
    FINANCIALS(R.string.projects_detail_tab_financials),
    DRAWINGS(R.string.projects_detail_tab_drawings),
    DOCUMENTS(R.string.projects_detail_tab_documents),
}

enum class SiteTodoPhotoSlot {
    BEFORE,
    AFTER,
}

sealed interface AttachmentError {
    data object EmptyFile : AttachmentError
    data class FileTooLarge(val maxMb: Long) : AttachmentError
    data object UnreadableSource : AttachmentError
    data class ImportFailed(val detail: String?) : AttachmentError
    data class ExternalOpenFailed(val reason: String) : AttachmentError
}

enum class SiteTodoFilter {
    ALL,
    OPEN,
    DONE,
}

enum class ProjectFinancialFilter {
    ALL,
    ACTIVE,
    DRAFT,
    ARCHIVED,
}

@Immutable
data class ProjectFinancialMetricsSnapshot(
    val contractText: String = "—",
    val effectivePaidText: String = "—",
    val unpaidText: String = "—",
    val incomeText: String = "0",
    val expenseText: String = "0",
    val collectionText: String = "0",
    val balanceText: String = "0",
    val invalidActiveCount: Int = 0,
)

@Immutable
data class ProjectEditFormState(
    val name: String = "",
    val location: String = "",
    val status: ProjectStatus = ProjectStatus.ACTIVE,
    val customerName: String = "",
    val customerPhone: String = "",
    val managerName: String = "",
    val startDateInput: String = "",
    val expectedEndDateInput: String = "",
    val contractAmountInput: String = "",
    val paidAmountInput: String = "",
    val paymentStatus: PaymentStatus = PaymentStatus.UNPAID,
    val materialCostInput: String = "",
    val laborCostInput: String = "",
    val nameError: Boolean = false,
    val startDateError: Boolean = false,
    val expectedEndDateError: Boolean = false,
    val contractAmountError: Boolean = false,
    val paidAmountError: Boolean = false,
    val materialCostError: Boolean = false,
    val laborCostError: Boolean = false,
)

@Immutable
data class DailyLogFormState(
    val editingId: String? = null,
    val dateInput: String = "",
    val weather: String = "",
    val workersInput: String = "",
    val content: String = "",
    val safety: String = "",
    val materials: String = "",
    val qualityIssue: String = "",
    val rectification: String = "",
    val tomorrowPlan: String = "",
    val confirmer: String = "",
    val photos: List<LogPhoto> = emptyList(),
    val selectedPhotoTag: PhotoTag = PhotoTag.GENERAL,
    val pendingPhotoNote: String = "",
    val photosEdited: Boolean = false,
    val stagedImportedPhotoFileNames: List<String> = emptyList(),
    val dateError: Boolean = false,
    val workersError: Boolean = false,
    val contentError: Boolean = false,
)

@Immutable
data class SiteTodoFormState(
    val editingId: String? = null,
    val title: String = "",
    val owner: String = "",
    val dueDateInput: String = "",
    val priority: TodoPriority = TodoPriority.MEDIUM,
    val issueType: TodoIssueType = TodoIssueType.GENERAL,
    val note: String = "",
    val drawingIssueLocation: String = "",
    val drawingIssueLayerOrPage: String = "",
    val drawingIssueMeasurement: String = "",
    val drawingIssueCloseEvidence: String = "",
    val rectificationBeforePhotoFileName: String? = null,
    val rectificationAfterPhotoFileName: String? = null,
    val stagedImportedPhotoFileNames: List<String> = emptyList(),
    val enableReviewOnCreate: Boolean = false,
    val titleError: Boolean = false,
    val dueDateError: Boolean = false,
)

@Immutable
data class SiteTodoReviewFormState(
    val todoId: String = "",
    val todoTitle: String = "",
    val isReviewEnabled: Boolean = true,
    val canDisable: Boolean = true,
    val status: SiteTodoReviewStatus = SiteTodoReviewStatus.RECTIFYING,
    val reviewer: String = "",
    val note: String = "",
    val appendRecord: Boolean = false,
    val outcome: SiteTodoReviewOutcome = SiteTodoReviewOutcome.PASSED,
    val history: List<SiteTodoReviewRecord> = emptyList(),
    val hasValidClosure: Boolean = false,
    val reviewerError: Boolean = false,
    val closureError: Boolean = false,
)

@Immutable
data class ProgressTaskFormState(
    val editingId: String? = null,
    val title: String = "",
    val startDateInput: String = "",
    val dueDateInput: String = "",
    val completionPercentInput: String = "0",
    val note: String = "",
    val titleError: Boolean = false,
    val startDateError: Boolean = false,
    val dueDateError: Boolean = false,
    val completionError: Boolean = false,
)

@Immutable
data class ProjectContactFormState(
    val editingId: String? = null,
    val name: String = "",
    val role: ProjectContactRole = ProjectContactRole.OWNER,
    val company: String = "",
    val phone: String = "",
    val note: String = "",
    val nameError: Boolean = false,
)

@Immutable
data class FinancialRecordFormState(
    val editingId: String? = null,
    val dateInput: String = "",
    val direction: ProjectFinancialDirection = ProjectFinancialDirection.EXPENSE,
    val category: ProjectFinancialCategory = ProjectFinancialDirection.EXPENSE.defaultCategory,
    val amountInput: String = "",
    val counterparty: String = "",
    val invoiceNumber: String = "",
    val status: ProjectFinancialStatus = ProjectFinancialStatus.ACTIVE,
    val dueDateInput: String = "",
    val reminderStatus: ProjectFinancialReminderStatus = ProjectFinancialReminderStatus.NONE,
    val note: String = "",
    val dateError: Boolean = false,
    val dueDateError: Boolean = false,
    val amountError: Boolean = false,
)

@Immutable
data class ProjectDrawingFormState(
    val editingId: String? = null,
    val name: String = "",
    val drawingNumber: String = "",
    val discipline: String = "",
    val floorArea: String = "",
    val fileName: String = "",
    val originalFileDisplayName: String = "",
    val fileType: String = "",
    val version: String = "V1",
    val isCurrentVersion: Boolean = true,
    val issueStatus: DrawingIssueStatus = DrawingIssueStatus.NONE,
    val issueNote: String = "",
    val receiver: String = "",
    val note: String = "",
    val fileAvailabilityStatus: ProjectDrawingFileAvailabilityStatus =
        ProjectDrawingFileAvailabilityStatus.UNKNOWN,
    val fileAvailabilityCheckedAt: BusinessDateText = BusinessDateText.EMPTY,
    val stagedImportedFileNames: List<String> = emptyList(),
    val nameError: Boolean = false,
)

@Immutable
data class ProjectDocumentFormState(
    val editingId: String? = null,
    val title: String = "",
    val category: ProjectDocumentCategory = ProjectDocumentCategory.CONSTRUCTION,
    val fileName: String = "",
    val originalFileDisplayName: String = "",
    val fileType: String = "pdf",
    val pageCountInput: String = "1",
    val amountInput: String = "",
    val responsiblePerson: String = "",
    val archiveNumber: String = "",
    val workSection: String = "",
    val versionNumberInput: String = "1",
    val versionState: ProjectDocumentVersionState = ProjectDocumentVersionState.CURRENT,
    val note: String = "",
    val stagedImportedFileNames: List<String> = emptyList(),
    val titleError: Boolean = false,
    val pageCountError: Boolean = false,
    val amountError: Boolean = false,
    val versionNumberError: Boolean = false,
)

@Immutable
data class ProjectDocumentStatusFormState(
    val documentId: String = "",
    val documentTitle: String = "",
    val currentStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
    val targetStatus: ProjectDocumentSubmissionStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
    val operatorName: String = "",
    val reason: String = "",
    val statusHistory: List<ProjectDocumentStatusHistoryEntry> = emptyList(),
)

sealed interface ProjectDetailDeleteTarget {
    data class ProjectItem(val id: String, val name: String) : ProjectDetailDeleteTarget
    data class DailyLogItem(val id: String, val dateText: String) : ProjectDetailDeleteTarget
    data class SiteTodoItem(val id: String, val title: String) : ProjectDetailDeleteTarget
    data class ProgressTaskItem(val id: String, val title: String) : ProjectDetailDeleteTarget
    data class ContactItem(
        val id: String,
        val name: String,
        val linkedProjectCount: Int,
    ) : ProjectDetailDeleteTarget
    data class FinancialRecordItem(
        val id: String,
        val label: String,
        val amountText: String,
    ) : ProjectDetailDeleteTarget
    data class DrawingItem(val id: String, val name: String) : ProjectDetailDeleteTarget
    data class DocumentItem(val id: String, val title: String) : ProjectDetailDeleteTarget
}

@Immutable
data class ProjectDetailUiState(
    val isLoading: Boolean = true,
    val isDeleted: Boolean = false,
    val isSaving: Boolean = false,
    val isImportingAttachment: Boolean = false,
    val saveError: Boolean = false,
    val attachmentError: AttachmentError? = null,
    val selectedSection: ProjectDetailSection = ProjectDetailSection.OVERVIEW,
    val project: Project? = null,
    val financialMetrics: ProjectFinancialMetricsSnapshot = ProjectFinancialMetricsSnapshot(),
    val dailyLogs: List<DailyLog> = emptyList(),
    val allSiteTodos: List<SiteTodo> = emptyList(),
    val filteredSiteTodos: List<SiteTodo> = emptyList(),
    val siteTodoFilter: SiteTodoFilter = SiteTodoFilter.ALL,
    val progressTasks: List<ProgressTask> = emptyList(),
    val projectContacts: List<ProjectContact> = emptyList(),
    val linkableContacts: List<ProjectContact> = emptyList(),
    val allFinancialRecords: List<ProjectFinancialRecord> = emptyList(),
    val filteredFinancialRecords: List<ProjectFinancialRecord> = emptyList(),
    val financialFilter: ProjectFinancialFilter = ProjectFinancialFilter.ALL,
    val drawings: List<ProjectDrawing> = emptyList(),
    val documents: List<ProjectDocument> = emptyList(),
    val editProjectForm: ProjectEditFormState? = null,
    val dailyLogForm: DailyLogFormState? = null,
    val siteTodoForm: SiteTodoFormState? = null,
    val siteTodoReviewForm: SiteTodoReviewFormState? = null,
    val progressTaskForm: ProgressTaskFormState? = null,
    val projectContactForm: ProjectContactFormState? = null,
    val isLinkContactDialogOpen: Boolean = false,
    val financialRecordForm: FinancialRecordFormState? = null,
    val drawingForm: ProjectDrawingFormState? = null,
    val documentForm: ProjectDocumentFormState? = null,
    val documentStatusForm: ProjectDocumentStatusFormState? = null,
    val pendingDeleteTarget: ProjectDetailDeleteTarget? = null,
)

@StringRes
fun PaymentStatus.labelRes(): Int = when (this) {
    PaymentStatus.UNPAID -> R.string.projects_detail_payment_unpaid
    PaymentStatus.PARTIAL -> R.string.projects_detail_payment_partial
    PaymentStatus.PAID -> R.string.projects_detail_payment_paid
}

fun PaymentStatus.statusTone(): StatusTone = when (this) {
    PaymentStatus.UNPAID -> StatusTone.WARNING
    PaymentStatus.PARTIAL -> StatusTone.INFO
    PaymentStatus.PAID -> StatusTone.SUCCESS
}

@StringRes
fun TodoPriority.labelRes(): Int = when (this) {
    TodoPriority.HIGH -> R.string.projects_detail_priority_high
    TodoPriority.MEDIUM -> R.string.projects_detail_priority_medium
    TodoPriority.LOW -> R.string.projects_detail_priority_low
}

fun TodoPriority.statusTone(): StatusTone = when (this) {
    TodoPriority.HIGH -> StatusTone.DANGER
    TodoPriority.MEDIUM -> StatusTone.WARNING
    TodoPriority.LOW -> StatusTone.NEUTRAL
}

@StringRes
fun TodoIssueType.labelRes(): Int = when (this) {
    TodoIssueType.SAFETY -> R.string.projects_detail_issue_safety
    TodoIssueType.QUALITY -> R.string.projects_detail_issue_quality
    TodoIssueType.MATERIAL -> R.string.projects_detail_issue_material
    TodoIssueType.SCHEDULE -> R.string.projects_detail_issue_schedule
    TodoIssueType.GENERAL -> R.string.projects_detail_issue_general
}

@StringRes
fun SiteTodoReviewStatus.labelRes(): Int = when (this) {
    SiteTodoReviewStatus.RECTIFYING -> R.string.projects_detail_review_status_rectifying
    SiteTodoReviewStatus.AWAITING_REVIEW -> R.string.projects_detail_review_status_awaiting
    SiteTodoReviewStatus.CLOSED -> R.string.projects_detail_review_status_closed
}

fun SiteTodoReviewStatus.statusTone(): StatusTone = when (this) {
    SiteTodoReviewStatus.RECTIFYING -> StatusTone.WARNING
    SiteTodoReviewStatus.AWAITING_REVIEW -> StatusTone.INFO
    SiteTodoReviewStatus.CLOSED -> StatusTone.SUCCESS
}

@StringRes
fun SiteTodoReviewOutcome.labelRes(): Int = when (this) {
    SiteTodoReviewOutcome.PASSED -> R.string.projects_detail_review_outcome_passed
    SiteTodoReviewOutcome.RETURNED -> R.string.projects_detail_review_outcome_returned
}

fun SiteTodoReviewOutcome.statusTone(): StatusTone = when (this) {
    SiteTodoReviewOutcome.PASSED -> StatusTone.SUCCESS
    SiteTodoReviewOutcome.RETURNED -> StatusTone.DANGER
}

@StringRes
fun ProjectContactRole.labelRes(): Int = when (this) {
    ProjectContactRole.OWNER -> R.string.projects_detail_role_owner
    ProjectContactRole.CUSTOMER -> R.string.projects_detail_role_customer
    ProjectContactRole.SUPERVISOR -> R.string.projects_detail_role_supervisor
    ProjectContactRole.SUPPLIER -> R.string.projects_detail_role_supplier
    ProjectContactRole.TEAM -> R.string.projects_detail_role_team
    ProjectContactRole.OTHER -> R.string.projects_detail_role_other
}

@StringRes
fun ProjectFinancialDirection.labelRes(): Int = when (this) {
    ProjectFinancialDirection.INCOME -> R.string.projects_detail_finance_direction_income
    ProjectFinancialDirection.EXPENSE -> R.string.projects_detail_finance_direction_expense
}

fun ProjectFinancialDirection.statusTone(): StatusTone = when (this) {
    ProjectFinancialDirection.INCOME -> StatusTone.SUCCESS
    ProjectFinancialDirection.EXPENSE -> StatusTone.WARNING
}

@StringRes
fun ProjectFinancialCategory.labelRes(): Int = when (this) {
    ProjectFinancialCategory.COLLECTION -> R.string.projects_detail_finance_cat_collection
    ProjectFinancialCategory.REFUND -> R.string.projects_detail_finance_cat_refund
    ProjectFinancialCategory.REIMBURSEMENT -> R.string.projects_detail_finance_cat_reimbursement
    ProjectFinancialCategory.MATERIAL -> R.string.projects_detail_finance_cat_material
    ProjectFinancialCategory.LABOR -> R.string.projects_detail_finance_cat_labor
    ProjectFinancialCategory.INVOICE -> R.string.projects_detail_finance_cat_invoice
    ProjectFinancialCategory.RECEIPT -> R.string.projects_detail_finance_cat_receipt
    ProjectFinancialCategory.PAYMENT_REQUEST -> R.string.projects_detail_finance_cat_payment_request
    ProjectFinancialCategory.OTHER -> R.string.projects_detail_finance_cat_other
}

@StringRes
fun ProjectFinancialStatus.labelRes(): Int = when (this) {
    ProjectFinancialStatus.ACTIVE -> R.string.projects_detail_finance_status_active
    ProjectFinancialStatus.DRAFT -> R.string.projects_detail_finance_status_draft
    ProjectFinancialStatus.ARCHIVED -> R.string.projects_detail_finance_status_archived
}

fun ProjectFinancialStatus.statusTone(): StatusTone = when (this) {
    ProjectFinancialStatus.ACTIVE -> StatusTone.SUCCESS
    ProjectFinancialStatus.DRAFT -> StatusTone.WARNING
    ProjectFinancialStatus.ARCHIVED -> StatusTone.NEUTRAL
}

@StringRes
fun ProjectFinancialReminderStatus.labelRes(): Int = when (this) {
    ProjectFinancialReminderStatus.NONE -> R.string.projects_detail_finance_reminder_none
    ProjectFinancialReminderStatus.PENDING -> R.string.projects_detail_finance_reminder_pending
    ProjectFinancialReminderStatus.REMINDED -> R.string.projects_detail_finance_reminder_reminded
    ProjectFinancialReminderStatus.DONE -> R.string.projects_detail_finance_reminder_done
}

@StringRes
fun PhotoTag.labelRes(): Int = when (this) {
    PhotoTag.GENERAL -> R.string.projects_photo_tag_general
    PhotoTag.RECTIFICATION_BEFORE -> R.string.projects_photo_tag_rectification_before
    PhotoTag.RECTIFICATION_AFTER -> R.string.projects_photo_tag_rectification_after
    PhotoTag.HIDDEN_WORK -> R.string.projects_photo_tag_hidden_work
    PhotoTag.MATERIAL_ARRIVAL -> R.string.projects_photo_tag_material_arrival
    PhotoTag.COMPLETION_ACCEPTANCE -> R.string.projects_photo_tag_completion_acceptance
}

@StringRes
fun DrawingIssueStatus.labelRes(): Int = when (this) {
    DrawingIssueStatus.NONE -> R.string.projects_detail_drawing_issue_none
    DrawingIssueStatus.OPEN -> R.string.projects_detail_drawing_issue_open
    DrawingIssueStatus.IN_PROGRESS -> R.string.projects_detail_drawing_issue_in_progress
    DrawingIssueStatus.CLOSED -> R.string.projects_detail_drawing_issue_closed
}

fun DrawingIssueStatus.statusTone(): StatusTone = when (this) {
    DrawingIssueStatus.NONE -> StatusTone.SUCCESS
    DrawingIssueStatus.OPEN -> StatusTone.DANGER
    DrawingIssueStatus.IN_PROGRESS -> StatusTone.WARNING
    DrawingIssueStatus.CLOSED -> StatusTone.NEUTRAL
}

@StringRes
fun ProjectDrawingFileAvailabilityStatus.labelRes(): Int = when (this) {
    ProjectDrawingFileAvailabilityStatus.UNKNOWN -> R.string.projects_detail_drawing_file_unknown
    ProjectDrawingFileAvailabilityStatus.AVAILABLE -> R.string.projects_detail_drawing_file_available
    ProjectDrawingFileAvailabilityStatus.MISSING -> R.string.projects_detail_drawing_file_missing
}

fun ProjectDrawingFileAvailabilityStatus.statusTone(): StatusTone = when (this) {
    ProjectDrawingFileAvailabilityStatus.UNKNOWN -> StatusTone.NEUTRAL
    ProjectDrawingFileAvailabilityStatus.AVAILABLE -> StatusTone.SUCCESS
    ProjectDrawingFileAvailabilityStatus.MISSING -> StatusTone.DANGER
}

@StringRes
fun ProjectDocumentCategory.labelRes(): Int = when (this) {
    ProjectDocumentCategory.PAYMENT_REQUEST -> R.string.projects_detail_doc_cat_payment_request
    ProjectDocumentCategory.CONSTRUCTION -> R.string.projects_detail_doc_cat_construction
    ProjectDocumentCategory.CONSTRUCTION_TECHNICAL -> R.string.projects_detail_doc_cat_construction_technical
    ProjectDocumentCategory.CONSTRUCTION_MATERIAL -> R.string.projects_detail_doc_cat_construction_material
    ProjectDocumentCategory.CONSTRUCTION_SURVEY -> R.string.projects_detail_doc_cat_construction_survey
    ProjectDocumentCategory.CONSTRUCTION_RECORD -> R.string.projects_detail_doc_cat_construction_record
    ProjectDocumentCategory.CONSTRUCTION_TEST -> R.string.projects_detail_doc_cat_construction_test
    ProjectDocumentCategory.CONSTRUCTION_MANAGEMENT -> R.string.projects_detail_doc_cat_construction_management
    ProjectDocumentCategory.PROCESS_ACCEPTANCE -> R.string.projects_detail_doc_cat_process_acceptance
    ProjectDocumentCategory.COMPLETION_ACCEPTANCE -> R.string.projects_detail_doc_cat_completion_acceptance
    ProjectDocumentCategory.INVOICE -> R.string.projects_detail_doc_cat_invoice
    ProjectDocumentCategory.RECEIPT -> R.string.projects_detail_doc_cat_receipt
    ProjectDocumentCategory.CONTRACT -> R.string.projects_detail_doc_cat_contract
    ProjectDocumentCategory.ACCEPTANCE -> R.string.projects_detail_doc_cat_acceptance
    ProjectDocumentCategory.OTHER -> R.string.projects_detail_doc_cat_other
}

@StringRes
fun ProjectDocumentSubmissionStatus.labelRes(): Int = when (this) {
    ProjectDocumentSubmissionStatus.NOT_SUBMITTED -> R.string.projects_detail_doc_status_not_submitted
    ProjectDocumentSubmissionStatus.PENDING -> R.string.projects_detail_doc_status_pending
    ProjectDocumentSubmissionStatus.SUBMITTED -> R.string.projects_detail_doc_status_submitted
    ProjectDocumentSubmissionStatus.RETURNED -> R.string.projects_detail_doc_status_returned
    ProjectDocumentSubmissionStatus.CONFIRMED -> R.string.projects_detail_doc_status_confirmed
    ProjectDocumentSubmissionStatus.ARCHIVED -> R.string.projects_detail_doc_status_archived
}

fun ProjectDocumentSubmissionStatus.statusTone(): StatusTone = when (this) {
    ProjectDocumentSubmissionStatus.NOT_SUBMITTED -> StatusTone.NEUTRAL
    ProjectDocumentSubmissionStatus.PENDING -> StatusTone.WARNING
    ProjectDocumentSubmissionStatus.SUBMITTED -> StatusTone.INFO
    ProjectDocumentSubmissionStatus.RETURNED -> StatusTone.DANGER
    ProjectDocumentSubmissionStatus.CONFIRMED -> StatusTone.SUCCESS
    ProjectDocumentSubmissionStatus.ARCHIVED -> StatusTone.NEUTRAL
}

@StringRes
fun ProjectDocumentVersionState.labelRes(): Int = when (this) {
    ProjectDocumentVersionState.CURRENT -> R.string.projects_detail_doc_version_current
    ProjectDocumentVersionState.SUPERSEDED -> R.string.projects_detail_doc_version_superseded
    ProjectDocumentVersionState.VOIDED -> R.string.projects_detail_doc_version_voided
}

fun ProjectDocumentVersionState.statusTone(): StatusTone = when (this) {
    ProjectDocumentVersionState.CURRENT -> StatusTone.SUCCESS
    ProjectDocumentVersionState.SUPERSEDED -> StatusTone.WARNING
    ProjectDocumentVersionState.VOIDED -> StatusTone.DANGER
}
