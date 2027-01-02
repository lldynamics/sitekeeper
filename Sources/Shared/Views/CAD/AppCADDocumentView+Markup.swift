import simd
import SwiftUI

extension AppCADDocumentView {
    var activeLayoutMarkupCount: Int {
        markupSession.markups.filter {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }.count
    }

    var markupTextAlertBinding: Binding<Bool> {
        Binding(
            get: { markupSession.pendingMarkupTextPoint != nil },
            set: { isPresented in
                if !isPresented {
                    markupSession.pendingMarkupTextPoint = nil
                    markupSession.markupTextInput = ""
                }
            }
        )
    }

    func handleMarkupDrag(phase: CADMarkupDragPhase, worldPoint: SIMD2<Double>) {
        if let id = markupSession.moveInk,
           let index = markupSession.markups.firstIndex(where: { $0.id == id }) {
            handleMoveInkDrag(index: index, phase: phase, worldPoint: worldPoint)
            return
        }
        guard !markupSession.ink.eraser, markupSession.markupTool != .text else { return }
        handleStrokeMarkupDrag(phase: phase, worldPoint: worldPoint)
    }

    private func handleMoveInkDrag(index: Int, phase: CADMarkupDragPhase, worldPoint: SIMD2<Double>) {
        switch phase {
        case .began:
            markupSession.inkOffset = worldPoint
            var preview = markupSession.markups[index]
            preview.opacity = (preview.opacity ?? 1.0) * 0.55
            markupSession.draftMarkup = preview
        case .changed:
            guard let start = markupSession.inkOffset else { return }
            let delta = worldPoint - start
            var preview = markupSession.markups[index]
            preview.opacity = (preview.opacity ?? 1.0) * 0.55
            preview.points = preview.points.map { CADMarkupPoint($0.simd + delta) }
            markupSession.draftMarkup = preview
        case .ended:
            if let start = markupSession.inkOffset {
                markupSession.markups[index].points = markupSession.markups[index].points
                    .map { CADMarkupPoint($0.simd + (worldPoint - start)) }
                persistMarkups()
            }
            markupSession.inkOffset = nil
            markupSession.draftMarkup = nil
            markupSession.moveInk = nil
        case .cancelled:
            markupSession.inkOffset = nil
            markupSession.draftMarkup = nil
        }
    }

    private func handleStrokeMarkupDrag(phase: CADMarkupDragPhase, worldPoint: SIMD2<Double>) {
        switch phase {
        case .began:
            markupSession.showMarkups = true
            markupSession.draftMarkup = styled(CADMarkupItem(
                layoutName: activeLayoutName,
                tool: markupSession.markupTool,
                color: markupSession.markupColor,
                points: [CADMarkupPoint(worldPoint)]
            ))
        case .changed:
            updateDraftStroke(with: worldPoint)
        case .ended:
            finalizeDraftStroke(at: worldPoint)
        case .cancelled:
            markupSession.draftMarkup = nil
        }
    }

    private func updateDraftStroke(with worldPoint: SIMD2<Double>) {
        guard var draft = markupSession.draftMarkup else { return }
        if markupSession.markupTool == .freehand && !markupSession.ink.straight {
            if let last = draft.points.last, simd_distance(last.simd, worldPoint) > 1e-4 {
                draft.points.append(CADMarkupPoint(worldPoint))
                if draft.points.count >= 512 {
                    draft.points = simplifiedStrokePoints(draft.points)
                }
            }
        } else if draft.points.count >= 2 {
            draft.points[1] = CADMarkupPoint(worldPoint)
        } else {
            draft.points.append(CADMarkupPoint(worldPoint))
        }
        markupSession.draftMarkup = draft
    }

    private func simplifiedStrokePoints(_ points: [CADMarkupPoint]) -> [CADMarkupPoint] {
        // Simplify interior points instead of truncating long continuous strokes.
        var simplified: [CADMarkupPoint] = [points[0]]
        simplified.reserveCapacity(260)
        var idx = 2
        while idx < points.count - 1 {
            simplified.append(points[idx])
            idx += 2
        }
        simplified.append(points[points.count - 1])
        return simplified
    }

