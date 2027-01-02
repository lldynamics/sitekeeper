import SwiftUI
import PDFKit

struct PendingPDFPinDraft: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let point: PDFNormalizedPoint
}

struct PDFBlueprintCanvasView: View {
    @Environment(DataStore.self) var store
    let url: URL
    let drawingID: UUID
    let projectID: UUID

    struct PageRequest: Equatable {
        let url: URL
        let drawingID: UUID
        let index: Int
    }

    var pageRequest: PageRequest { PageRequest(url: url, drawingID: drawingID, index: currentPageIndex) }

    @State var loadedPage: PageRequest?
    @State var loadFailed = false
    @State var exportTask: Task<Void, Never>?
    @State var pageCount = 1
    @State var currentPageIndex = 0
    @State var pageImage: UIImage?
    @State var pagePointSize = CGSize(width: 595, height: 842)
    @State var activeTool: PDFBlueprintToolMode = .browse
    @State var zoomScale: CGFloat = 1
    @State var lastZoomScale: CGFloat = 1
    @State var panOffset: CGSize = .zero
    @State var lastPanOffset: CGSize = .zero

    @State var draftPoints: [PDFNormalizedPoint] = []
    @State var activeStrokePoints: [PDFNormalizedPoint] = []
    @State var selectedStrokeColorHex = "#E53935"
    @State var pendingClear: PDFBlueprintPageClear?
    @State var lastClear: PDFBlueprintPageClear?

    @State var showScaleInputAlert = false
    @State var scaleMetersInput = ""
    @State var pendingPinDraft: PendingPDFPinDraft?
    @State var editingTodo: SiteTodo?
    @State var exportedAnnotatedPDF: ShareablePDF?
    @State var statusBanner = ""

    static var redlineColors: [(hex: String, label: String, color: Color)] {
        [
            ("#E53935", AppLocalization.string("pdf.blueprint.color.red"), .red),
            ("#FB8C00", AppLocalization.string("pdf.blueprint.color.orange"), .orange),
            ("#1E88E5", AppLocalization.string("pdf.blueprint.color.blue"), .blue)
        ]
    }

    var currentDrawing: ProjectDrawing? {
        // AppPDFPreviewSheet already validated the URL. Avoid filesystem checks on every pen movement.
        store.projectDrawings.first { $0.id == drawingID && $0.projectId == projectID && $0.fileName == url.lastPathComponent }
    }

    var workspace: PDFBlueprintWorkspace {
        var raw = currentDrawing?.pdfWorkspace ?? PDFBlueprintWorkspace()
        let validTodoIDs = Set(store.siteTodos.filter { $0.projectId == projectID }.map(\.id))
        raw.issuePins = raw.issuePins.filter { validTodoIDs.contains($0.todoID) }
        return raw
    }

    var body: some View {
        VStack(spacing: 0) {
            toolStrip
            Divider()
            blueprintViewport
            Divider()
            bottomControlBar
        }
        .onChange(of: PageRequest(url: url, drawingID: drawingID, index: 0)) {
            currentPageIndex = 0
            pageCount = 1
            switchTool(to: .browse)
            pendingPinDraft = nil
            editingTodo = nil
            showScaleInputAlert = false
            pendingClear = nil
            lastClear = nil
            cancelExport()
            resetZoom()
        }
        .task(id: pageRequest) {
            await renderCurrentPage()
        }
        .onDisappear { cancelExport() }
        .alert(
            AppLocalization.string("pdf.blueprint.clearPageAnnotations"),
            isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }),
            presenting: pendingClear
        ) { plan in
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("pdf.blueprint.confirmClear"), role: .destructive) {
                applyPageClear(plan, undo: false)
            }
        } message: { plan in
            Text(String(
                format: AppLocalization.string("pdf.blueprint.clearSummary"),
                Int64(plan.pageIndex + 1), Int64(plan.strokes.count), Int64(plan.measurements.count)
            ))
        }
        .alert(AppLocalization.string("pdf.blueprint.scaleAlert.title"), isPresented: $showScaleInputAlert) {
            TextField(AppLocalization.string("pdf.blueprint.scaleAlert.placeholder"), text: $scaleMetersInput)
                .keyboardType(.decimalPad)
            Button(AppLocalization.string("取消"), role: .cancel) { draftPoints = [] }
            Button(AppLocalization.string("确定")) { commitPageScale() }
        } message: {
            Text(AppLocalization.string("pdf.blueprint.scaleAlert.message"))
        }
        .fullScreenCover(item: $pendingPinDraft) { draft in
            pinIssueSheet(for: draft)
        }
        .sheet(item: $editingTodo) { todo in
            SiteTodoEditSheet(
                todo: todo,
                projects: store.projects,
                constructionMethods: store.constructionMethods,
                initialProjectId: todo.projectId,
                onSave: { updated in
                    store.updateSiteTodo(updated)
                    syncPinTitle(todoID: updated.id, title: updated.title)
                    store.scheduleSave()
                }
            )
        }
        .sheet(item: $exportedAnnotatedPDF) { pdf in
            AppPDFPreviewSheet(
                url: pdf.url,
                title: AppLocalization.string("pdf.blueprint.exportTitle"),
                shareablePDF: pdf,
                onClose: { exportedAnnotatedPDF = nil }
            )
            .onDisappear { ExportFileURLPreparer.cleanup(fileURL: pdf.url) }
        }
    }
}

