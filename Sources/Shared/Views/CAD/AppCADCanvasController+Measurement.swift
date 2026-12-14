import UIKit

extension AppCADCanvasController {
    func setInteractionMode(_ mode: CADInteractionMode) {
        uiState.interactionMode = mode
        if mode != .browse {
            uiState.inspectedSegment = nil
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
        }
        if mode != .measure {
            uiState.measurement.activeSnap = nil
        }
        publishUIState()
    }

    func dismissInspectedSegment() {
        uiState.inspectedSegment = nil
        renderer?.highlightedRect = nil
        mtkView.setNeedsDisplay()
        publishUIState()
    }

    func setMeasurementMode(_ mode: CADMeasurementMode) {
        uiState.measurement.mode = mode
        uiState.measurement.points = []
        uiState.measurement.activeSnap = nil
        uiState.interactionMode = .measure
        publishUIState()
    }

    func toggleMeasurementUnit() {
        let all = CADMeasurementUnit.allCases
        if let idx = all.firstIndex(of: uiState.measurement.unit) {
            uiState.measurement.unit = all[(idx + 1) % all.count]
        } else {
            uiState.measurement.unit = .millimeters
        }
        publishUIState()
        persistViewState()
    }

    func undoMeasurementPoint() {
        guard !uiState.measurement.points.isEmpty else { return }
        uiState.measurement.points.removeLast()
        uiState.measurement.activeSnap = nil
        publishUIState()
    }

    func clearMeasurement() {
        uiState.measurement.points = []
        uiState.measurement.activeSnap = nil
        publishUIState()
    }

    func calibrateMeasurement(knownLengthText: String) {
        let trimmed = knownLengthText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = Double(trimmed), target.isFinite, target > 0 else { return }
        uiState.measurement.calibrateLastSegment(toKnownDisplayLength: target)
        publishUIState()
        persistViewState()
    }

    func dragMeasurementVertex(at index: Int, toViewPoint viewPoint: CGPoint) {
        guard let layout = activeLayout, uiState.measurement.points.indices.contains(index) else { return }
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPoint, viewSize: effectiveViewSize)
        let scale = max(viewportState.pointsPerWorldUnit, 1e-9)
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayerIndices
        )
        uiState.measurement.activeSnap = snap
        uiState.measurement.points[index] = snap?.point ?? worldPt
        publishUIState()
    }

    func endMeasurementVertexDrag() {
        uiState.measurement.activeSnap = nil
        publishUIState()
    }

    func handleBrowseTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        if let hit = AppCADGeometryQuery.hitTestSegment(
            worldPoint: worldPt,
            maxWorldDistance: 16.0 / scale,
            layout: layout,
            visibleLayers: visibleLayerIndices
        ) {
            uiState.inspectedSegment = hit
            let pad = max(layout.span * 0.003, 6.0 / scale)
            renderer?.highlightedRect = CGRect(
                x: min(hit.p0.x, hit.p1.x) - pad,
                y: min(hit.p0.y, hit.p1.y) - pad,
                width: abs(hit.p1.x - hit.p0.x) + pad * 2,
                height: abs(hit.p1.y - hit.p0.y) + pad * 2
            )
        } else {
            uiState.inspectedSegment = nil
            renderer?.highlightedRect = nil
        }
        mtkView.setNeedsDisplay()
        publishUIState()
    }

    func handleMeasureTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayerIndices
        )
        uiState.measurement.activeSnap = snap
        uiState.measurement.appendPoint(snap?.point ?? worldPt)
        publishUIState()
    }

    func handlePinIssueTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayerIndices
        )
        let finalPoint = snap?.point ?? worldPt
        let hit = AppCADGeometryQuery.hitTestSegment(
            worldPoint: finalPoint,
            maxWorldDistance: 20.0 / scale,
            layout: layout,
            visibleLayers: visibleLayerIndices
        )
        let layerName = hit.flatMap { seg in
            loadedSnapshot?.layers.first(where: { $0.id == seg.layerIndex })?.name
        }
        let picked = CADPickedLocation(
            layoutName: layout.name,
            worldX: finalPoint.x + layout.originX,
            worldY: finalPoint.y + layout.originY,
            layerName: layerName
        )
        let boxPad = max(layout.span * 0.01, 14.0 / scale)
        renderer?.highlightedRect = CGRect(
            x: finalPoint.x - boxPad,
            y: finalPoint.y - boxPad,
            width: boxPad * 2,
            height: boxPad * 2
        )
        uiState.interactionMode = .browse
        mtkView.setNeedsDisplay()
        publishUIState()
        onPickIssueLocation?(picked)
    }
}
