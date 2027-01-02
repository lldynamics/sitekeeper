import SwiftUI
import PhotosUI
import UIKit

struct ProjectDetailModeSectionsView: View {
    let mode: ProjectDetailMode
    let snapshot: ProjectDetailSnapshot
    private var project: Project { snapshot.project }
    let useMetric: Bool
    private var paidAmount: MoneyValue { snapshot.paidAmount }
    private var unpaidAmount: MoneyValue { ProjectDetailMetrics.unpaidAmount(project: project, paidAmount: paidAmount) }
    private var materialCost: MoneyValue { snapshot.materialCost }
    private var laborCost: MoneyValue { snapshot.laborCost }
    private var estimatedProfit: MoneyValue {
        ProjectDetailMetrics.estimatedProfit(project: project, materialCost: materialCost, laborCost: laborCost)
    }
    private var projectBookIncome: MoneyValue { snapshot.projectBookIncome }
    private var projectBookExpense: MoneyValue { snapshot.projectBookExpense }
    private var relatedMaterials: [MaterialItem] { snapshot.relatedMaterials }
    private var relatedQuotes: [QuoteItem] { snapshot.relatedQuotes }
    private var relatedLabor: [LaborRecord] { snapshot.relatedLabor }
    private var relatedWarehouseMovements: [ProjectWarehouseMovement] { snapshot.relatedWarehouseMovements }
    private var relatedLogs: [DailyLog] { snapshot.relatedLogs }
    private var relatedProgress: [ProgressTask] { snapshot.relatedProgress }
    private var relatedDrawings: [ProjectDrawing] { snapshot.relatedDrawings }
    private var relatedContacts: [ProjectContact] { snapshot.relatedContacts }
    let allProjectContacts: [ProjectContact]
    let constructionMethods: [ConstructionMethod]
    let supplierProfiles: [SupplierProfile]
    let allProjects: [Project]
    private var relatedFinancialRecords: [ProjectFinancialRecord] { snapshot.relatedFinancialRecords }
    let allDocuments: [ProjectDocument]
    private var relatedDocuments: [ProjectDocument] { snapshot.relatedDocuments }
    private var relatedQuickNotes: [QuickNote] { snapshot.timelineNotes }
    private var relatedTodos: [SiteTodo] { snapshot.relatedTodos }
    private var filteredDrawings: [ProjectDrawing] { snapshot.filteredDrawings(for: drawingFilter) }
    let financeJumpFilter: ProjectFinanceJumpFilter
    let showsAllSections: Bool
    @Binding var drawingFilter: DrawingListFilter
    @Binding var selectedPhotoItem: PhotosPickerItem?
    @Binding var showDocumentFileImporter: Bool

    let onOpenFieldWorkflow: () -> Void
    let onOpenDeliveryGuide: () -> Void
    let onAddLog: () -> Void
    let onAddMaterial: () -> Void
    let onAddQuote: () -> Void
    let onAddLabor: () -> Void
    let onAddFinancialRecord: () -> Void
    let onAddContact: () -> Void
    let onImportDrawing: () -> Void
    let onOpenMode: (ProjectDetailMode) -> Void
    let onOpenFinanceFilter: (ProjectFinanceJumpFilter) -> Void
    let onOpenTodoFilter: () -> Void
    let onOpenTimelineItem: (ProjectTimelineItem) -> Void
    let onScanDocument: () -> Void
    let onScanDocumentCategory: (ProjectDocumentCategory) -> Void
    let onCaptureDocumentPhoto: () -> Void
    let onEditMaterial: (MaterialItem) -> Void
    let onReceiveMaterial: (MaterialItem) -> Void
    let onEditQuote: (QuoteItem) -> Void
    let onEditLabor: (LaborRecord) -> Void
    let onEditProgress: (ProgressTask) -> Void
    let onOpenPhotoContext: (ProjectPhotoContext) -> Void
    let onEditDrawing: (ProjectDrawing) -> Void
    let onShowDrawingTimeline: (String) -> Void
    let onPreviewDrawing: (ProjectDrawing) -> Void
    let onDeleteDrawing: (ProjectDrawing) -> Void
    let onEditContact: (ProjectContact) -> Void
    let onDeleteContacts: (Set<UUID>) -> Void
    let onEditFinancialRecord: (ProjectFinancialRecord) -> Void
    let onDeleteFinancialRecords: (Set<UUID>) -> Void
    let onOpenDocument: (ProjectDocument) -> Void
    let onLinkDocumentToFinancialRecord: (UUID, UUID) -> Void
    let linkedDocuments: (ProjectFinancialRecord) -> [ProjectDocument]
    let onResetFinanceJumpFilter: () -> Void