extension PDFBlueprintCanvasView {
    @ViewBuilder
    private func pinIssueSheet(for draft: PendingPDFPinDraft) -> some View {
        if let drawing = currentDrawing {
            ProjectDrawingIssueSheet(
                drawing: drawing,
                initialLocation: String(
                    format: "X %lld%%, Y %lld%%",
                    Int64((draft.point.x * 100).rounded()),
                    Int64((draft.point.y * 100).rounded())
                ),
                initialLayerOrPage: String(
                    format: AppLocalization.string("第 %lld 页"),
                    Int64(draft.pageIndex + 1)
                )
            ) { todo in
                try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store)
                appendIssuePin(draft: draft, todo: todo)
            }
        }
    }

    private var toolStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.tight) {
                ForEach(PDFBlueprintToolMode.allCases) { mode in
                    Button {
                        switchTool(to: mode)
                    } label: {
                        Label(mode.title, systemImage: mode.systemImage)
                            .font(.callout.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(activeTool == mode ? Color.appPrimaryAction : .secondary)
                    .disabled(mode != .browse && (!store.canEditBusinessData || currentDrawing == nil))
                    .accessibilityIdentifier("pdf-blueprint-tool-\(mode.rawValue)")
                }
                Divider().frame(height: 22)
                Button { exportAnnotatedPDF() } label: {
                    Label(AppLocalization.string("pdf.blueprint.exportAnnotated"), systemImage: "square.and.arrow.up.on.square")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(exportTask != nil || exportedAnnotatedPDF != nil)
                .accessibilityIdentifier("pdf-blueprint-export-annotated")
            }
            .padding(.horizontal, AppSpacing.section)
            .padding(.vertical, AppSpacing.tight)
        }
        .background(.bar)
        .accessibilityIdentifier("pdf-blueprint-tools")
    }

    private var blueprintViewport: some View {
        GeometryReader { proxy in
            let fittedSize = fittedPageSize(in: proxy.size)
            ZStack {
                Color(uiColor: .secondarySystemBackground)
                if let pageImage, loadedPage == pageRequest {
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: pageImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fittedSize.width, height: fittedSize.height)
                            .background(Color.white)
                            .accessibilityLabel(String(format: AppLocalization.string("第 %lld 页"), Int64(currentPageIndex + 1)))
                            .accessibilityIdentifier("pdf-blueprint-page")

                        PDFBlueprintOverlayView(
                            pageIndex: currentPageIndex,
                            workspace: workspace,
                            activeTool: activeTool,
                            draftPoints: draftPoints,
                            activeStrokePoints: activeStrokePoints,
                            activeStrokeColorHex: selectedStrokeColorHex,
                            canvasSize: fittedSize,
                            onTapPin: openLinkedTodo(for:)
                        )
                    }
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .contentShape(Rectangle())
                    .gesture(canvasInteractionGesture(in: fittedSize), including: activeTool == .browse ? .subviews : .all)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .simultaneousGesture(magnificationGesture)
                } else if loadFailed {
                    Text(AppLocalization.string("pdf_preview_unavailable"))
                } else {
                    ProgressView()
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(panGesture, including: activeTool == .browse ? .all : .subviews)
            .clipped()
        }
    }

    private var bottomControlBar: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if !statusBanner.isEmpty {
                Text(statusBanner).font(.caption).foregroundStyle(Color.appWarning)
            }
            if let lastClear, lastClear.pageIndex == currentPageIndex {
                Button {
                    applyPageClear(lastClear, undo: true)
                } label: {
                    Label(
                        String(format: AppLocalization.string("pdf.blueprint.undoClear"), Int64(lastClear.pageIndex + 1)),
                        systemImage: "arrow.uturn.backward.circle"
                    )
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(!canEditVisiblePage)
                .accessibilityIdentifier("pdf-blueprint-undo-clear")
            }
            if activeTool == .redline {
                redlineControls
            } else if activeTool == .measureDistance || activeTool == .measureArea || activeTool == .calibrateScale {
                draftControls
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    pageStepper
                    Spacer()
                    zoomAndScaleControls
                }
                VStack(spacing: AppSpacing.compact) {
                    pageStepper
                    zoomAndScaleControls
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight)
        .background(.bar)
    }

    private var zoomAndScaleControls: some View {
        HStack {
            scaleBadge
            if zoomScale > 1.01 || panOffset != .zero {
                Button(AppLocalization.string("pdf.blueprint.resetZoom")) {
                    resetZoom()
                }
                .font(.callout)
            }
        }
    }
}

