import Foundation
import Testing
@testable import sitekeeper

extension ProjectDetailRoutingHelpersTests {
    @Test func deliveryChecklistCountsTheFullPeriodButListsOnlyTwentyMissingDates() {
        var project = Project(name: "A", location: "", startDate: .init(legacyText: "2020-01-01"),
                              expectedEndDate: .init(legacyText: "2021-01-05"))
        func checklist(_ logs: [DailyLog] = []) -> String {
            ReportBuilder.projectDeliveryChecklistText(
                project: project, logs: logs, drawings: [], contacts: [], financialRecords: [],
                documents: [], todos: [], quickNotes: []
            )
        }
        let log = DailyLog(date: .init(legacyText: "2020-01-01"), weather: "", content: "", workers: 1)
        let report = checklist([log, log])
        #expect(report.contains(ReportBuilder.locFormat("   - 应覆盖施工日: %lld 天", Int64(371))))
        #expect(report.contains(ReportBuilder.locFormat("   - 结果: 缺 %lld 天", Int64(370))))
        #expect(report.contains("2020-01-21"))
        #expect(!report.contains("2020-01-22"))

        project.startDate = .init(legacyText: "2999-01-01")
        project.expectedEndDate = .empty
        let future = checklist()
        #expect(future.contains(ReportBuilder.loc("开工前")))
        #expect(future.contains(ReportBuilder.locFormat("   - 应覆盖施工日: %lld 天", Int64(0))))
        let noLogs = ReportBuilder.loc("   - 结果: 未设置开工日期，且未记录施工日志")
        #expect(!future.contains(noLogs))
        project.startDate = .empty
        #expect(checklist().contains(noLogs))
        #expect(checklist([log]).contains(ReportBuilder.loc("   - 结果: 未设置完整工期，按现有日志交付")))
    }

    @Test func coverageCountsAllProjectDaysAndExcludesFutureDates() throws {
        let today = try #require(CalendarDay("2025-01-05"))
        var project = Project(name: "A", location: "", startDate: .init(legacyText: "2024-01-01"))
        let log = DailyLog(date: .init(legacyText: "2024-01-01"), weather: "", content: "", workers: 1)
        let result = ProjectDeliveryLogCoverage.calculate(project: project, logs: [log, log], today: today, timeZone: .gmt)
        #expect(result.expectedCount == 371)
        #expect(result.missingCount == 370)
        #expect(result.samples.count == 5)
        #expect(result.samples.first == "2024-01-02")
        project.startDate = .init(legacyText: "2025-01-06")
        let future = ProjectDeliveryLogCoverage.calculate(project: project, logs: [], today: today, timeZone: .gmt)
        #expect(future.expectedCount == 0 && future.missingCount == 0)
    }

    @MainActor @Test func projectFormRejectsBlankNameReversedDatesAndFractionalCents() {
        let draft = ProjectEditDraft(project: Project(name: "A", location: ""))
        #expect(draft.canSave)
        draft.name = "  "
        #expect(!draft.canSave)
        draft.name = "B"
        draft.startDate = .init(legacyText: "2026-04-23")
        draft.expectedEndDate = .init(legacyText: "2026-04-22")
        #expect(!draft.canSave)
        draft.expectedEndDate = draft.startDate
        draft.contractAmount = "123.456"
        #expect(!draft.canSave)
        draft.contractAmount = "123.45"
        #expect(draft.canSave)
    }

    @Test func counterpartyGroupsUseOnlyFormalRowsAndExactNames() throws {
        let projectID = UUID()
        let records = [
            ProjectFinancialRecord(projectId: projectID, amount: 2, counterparty: " ACME "),
            ProjectFinancialRecord(projectId: projectID, amount: 3, counterparty: "acme"),
            ProjectFinancialRecord(projectId: projectID, amount: 8, counterparty: "ACME", status: .draft),
            ProjectFinancialRecord(projectId: projectID, amount: 9, counterparty: "ACME", status: .archived)
        ]
        let directory = BookCounterpartyDirectory(
            records: records, supplierProfiles: [],
            projectContacts: [ProjectContact(projectId: projectID, name: "ACME South")],
            projectCustomerName: ""
        )
        let totals = directory.counterpartySummaries { _ in false }
        #expect(totals.count == 1)
        let total = try #require(totals.first)
        #expect(total.expenseAmount == 5)
        #expect(total.match.isEmpty)
        #expect(directory.counterpartyRecords(for: total.id).count == 2)
    }

