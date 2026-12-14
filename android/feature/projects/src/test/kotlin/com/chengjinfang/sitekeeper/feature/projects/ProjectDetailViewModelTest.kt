package com.chengjinfang.sitekeeper.feature.projects

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase
import com.chengjinfang.sitekeeper.core.database.toEntity
import com.chengjinfang.sitekeeper.core.database.toLinkEntities
import com.chengjinfang.sitekeeper.core.file.AppAttachmentStorage
import com.chengjinfang.sitekeeper.core.file.AttachmentBucket
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.BusinessRecordOrigin
import com.chengjinfang.sitekeeper.core.model.DailyLog
import com.chengjinfang.sitekeeper.core.model.DecimalText
import com.chengjinfang.sitekeeper.core.model.DrawingIssueStatus
import com.chengjinfang.sitekeeper.core.model.LogPhoto
import com.chengjinfang.sitekeeper.core.model.PaymentStatus
import com.chengjinfang.sitekeeper.core.model.PhotoTag
import com.chengjinfang.sitekeeper.core.model.ProgressTask
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectChangeOrder
import com.chengjinfang.sitekeeper.core.model.ProjectChangeOrderConfirmationState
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
import com.chengjinfang.sitekeeper.core.model.ProjectFinancialStatus
import com.chengjinfang.sitekeeper.core.model.ProjectPaymentAllocation
import com.chengjinfang.sitekeeper.core.model.ProjectPaymentInstallment
import com.chengjinfang.sitekeeper.core.model.ProjectPaymentPlan
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.model.SiteTodo
import com.chengjinfang.sitekeeper.core.model.SiteTodoReview
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewOutcome
import com.chengjinfang.sitekeeper.core.model.SiteTodoReviewStatus
import com.chengjinfang.sitekeeper.core.model.TodoIssueType
import com.chengjinfang.sitekeeper.core.model.TodoPriority
import java.io.ByteArrayInputStream
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class ProjectDetailViewModelTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private lateinit var database: SitekeeperDatabase
    private lateinit var attachmentStorage: AppAttachmentStorage

    private val primaryProjectId = "P-MAIN-001"
    private val secondaryProjectId = "P-OTHER-002"

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        attachmentStorage = AppAttachmentStorage(tempFolder.newFolder("attachments"))
    }

    @After
    fun tearDown() {
        database.close()
        Dispatchers.resetMain()
    }

    @Test
    fun `overview edit preserves nested paymentPlans and changeOrders and supports quick status and delete`() =
        runTest {
            val plan = ProjectPaymentPlan(
                id = "PLAN-1",
                title = "Milestone Plan",
                direction = ProjectFinancialDirection.INCOME,
                counterparty = "Acme Owner",
                installments = listOf(
                    ProjectPaymentInstallment(
                        id = "INST-1",
                        title = "Deposit",
                        dueDate = BusinessDateText("2026-04-01"),
                        amount = DecimalText("30000"),
                    ),
                ),
            )
            val changeOrder = ProjectChangeOrder(
                id = "CO-1",
                title = "Extra Conduit Run",
                proposedAmount = DecimalText("5000"),
                confirmedAmount = DecimalText("4500"),
                confirmationState = ProjectChangeOrderConfirmationState.CONFIRMED,
            )
            val initialProject = Project(
                id = primaryProjectId,
                name = "Substation Upgrade",
                location = "Building A",
                status = ProjectStatus.ACTIVE,
                customerName = "Acme Builders",
                customerPhone = "13800138000",
                startDate = BusinessDateText("2026-03-01"),
                contractAmount = DecimalText("100000"),
                paidAmount = DecimalText("25000"),
                paymentStatus = PaymentStatus.PARTIAL,
                requiredDocumentCategories = listOf(
                    ProjectDocumentCategory.CONSTRUCTION_TECHNICAL,
                    ProjectDocumentCategory.COMPLETION_ACCEPTANCE,
                ),
                paymentPlans = listOf(plan),
                changeOrders = listOf(changeOrder),
                businessQuoteVersion = "V2",
            )
            database.projectDao().upsert(initialProject.toEntity(position = 4))

            val viewModel = createViewModel(primaryProjectId)
            startCollecting(viewModel)
            val loaded = awaitState(viewModel) { !it.isLoading && it.project != null }
            assertEquals("100000", loaded.financialMetrics.contractText)
            assertEquals("25000", loaded.financialMetrics.effectivePaidText)
            assertEquals("75000", loaded.financialMetrics.unpaidText)

            // Quick status update preserves nested fields and position
            viewModel.updateProjectStatus(ProjectStatus.PAUSED)
            awaitState(viewModel) { it.project?.status == ProjectStatus.PAUSED && !it.isSaving }

            // Edit project details
            viewModel.openEditProject()
            viewModel.updateEditProjectForm {
                it.copy(
                    name = "Substation Upgrade Phase 2",
                    managerName = "Engineer Li",
                    contractAmountInput = "120000",
                    nameError = false,
                    contractAmountError = false,
                )
            }
            viewModel.saveEditProject()
            awaitState(viewModel) {
                it.editProjectForm == null &&
                    !it.isSaving &&
                    it.project?.name == "Substation Upgrade Phase 2"
            }

            val savedEntity = database.projectDao().getById(primaryProjectId)!!
            val saved = savedEntity.toDomain()
            assertEquals(4, savedEntity.position)
            assertEquals("Substation Upgrade Phase 2", saved.name)
            assertEquals("Engineer Li", saved.managerName)
            assertEquals("120000", saved.contractAmount.rawText)
            assertEquals(listOf(plan), saved.paymentPlans)
            assertEquals(listOf(changeOrder), saved.changeOrders)
            assertEquals("V2", saved.businessQuoteVersion)
            assertEquals(
                listOf(
                    ProjectDocumentCategory.CONSTRUCTION_TECHNICAL,
                    ProjectDocumentCategory.COMPLETION_ACCEPTANCE,
                ),
                saved.requiredDocumentCategories,
            )

            // Delete project triggers callback and removes row
            val backCalled = CompletableDeferred<Unit>()
            viewModel.requestDeleteProject()
            viewModel.confirmDelete(onProjectDeleted = { backCalled.complete(Unit) })
            withContext(Dispatchers.Default) {
                withTimeout(5_000L) { backCalled.await() }
            }
            awaitState(viewModel) { it.isDeleted && !it.isSaving }
            assertNull(database.projectDao().getById(primaryProjectId))
        }

    @Test
    fun `daily log crud scopes to project and preserves existing photos on edit`() = runTest {
        database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
        val existingPhoto = LogPhoto(
            id = "PHOTO-1",
            fileName = "panel.jpg",
            note = "Panel wiring",
            tag = PhotoTag.HIDDEN_WORK,
        )
        val seededLog = DailyLog(
            id = "LOG-SEED",
            date = BusinessDateText("2026-03-10"),
            weather = "Sunny",
            content = "Installed main tray",
            workers = DecimalText("6"),
            photoFileName = "panel.jpg",
            photos = listOf(existingPhoto),
            linkedConstructionMethodIDs = listOf("CM-1"),
            projectId = primaryProjectId,
        )
        val otherProjectLog = DailyLog(
            id = "LOG-OTHER",
            date = BusinessDateText("2026-03-11"),
            content = "Other project work",
            projectId = secondaryProjectId,
        )
        database.dailyLogDao().upsert(seededLog.toEntity(position = 2))
        database.dailyLogDao().upsert(otherProjectLog.toEntity())

        val viewModel = createViewModel(primaryProjectId)
        startCollecting(viewModel)
        val initial = awaitState(viewModel) { !it.isLoading }
        assertEquals(listOf("LOG-SEED"), initial.dailyLogs.map { it.id })

        // Edit seeded log and verify photos + method links stay intact
        viewModel.openDailyLogForm(initial.dailyLogs.single())
        viewModel.updateDailyLogForm {
            it.copy(
                content = "Installed main tray and grounding bus",
                workersInput = "8",
                safety = "Lockout tagout verified",
            )
        }
        viewModel.saveDailyLog()
        awaitState(viewModel) {
            it.dailyLogForm == null &&
                !it.isSaving &&
                it.dailyLogs.single().content == "Installed main tray and grounding bus"
        }

        val editedEntity = database.dailyLogDao().getById("LOG-SEED")!!
        val edited = editedEntity.toDomain()
        assertEquals(2, editedEntity.position)
        assertEquals(listOf(existingPhoto), edited.photos)
        assertEquals("panel.jpg", edited.photoFileName)
        assertEquals(listOf("CM-1"), edited.linkedConstructionMethodIDs)

        // Add new log
        viewModel.openDailyLogForm(null)
        viewModel.updateDailyLogForm {
            it.copy(
                dateInput = "2026-03-12",
                weather = "Cloudy",
                content = "Cable pulling phase 1",
                workersInput = "10",
            )
        }
        viewModel.saveDailyLog()
        val afterAdd = awaitState(viewModel) {
            it.dailyLogForm == null && !it.isSaving && it.dailyLogs.size == 2
        }
        val addedLog = afterAdd.dailyLogs.first { it.id != "LOG-SEED" }
        assertEquals(primaryProjectId, addedLog.projectId)

        // Delete added log
        viewModel.requestDelete(ProjectDetailDeleteTarget.DailyLogItem(addedLog.id, addedLog.date.rawText))
        viewModel.confirmDelete()
        awaitState(viewModel) { !it.isSaving && it.dailyLogs.size == 1 }
        assertNull(database.dailyLogDao().getById(addedLog.id))
        assertNotNull(database.dailyLogDao().getById("LOG-OTHER"))
    }

    @Test
    fun `site todo crud filters and enforces review hasValidClosure and completion`() = runTest {
        database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
        val plainTodo = SiteTodo(
            id = "TODO-PLAIN",
            title = "Clean switchboard room",
            owner = "Zhang",
            priority = TodoPriority.LOW,
            issueType = TodoIssueType.GENERAL,
            projectId = primaryProjectId,
        )
        val reviewedTodo = SiteTodo(
            id = "TODO-REVIEW",
            title = "Fix transformer earthing",
            owner = "Wang",
            priority = TodoPriority.HIGH,
            issueType = TodoIssueType.SAFETY,
            rectificationBeforePhotoFileName = "before.jpg",
            projectId = primaryProjectId,
        )
        database.siteTodoDao().upsert(plainTodo.toEntity())
        database.siteTodoDao().upsert(reviewedTodo.toEntity())

        val viewModel = createViewModel(primaryProjectId)
        startCollecting(viewModel)
        awaitState(viewModel) { !it.isLoading && it.allSiteTodos.size == 2 }

        // Toggle plain todo done & filter
        viewModel.toggleSiteTodoDone("TODO-PLAIN")
        awaitState(viewModel) { state ->
            state.allSiteTodos.first { it.id == "TODO-PLAIN" }.isDone
        }
        viewModel.setSiteTodoFilter(SiteTodoFilter.OPEN)
        val openOnly = awaitState(viewModel) { it.siteTodoFilter == SiteTodoFilter.OPEN }
        assertEquals(listOf("TODO-REVIEW"), openOnly.filteredSiteTodos.map { it.id })

        viewModel.setSiteTodoFilter(SiteTodoFilter.DONE)
        val doneOnly = awaitState(viewModel) { it.siteTodoFilter == SiteTodoFilter.DONE }
        assertEquals(listOf("TODO-PLAIN"), doneOnly.filteredSiteTodos.map { it.id })
        viewModel.setSiteTodoFilter(SiteTodoFilter.ALL)

        // Open review, configure without history (canDisable == true), then disable
        viewModel.openSiteTodoReview("TODO-REVIEW")
        val reviewForm1 = awaitState(viewModel) { it.siteTodoReviewForm != null }.siteTodoReviewForm!!
        assertTrue(reviewForm1.canDisable)
        viewModel.setSiteTodoReviewAppendRecord(false)
        viewModel.updateSiteTodoReviewForm { it.copy(reviewer = "Supervisor Chen", note = "Needs double lug") }
        viewModel.saveSiteTodoReview()
        val withPendingReview = awaitState(viewModel) {
            it.siteTodoReviewForm == null &&
                it.allSiteTodos.first { t -> t.id == "TODO-REVIEW" }.review != null
        }.allSiteTodos.first { it.id == "TODO-REVIEW" }
        assertTrue(withPendingReview.review!!.canDisable)
        assertFalse(withPendingReview.isDone)

        // Record RETURNED review -> appends history, locks canDisable, stays open
        viewModel.openSiteTodoReview("TODO-REVIEW")
        viewModel.setSiteTodoReviewAppendRecord(true)
        viewModel.setSiteTodoReviewOutcome(SiteTodoReviewOutcome.RETURNED)
        viewModel.setSiteTodoReviewStatus(SiteTodoReviewStatus.RECTIFYING)
        viewModel.updateSiteTodoReviewForm { it.copy(reviewer = "Supervisor Chen", note = "Lug still loose") }
        viewModel.saveSiteTodoReview()
        val afterReturn = awaitState(viewModel) {
            it.siteTodoReviewForm == null &&
                it.allSiteTodos.first { t -> t.id == "TODO-REVIEW" }.review?.history?.size == 1
        }.allSiteTodos.first { it.id == "TODO-REVIEW" }
        assertFalse(afterReturn.review!!.canDisable)
        assertFalse(afterReturn.review!!.hasValidClosure)
        assertFalse(afterReturn.isDone)

        // Attempting to close with RETURNED fails validation and cannot disable review
        viewModel.openSiteTodoReview("TODO-REVIEW")
        val lockedForm = awaitState(viewModel) { it.siteTodoReviewForm != null }.siteTodoReviewForm!!
        assertFalse(lockedForm.canDisable)
        viewModel.setSiteTodoReviewEnabled(false)
        assertTrue(viewModel.uiState.value.siteTodoReviewForm!!.isReviewEnabled)
        viewModel.setSiteTodoReviewAppendRecord(true)
        viewModel.setSiteTodoReviewOutcome(SiteTodoReviewOutcome.RETURNED)
        viewModel.setSiteTodoReviewStatus(SiteTodoReviewStatus.CLOSED)
        viewModel.saveSiteTodoReview()
        val failedClosure = awaitState(viewModel) {
            it.siteTodoReviewForm?.closureError == true
        }
        assertFalse(failedClosure.allSiteTodos.first { it.id == "TODO-REVIEW" }.isDone)

        // Record PASSED + CLOSED -> valid closure, marks isDone = true and completedAt resolved
        viewModel.setSiteTodoReviewOutcome(SiteTodoReviewOutcome.PASSED)
        viewModel.updateSiteTodoReviewForm { it.copy(note = "Torque checked and passed") }
        viewModel.saveSiteTodoReview()
        val closedTodo = awaitState(viewModel) {
            it.siteTodoReviewForm == null &&
                it.allSiteTodos.first { t -> t.id == "TODO-REVIEW" }.isDone
        }.allSiteTodos.first { it.id == "TODO-REVIEW" }
        assertTrue(closedTodo.review!!.hasValidClosure)
        assertEquals(2, closedTodo.review!!.history.size)
        assertEquals(SiteTodoReviewStatus.CLOSED, closedTodo.review!!.status)
        assertNotNull(closedTodo.completedAt)
        assertEquals("before.jpg", closedTodo.rectificationBeforePhotoFileName)

        // Reopen closed reviewed todo -> normalizedReviewCompletion sets isDone=false & preserves history
        viewModel.toggleSiteTodoDone("TODO-REVIEW")
        val reopened = awaitState(viewModel) {
            !it.allSiteTodos.first { t -> t.id == "TODO-REVIEW" }.isDone
        }.allSiteTodos.first { it.id == "TODO-REVIEW" }
        assertEquals(SiteTodoReviewStatus.RECTIFYING, reopened.review!!.status)
        assertEquals(2, reopened.review!!.history.size)
        assertNull(reopened.completedAt)

        // Create and delete a todo
        viewModel.openSiteTodoForm(null)
        viewModel.updateSiteTodoForm { it.copy(title = "Verify cable tags", priority = TodoPriority.HIGH) }
        viewModel.saveSiteTodo()
        val withCreated = awaitState(viewModel) {
            it.siteTodoForm == null && it.allSiteTodos.size == 3
        }
        val created = withCreated.allSiteTodos.first { it.title == "Verify cable tags" }
        viewModel.requestDelete(ProjectDetailDeleteTarget.SiteTodoItem(created.id, created.title))
        viewModel.confirmDelete()
        awaitState(viewModel) { !it.isSaving && it.allSiteTodos.size == 2 }
    }

    @Test
    fun `progress task crud clamps completion between 0 and 100 percent`() = runTest {
        database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
        val viewModel = createViewModel(primaryProjectId)
        startCollecting(viewModel)
        awaitState(viewModel) { !it.isLoading }

        // Create with >100% -> clamped to 1.0
        viewModel.openProgressTaskForm(null)
        viewModel.updateProgressTaskForm {
            it.copy(
                title = "Foundation Pour",
                startDateInput = "2026-03-01",
                dueDateInput = "2026-03-20",
                completionPercentInput = "140",
                note = "Phase 1",
            )
        }
        viewModel.saveProgressTask()
        val afterCreate = awaitState(viewModel) {
            it.progressTaskForm == null && !it.isSaving && it.progressTasks.size == 1
        }
        val task = afterCreate.progressTasks.single()
        assertEquals(1.0, task.completion, 1e-6)
        assertEquals(1.0, task.clampedCompletion, 1e-6)

        // Edit with <0% -> clamped to 0.0, then set to 65%
        viewModel.openProgressTaskForm(task)
        viewModel.updateProgressTaskForm { it.copy(completionPercentInput = "-30") }
        viewModel.saveProgressTask()
        val afterNegativeEdit = awaitState(viewModel) {
            it.progressTaskForm == null &&
                !it.isSaving &&
                it.progressTasks.single().completion == 0.0
        }
        val taskZero = afterNegativeEdit.progressTasks.single()
        assertEquals(0.0, taskZero.clampedCompletion, 1e-6)

        viewModel.openProgressTaskForm(taskZero)
        viewModel.updateProgressTaskCompletionPercent(65)
        viewModel.saveProgressTask()
        awaitState(viewModel) {
            it.progressTaskForm == null &&
                !it.isSaving &&
                it.progressTasks.single().clampedCompletion == 0.65
        }

        // Delete task
        viewModel.requestDelete(ProjectDetailDeleteTarget.ProgressTaskItem(task.id, task.title))
        viewModel.confirmDelete()
        awaitState(viewModel) { !it.isSaving && it.progressTasks.isEmpty() }
    }

    @Test
    fun `project contacts upsertWithLinks preserves secondary links and unlinks cleanly`() = runTest {
        database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
        database.projectDao().upsert(Project(id = secondaryProjectId, name = "Other Site").toEntity())

        // Contact seeded in secondary project
        val sharedContact = ProjectContact(
            id = "CONTACT-SHARED",
            projectId = secondaryProjectId,
            name = "Master Wu",
            role = ProjectContactRole.TEAM,
            company = "Wu Electric",
            phone = "13900001111",
        )
        database.projectContactDao().upsertWithLinks(
            sharedContact.toEntity(),
            sharedContact.toLinkEntities(),
        )

        val viewModelMain = createViewModel(primaryProjectId)
        startCollecting(viewModelMain)
        val initial = awaitState(viewModelMain) { !it.isLoading }
        assertTrue(initial.projectContacts.isEmpty())
        assertEquals(listOf("CONTACT-SHARED"), initial.linkableContacts.map { it.id })

        // Link existing contact from secondary project into primary project
        viewModelMain.linkExistingContact("CONTACT-SHARED")
        val afterLink = awaitState(viewModelMain) {
            !it.isLinkContactDialogOpen &&
                !it.isSaving &&
                it.projectContacts.any { c -> c.id == "CONTACT-SHARED" }
        }
        assertTrue(afterLink.linkableContacts.isEmpty())
        val secondaryLinksBefore = database.projectContactDao().observeByProject(secondaryProjectId).first()
        assertEquals(listOf("CONTACT-SHARED"), secondaryLinksBefore.map { it.id })

        // Edit shared contact from primary project -> preserves link to secondary project
        viewModelMain.openProjectContactForm(afterLink.projectContacts.single())
        viewModelMain.updateProjectContactForm { it.copy(phone = "13900002222") }
        viewModelMain.saveProjectContact()
        awaitState(viewModelMain) {
            it.projectContactForm == null &&
                !it.isSaving &&
                it.projectContacts.single().phone == "13900002222"
        }
        val secondaryAfterEdit = database.projectContactDao().observeByProject(secondaryProjectId).first()
        assertEquals("13900002222", secondaryAfterEdit.single().phone)

        // Remove shared contact from primary project -> unlinks primary, keeps secondary intact
        val linkedCount = viewModelMain.uiState.value.projectContacts.single().allProjectIDs.size
        assertEquals(2, linkedCount)
        viewModelMain.requestDelete(
            ProjectDetailDeleteTarget.ContactItem("CONTACT-SHARED", "Master Wu", linkedCount),
        )
        viewModelMain.confirmDelete()
        awaitState(viewModelMain) { !it.isSaving && it.projectContacts.isEmpty() }

        val secondaryAfterUnlink = database.projectContactDao().observeByProject(secondaryProjectId).first()
        assertEquals(listOf("CONTACT-SHARED"), secondaryAfterUnlink.map { it.id })

        // Add a primary-only contact and delete it completely via deleteWithLinks
        viewModelMain.openProjectContactForm(null)
        viewModelMain.updateProjectContactForm {
            it.copy(
                name = "Owner Lin",
                role = ProjectContactRole.OWNER,
                phone = "13700009999",
            )
        }
        viewModelMain.saveProjectContact()
        val withNewContact = awaitState(viewModelMain) {
            it.projectContactForm == null && !it.isSaving && it.projectContacts.size == 1
        }
        val newContact = withNewContact.projectContacts.single()
        assertEquals(1, newContact.allProjectIDs.size)

        viewModelMain.requestDelete(
            ProjectDetailDeleteTarget.ContactItem(newContact.id, newContact.name, newContact.allProjectIDs.size),
        )
        viewModelMain.confirmDelete()
        awaitState(viewModelMain) { !it.isSaving && it.projectContacts.isEmpty() }
        assertNull(database.projectContactDao().getById(newContact.id))

        // Removing contact from its PRIMARY project promotes remaining linked project to primary
        val primaryLinkedContact = ProjectContact(
            id = "CONTACT-PROMOTE",
            projectId = primaryProjectId,
            relatedProjectIds = listOf(secondaryProjectId),
            name = "Supervisor Zhao",
            role = ProjectContactRole.SUPERVISOR,
        )
        database.projectContactDao().upsertWithLinks(
            primaryLinkedContact.toEntity(),
            primaryLinkedContact.toLinkEntities(),
        )
        awaitState(viewModelMain) { it.projectContacts.any { c -> c.id == "CONTACT-PROMOTE" } }
        viewModelMain.requestDelete(
            ProjectDetailDeleteTarget.ContactItem("CONTACT-PROMOTE", "Supervisor Zhao", 2),
        )
        viewModelMain.confirmDelete()
        awaitState(viewModelMain) { !it.isSaving && it.projectContacts.isEmpty() }
        val promoted = database.projectContactDao().getById("CONTACT-PROMOTE")!!.toDomain()
        assertEquals(secondaryProjectId, promoted.projectId)
        assertTrue(promoted.relatedProjectIds.isEmpty())
        assertEquals(
            listOf("CONTACT-SHARED", "CONTACT-PROMOTE"),
            database.projectContactDao().observeByProject(secondaryProjectId).first().map { it.id },
        )
    }

    @Test
    fun `financial summary excludes draft and archived and direction switches categories`() = runTest {
        val project = Project(
            id = primaryProjectId,
            name = "Financial Test Project",
            contractAmount = DecimalText("50000"),
            paidAmount = DecimalText("1000"),
        )
        database.projectDao().upsert(project.toEntity())

        val linkedDocRecord = ProjectFinancialRecord(
            id = "FIN-ACTIVE-EXP",
            projectId = primaryProjectId,
            date = BusinessDateText("2026-03-05"),
            direction = ProjectFinancialDirection.EXPENSE,
            category = ProjectFinancialCategory.MATERIAL,
            amount = DecimalText("1200.50"),
            counterparty = "Copper Cable Co",
            linkedDocumentIds = listOf("DOC-1", "DOC-2"),
            status = ProjectFinancialStatus.ACTIVE,
            origin = BusinessRecordOrigin(materialItemID = "MAT-9"),
            paymentAllocation = ProjectPaymentAllocation(planID = "PLAN-1", installmentID = "INST-1"),
        )
        val draftRecord = ProjectFinancialRecord(
            id = "FIN-DRAFT",
            projectId = primaryProjectId,
            date = BusinessDateText("2026-03-06"),
            direction = ProjectFinancialDirection.INCOME,
            category = ProjectFinancialCategory.COLLECTION,
            amount = DecimalText("90000"),
            status = ProjectFinancialStatus.DRAFT,
        )
        val archivedRecord = ProjectFinancialRecord(
            id = "FIN-ARCHIVED",
            projectId = primaryProjectId,
            date = BusinessDateText("2026-03-07"),
            direction = ProjectFinancialDirection.EXPENSE,
            category = ProjectFinancialCategory.LABOR,
            amount = DecimalText("80000"),
            status = ProjectFinancialStatus.ARCHIVED,
        )
        val invalidActive = ProjectFinancialRecord(
            id = "FIN-INVALID",
            projectId = primaryProjectId,
            date = BusinessDateText("2026-03-08"),
            direction = ProjectFinancialDirection.EXPENSE,
            category = ProjectFinancialCategory.OTHER,
            amount = DecimalText("not-a-number"),
            status = ProjectFinancialStatus.ACTIVE,
        )

        val dao = database.projectFinancialRecordDao()
        dao.upsert(linkedDocRecord.toEntity(position = 1))
        dao.upsert(draftRecord.toEntity())
        dao.upsert(archivedRecord.toEntity())
        dao.upsert(invalidActive.toEntity())

        val viewModel = createViewModel(primaryProjectId)
        startCollecting(viewModel)
        val initial = awaitState(viewModel) { !it.isLoading && it.allFinancialRecords.size == 4 }

        // Draft and Archived are excluded; invalid active increments invalidActiveCount
        assertEquals("0", initial.financialMetrics.incomeText)
        assertEquals("1200.5", initial.financialMetrics.expenseText)
        assertEquals("-1200.5", initial.financialMetrics.balanceText)
        assertEquals(1, initial.financialMetrics.invalidActiveCount)
        assertEquals("1000", initial.financialMetrics.effectivePaidText)
        assertEquals("49000", initial.financialMetrics.unpaidText)

        // Direction switching dynamically sets defaultCategory and limits allowedCategories
        viewModel.openFinancialRecordForm(null)
        val newForm = awaitState(viewModel) { it.financialRecordForm != null }.financialRecordForm!!
        assertEquals(ProjectFinancialDirection.EXPENSE, newForm.direction)
        assertEquals(ProjectFinancialCategory.MATERIAL, newForm.category)
        assertTrue(newForm.category.requiresAttachment)

        viewModel.setFinancialDirection(ProjectFinancialDirection.INCOME)
        val switchedToIncome = viewModel.uiState.value.financialRecordForm!!
        assertEquals(ProjectFinancialDirection.INCOME, switchedToIncome.direction)
        assertEquals(ProjectFinancialCategory.COLLECTION, switchedToIncome.category)
        assertFalse(switchedToIncome.category.requiresAttachment)

        viewModel.updateFinancialRecordForm {
            it.copy(
                amountInput = "15000",
                counterparty = "Acme Owner",
                status = ProjectFinancialStatus.ACTIVE,
            )
        }
        viewModel.saveFinancialRecord()
        val afterIncome = awaitState(viewModel) {
            it.financialRecordForm == null &&
                !it.isSaving &&
                it.allFinancialRecords.size == 5
        }
        assertEquals("15000", afterIncome.financialMetrics.incomeText)
        assertEquals("13799.5", afterIncome.financialMetrics.balanceText)
        assertEquals("15000", afterIncome.financialMetrics.effectivePaidText)
        assertEquals("35000", afterIncome.financialMetrics.unpaidText)

        // Edit existing record preserves linkedDocumentIds, origin, and paymentAllocation
        viewModel.openFinancialRecordForm(linkedDocRecord)
        viewModel.updateFinancialRecordForm { it.copy(note = "Updated invoice ref") }
        viewModel.saveFinancialRecord()
        awaitState(viewModel) {
            it.financialRecordForm == null &&
                !it.isSaving &&
                it.allFinancialRecords.first { r -> r.id == "FIN-ACTIVE-EXP" }.note == "Updated invoice ref"
        }
        val editedFinEntity = dao.getById("FIN-ACTIVE-EXP")!!
        val editedFin = editedFinEntity.toDomain()
        assertEquals(1, editedFinEntity.position)
        assertEquals(listOf("DOC-1", "DOC-2"), editedFin.linkedDocumentIds)
        assertEquals(BusinessRecordOrigin(materialItemID = "MAT-9"), editedFin.origin)
        assertEquals(
            ProjectPaymentAllocation(planID = "PLAN-1", installmentID = "INST-1"),
            editedFin.paymentAllocation,
        )

        // Delete draft record
        viewModel.requestDelete(
            ProjectDetailDeleteTarget.FinancialRecordItem("FIN-DRAFT", "Draft", "90000"),
        )
        viewModel.confirmDelete()
        awaitState(viewModel) { !it.isSaving && it.allFinancialRecords.size == 4 }
        assertNull(dao.getById("FIN-DRAFT"))
    }

    @Test
    fun `financial metrics display em dash when contract is empty or active collection is invalid`() =
        runTest {
            val project = Project(
                id = primaryProjectId,
                name = "Incomplete Finance",
                contractAmount = DecimalText.EMPTY,
                paidAmount = DecimalText("bad"),
            )
            database.projectDao().upsert(project.toEntity())
            database.projectFinancialRecordDao().upsert(
                ProjectFinancialRecord(
                    id = "FIN-BAD-COLLECTION",
                    projectId = primaryProjectId,
                    direction = ProjectFinancialDirection.INCOME,
                    category = ProjectFinancialCategory.COLLECTION,
                    amount = DecimalText("invalid"),
                    status = ProjectFinancialStatus.ACTIVE,
                ).toEntity(),
            )

            val viewModel = createViewModel(primaryProjectId)
            startCollecting(viewModel)
            val state = awaitState(viewModel) { !it.isLoading && it.project != null }

            assertEquals("—", state.financialMetrics.contractText)
            assertEquals("—", state.financialMetrics.effectivePaidText)
            assertEquals("—", state.financialMetrics.unpaidText)
            assertEquals(1, state.financialMetrics.invalidActiveCount)
        }

    @Test
    fun `project drawings crud importStream availability check external open failure and lossless links`() =
        runTest {
            database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
            val seededDrawing = ProjectDrawing(
                id = "DRAW-SEED",
                projectId = primaryProjectId,
                name = "Ground Floor Power Plan",
                drawingNumber = "E-101",
                discipline = "Electrical",
                floorArea = "1F",
                fileName = "seeded-plan.dwg",
                fileType = "dwg",
                version = "V1",
                isCurrentVersion = true,
                issuedAt = BusinessDateText("2026-03-02"),
                receiver = "Foreman Chen",
                relatedLogDate = BusinessDateText("2026-03-03"),
                linkedTodoIDs = listOf("TODO-1", "TODO-2"),
                linkedLogIDs = listOf("LOG-1"),
                linkedDocumentIDs = listOf("DOC-1"),
                issueStatus = DrawingIssueStatus.OPEN,
                issueNote = "Check panel clearance",
                importedAt = BusinessDateText("2026-03-02T08:00:00.000Z"),
            )
            val otherProjectDrawing = ProjectDrawing(
                id = "DRAW-OTHER",
                projectId = secondaryProjectId,
                name = "Other Site Plan",
            )
            database.projectDrawingDao().upsert(seededDrawing.toEntity(position = 3))
            database.projectDrawingDao().upsert(otherProjectDrawing.toEntity())

            val viewModel = createViewModel(primaryProjectId)
            startCollecting(viewModel)
            val initial = awaitState(viewModel) { !it.isLoading && it.drawings.size == 1 }
            assertEquals(listOf("DRAW-SEED"), initial.drawings.map { it.id })

            // Edit seeded drawing metadata and verify links/dates/position stay lossless
            viewModel.openProjectDrawingForm(initial.drawings.single())
            viewModel.updateProjectDrawingForm {
                it.copy(
                    name = "Ground Floor Power Plan Rev B",
                    version = "V2",
                    issueStatus = DrawingIssueStatus.IN_PROGRESS,
                    note = "Revised conduit routing",
                )
            }
            viewModel.saveProjectDrawing()
            awaitState(viewModel) {
                it.drawingForm == null &&
                    !it.isSaving &&
                    it.drawings.single().name == "Ground Floor Power Plan Rev B"
            }

            val editedEntity = database.projectDrawingDao().getById("DRAW-SEED")!!
            val edited = editedEntity.toDomain()
            assertEquals(3, editedEntity.position)
            assertEquals("V2", edited.version)
            assertEquals(DrawingIssueStatus.IN_PROGRESS, edited.issueStatus)
            assertEquals(listOf("TODO-1", "TODO-2"), edited.linkedTodoIDs)
            assertEquals(listOf("LOG-1"), edited.linkedLogIDs)
            assertEquals(listOf("DOC-1"), edited.linkedDocumentIDs)
            assertEquals(BusinessDateText("2026-03-02"), edited.issuedAt)
            assertEquals(BusinessDateText("2026-03-03"), edited.relatedLogDate)

            // Create new drawing and associate file via importStream (including empty file error check)
            viewModel.openProjectDrawingForm(null)
            viewModel.importDrawingFromStream(ByteArrayInputStream(ByteArray(0)), "empty.dwg")
            awaitState(viewModel) {
                !it.isImportingAttachment && it.attachmentError == AttachmentError.EmptyFile
            }

            viewModel.importDrawingFromStream(
                inputStream = ByteArrayInputStream("CAD-DRAWING-CONTENT".toByteArray()),
                originalName = "Substation_L2.DWG",
            )
            val withImported = awaitState(viewModel) {
                !it.isImportingAttachment && it.drawingForm?.fileName?.endsWith(".dwg") == true
            }
            val importedForm = withImported.drawingForm!!
            assertEquals("Substation_L2", importedForm.name)
            assertEquals("dwg", importedForm.fileType)
            assertEquals(
                ProjectDrawingFileAvailabilityStatus.AVAILABLE,
                importedForm.fileAvailabilityStatus,
            )
            assertTrue(attachmentStorage.exists(AttachmentBucket.DRAWING, importedForm.fileName))

            viewModel.updateProjectDrawingForm {
                it.copy(drawingNumber = "E-201", discipline = "HV", floorArea = "2F")
            }
            viewModel.saveProjectDrawing()
            val afterCreate = awaitState(viewModel) {
                it.drawingForm == null && !it.isSaving && it.drawings.size == 2
            }
            val created = afterCreate.drawings.first { it.id != "DRAW-SEED" }
            assertEquals(ProjectDrawingFileAvailabilityStatus.AVAILABLE, created.fileAvailabilityStatus)

            // Availability check: AVAILABLE -> delete local file -> MISSING
            viewModel.checkDrawingFileAvailability(created.id)
            val checkedAvailable = awaitState(viewModel) {
                !it.isSaving &&
                    !it.drawings.first { d -> d.id == created.id }.fileAvailabilityCheckedAt.isEmpty
            }.drawings.first { it.id == created.id }
            assertEquals(
                ProjectDrawingFileAvailabilityStatus.AVAILABLE,
                checkedAvailable.fileAvailabilityStatus,
            )

            assertTrue(attachmentStorage.deleteFile(AttachmentBucket.DRAWING, created.fileName))
            viewModel.checkDrawingFileAvailability(created.id)
            val checkedMissing = awaitState(viewModel) {
                !it.isSaving &&
                    it.drawings.first { d -> d.id == created.id }.fileAvailabilityStatus ==
                    ProjectDrawingFileAvailabilityStatus.MISSING
            }.drawings.first { it.id == created.id }
            assertFalse(checkedMissing.fileAvailabilityCheckedAt.isEmpty)

            // External open failure persistence
            val failureReason = "No compatible viewer app installed (application/acad)"
            viewModel.recordDrawingExternalOpenFailure(created.id, failureReason)
            val afterOpenFail = awaitState(viewModel) {
                it.attachmentError == AttachmentError.ExternalOpenFailed(failureReason) &&
                    it.drawings.first { d -> d.id == created.id }.externalOpenFailureReason == failureReason
            }
            val failedDrawing = afterOpenFail.drawings.first { it.id == created.id }
            assertFalse(failedDrawing.externalOpenFailedAt.isEmpty)

            // Delete drawing
            viewModel.requestDelete(ProjectDetailDeleteTarget.DrawingItem(created.id, created.name))
            viewModel.confirmDelete()
            awaitState(viewModel) { !it.isSaving && it.drawings.size == 1 }
            assertNull(database.projectDrawingDao().getById(created.id))
            assertNotNull(database.projectDrawingDao().getById("DRAW-OTHER"))
        }

    @Test
    fun `project documents crud importStream statusHistory transition and lossless field preservation`() =
        runTest {
            database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())
            val initialHistory = ProjectDocumentStatusHistoryEntry(
                id = "HIST-1",
                fromStatus = ProjectDocumentSubmissionStatus.NOT_SUBMITTED,
                toStatus = ProjectDocumentSubmissionStatus.PENDING,
                operatorName = "Engineer Li",
                changedAt = BusinessDateText("2026-03-04T10:00:00.000Z"),
                reason = "Prepared for inspection",
            )
            val seededDoc = ProjectDocument(
                id = "DOC-SEED",
                projectId = primaryProjectId,
                title = "Switchgear Inspection Form",
                category = ProjectDocumentCategory.CONSTRUCTION_TEST,
                fileName = "seeded-doc.pdf",
                fileType = "pdf",
                pageCount = 3,
                amount = DecimalText("2500"),
                linkedFinancialRecordId = "FIN-99",
                linkedConstructionMethodIDs = listOf("CM-10", "CM-11"),
                submissionStatus = ProjectDocumentSubmissionStatus.PENDING,
                responsiblePerson = "Zhang",
                formedAt = BusinessDateText("2026-03-04"),
                archiveNumber = "ARC-001",
                workSection = "Substation",
                createdAt = BusinessDateText("2026-03-04T09:00:00.000Z"),
                statusHistory = listOf(initialHistory),
                versionNumber = 1,
                versionState = ProjectDocumentVersionState.CURRENT,
                replacesDocumentId = "DOC-OLD",
                replacedByDocumentId = "DOC-NEW",
            )
            database.projectDocumentDao().upsert(seededDoc.toEntity(position = 5))

            val viewModel = createViewModel(primaryProjectId)
            startCollecting(viewModel)
            val initial = awaitState(viewModel) { !it.isLoading && it.documents.size == 1 }

            // Edit metadata and verify lossless links & statusHistory preservation
            viewModel.openProjectDocumentForm(initial.documents.single())
            viewModel.updateProjectDocumentForm {
                it.copy(
                    title = "Switchgear Inspection Form Final",
                    amountInput = "4500.50",
                    versionNumberInput = "2",
                    versionState = ProjectDocumentVersionState.SUPERSEDED,
                    note = "Updated archive metadata",
                )
            }
            viewModel.saveProjectDocument()
            awaitState(viewModel) {
                it.documentForm == null &&
                    !it.isSaving &&
                    it.documents.single().title == "Switchgear Inspection Form Final"
            }

            val editedEntity = database.projectDocumentDao().getById("DOC-SEED")!!
            val edited = editedEntity.toDomain()
            assertEquals(5, editedEntity.position)
            assertEquals("4500.5", edited.amount.rawText)
            assertEquals(2, edited.versionNumber)
            assertEquals(ProjectDocumentVersionState.SUPERSEDED, edited.versionState)
            assertEquals("FIN-99", edited.linkedFinancialRecordId)
            assertEquals(listOf("CM-10", "CM-11"), edited.linkedConstructionMethodIDs)
            assertEquals("DOC-OLD", edited.replacesDocumentId)
            assertEquals("DOC-NEW", edited.replacedByDocumentId)
            assertEquals(BusinessDateText("2026-03-04"), edited.formedAt)
            assertEquals(listOf(initialHistory), edited.statusHistory)

            // Status transition appends history entry and preserves lossless links
            viewModel.openProjectDocumentStatusDialog(edited)
            viewModel.updateProjectDocumentStatusForm {
                it.copy(
                    targetStatus = ProjectDocumentSubmissionStatus.SUBMITTED,
                    operatorName = "Inspector Wang",
                    reason = "Submitted to supervisor",
                )
            }
            viewModel.submitProjectDocumentStatusTransition()
            val afterTransition = awaitState(viewModel) {
                it.documentStatusForm == null &&
                    !it.isSaving &&
                    it.documents.single().submissionStatus == ProjectDocumentSubmissionStatus.SUBMITTED
            }.documents.single()
            assertEquals(2, afterTransition.statusHistory.size)
            val appendedEntry = afterTransition.statusHistory.last()
            assertEquals(ProjectDocumentSubmissionStatus.PENDING, appendedEntry.fromStatus)
            assertEquals(ProjectDocumentSubmissionStatus.SUBMITTED, appendedEntry.toStatus)
            assertEquals("Inspector Wang", appendedEntry.operatorName)
            assertEquals("Submitted to supervisor", appendedEntry.reason)
            assertFalse(appendedEntry.changedAt.isEmpty)
            assertEquals("FIN-99", afterTransition.linkedFinancialRecordId)

            // Create new document with importStream
            viewModel.openProjectDocumentForm(null)
            viewModel.importDocumentFromStream(
                inputStream = ByteArrayInputStream("%PDF-1.4\nSample".toByteArray()),
                originalName = "completion_cert.pdf",
                mimeType = "application/pdf",
            )
            val withImported = awaitState(viewModel) {
                !it.isImportingAttachment && it.documentForm?.fileName?.endsWith(".pdf") == true
            }
            val importedFileName = withImported.documentForm!!.fileName
            assertEquals("completion_cert", withImported.documentForm!!.title)
            assertEquals("pdf", withImported.documentForm!!.fileType)
            assertEquals("1", withImported.documentForm!!.pageCountInput)
            assertTrue(attachmentStorage.exists(AttachmentBucket.DOCUMENT, importedFileName))

            viewModel.saveProjectDocument()
            val afterAdd = awaitState(viewModel) {
                it.documentForm == null && !it.isSaving && it.documents.size == 2
            }
            val createdDoc = afterAdd.documents.first { it.id != "DOC-SEED" }
            assertEquals(importedFileName, createdDoc.fileName)

            // Delete document removes DB row and unreferenced file
            viewModel.requestDelete(ProjectDetailDeleteTarget.DocumentItem(createdDoc.id, createdDoc.title))
            viewModel.confirmDelete()
            awaitState(viewModel) { !it.isSaving && it.documents.size == 1 }
            assertNull(database.projectDocumentDao().getById(createdDoc.id))
            assertFalse(attachmentStorage.exists(AttachmentBucket.DOCUMENT, importedFileName))
        }

    @Test
    fun `daily log photos and site todo before after photos attach and remove cleanly`() = runTest {
        database.projectDao().upsert(Project(id = primaryProjectId, name = "Main Site").toEntity())

        // Write legacy photo file on disk to verify deletion/preservation behavior
        attachmentStorage.ensureDirectories()
        attachmentStorage.photoFile("legacy.jpg").writeBytes(byteArrayOf(1, 2, 3))
        attachmentStorage.photoFile("shared.jpg").writeBytes(byteArrayOf(7, 8, 9))

        val legacyLog = DailyLog(
            id = "LOG-LEGACY",
            date = BusinessDateText("2026-03-10"),
            content = "Conduit trenching",
            photoFileName = "legacy.jpg",
            photos = emptyList(),
            linkedConstructionMethodIDs = listOf("CM-7"),
            projectId = primaryProjectId,
        )
        val sharedPhotoLog = DailyLog(
            id = "LOG-SHARED",
            date = BusinessDateText("2026-03-11"),
            content = "Shared evidence log",
            photos = listOf(LogPhoto(id = "P-SHARED", fileName = "shared.jpg")),
            projectId = primaryProjectId,
        )
        val todo = SiteTodo(
            id = "TODO-PHOTOS",
            title = "Repair cable tray grounding",
            owner = "Wang",
            drawingIssueLocation = "Axis B-4",
            rectificationBeforePhotoFileName = "shared.jpg",
            linkedConstructionMethodIDs = listOf("CM-2"),
            review = SiteTodoReview(status = SiteTodoReviewStatus.RECTIFYING, reviewer = "Wang"),
            projectId = primaryProjectId,
        )
        database.dailyLogDao().upsert(legacyLog.toEntity(position = 2))
        database.dailyLogDao().upsert(sharedPhotoLog.toEntity(position = 3))
        database.siteTodoDao().upsert(todo.toEntity(position = 4))

        val viewModel = createViewModel(primaryProjectId)
        startCollecting(viewModel)
        awaitState(viewModel) {
            !it.isLoading && it.dailyLogs.size == 2 && it.allSiteTodos.size == 1
        }

        // Attach a tagged photo to legacy DailyLog
        val targetLog = viewModel.uiState.value.dailyLogs.first { it.id == "LOG-LEGACY" }
        viewModel.openDailyLogForm(targetLog)
        assertEquals(listOf("legacy.jpg"), viewModel.uiState.value.dailyLogForm!!.photos.map { it.fileName })
        viewModel.updateDailyLogForm {
            it.copy(
                selectedPhotoTag = PhotoTag.MATERIAL_ARRIVAL,
                pendingPhotoNote = "Cable reel arrived",
            )
        }
        viewModel.importDailyLogPhotoFromStream(
            inputStream = ByteArrayInputStream(byteArrayOf(4, 5, 6)),
            originalName = "reel.jpg",
            mimeType = "image/jpeg",
        )
        val logFormAfterImport = awaitState(viewModel) {
            !it.isImportingAttachment && it.dailyLogForm?.photos?.size == 2
        }.dailyLogForm!!
        val addedPhoto = logFormAfterImport.photos.last()
        assertEquals(PhotoTag.MATERIAL_ARRIVAL, addedPhoto.tag)
        assertEquals("Cable reel arrived", addedPhoto.note)
        assertTrue(attachmentStorage.exists(AttachmentBucket.PHOTO, addedPhoto.fileName))

        viewModel.saveDailyLog()
        val logAfterAdd = awaitState(viewModel) {
            it.dailyLogForm == null &&
                !it.isSaving &&
                it.dailyLogs.first { l -> l.id == "LOG-LEGACY" }.photos.size == 2
        }.dailyLogs.first { it.id == "LOG-LEGACY" }
        assertEquals("legacy.jpg", logAfterAdd.photoFileName)
        assertEquals(listOf("CM-7"), logAfterAdd.linkedConstructionMethodIDs)

        // Remove legacy photo -> clears photoFileName so it doesn't reappear & deletes unreferenced file
        viewModel.openDailyLogForm(logAfterAdd)
        val legacyPhotoId = viewModel.uiState.value.dailyLogForm!!.photos.first { it.fileName == "legacy.jpg" }.id
        viewModel.removeDailyLogPhoto(legacyPhotoId)
        viewModel.saveDailyLog()
        val logAfterRemoveLegacy = awaitState(viewModel) {
            it.dailyLogForm == null &&
                !it.isSaving &&
                it.dailyLogs.first { l -> l.id == "LOG-LEGACY" }.photoAttachments.size == 1
        }.dailyLogs.first { it.id == "LOG-LEGACY" }
        assertNull(logAfterRemoveLegacy.photoFileName)
        assertEquals(listOf(addedPhoto.fileName), logAfterRemoveLegacy.allPhotoFileNames)
        assertEquals(listOf("CM-7"), logAfterRemoveLegacy.linkedConstructionMethodIDs)
        assertFalse(attachmentStorage.exists(AttachmentBucket.PHOTO, "legacy.jpg"))
        assertTrue(attachmentStorage.exists(AttachmentBucket.PHOTO, addedPhoto.fileName))

        // Deleting LOG-SHARED must NOT delete shared.jpg while TODO-PHOTOS still references it
        viewModel.requestDelete(ProjectDetailDeleteTarget.DailyLogItem("LOG-SHARED", "2026-03-11"))
        viewModel.confirmDelete()
        awaitState(viewModel) { !it.isSaving && it.dailyLogs.size == 1 }
        assertTrue(attachmentStorage.exists(AttachmentBucket.PHOTO, "shared.jpg"))

        // SiteTodo before/after photo attach & clear preserves existing fields
        val targetTodo = viewModel.uiState.value.allSiteTodos.single()
        viewModel.openSiteTodoForm(targetTodo)
        viewModel.importSiteTodoPhotoFromStream(
            slot = SiteTodoPhotoSlot.AFTER,
            inputStream = ByteArrayInputStream(byteArrayOf(10, 11, 12)),
            originalName = "after_fix.png",
            mimeType = "image/png",
        )
        val afterTodoImport = awaitState(viewModel) {
            !it.isImportingAttachment && it.siteTodoForm?.rectificationAfterPhotoFileName != null
        }.siteTodoForm!!
        val afterFileName = afterTodoImport.rectificationAfterPhotoFileName!!
        assertTrue(attachmentStorage.exists(AttachmentBucket.PHOTO, afterFileName))

        viewModel.saveSiteTodo()
        val savedTodo = awaitState(viewModel) {
            it.siteTodoForm == null &&
                !it.isSaving &&
                it.allSiteTodos.single().rectificationAfterPhotoFileName == afterFileName
        }.allSiteTodos.single()
        assertEquals("shared.jpg", savedTodo.rectificationBeforePhotoFileName)
        assertEquals(listOf("CM-2"), savedTodo.linkedConstructionMethodIDs)
        assertEquals("Axis B-4", savedTodo.drawingIssueLocation)
        assertNotNull(savedTodo.review)

        // Clear Before photo -> deletes unreferenced shared.jpg from disk, keeps After photo & fields intact
        viewModel.openSiteTodoForm(savedTodo)
        viewModel.clearSiteTodoPhoto(SiteTodoPhotoSlot.BEFORE)
        viewModel.saveSiteTodo()
        val clearedBeforeTodo = awaitState(viewModel) {
            it.siteTodoForm == null &&
                !it.isSaving &&
                it.allSiteTodos.single().rectificationBeforePhotoFileName == null
        }.allSiteTodos.single()
        assertEquals(afterFileName, clearedBeforeTodo.rectificationAfterPhotoFileName)
        assertEquals(listOf("CM-2"), clearedBeforeTodo.linkedConstructionMethodIDs)
        assertNotNull(clearedBeforeTodo.review)
        assertFalse(attachmentStorage.exists(AttachmentBucket.PHOTO, "shared.jpg"))
        assertTrue(attachmentStorage.exists(AttachmentBucket.PHOTO, afterFileName))
    }

    private fun createViewModel(projectId: String): ProjectDetailViewModel =
        ProjectDetailViewModel(
            projectId = projectId,
            projectDao = database.projectDao(),
            dailyLogDao = database.dailyLogDao(),
            siteTodoDao = database.siteTodoDao(),
            progressTaskDao = database.progressTaskDao(),
            projectContactDao = database.projectContactDao(),
            projectFinancialRecordDao = database.projectFinancialRecordDao(),
            projectDrawingDao = database.projectDrawingDao(),
            projectDocumentDao = database.projectDocumentDao(),
            attachmentStorage = attachmentStorage,
        )

    private fun TestScope.startCollecting(viewModel: ProjectDetailViewModel) {
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            viewModel.uiState.collect {}
        }
    }

    private suspend fun awaitState(
        viewModel: ProjectDetailViewModel,
        timeoutMs: Long = 5_000L,
        predicate: (ProjectDetailUiState) -> Boolean,
    ): ProjectDetailUiState = withContext(Dispatchers.Default) {
        withTimeout(timeoutMs) {
            viewModel.uiState.first(predicate)
        }
    }
}