    private func finalizeDraftStroke(at worldPoint: SIMD2<Double>) {
        if var draft = markupSession.draftMarkup {
            if draft.tool == .freehand && !markupSession.ink.straight {
                if draft.points.last?.simd != worldPoint { draft.points.append(CADMarkupPoint(worldPoint)) }
            } else if let first = draft.points.first {
                draft.points = [first, CADMarkupPoint(worldPoint)]
            }
            if draft.hasStrokeExtent {
                markupSession.markups.append(styled(draft))
                persistMarkups()
                AppHaptics.impact(.light)
            }
        }
        markupSession.draftMarkup = nil
    }

    func handleMarkupTap(worldPoint: SIMD2<Double>) {
        if markupSession.ink.eraser && markupSession.showMarkups {
            let scale = max(controllerRef?.viewportState.pointsPerWorldUnit ?? 1, 1e-9)
            if let i = markupSession.markups.lastIndex(where: {
                ($0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame)
                    && $0.hidden != true
                    && $0.hits(worldPoint, tolerance: (14 + $0.lineWidth / 2) / scale)
            }) {
                markupSession.markups.remove(at: i)
                persistMarkups()
            }
            return
        }
        guard markupSession.moveInk == nil, markupSession.markupTool == .text else { return }
        markupSession.showMarkups = true
        markupSession.markupTextInput = ""
        markupSession.pendingMarkupTextPoint = worldPoint
    }

    func commitPendingTextMarkup() {
        defer {
            markupSession.pendingMarkupTextPoint = nil
            markupSession.markupTextInput = ""
        }
        guard let point = markupSession.pendingMarkupTextPoint else { return }
        let trimmed = markupSession.markupTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        markupSession.markups.append(styled(CADMarkupItem(
            layoutName: activeLayoutName,
            tool: .text,
            color: markupSession.markupColor,
            points: [CADMarkupPoint(point)],
            text: trimmed
        )))
        persistMarkups()
        AppHaptics.success()
    }

    func undoLastMarkup() {
        // Never fall back to deleting persisted markups when the session undo stack is empty.
        guard let items = markupSession.history.undo() else { return }
        markupSession.markups = items
        storeInk()
    }

    func clearActiveLayoutMarkups() {
        markupSession.markups.removeAll {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }
        persistMarkups()
        AppHaptics.impact(.light, intensity: 0.65)
    }

    func persistMarkups() {
        markupSession.history.record(markupSession.markups)
        storeInk()
    }

    func storeInk() {
        guard preloadedSnapshot == nil else { return }
        if projectDrawing != nil {
            changeWorkspace { $0.markups = markupSession.markups }
        } else if drawingIdentity == nil && canUseLegacySidecar {
            AppCADMarkupStore.scheduleSave(markupSession.markups, for: url) {
                overlaySession.saveWarning = true
            }
        } else {
            overlaySession.saveWarning = true
        }
    }

    func buildCurrentTakeoffReport() async {
        guard let layout = controllerRef?.activeLayout else {
            overlaySession.showsTakeoffSheet = false
            return
        }
        let layers = uiState.layers
        let visible = uiState.visibleLayerIndices.subtracting(uiState.fadedLayerIndices)
        let units = uiState.diagnostics.insunits
        let factor = uiState.measurement.calibrationFactor
        let zone = (uiState.measurement.mode == .area && uiState.measurement.points.count >= 3)
            ? uiState.measurement.points
            : []
        let worker = Task.detached(priority: .userInitiated) {
            CADTakeoffBuilder.build(
                layout: layout,
                layers: layers,
                visibleLayers: visible,
                insunits: units,
                calibrationFactor: factor,
                zonePolygon: zone
            )
        }
        let report = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        guard controllerRef?.activeLayout?.id == layout.id else {
            overlaySession.showsTakeoffSheet = false
            return
        }
        overlaySession.takeoffReport = report
    }
}

struct CADRotationResetPill: View {
    let viewportObserver: CADViewportObserver
    let onReset: () -> Void