    @Test func payableAllocationsRequireLiveMatchingPlanAndInstallment() {
        let part = ProjectPaymentInstallment(title: "Part", dueDate: .today(), amount: 150)
        let plan = ProjectPaymentPlan(title: "Plan", direction: .expense, counterparty: "", installments: [part])
        let project = Project(name: "A", location: "", paymentPlans: [plan])
        var row = ProjectFinancialRecord(projectId: project.id, amount: 25,
            paymentAllocation: .init(planID: plan.id, installmentID: part.id))
        #expect(ProjectPaymentMetrics.hasValidPayableAllocations(project: project, records: [row]))
        #expect(!ProjectPaymentMetrics.hasValidPayableAllocations(project: project, records: [row, row]))
        row.paymentAllocation?.installmentID = UUID()
        #expect(!ProjectPaymentMetrics.hasValidPayableAllocations(project: project, records: [row]))
        row.status = .draft
        #expect(ProjectPaymentMetrics.hasValidPayableAllocations(project: project, records: [row]))
    }

    @Test(arguments: ProjectFieldAction.allCases)
    func fieldActionsRequireAnEditableLiveProjectAndKeepTheFirstRoute(_ action: ProjectFieldAction) {
        let id = UUID()
        var state = ProjectDetailRouteState(mode: .assets)
        state.openFieldAction(action, projectID: id, liveProjectID: nil, canEdit: true)
        state.openFieldAction(action, projectID: id, liveProjectID: UUID(), canEdit: true)
        state.openFieldAction(action, projectID: id, liveProjectID: id, canEdit: false)
        #expect(state.presentation == nil && state.fieldCameraProjectID == nil)
        state.openFieldAction(action, projectID: id, liveProjectID: id, canEdit: true)
        state.openFieldAction(action == .camera ? .log : .camera, projectID: id, liveProjectID: id, canEdit: true)
        let sheetID = action == .camera ? nil : (action == .log ? "quickAdd-log" : "addFinancial")
        #expect(state.presentation?.id == sheetID)
        #expect(state.fieldCameraProjectID == (action == .camera ? id : nil))
        #expect(state.mode == .assets)
    }
}

struct ProjectDetailRoutingHelpersTests {
    @Test func explicitSectionSelectionCanRepeatWithoutDuplicatingAutomaticSync() throws {
        var state = ProjectDetailRouteState(mode: .overview)
        state.selectMode(.finance, anchor: .finance, prefersInlineSections: true, isUserInitiated: true)
        let first = try #require(state.anchorRequest)
        #expect(first.anchor == .finance)

        state.requestAnchorScroll(.finance)
        #expect(state.anchorRequest?.id == first.id)

        state.selectMode(.finance, anchor: .finance, prefersInlineSections: true, isUserInitiated: true)
        let repeated = try #require(state.anchorRequest)
        #expect(repeated.anchor == .finance)
        #expect(repeated.id != first.id)
        state.requestAnchorScroll(.finance)
        #expect(state.anchorRequest?.id == repeated.id)

        state.selectMode(.records, anchor: .records, prefersInlineSections: true, isUserInitiated: true)
        let records = try #require(state.anchorRequest)
        state.selectMode(.records, anchor: .records, prefersInlineSections: true, isUserInitiated: true)
        #expect(state.anchorRequest?.anchor == .records)
        #expect(state.anchorRequest?.id != records.id)
    }

    @Test func automaticAndCompactModeChangesKeepTheirExistingScrollBehavior() throws {
        var state = ProjectDetailRouteState(mode: .overview)
        state.selectMode(.finance, anchor: .finance, prefersInlineSections: true, isUserInitiated: false)
        let initial = try #require(state.anchorRequest)
        state.selectMode(.finance, anchor: .finance, prefersInlineSections: true, isUserInitiated: false)
        #expect(state.anchorRequest?.id == initial.id)

        var compact = ProjectDetailRouteState(mode: .overview)
        compact.selectMode(.finance, anchor: .finance, prefersInlineSections: false, isUserInitiated: true)
        #expect(compact.mode == .finance)
        #expect(compact.anchorRequest == nil)
        compact.selectMode(.records, anchor: .records, prefersInlineSections: false, isUserInitiated: true)
        #expect(compact.mode == .records)
        #expect(compact.anchorRequest == nil)
    }