extension PDFBlueprintCanvasView {
    var canEditVisiblePage: Bool {
        store.canEditBusinessData && loadedPage == pageRequest && currentDrawing != nil && activeStrokePoints.isEmpty
    }

    func requestPageClear() {
        guard canEditVisiblePage, let drawing = currentDrawing else { return }
        pendingClear = PDFBlueprintPageClear(drawing: drawing, pageIndex: currentPageIndex, epoch: store.persistenceEpoch)
    }

    private func applyPageClear(_ plan: PDFBlueprintPageClear, undo: Bool) {
        guard canEditVisiblePage, let drawing = currentDrawing,
              let updated = plan.result(in: drawing, pageIndex: currentPageIndex, epoch: store.persistenceEpoch, undo: undo)
        else {
            statusBanner = AppLocalization.string("pdf.blueprint.annotationsChanged")
            return
        }
        if mutateWorkspace({ $0 = updated }) {
            lastClear = undo ? nil : plan
        }
    }
}

/// A one-step undo holds only the annotations that were actually removed.
struct PDFBlueprintPageClear {
    let pageIndex: Int
    let strokes: [PDFBlueprintStroke]
    let measurements: [PDFBlueprintMeasurement]
    private let identity: CADPreviewIdentity
    private let fileName: String
    private let version: String
    private let epoch: UInt64

    init?(drawing: ProjectDrawing, pageIndex: Int, epoch: UInt64) {
        guard pageIndex >= 0, let workspace = drawing.pdfWorkspace else { return nil }
        self.pageIndex = pageIndex
        strokes = workspace.strokes.filter { $0.pageIndex == pageIndex }
        measurements = workspace.measurements.filter { $0.pageIndex == pageIndex }
        identity = CADPreviewIdentity(drawing)
        fileName = drawing.fileName
        version = drawing.version
        self.epoch = epoch
        guard !strokes.isEmpty || !measurements.isEmpty else { return nil }
    }

    func result(in drawing: ProjectDrawing, pageIndex: Int, epoch: UInt64, undo: Bool) -> PDFBlueprintWorkspace? {
        guard self.pageIndex == pageIndex, self.epoch == epoch, identity == CADPreviewIdentity(drawing),
              fileName == drawing.fileName, version == drawing.version else { return nil }
        var workspace = drawing.pdfWorkspace ?? PDFBlueprintWorkspace()
        if undo {
            guard Set(strokes.map(\.id)).isDisjoint(with: workspace.strokes.map(\.id)),
                  Set(measurements.map(\.id)).isDisjoint(with: workspace.measurements.map(\.id)) else { return nil }
            // Newer marks stay on top and remain first in line for Undo Stroke.
            workspace.strokes.insert(contentsOf: strokes, at: 0)
            workspace.measurements.insert(contentsOf: measurements, at: 0)
        } else {
            guard workspace.strokes.filter({ $0.pageIndex == pageIndex }) == strokes,
                  workspace.measurements.filter({ $0.pageIndex == pageIndex }) == measurements else { return nil }
            workspace.strokes.removeAll { $0.pageIndex == pageIndex }
            workspace.measurements.removeAll { $0.pageIndex == pageIndex }
        }
        return workspace
    }
}
