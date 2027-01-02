import Foundation

@MainActor
final class ProjectDetailSnapshot {
    let project: Project
    let projectId: UUID
    let dayContext: ProjectDayContext
    private let activity: ProjectActivitySummary
    let hasTodayLog: Bool
    let relatedMaterials: [MaterialItem]
    let relatedQuotes: [QuoteItem]
    let relatedLabor: [LaborRecord]
    let relatedWarehouseMovements: [ProjectWarehouseMovement]
    let relatedLogs: [DailyLog]
    let relatedProgress: [ProgressTask]
    private let sourceDrawings: [ProjectDrawing]
    private(set) lazy var relatedDrawings = sourceDrawings.sorted { Formatters.isLater($0.importedAt, than: $1.importedAt) }
    private let sourceContacts: [ProjectContact]
    private(set) lazy var relatedContacts = sourceContacts.sorted { $0.name < $1.name }
    private let sourceFinancialRecords: [ProjectFinancialRecord]
    private(set) lazy var relatedFinancialRecords = sourceFinancialRecords.sorted { Formatters.isLater($0.date, than: $1.date) }
    private let sourceDocuments: [ProjectDocument]
    private(set) lazy var relatedDocuments = sourceDocuments.sorted { Formatters.isLater($0.createdAt, than: $1.createdAt) }
    private let sourceQuickNotes: [QuickNote]
    private(set) lazy var relatedQuickNotes = sourceQuickNotes.sorted { Formatters.isLater($0.createdAt, than: $1.createdAt) }
    struct OriginalInspection: Sendable {
        let projectID: UUID
        let version: UUID
        let missing: [String]
        let bytes: Int
    }

    let originals: OriginalInspection?

    func inspectOriginals(version: UUID) async throws -> OriginalInspection {
        let documents = sourceDocuments
        let drawings = sourceDrawings
        let logs = relatedLogs
        let notes = sourceQuickNotes
        let todos = sourceTodos
        let acceptanceRecords = project.acceptanceRecords
        let id = projectId
        return try await FileIOTaskRunner.run {
            let files = ReportBuilder.projectPackageSourceReferences(
                documents: documents, drawings: drawings, logs: logs, quickNotes: notes, todos: todos,
                acceptanceRecords: acceptanceRecords
            )
            return OriginalInspection(projectID: id, version: version, missing: files.filter { !$0.exists }.map(\.missingDescription),
                                      bytes: files.reduce(0) { $0 + $1.fileBytes })
        }
    }

    private let sourceTodos: [SiteTodo]
    private(set) lazy var relatedTodos = sourceTodos.sorted { ($0.dueDate, $0.title) < ($1.dueDate, $1.title) }

    init(project: Project, projectId: UUID, projectStore: ProjectStore, financeStore: FinanceStore,
         originals: OriginalInspection? = nil) {
        self.originals = originals
        self.project = project
        self.projectId = projectId
        dayContext = projectStore.dayContext
        activity = projectStore.projectActivitySummary(for: projectId)
        hasTodayLog = projectStore.hasTodayLogCached(for: projectId)
        relatedMaterials = financeStore.materialItems(for: projectId)
        relatedQuotes = financeStore.quoteItems(for: projectId)
        relatedLabor = financeStore.laborRecords(for: projectId)
        relatedWarehouseMovements = projectStore.projectWarehouseMovements(for: projectId)
        relatedLogs = projectStore.dailyLogs(for: projectId)
        relatedProgress = projectStore.progressTasks(for: projectId)
        sourceDrawings = projectStore.projectDrawings(for: projectId)
        sourceContacts = projectStore.projectContacts(for: projectId)
        sourceFinancialRecords = projectStore.projectFinancialRecords(for: projectId)
        sourceDocuments = projectStore.projectDocuments(for: projectId)
        sourceQuickNotes = projectStore.quickNotes(for: projectId)
        sourceTodos = projectStore.siteTodos(for: projectId)
    }

    var contactCount: Int { sourceContacts.count }
    var timelineDrawings: [ProjectDrawing] { sourceDrawings }
    var timelineFinancialRecords: [ProjectFinancialRecord] { sourceFinancialRecords }
    var timelineDocuments: [ProjectDocument] { sourceDocuments }
    var timelineTodos: [SiteTodo] { sourceTodos }
    var timelineNotes: [QuickNote] { sourceQuickNotes }

    private(set) lazy var paidAmount = ProjectDetailMetrics.paidAmount(
        project: project, relatedFinancialRecords: relatedFinancialRecords
    )
    private(set) lazy var materialCost = ProjectDetailMetrics.currentMaterialCost(
        project: project, materialCostAuto: materialCostAuto, hasMaterialDetails: !relatedMaterials.isEmpty
    )
    private(set) lazy var laborCost = ProjectDetailMetrics.currentLaborCost(
        project: project, laborCostAuto: laborCostAuto, hasLaborDetails: !relatedLabor.isEmpty
    )