    @Test(arguments: [AppLanguage.chinese, .traditionalChinese, .english])
    func methodPreviewFormatsKeepNumericAndObjectArgumentsDistinct(language: AppLanguage) {
        let bundle = AppLocalization.localizedBundle(language: language)
        let preview = bundle.localizedString(forKey: "将生成 %1$lld 条待办 + 2 份资料（%2$@）", value: nil, table: nil)
        let body = bundle.localizedString(forKey: "%1$lld 行 · %2$@", value: nil, table: nil)
        let expectedPreview: String
        switch language {
        case .english:
            expectedPreview = "Will create 3 tasks and 2 documents (7)"
        case .traditionalChinese:
            expectedPreview = "將生成 3 條待辦 + 2 份資料（7）"
        case .chinese, .system:
            expectedPreview = "将生成 3 条待办 + 2 份资料（7）"
        }
        #expect(String(format: preview, Int64(3), "7") == expectedPreview)
        #expect(String(format: body, Int64(4), "Checklist") == (language == .english
            ? "4 lines · Checklist" : "4 行 · Checklist"))
    }

    @Test func selectedMethodsAndEmptySelectionRenderWithoutLosingOpenTodoCount() {
        let selected = ProjectConstructionMethodLoopRecommendationSupport.generationPreviewText(
            openTodoCount: 7, selectedMethodCount: 3
        )
        let empty = ProjectConstructionMethodLoopRecommendationSupport.generationPreviewText(
            openTodoCount: 7, selectedMethodCount: 0
        )
        if AppLanguage.current.resourceLanguageCode == "en" {
            #expect(selected == "Will create 3 tasks and 2 documents (7 open tasks)")
            #expect(empty == "7 open tasks · Select methods to generate the workflow")
        } else {
            #expect(selected == "将生成 3 条待办 + 2 份资料（当前未完成待办 7 条）")
            #expect(empty == "当前未完成待办 7 条 · 请选择工艺后生成")
        }
    }

    @Test func onAppearRouterSetsAutoOpenFlagsOnlyWhenNotYetOpened() {
        let routing = ProjectDetailOnAppearRouter.resolve(
            autoOpenFinancialAdd: true,
            didAutoOpenFinancialAdd: false,
            autoOpenDocumentScanSetup: true,
            didAutoOpenDocumentScanSetup: false,
            autoOpenDeliveryGuide: false,
            didAutoOpenDeliveryGuide: false,
            focus: nil,
            didOpenFocusedItem: false,
            financialRecords: [],
            documents: [],
            contacts: []
        )

        #expect(routing.shouldOpenFinancialAdd)
        #expect(routing.shouldOpenDocumentScanSetup)
        #expect(!routing.shouldConsumeFocusRequest)
        #expect(routing.focusedItem == nil)
    }

    @Test func onAppearRouterDoesNotAutoOpenAgainWhenAlreadyOpened() {
        let routing = ProjectDetailOnAppearRouter.resolve(
            autoOpenFinancialAdd: true,
            didAutoOpenFinancialAdd: true,
            autoOpenDocumentScanSetup: true,
            didAutoOpenDocumentScanSetup: true,
            autoOpenDeliveryGuide: false,
            didAutoOpenDeliveryGuide: false,
            focus: nil,
            didOpenFocusedItem: false,
            financialRecords: [],
            documents: [],
            contacts: []
        )

        #expect(!routing.shouldOpenFinancialAdd)
        #expect(!routing.shouldOpenDocumentScanSetup)
        #expect(!routing.shouldConsumeFocusRequest)
        #expect(routing.focusedItem == nil)
    }

    @Test func onAppearRouterResolvesFocusedFinancialRecord() {
        let projectId = UUID()
        let record = ProjectFinancialRecord(id: UUID(), projectId: projectId, amount: NumericInputSupport.money("100"))

        let routing = ProjectDetailOnAppearRouter.resolve(
            autoOpenFinancialAdd: false,
            didAutoOpenFinancialAdd: false,
            autoOpenDocumentScanSetup: false,
            didAutoOpenDocumentScanSetup: false,
            autoOpenDeliveryGuide: false,
            didAutoOpenDeliveryGuide: false,
            focus: .financialRecord(record.id),
            didOpenFocusedItem: false,
            financialRecords: [record],
            documents: [],
            contacts: []
        )

        #expect(routing.shouldConsumeFocusRequest)
        guard case .financialRecord(let resolved)? = routing.focusedItem else {
            Issue.record("应解析出财务记录焦点")
            return
        }
        #expect(resolved.id == record.id)
        #expect(routing.focusedItem?.mode == .finance)
    }

    @Test func onAppearRouterConsumesFocusEvenWhenTargetMissing() {
        let routing = ProjectDetailOnAppearRouter.resolve(
            autoOpenFinancialAdd: false,
            didAutoOpenFinancialAdd: false,
            autoOpenDocumentScanSetup: false,
            didAutoOpenDocumentScanSetup: false,
            autoOpenDeliveryGuide: false,
            didAutoOpenDeliveryGuide: false,
            focus: .document(UUID()),
            didOpenFocusedItem: false,
            financialRecords: [],
            documents: [],
            contacts: []
        )

        #expect(routing.shouldConsumeFocusRequest)
        #expect(routing.focusedItem == nil)
    }

    @Test func onAppearRouterSkipsFocusWhenAlreadyHandled() {
        let projectId = UUID()
        let document = ProjectDocument(projectId: projectId, title: "合同", fileName: "contract.pdf")

        let routing = ProjectDetailOnAppearRouter.resolve(
            autoOpenFinancialAdd: false,
            didAutoOpenFinancialAdd: false,
            autoOpenDocumentScanSetup: false,
            didAutoOpenDocumentScanSetup: false,
            autoOpenDeliveryGuide: false,
            didAutoOpenDeliveryGuide: false,
            focus: .document(document.id),
            didOpenFocusedItem: true,
            financialRecords: [],
            documents: [document],
            contacts: []
        )

        #expect(!routing.shouldConsumeFocusRequest)
        #expect(routing.focusedItem == nil)
    }

    @Test func focusedItemApplierRoutesFinancialRecordOnly() {
        let projectId = UUID()
        let record = ProjectFinancialRecord(id: UUID(), projectId: projectId, amount: NumericInputSupport.money("200"))
        var selectedFinancialRecord: ProjectFinancialRecord?
        var selectedDocument: ProjectDocument?
        var selectedContact: ProjectContact?

        ProjectDetailFocusedItemApplier.apply(
            .financialRecord(record),
            setFinancialRecord: { selectedFinancialRecord = $0 },
            setDocument: { selectedDocument = $0 },
            setContact: { selectedContact = $0 }
        )

        #expect(selectedFinancialRecord?.id == record.id)
        #expect(selectedDocument == nil)
        #expect(selectedContact == nil)
    }

    @Test func focusedItemApplierRoutesDocumentOnly() {
        let projectId = UUID()
        let document = ProjectDocument(projectId: projectId, title: "资料", fileName: "doc.pdf")
        var selectedFinancialRecord: ProjectFinancialRecord?
        var selectedDocument: ProjectDocument?
        var selectedContact: ProjectContact?

        ProjectDetailFocusedItemApplier.apply(
            .document(document),
            setFinancialRecord: { selectedFinancialRecord = $0 },
            setDocument: { selectedDocument = $0 },
            setContact: { selectedContact = $0 }
        )

        #expect(selectedFinancialRecord == nil)
        #expect(selectedDocument?.id == document.id)
        #expect(selectedContact == nil)
        #expect(ProjectDetailFocusedItem.document(document).mode == .assets)
    }

    @Test func focusedItemApplierRoutesContactOnly() {
        let projectId = UUID()
        let contact = ProjectContact(projectId: projectId, name: "张三")
        var selectedFinancialRecord: ProjectFinancialRecord?
        var selectedDocument: ProjectDocument?
        var selectedContact: ProjectContact?

        ProjectDetailFocusedItemApplier.apply(
            .contact(contact),
            setFinancialRecord: { selectedFinancialRecord = $0 },
            setDocument: { selectedDocument = $0 },
            setContact: { selectedContact = $0 }
        )

        #expect(selectedFinancialRecord == nil)
        #expect(selectedDocument == nil)
        #expect(selectedContact?.id == contact.id)
        #expect(ProjectDetailFocusedItem.contact(contact).mode == .assets)
    }

    @Test func realtimeSearchBuilderReturnsCommandSuggestions() throws {
        let suggestions = RealtimeSearchSuggestionBuilder.suggestions(
            keyword: "备份",
            categories: [.command],
            limit: 5
        )

        let backup = try #require(suggestions.first { suggestion in
            RealtimeSearchCommand(suggestionId: suggestion.id) == .backupNow
        })

        #expect(backup.category == .command)
        #expect(backup.title == String(localized: "立即备份"))
    }

    @Test func realtimeSearchCommandAliasesCoverReceiptAndDelivery() {
        let receiptSuggestions = RealtimeSearchSuggestionBuilder.suggestions(
            keyword: "缺票",
            categories: [.command],
            limit: 5
        )
        let deliverySuggestions = RealtimeSearchSuggestionBuilder.suggestions(
            keyword: "delivery",
            categories: [.command],
            limit: 5
        )

        #expect(receiptSuggestions.contains { suggestion in
            RealtimeSearchCommand(suggestionId: suggestion.id) == .attachReceipt
        })
        #expect(deliverySuggestions.contains { suggestion in
            RealtimeSearchCommand(suggestionId: suggestion.id) == .exportDeliveryPackage
        })
    }

    @Test func realtimeSearchCommandParsesStableSuggestionId() {
        #expect(RealtimeSearchCommand(suggestionId: "command-data-health-check") == .dataHealthCheck)
        #expect(RealtimeSearchCommand(suggestionId: "project-data-health-check") == nil)
    }
}
