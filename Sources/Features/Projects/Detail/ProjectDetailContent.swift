import SwiftUI
import PhotosUI

struct ProjectDetailContent: View {
    let snapshot: ProjectDetailSnapshot
    let projectId: UUID
    let useMetric: Bool
    let statusBinding: Binding<ProjectStatus>
    let mode: ProjectDetailMode
    let anchorRequest: ProjectDetailAnchorRequest?
    let financeJumpFilter: ProjectFinanceJumpFilter
    let prefersInlineSections: Bool
    let showsAllSections: Bool
    let allProjectContacts: [ProjectContact]
    let constructionMethods: [ConstructionMethod]
    let supplierProfiles: [SupplierProfile]
    let allProjects: [Project]
    let allDocuments: [ProjectDocument]

    @Binding var drawingFilter: DrawingListFilter
    @Binding var selectedPhotoItem: PhotosPickerItem?
    @Binding var showDocumentFileImporter: Bool

    let onSelectMode: (ProjectDetailMode) -> Void
    let onOpenRecordsMetric: () -> Void
    let onOpenFinanceFromQuoteMetric: () -> Void
    let onOpenTodoFilter: () -> Void
    let onOpenFinanceFilter: (ProjectFinanceJumpFilter) -> Void
    let onEditProject: () -> Void
    let onOpenDeliveryGuide: () -> Void
    let onAddLog: () -> Void
    let onAddMaterial: () -> Void
    let onAddQuote: () -> Void
    let onAddLabor: () -> Void
    let onAddFinancialRecord: () -> Void
    let onAddContact: () -> Void
    let onImportDrawing: () -> Void
    let onOpenMode: (ProjectDetailMode) -> Void
    let editingActions: EditingActions

    struct EditingActions {
        let onScanDocument: () -> Void
        let onScanDocumentCategory: (ProjectDocumentCategory) -> Void
        let onCaptureDocumentPhoto: () -> Void
        let onEditMaterial: (MaterialItem) -> Void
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
    }

    @State private var inlineFocusedMode: ProjectDetailMode?
    @State private var receivingMaterial: MaterialItem?
    @State private var showsFieldWorkflow = false

    var body: some View {
        ProjectDetailContentView(
            isWide: prefersInlineSections,
            scrollRequest: anchorRequest,
            onVisibleAnchorChange: { anchor in
                guard prefersInlineSections, showsAllSections else { return }
                let nextMode = mode(for: anchor)
                if inlineFocusedMode != nextMode {
                    inlineFocusedMode = nextMode
                }
            },
            header: {
                projectHeader(showsStatus: prefersInlineSections || mode == .overview)
            },
            modePicker: {
                modePickerSection
            },
            content: {
                detailModeSections
            }
        )
        .navigationDestination(isPresented: $showsFieldWorkflow) {
            ProjectFieldWorkflowView(project: snapshot.project)
        }
        .sheet(item: $receivingMaterial) { material in
            MaterialReceiptSheet(material: material)
        }
        .onChange(of: mode) { _, newMode in
            guard prefersInlineSections, showsAllSections else { return }
            inlineFocusedMode = newMode
        }
        .onChange(of: showsAllSections) { _, isAllSections in
            if !isAllSections {
                inlineFocusedMode = nil
            } else {
                inlineFocusedMode = mode
            }
        }
    }

    private var modePickerSection: some View {
        let modeBinding = Binding<ProjectDetailMode>(
            get: {
                if prefersInlineSections, showsAllSections {
                    return inlineFocusedMode ?? mode
                }
                return mode
            },
            set: { newMode in
                if prefersInlineSections, showsAllSections {
                    inlineFocusedMode = newMode
                }
                onSelectMode(newMode)
            }
        )
        return Group {
            if prefersInlineSections {
                focusPicker(selection: modeBinding)
            } else {
                Section {
                    focusPicker(selection: modeBinding)
                }
            }
        }
    }

