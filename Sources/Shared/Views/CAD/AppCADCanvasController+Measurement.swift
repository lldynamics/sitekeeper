import simd
import UIKit

extension AppCADCanvasController {
    func setInteractionMode(_ mode: CADInteractionMode) {
        roomTask?.cancel()
        uiState.interactionMode = mode
        if mode != .measure {
            uiState.measurement.pickRoom = false
            uiState.measurement.noRoom = false
        }
        updatePanTouchTypes()
        if mode != .browse {
            uiState.inspectedSegment = nil
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
        }
        if mode != .measure {
            uiState.measurement.activeSnap = nil
            uiState.measurement.previewPoint = nil
        }
        clearPrecisionLoupe()
        publishUIState()
    }

    func dismissInspectedSegment() {
        uiState.inspectedSegment = nil
        renderer?.highlightedRect = nil
        mtkView.setNeedsDisplay()
        publishUIState()
    }

    func setMeasurementMode(_ mode: CADMeasurementMode) {
        uiState.measurement.pickRoom = false
        uiState.measurement.noRoom = false
        uiState.measurement.mode = mode
        uiState.measurement.points = []
        uiState.measurement.activeSnap = nil
        uiState.measurement.previewPoint = nil
        setInteractionMode(.measure)
    }

    func toggleMeasurementOrtho() {
        uiState.measurement.isOrthoEnabled.toggle()
        AppHaptics.impact(.light, intensity: 0.65)
        publishUIState()
    }

    func toggleSnapFlag(_ flag: CADSnapMask) {
        if uiState.measurement.snapMask.contains(flag) {
            uiState.measurement.snapMask.remove(flag)
        } else {
            uiState.measurement.snapMask.insert(flag)
        }
        AppHaptics.impact(.light, intensity: 0.5)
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
        uiState.measurement.previewPoint = nil
        publishUIState()
    }

    func clearMeasurement() {
        roomTask?.cancel()
        uiState.measurement.points = []
        uiState.measurement.activeSnap = nil
        uiState.measurement.previewPoint = nil
        publishUIState()
    }

    @discardableResult
    func calibrateMeasurement(knownLengthText: String) -> Bool {
        var m = uiState.measurement
        guard let layout = activeLayout, m.applyKnownLength(knownLengthText) else { return false }
        uiState.measurement = m
        layoutScales[layout.name] = m.calibrationFactor
        projectScales?[layout.name] = m.calibrationFactor
        persistViewState()
        publishUIState()
        return true
    }