    var body: some View {
        Group {
            if showsAllSections {
                let items = timelineItems()
                overviewSections(recent: Array(items.prefix(4)))
                recordModeSections
                assetModeSections
                financeModeSections
                timelineSection(items)
            } else {
                CompactProjectDetailModeContent(mode: mode) {
                    overviewSections(recent: timelineItems(limit: 4))
                } records: {
                    recordModeSections
                } assets: {
                    assetModeSections
                } finance: {
                    financeModeSections
                } timeline: {
                    timelineSection(timelineItems())
                }
            }
        }
    }

    private func timelineSection(_ items: [ProjectTimelineItem]) -> some View {
        ProjectTimelineSectionView(items: items, onSelect: onOpenTimelineItem)
    }

    private func overviewSections(recent: [ProjectTimelineItem]) -> some View {
        overviewSections(recent: recent, documentArchiveChecklist: documentArchiveChecklist)
    }

    private func overviewSections(
        recent: [ProjectTimelineItem], documentArchiveChecklist: DocumentArchiveChecklistSnapshot
    ) -> some View {
        ProjectOverviewView(
            project: project,
            businessSummary: overviewBusinessSummary,
            paidAmount: paidAmount,
            unpaidAmount: unpaidAmount,
            materialCost: materialCost,
            laborCost: laborCost,
            estimatedProfit: estimatedProfit,
            projectBookIncome: projectBookIncome,
            projectBookExpense: projectBookExpense,
            logDayCount: snapshot.logDayCount,
            materialCount: relatedMaterials.count,
            contactCount: snapshot.contactCount,
            financialCount: relatedFinancialRecords.count,
            documentCount: relatedDocuments.count,
            documentMissingCategoryCount: documentArchiveChecklist.missingCount,
            documentActionCount: documentArchiveChecklist.actionCount,
            documentReturnedCount: documentArchiveChecklist.returnedDocumentCount,
            documentArchivedCount: documentArchiveChecklist.archivedDocumentCount,
            recentLogs: relatedLogs,
            progressTasks: relatedProgress,
            todos: relatedTodos.filter { !$0.isDone },
            recentItems: recent,
            overdueCount: overviewOverdueCount,
            missingReceiptCount: overviewMissingReceiptCount,
            hasTodayLog: overviewHasTodayLog,
            onOpenFinance: { onOpenFinanceFilter(.none) },
            onOpenFinanceUnsettled: {
                onOpenFinanceFilter(.unsettled)
            },
            onOpenFinanceMissingReceipt: {
                onOpenFinanceFilter(.missingReceipt)
            },
            onOpenRecords: { onOpenMode(.records) },
            onOpenAssets: { onOpenMode(.assets) },
            onOpenLogs: { onOpenMode(.records) },
            onOpenTodos: onOpenTodoFilter,
            onOpenFieldWorkflow: onOpenFieldWorkflow,
            onOpenDeliveryGuide: onOpenDeliveryGuide,
            onAddFinancialRecord: onAddFinancialRecord,
            onAddLabor: onAddLabor,
            onCapturePhoto: onCaptureDocumentPhoto,
            onAddLog: onAddLog,
            onEditProgress: onEditProgress,
            onOpenTimelineItem: onOpenTimelineItem,
            logRow: { log in
                ProjectDetailLogRowView(log: log)
            }
        )
    }

    private var documentArchiveChecklist: DocumentArchiveChecklistSnapshot {
        snapshot.checklist
    }

    private var overviewBusinessSummary: ProjectBusinessSummary {
        ProjectBusinessSummary(
            quoteTotal: snapshot.quoteTotal,
            contractAmount: project.contractAmount,
            paidAmount: paidAmount,
            receivableAmount: unpaidAmount,
            recentCollection: overviewRecentCollection,
            materialCost: materialCost,
            laborCostAmount: laborCost,
            pendingMaterialCount: snapshot.pendingMaterialCount,
            unpricedQuoteCount: snapshot.unpricedQuoteCount
        )
    }

    private var overviewRecentCollection: CollectionSnapshot? {
        snapshot.latestCollection
    }
}

extension ProjectDetailModeSectionsView {
    private var recordModeSections: some View {
        Group {
            logSections
            progressSections
            constructionMethodLoopSections
            photoSections
        }
    }

    private var financeModeSections: some View {
        Group {
            projectBookkeepingSection
            quoteSections
            materialSections
            laborSections
            Section(AppLocalization.string("项目仓库")) {
                NavigationLink {
                    ProjectWarehouseView(project: project)
                } label: {
                    Label(
                        String(
                            format: AppLocalization.string("查看项目仓库（%lld 条出入库）"),
                            Int64(relatedWarehouseMovements.count)
                        ),
                        systemImage: "shippingbox.and.arrow.backward.fill"
                    )
                }
            }
        }
    }

    private var assetModeSections: some View {
        Group {
            drawingSections
            projectDocumentSections
            contactSections
        }
    }