    private func focusPicker(selection: Binding<ProjectDetailMode>) -> some View {
        Picker(AppLocalization.string("内容"), selection: selection) {
            ForEach(ProjectDetailMode.allCases, id: \.self) { item in
                Text(item.displayName).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(AppLocalization.string("项目详情焦点"))
    }

    private func projectHeader(showsStatus: Bool) -> some View {
        ProjectDetailOverviewHeader(
            snapshot: snapshot, statusBinding: statusBinding, showsStatus: showsStatus,
            onOpenRecordsMetric: onOpenRecordsMetric, onAddLog: onAddLog,
            onOpenFinanceFilter: onOpenFinanceFilter, onOpenMode: onOpenMode,
            onOpenTodoFilter: onOpenTodoFilter, onOpenDeliveryGuide: onOpenDeliveryGuide
        )
    }

    private var detailModeSections: some View {
        ProjectDetailModeSectionsView(
            mode: mode,
            snapshot: snapshot,
            useMetric: useMetric,
            allProjectContacts: allProjectContacts,
            constructionMethods: constructionMethods,
            supplierProfiles: supplierProfiles,
            allProjects: allProjects,
            allDocuments: allDocuments,
            financeJumpFilter: financeJumpFilter,
            showsAllSections: showsAllSections,
            drawingFilter: $drawingFilter,
            selectedPhotoItem: $selectedPhotoItem,
            showDocumentFileImporter: $showDocumentFileImporter,
            onOpenFieldWorkflow: { showsFieldWorkflow = true },
            onOpenDeliveryGuide: onOpenDeliveryGuide,
            onAddLog: onAddLog,
            onAddMaterial: onAddMaterial,
            onAddQuote: onAddQuote,
            onAddLabor: onAddLabor,
            onAddFinancialRecord: onAddFinancialRecord,
            onAddContact: onAddContact,
            onImportDrawing: onImportDrawing,
            onOpenMode: onOpenMode,
            onOpenFinanceFilter: onOpenFinanceFilter,
            onOpenTodoFilter: onOpenTodoFilter,
            onOpenTimelineItem: { item in
                onOpenMode(item.targetMode)
            },
            onScanDocument: editingActions.onScanDocument,
            onScanDocumentCategory: editingActions.onScanDocumentCategory,
            onCaptureDocumentPhoto: editingActions.onCaptureDocumentPhoto,
            onEditMaterial: editingActions.onEditMaterial,
            onReceiveMaterial: { receivingMaterial = $0 },
            onEditQuote: editingActions.onEditQuote,
            onEditLabor: editingActions.onEditLabor,
            onEditProgress: editingActions.onEditProgress,
            onOpenPhotoContext: editingActions.onOpenPhotoContext,
            onEditDrawing: editingActions.onEditDrawing,
            onShowDrawingTimeline: editingActions.onShowDrawingTimeline,
            onPreviewDrawing: editingActions.onPreviewDrawing,
            onDeleteDrawing: editingActions.onDeleteDrawing,
            onEditContact: editingActions.onEditContact,
            onDeleteContacts: editingActions.onDeleteContacts,
            onEditFinancialRecord: editingActions.onEditFinancialRecord,
            onDeleteFinancialRecords: editingActions.onDeleteFinancialRecords,
            onOpenDocument: editingActions.onOpenDocument,
            onLinkDocumentToFinancialRecord: editingActions.onLinkDocumentToFinancialRecord,
            linkedDocuments: editingActions.linkedDocuments,
            onResetFinanceJumpFilter: editingActions.onResetFinanceJumpFilter
        )
    }

    private func mode(for anchor: ProjectDetailAnchor) -> ProjectDetailMode {
        switch anchor {
        case .overview:
            return .overview
        case .records:
            return .records
        case .assets:
            return .assets
        case .finance:
            return .finance
        case .timeline:
            return .timeline
        }
    }
}
