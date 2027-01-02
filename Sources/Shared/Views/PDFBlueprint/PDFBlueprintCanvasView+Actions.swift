import SwiftUI
import PDFKit

extension PDFBlueprintCanvasView {
    var redlineControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppSpacing.normal) {
                strokeColors
                Spacer(minLength: 0)
                strokeActions
            }
            VStack(spacing: AppSpacing.compact) {
                strokeColors
                ViewThatFits(in: .horizontal) {
                    strokeActions
                    strokeActions.labelStyle(.iconOnly)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var strokeColors: some View {
        HStack(spacing: AppSpacing.compact) {
            ForEach(Self.redlineColors, id: \.hex) { item in
                Button {
                    selectedStrokeColorHex = item.hex
                } label: {
                    Circle()
                        .fill(item.color)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle().stroke(selectedStrokeColorHex == item.hex ? Color.primary : Color.clear, lineWidth: 2)
                        )
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(selectedStrokeColorHex == item.hex ? .isSelected : [])
            }
        }
    }

    private var strokeActions: some View {
        HStack(spacing: AppSpacing.relaxed) {
            Button {
                undoLastStrokeOnCurrentPage()
            } label: {
                Label(AppLocalization.string("pdf.blueprint.undoStroke"), systemImage: "arrow.uturn.backward")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!workspace.strokes.contains { $0.pageIndex == currentPageIndex })
            .accessibilityIdentifier("pdf-blueprint-undo-stroke")
            Divider().frame(height: 24)
            Button(role: .destructive, action: requestPageClear) {
                Label(AppLocalization.string("pdf.blueprint.clearPageAnnotations"), systemImage: "trash")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!hasEditableAnnotationsOnCurrentPage)
            .accessibilityIdentifier("pdf-blueprint-clear")
        }
        .font(.callout.weight(.medium))
        .disabled(!canEditVisiblePage)
    }

    var draftControls: some View {
        HStack(spacing: AppSpacing.compact) {
            Text(liveDraftSummary)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            if !draftPoints.isEmpty {
                Button(AppLocalization.string("pdf.blueprint.undoPoint")) {
                    _ = draftPoints.popLast()
                }
                .font(.caption)
            }
            if activeTool == .measureDistance || activeTool == .measureArea {
                let minPoints = activeTool == .measureArea ? 3 : 2
                Button(AppLocalization.string("pdf.blueprint.finishMeasurement")) {
                    commitMeasurement()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .disabled(draftPoints.count < minPoints)
            }
        }
    }

    var pageStepper: some View {
        HStack(spacing: AppSpacing.tight) {
            Button {
                currentPageIndex = max(0, currentPageIndex - 1)
                draftPoints = []
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLocalization.string("pdf_preview_previous_page"))
            .accessibilityIdentifier("pdf-blueprint-previous")
            .disabled(currentPageIndex <= 0)
            Text(String(
                format: AppLocalization.string("pdf.blueprint.pageFormat"),
                Int64(currentPageIndex + 1),
                Int64(max(pageCount, 1))
            ))
            .font(.caption.monospacedDigit())
            Button {
                currentPageIndex = min(max(pageCount - 1, 0), currentPageIndex + 1)
                draftPoints = []
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLocalization.string("pdf_preview_next_page"))
            .accessibilityIdentifier("pdf-blueprint-next")
            .disabled(currentPageIndex >= pageCount - 1)
        }
    }

    var scaleBadge: some View {
        let hasScale = workspace.scale(forPage: currentPageIndex)?.metersPerPoint != nil
        return Text(hasScale ? AppLocalization.string("pdf.blueprint.scaleReady") : AppLocalization.string("pdf.blueprint.scaleMissing"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(hasScale ? Color.appSuccess : Color.appWarning)
    }

    var hasEditableAnnotationsOnCurrentPage: Bool {
        workspace.strokes.contains { $0.pageIndex == currentPageIndex }
            || workspace.measurements.contains { $0.pageIndex == currentPageIndex }
    }

    var liveDraftSummary: String {
        switch activeTool {
        case .calibrateScale:
            return AppLocalization.string("pdf.blueprint.hint.scale")
        case .measureDistance:
            if let value = workspace.scale(forPage: currentPageIndex)?.polylineLengthMeters(draftPoints) {
                return PDFBlueprintPageScale.formattedMeters(value)
            }
            return AppLocalization.string("pdf.blueprint.hint.distance")
        case .measureArea:
            if let value = workspace.scale(forPage: currentPageIndex)?.polygonAreaSquareMeters(draftPoints) {
                return PDFBlueprintPageScale.formattedSquareMeters(value)
            }
            return AppLocalization.string("pdf.blueprint.hint.area")
        default:
            return ""
        }
    }
}

extension PDFBlueprintCanvasView {
    var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoomScale = min(max(lastZoomScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                lastZoomScale = zoomScale
                if zoomScale <= 1.01 { resetZoom() }
            }
    }

    func resetZoom() {
        zoomScale = 1
        lastZoomScale = 1
        panOffset = .zero
        lastPanOffset = .zero
    }

    var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard activeTool == .browse, loadedPage == pageRequest else { return }
                panOffset = CGSize(
                    width: lastPanOffset.width + value.translation.width,
                    height: lastPanOffset.height + value.translation.height
                )
            }
            .onEnded { _ in lastPanOffset = panOffset }
    }

    func canvasInteractionGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                switch activeTool {
                case .redline:
                    let pt = normalizedPoint(from: value.location, in: size)
                    if activeStrokePoints.isEmpty {
                        activeStrokePoints = [pt]
                    } else if let last = activeStrokePoints.last,
                              hypot(last.x - pt.x, last.y - pt.y) > 0.003 {
                        activeStrokePoints.append(pt)
                    }
                default:
                    break
                }
            }
            .onEnded { value in
                handleGestureEnd(at: value.location, in: size)
            }
    }

    private func handleGestureEnd(at location: CGPoint, in size: CGSize) {
        switch activeTool {
        case .browse:
            break
        case .redline:
            commitActiveStroke()
        case .calibrateScale:
            handleScaleTap(normalizedPoint(from: location, in: size))
        case .measureDistance, .measureArea:
            draftPoints.append(normalizedPoint(from: location, in: size))
        case .pinIssue:
            pendingPinDraft = PendingPDFPinDraft(
                pageIndex: currentPageIndex,
                point: normalizedPoint(from: location, in: size)
            )
        }
    }

    func normalizedPoint(from location: CGPoint, in size: CGSize) -> PDFNormalizedPoint {
        guard size.width > 0, size.height > 0 else { return PDFNormalizedPoint(x: 0.5, y: 0.5) }
        return PDFNormalizedPoint(x: Double(location.x / size.width), y: Double(location.y / size.height)).clamped
    }

    func fittedPageSize(in container: CGSize) -> CGSize {
        let aspect = max(pagePointSize.width, 1) / max(pagePointSize.height, 1)
        let availW = max(container.width - 16, 1)
        let availH = max(container.height - 16, 1)
        if availW / availH > aspect {
            return CGSize(width: availH * aspect, height: availH)
        }
        return CGSize(width: availW, height: availW / aspect)
    }

    func switchTool(to mode: PDFBlueprintToolMode) {
        activeTool = mode
        draftPoints = []
        activeStrokePoints = []
        statusBanner = ""
    }

    private func handleScaleTap(_ point: PDFNormalizedPoint) {
        if draftPoints.count >= 2 { draftPoints = [] }
        draftPoints.append(point)
        if draftPoints.count == 2 {
            scaleMetersInput = ""
            showScaleInputAlert = true
        }
    }

    func commitPageScale() {
        guard draftPoints.count == 2,
              let meters = Double(scaleMetersInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              meters.isFinite, meters > 0 else {
            draftPoints = []
            statusBanner = AppLocalization.string("pdf.blueprint.scaleAlert.invalid")
            return
        }
        let scale = PDFBlueprintPageScale(
            pageIndex: currentPageIndex,
            pointA: draftPoints[0],
            pointB: draftPoints[1],
            realWorldMeters: meters,
            pageWidthPoints: Double(pagePointSize.width),
            pageHeightPoints: Double(pagePointSize.height)
        )
        guard scale.metersPerPoint != nil else {
            draftPoints = []
            statusBanner = AppLocalization.string("pdf.blueprint.scaleAlert.invalid")
            return
        }
        if mutateWorkspace({ $0.setScale(scale) }) { draftPoints = [] }
    }

    func commitMeasurement() {
        let kind: PDFBlueprintMeasurement.Kind = activeTool == .measureArea ? .area : .distance
        guard draftPoints.count >= (kind == .area ? 3 : 2) else { return }
        let measurement = PDFBlueprintMeasurement(pageIndex: currentPageIndex, kind: kind, points: draftPoints)
        if mutateWorkspace({ $0.measurements.append(measurement) }) { draftPoints = [] }
    }

    private func commitActiveStroke() {
        guard activeStrokePoints.count >= 2 else {
            activeStrokePoints = []
            return
        }
        let stroke = PDFBlueprintStroke(
            pageIndex: currentPageIndex,
            colorHex: selectedStrokeColorHex,
            points: activeStrokePoints
        )
        activeStrokePoints = []
        mutateWorkspace { $0.strokes.append(stroke) }
    }

    func undoLastStrokeOnCurrentPage() {
        mutateWorkspace { ws in
            if let idx = ws.strokes.lastIndex(where: { $0.pageIndex == currentPageIndex }) {
                ws.strokes.remove(at: idx)
            }
        }
    }

    func appendIssuePin(draft: PendingPDFPinDraft, todo: SiteTodo) {
        let pin = PDFBlueprintIssuePin(
            pageIndex: draft.pageIndex,
            point: draft.point,
            todoID: todo.id,
            title: todo.title
        )
        mutateWorkspace { $0.issuePins.append(pin) }
    }

    func syncPinTitle(todoID: UUID, title: String) {
        mutateWorkspace { ws in
            for idx in ws.issuePins.indices where ws.issuePins[idx].todoID == todoID {
                ws.issuePins[idx].title = title
            }
        }
    }

    func openLinkedTodo(for pin: PDFBlueprintIssuePin) {
        if let todo = store.siteTodos.first(where: { $0.id == pin.todoID && $0.projectId == projectID }) {
            editingTodo = todo
        }
    }

    @discardableResult
    func mutateWorkspace(_ edit: (inout PDFBlueprintWorkspace) -> Void) -> Bool {
        guard store.canEditBusinessData, currentDrawing != nil,
              store.mutateProjectDrawing(id: drawingID, { drawing in
                  var ws = drawing.pdfWorkspace ?? PDFBlueprintWorkspace()
                  edit(&ws)
                  drawing.pdfWorkspace = ws.normalizedForStorage()
              }) else {
            statusBanner = AppLocalization.string("cad_save_failed")
            return false
        }
        statusBanner = ""
        store.scheduleSave()
        return true
    }

    func renderCurrentPage() async {
        let request = pageRequest
        loadedPage = nil
        pageImage = nil
        loadFailed = false
        activeStrokePoints = []
        let preview = await PDFBlueprintPreviewRenderer.shared.render(url: request.url, pageIndex: request.index)
        guard !Task.isCancelled, request == pageRequest else { return }
        guard let preview else {
            loadFailed = true
            return
        }
        pageCount = preview.pageCount
        currentPageIndex = preview.index
        pagePointSize = preview.pageSize
        pageImage = preview.image
        loadedPage = pageRequest
    }

    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
    }

    func exportAnnotatedPDF() {
        guard exportTask == nil else { return }
        let currentWS = workspace
        let sourceURL = url
        exportTask = Task { @MainActor in
            let data = try? await FileIOTaskRunner.run {
                PDFBlueprintRenderer.exportAnnotatedPDF(sourceURL: sourceURL, workspace: currentWS)
            }
            guard !Task.isCancelled else { return }
            exportTask = nil
            guard let data, !data.isEmpty,
                  let previewURL = try? ProjectReportPreviewFile.write(data, name: "AnnotatedBlueprint") else {
                statusBanner = AppLocalization.string("报表文件写入失败，请重试。")
                return
            }
            exportedAnnotatedPDF = ShareablePDF(url: previewURL, data: data)
        }
    }
}