    private var logSections: some View {
        ProjectLogSectionView(
            logs: relatedLogs,
            onAddLog: onAddLog,
            logRow: { log in ProjectDetailLogRowView(log: log) }
        )
    }

    private var materialSections: some View {
        ProjectMaterialSectionView(
            items: relatedMaterials,
            useMetric: useMetric,
            onAdd: onAddMaterial,
            onEdit: onEditMaterial,
            onReceive: onReceiveMaterial
        )
    }

    private var quoteSections: some View {
        ProjectQuoteSectionView(
            items: relatedQuotes,
            onAdd: onAddQuote,
            onEdit: onEditQuote
        )
    }

    private var laborSections: some View {
        ProjectLaborSectionView(
            items: relatedLabor,
            workload: snapshot.laborWorkload,
            onAdd: onAddLabor,
            onEdit: onEditLabor
        )
    }

    private var progressSections: some View {
        ProjectProgressSectionView(tasks: relatedProgress, onEdit: onEditProgress)
    }

    private var constructionMethodLoopSections: some View {
        ProjectConstructionMethodLoopSectionView(
            project: project,
            progressTasks: relatedProgress,
            methods: constructionMethods,
            openTodoCount: snapshot.openTodoCount
        )
    }

    private var photoSections: some View {
        ProjectPhotoSectionView(logs: relatedLogs, onOpen: onOpenPhotoContext)
    }

    private var drawingSections: some View {
        ProjectDrawingSectionView(
            drawingFilter: $drawingFilter,
            relatedDrawings: relatedDrawings,
            filteredDrawings: filteredDrawings,
            icon: ProjectDetailDrawingHelper.drawingIcon(_:),
            onImportDrawing: onImportDrawing,
            onEdit: onEditDrawing,
            onTimeline: { onShowDrawingTimeline($0.name) },
            onPreview: onPreviewDrawing,
            onDelete: onDeleteDrawing
        )
    }

    private var contactSections: some View {
        ProjectContactsView(
            contacts: relatedContacts,
            onAdd: onAddContact,
            onEdit: onEditContact
        ) { ids in
            onDeleteContacts(ids)
        }
    }

    private var projectBookkeepingSection: some View {
        ProjectBookkeepingView(
            projectID: project.id,
            records: relatedFinancialRecords,
            supplierProfiles: supplierProfiles,
            projectContacts: allProjectContacts,
            projects: allProjects,
            allProjectDocuments: allDocuments,
            projectCustomerName: project.customerName,
            linkedDocuments: linkedDocuments,
            onEdit: onEditFinancialRecord,
            onDelete: onDeleteFinancialRecords,
            onAddRecord: onAddFinancialRecord,
            quickFilter: financeJumpFilter,
            onResetQuickFilter: onResetFinanceJumpFilter
        )
    }

    private var projectDocumentSections: some View {
        Group {
            ProjectDetailDocumentActionSection(
                selectedPhotoItem: $selectedPhotoItem,
                onScanDocument: onScanDocument,
                onImportFiles: {
                    showDocumentFileImporter = true
                },
                onCapturePhoto: onCaptureDocumentPhoto
            )
            ProjectDocumentsView(
                project: project,
                documents: relatedDocuments,
                requiredCategories: project.requiredDocumentCategories,
                progressTasks: relatedProgress,
                financialRecords: relatedFinancialRecords,
                constructionMethods: constructionMethods,
                icon: ProjectDetailFinanceDocumentHelper.documentIcon(_:),
                onOpen: onOpenDocument,
                onLink: onLinkDocumentToFinancialRecord,
                onScanCategory: onScanDocumentCategory
            )
        }
    }

    private func timelineItems(limit: Int? = nil) -> [ProjectTimelineItem] {
        snapshot.timelineItems(limit: limit)
    }

    private var overviewOverdueCount: Int {
        let today = Calendar.current.startOfDay(for: Date())
        if today == snapshot.dayContext.dayStart, Calendar.current.timeZone == snapshot.dayContext.calendar.timeZone {
            return snapshot.overdueProgressCount + snapshot.overdueTodoCount
        }
        let progressCount = relatedProgress.filter { task in
            guard task.clampedCompletion < 1,
                  let due = Formatters.parseDateOrDateTime(task.dueDate) else { return false }
            return due < today
        }.count
        return progressCount + relatedTodos.filter(\.isOverdue).count
    }

    private var overviewMissingReceiptCount: Int { snapshot.missingReceiptCount }

    private var overviewHasTodayLog: Bool {
        let today = CalendarDay(date: Date())
        if today == snapshot.dayContext.day, Calendar.current.timeZone == snapshot.dayContext.calendar.timeZone {
            return snapshot.hasTodayLog
        }
        return relatedLogs.contains { $0.date.calendarDay() == today }
    }
}