    func filteredDrawings(for filter: DrawingListFilter) -> [ProjectDrawing] {
        switch filter {
        case .all:
            return relatedDrawings
        case .current:
            return relatedDrawings.filter(\.isCurrentVersion)
        case .withIssue:
            let todosByID = Dictionary(relatedTodos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return relatedDrawings.filter {
                let linkedOpenTodoExists = $0.linkedTodoIDs
                    .compactMap { todosByID[$0] }
                    .contains { !$0.isDone }
                return linkedOpenTodoExists
                    || $0.issueStatus == .open
                    || $0.issueStatus == .inProgress
                    || ($0.issueStatus != .closed && !$0.issueNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private(set) lazy var quoteTotal = ProjectBusinessQuoteMetrics(project: project, quotes: relatedQuotes).amount ?? .zero
    private(set) lazy var materialCostAuto = relatedMaterials.reduce(MoneyValue.zero) { $0 + ReportBuilder.materialLineTotal($1) }
    private(set) lazy var laborCostAuto = relatedLabor.reduce(MoneyValue.zero) { $0 + ReportBuilder.laborLineTotal($1) }
    private(set) lazy var laborWorkload = ReportBuilder.laborWorkloadSummary(relatedLabor)
    private lazy var ledger = ProjectFinancialMetrics.summary(relatedFinancialRecords)
    var projectBookIncome: MoneyValue { ledger.income }
    var projectBookExpense: MoneyValue { ledger.expense }
    private(set) lazy var costBasis = ProjectCostBasisMetrics.summary(
        project: project, materials: relatedMaterials, labor: relatedLabor, records: relatedFinancialRecords
    )
    private(set) lazy var checklist = DocumentArchiveChecklistSnapshot(
        documents: relatedDocuments, requiredCategories: project.requiredDocumentCategories
    )
    private(set) lazy var logDayCount = Set(relatedLogs.compactMap { $0.date.calendarDay(in: self.dayContext.calendar.timeZone) }).count
    private(set) lazy var pendingMaterialCount = relatedMaterials.filter { $0.quantity.isZero }.count
    private(set) lazy var unpricedQuoteCount = relatedQuotes.filter { !$0.unitPrice.isPositive }.count
    private(set) lazy var missingReceiptCount = ProjectFinancialMetrics.missingReceiptRecords(
        relatedFinancialRecords, documents: relatedDocuments
    ).count
    private(set) lazy var latestCollection = ProjectFinancialMetrics.latestCollection(
        records: relatedFinancialRecords, projectName: { [project] _ in project.name }
    )

    private struct TimelineFormat: Equatable {
        let language: AppLanguage
        let currency: ExportCurrencyDisplayMode
        let locale: Locale
        let masked: Bool
    }

    private var timelineFormat: TimelineFormat?
    private var cachedTimeline: [ProjectTimelineItem]?
    private var cachedPreview: [ProjectTimelineItem]?

    func timelineItems(limit: Int?) -> [ProjectTimelineItem] {
        let format = TimelineFormat(language: .current, currency: .preferred, locale: .current, masked: AppPrivacyMask.isEnabledForDisplay)
        if timelineFormat != format {
            cachedTimeline = nil
            cachedPreview = nil
            timelineFormat = format
        }
        if let cachedTimeline {
            return limit.map { Array(cachedTimeline.prefix(max(0, $0))) } ?? cachedTimeline
        }
        if limit == 4, let cachedPreview { return cachedPreview }
        let items = ProjectTimelineBuilder.makeItems(
            logs: relatedLogs, progress: relatedProgress, materials: relatedMaterials, quotes: relatedQuotes,
            labor: relatedLabor, financialRecords: sourceFinancialRecords, documents: sourceDocuments,
            warehouseMovements: relatedWarehouseMovements, quickNotes: sourceQuickNotes,
            siteTodos: sourceTodos, drawings: sourceDrawings, limit: limit
        )
        if limit == nil { cachedTimeline = items }
        if limit == 4 { cachedPreview = items }
        return items
    }

    var overdueProgressCount: Int { activity.overdueProgressCount }

    var overdueTodoCount: Int { activity.overdueTodoCount }

    var openTodoCount: Int { activity.openTodoCount }

    var unsettledFinancialCount: Int { activity.unsettledFinancialCount }
}

/// One immutable set of source rows per detail view. UI-only actions reuse the lazy derived values.
@MainActor
final class ProjectDetailSnapshotCache {
    private struct Revision: Equatable {
        let projectID: UUID
        let projectStore: ObjectIdentifier
        let financeStore: ObjectIdentifier
        let projects: [String: UInt64]
        let finance: [String: UInt64]
        let day: ProjectDayContext
        let originals: UUID?
    }

    private var revision: Revision?
    private var snapshot: ProjectDetailSnapshot?

    func value(
        project: Project, projectStore: ProjectStore, financeStore: FinanceStore,
        originals: ProjectDetailSnapshot.OriginalInspection?
    ) -> ProjectDetailSnapshot {
        let next = Revision(
            projectID: project.id, projectStore: ObjectIdentifier(projectStore), financeStore: ObjectIdentifier(financeStore),
            projects: projectStore.dashboardCollectionVersions, finance: financeStore.dashboardCollectionVersions,
            day: projectStore.dayContext, originals: originals?.version
        )
        if let snapshot, next == revision { return snapshot }
        let value = ProjectDetailSnapshot(
            project: project, projectId: project.id, projectStore: projectStore,
            financeStore: financeStore, originals: originals
        )
        revision = next
        snapshot = value
        return value
    }
}