    func dragMeasurementVertex(at index: Int, toViewPoint viewPoint: CGPoint) {
        guard let layout = activeLayout, uiState.measurement.points.indices.contains(index) else { return }
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPoint, viewSize: effectiveViewSize)
        let scale = max(viewportState.pointsPerWorldUnit, 1e-9)
        let anchor: SIMD2<Double>? = index > 0
            ? uiState.measurement.points[index - 1]
            : (uiState.measurement.points.count > 1 ? uiState.measurement.points[1] : nil)
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            anchorPoint: anchor,
            orthoEnabled: uiState.measurement.isOrthoEnabled,
            spatialIndex: ensureSpatialIndex(),
            snapMask: uiState.measurement.snapMask
        )
        emitSnapHapticIfChanged(snap)
        uiState.measurement.activeSnap = snap
        uiState.measurement.points[index] = snap?.point ?? worldPt
        publishUIState()
    }

    func endMeasurementVertexDrag() {
        lastHapticSnap = nil
        uiState.measurement.activeSnap = nil
        publishUIState()
    }

    func beginPrecisionPlacement(atViewPoint viewPoint: CGPoint) {
        guard activeLayout != nil else { return }
        loupeTask?.cancel()
        activeLoupeBackdrop = nil
        activeLoupeRegion = nil
        let regionSize = CGSize(width: 280, height: 280)
        let anchorWorld = viewportState.worldPoint(fromViewPoint: viewPoint, viewSize: effectiveViewSize)
        let regionVP = CADViewportState(
            center: anchorWorld,
            pointsPerWorldUnit: viewportState.pointsPerWorldUnit,
            rotationRadians: viewportState.rotationRadians,
            isFitted: false
        )
        let scale = max(mtkView.contentScaleFactor, 2.0)
        loupeTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.loupeTask = nil
                }
            }
            guard let renderer = self?.renderer,
                  let image = await renderer.renderSnapshot(viewSize: regionSize, scale: scale, viewportOverride: regionVP),
                  !Task.isCancelled,
                  let self,
                  let point = self.loupePoint else { return }
            self.activeLoupeBackdrop = image
            self.activeLoupeRegion = (regionVP, regionSize)
            self.updatePrecisionPlacement(atViewPoint: point)
        }
        lastHapticSnap = nil
        updatePrecisionPlacement(atViewPoint: viewPoint)
    }

    func updatePrecisionPlacement(atViewPoint viewPoint: CGPoint) {
        loupePoint = viewPoint
        guard let layout = activeLayout else { return }
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPoint, viewSize: effectiveViewSize)
        let scale = max(viewportState.pointsPerWorldUnit, 1e-9)
        let anchor = uiState.interactionMode == .measure ? currentMeasureAnchor : nil
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            anchorPoint: anchor,
            orthoEnabled: uiState.interactionMode == .measure && uiState.measurement.isOrthoEnabled,
            spatialIndex: ensureSpatialIndex(),
            snapMask: uiState.measurement.snapMask
        )
        emitSnapHapticIfChanged(snap)
        let resolvedPoint = snap?.point ?? worldPt
        uiState.measurement.activeSnap = snap
        if uiState.interactionMode == .measure {
            uiState.measurement.previewPoint = resolvedPoint
        }
        let snappedScreenPt = viewportState.viewPoint(fromWorldPoint: resolvedPoint, viewSize: effectiveViewSize)
        refreshLoupeIfNeeded(at: resolvedPoint)
        let readout = uiState.interactionMode == .measure ? uiState.measurement.livePreviewReadout : nil
        onLoupeChange?(
            CADLoupePreviewState(
                screenPoint: snappedScreenPt,
                snapKind: snap?.kind,
                readout: readout,
                regionViewport: activeLoupeRegion?.viewport,
                regionSize: activeLoupeRegion?.size
            ),
            activeLoupeBackdrop
        )
        publishUIState()
    }

    private func refreshLoupeIfNeeded(at resolvedPoint: SIMD2<Double>) {
        if let region = activeLoupeRegion, loupeTask == nil {
            let ptInRegion = region.viewport.viewPoint(fromWorldPoint: resolvedPoint, viewSize: region.size)
            let safeRect = CGRect(origin: .zero, size: region.size).insetBy(dx: 48, dy: 48)
            if !safeRect.contains(ptInRegion) {
                let nextVP = CADViewportState(
                    center: resolvedPoint,
                    pointsPerWorldUnit: viewportState.pointsPerWorldUnit,
                    rotationRadians: viewportState.rotationRadians,
                    isFitted: false
                )
                let scale = max(mtkView.contentScaleFactor, 2.0)
                let size = region.size
                loupeTask = Task { [weak self] in
                    defer {
                        if !Task.isCancelled {
                            self?.loupeTask = nil
                        }
                    }
                    guard let renderer = self?.renderer,
                          let image = await renderer.renderSnapshot(viewSize: size, scale: scale, viewportOverride: nextVP),
                          !Task.isCancelled,
                          let self,
                          let point = self.loupePoint else { return }
                    self.activeLoupeBackdrop = image
                    self.activeLoupeRegion = (nextVP, size)
                    self.updatePrecisionPlacement(atViewPoint: point)
                }
            }
        }
    }

    func commitPrecisionPlacement(atViewPoint viewPoint: CGPoint) {
        guard let layout = activeLayout else {
            clearPrecisionLoupe()
            return
        }
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPoint, viewSize: effectiveViewSize)
        let scale = max(viewportState.pointsPerWorldUnit, 1e-9)
        let mode = uiState.interactionMode
        let committedPoint = uiState.measurement.activeSnap?.point ?? uiState.measurement.previewPoint ?? worldPt
        clearPrecisionLoupe()
        switch mode {
        case .measure:
            uiState.measurement.appendPoint(committedPoint)
            AppHaptics.impact(.light)
            publishUIState()
        case .pinIssue:
            commitPickedIssuePoint(committedPoint, layout: layout, scale: scale)
        case .browse, .markup:
            break
        }
    }

    func clearPrecisionLoupe() {
        loupeTask?.cancel()
        loupePoint = nil
        activeLoupeBackdrop = nil
        activeLoupeRegion = nil
        lastHapticSnap = nil
        uiState.measurement.previewPoint = nil
        uiState.measurement.activeSnap = nil
        onLoupeChange?(nil, nil)
    }

    func handleBrowseTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        uiState.highlightedBlockName = nil
        if let hit = AppCADGeometryQuery.hitTestSegment(
            worldPoint: worldPt,
            maxWorldDistance: 16.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            spatialIndex: ensureSpatialIndex()
        ) {
            uiState.inspectedSegment = hit
            let pad = max(layout.span * 0.003, 6.0 / scale)
            if let entity = hit.entity {
                renderer?.highlightedRect = entity.boundsRect.insetBy(dx: -pad, dy: -pad)
            } else {
                renderer?.highlightedRect = CGRect(
                    x: min(hit.p0.x, hit.p1.x) - pad,
                    y: min(hit.p0.y, hit.p1.y) - pad,
                    width: abs(hit.p1.x - hit.p0.x) + pad * 2,
                    height: abs(hit.p1.y - hit.p0.y) + pad * 2
                )
            }
        } else {
            uiState.inspectedSegment = nil
            renderer?.highlightedRects = []
        }
        mtkView.setNeedsDisplay()
        publishUIState()
    }

    func handleMeasureTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        roomTask?.cancel()
        if uiState.measurement.pickRoom {
            uiState.measurement.pickRoom = false
            let visible = visibleLayersForHitTest
            let original = uiState.measurement
            let index = ensureSpatialIndex()
            let worker = Task.detached(priority: .userInitiated) {
                CADRoom.contour(at: worldPt, layout: layout, visible: visible, spatialIndex: index)
            }
            roomTask = Task { [weak self] in
                let room = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let self, activeLayout?.id == layout.id,
                      visibleLayersForHitTest == visible, uiState.interactionMode == .measure,
                      uiState.measurement == original else { return }
                uiState.measurement.noRoom = room == nil
                uiState.measurement.points = room ?? []
                publishUIState()
            }
            publishUIState()
            return
        }
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            anchorPoint: currentMeasureAnchor,
            orthoEnabled: uiState.measurement.isOrthoEnabled,
            spatialIndex: ensureSpatialIndex(),
            snapMask: uiState.measurement.snapMask
        )
        uiState.measurement.activeSnap = snap
        uiState.measurement.appendPoint(snap?.point ?? worldPt)
        if snap != nil { AppHaptics.impact(.light, intensity: 0.65) }
        publishUIState()
    }

    func handlePinIssueTap(worldPt: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        let snap = AppCADGeometryQuery.findSnapTarget(
            worldPoint: worldPt,
            maxWorldDistance: 24.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            spatialIndex: ensureSpatialIndex(),
            snapMask: uiState.measurement.snapMask
        )
        commitPickedIssuePoint(snap?.point ?? worldPt, layout: layout, scale: scale)
    }

    private var currentMeasureAnchor: SIMD2<Double>? {
        let pts = uiState.measurement.points
        if uiState.measurement.mode == .distance && pts.count >= 2 { return nil }
        if uiState.measurement.mode == .angle && pts.count >= 3 { return nil }
        return pts.last
    }

    private var visibleLayersForHitTest: Set<UInt16> {
        let nonFaded = visibleLayerIndices.subtracting(fadedLayerIndices)
        return nonFaded
    }

    private func emitSnapHapticIfChanged(_ snap: CADSnapTarget?) {
        guard let snap else {
            lastHapticSnap = nil
            return
        }
        if lastHapticSnap?.kind != snap.kind || simd_distance(lastHapticSnap?.point ?? .zero, snap.point) > 1e-3 {
            lastHapticSnap = snap
            AppHaptics.impact(.light, intensity: 0.65)
        }
    }

    private func commitPickedIssuePoint(_ finalPoint: SIMD2<Double>, layout: CADLayoutSnapshot, scale: Double) {
        let hit = AppCADGeometryQuery.hitTestSegment(
            worldPoint: finalPoint,
            maxWorldDistance: 20.0 / scale,
            layout: layout,
            visibleLayers: visibleLayersForHitTest,
            spatialIndex: ensureSpatialIndex()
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

extension AppCADCanvasController {
    func cycleSnap() {
        guard let layout = activeLayout, let point = uiState.measurement.points.last else { return }
        if !snapOptions.contains(where: { $0.point == point }) {
            snapOptions = [CADSnapTarget(point: point, kind: uiState.measurement.activeSnap?.kind ?? .nearest)]
            snapOptions += AppCADGeometryQuery.alternatives(at: point, radius: 30 / max(1e-9, viewportState.pointsPerWorldUnit),
                    layout: layout, visible: visibleLayersForHitTest, index: ensureSpatialIndex()).filter { $0.point != point }
        }
        guard let i = snapOptions.firstIndex(where: { $0.point == point }) else { return }
        let option = snapOptions[(i+1) % snapOptions.count]
        uiState.measurement.points[uiState.measurement.points.count - 1] = option.point
        uiState.measurement.activeSnap = option
        publishUIState()
    }
}