    var body: some View {
        let degrees = viewportObserver.rotationDegrees
        if degrees != 0 {
            HStack {
                Spacer()
                Button(action: onReset) {
                    Label("\(degrees)°", systemImage: "arrow.counterclockwise")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cad-rotation-reset")
            }
        }
    }
}

struct AppCADCanvasRepresentable: UIViewControllerRepresentable {
    @Environment(\.appReviewPaneIsVisible) private var isPaneVisible
    let url: URL
    let drawingIdentity: CADPreviewIdentity?
    let xrefAliases: [String: URL]
    let isDarkBackground: Bool
    let lineWeightEnabled: Bool
    let initialFocusPin: CADIssuePin?
    let preloadedSnapshot: CADDocumentSnapshot?
    let onControllerReady: (AppCADCanvasController) -> Void
    let onStateChange: (CADControllerUIState) -> Void
    let onViewportChange: (CADViewportState, CGSize) -> Void

    func makeUIViewController(context: Context) -> AppCADCanvasController {
        let controller = AppCADCanvasController(
            url: url,
            xrefAliases: xrefAliases,
            isDarkBackground: isDarkBackground,
            lineWeightEnabled: lineWeightEnabled,
            initialFocusPin: initialFocusPin,
            preloadedSnapshot: preloadedSnapshot
        )
        controller.onStateChange = onStateChange
        controller.onViewportChange = onViewportChange
        controller.drawingIdentity = drawingIdentity
        controller.setPreviewVisible(isPaneVisible)
        DispatchQueue.main.async {
            guard controller.onStateChange != nil else { return }
            onControllerReady(controller)
        }
        return controller
    }

    func updateUIViewController(_ controller: AppCADCanvasController, context: Context) {
        controller.onStateChange = onStateChange
        controller.onViewportChange = onViewportChange
        controller.drawingIdentity = drawingIdentity
        controller.setPreviewVisible(isPaneVisible)
        controller.update(
            url: url,
            xrefAliases: xrefAliases,
            isDarkBackground: isDarkBackground,
            lineWeightEnabled: lineWeightEnabled
        )
    }

    static func dismantleUIViewController(_ controller: AppCADCanvasController, coordinator: ()) {
        controller.endPreviewPresentation()
        controller.compareSyncHandler = nil
        controller.onMinimapReady = nil
        controller.onStateChange = nil
        controller.onViewportChange = nil
        controller.onPickIssueLocation = nil
        controller.onLoupeChange = nil
        controller.onMarkupDrag = nil
        controller.onMarkupTap = nil
        controller.onPencilDoubleTap = nil
    }
}

struct CADGuidedCalibration {
    let layout: Int
    let original: CADMeasurementState
    let inspected: CADSegmentHit?
    let destination: CalculatorDestination?

    func restored(using calibrated: CADMeasurementState?, layoutIndex: Int) -> CADMeasurementState? {
        guard layoutIndex == layout else { return nil }
        var restored = original
        if let calibrated {
            guard calibrated.scaleVerified, calibrated.insunits == original.insunits else { return nil }
            restored.calibrationFactor = calibrated.calibrationFactor
            restored.scaleVerified = true
            restored.unit = calibrated.unit
        }
        restored.activeSnap = nil
        restored.previewPoint = nil
        return restored
    }

    func prefill(using calibrated: CADMeasurementState, layoutIndex: Int) -> CADCalculatorPrefill? {
        guard let result = restored(using: calibrated, layoutIndex: layoutIndex), result.scaleVerified else { return nil }
        if let inspected {
            return CADEntityQuantities(hit: inspected, unit: result.unit, insunits: result.insunits,
                                       calibrationFactor: result.calibrationFactor).makePrefill()
        }
        guard result.mode != .angle,
              result.mode == .area ? result.polygonWorldArea > 0 : result.totalWorldLength > 0 else { return nil }
        return result.makeCalculatorPrefill()
    }
}

struct CADMeasurementTips: View {
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Label(AppLocalization.string("长按并拖动，用 2.8× 放大镜选点"), systemImage: "magnifyingglass")
                Label(AppLocalization.string("拖动顶点微调位置"), systemImage: "hand.draw")
                Label(AppLocalization.string("回到浏览，点线段查看属性"), systemImage: "info.circle")
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel(AppLocalization.string("关闭"))
                .accessibilityIdentifier("cad-dismiss-measure-tips")
        }
        .padding(.vertical, 8).padding(.leading, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
