import SwiftUI

struct CADAnchor: Codable, Sendable {
    var drawingID: UUID
    var version: String
    var location: String
    var x: Double
    var y: Double
    var layout: String?
    var layer: String?
    var layerOrPage: String?
}

struct CADWorkspace: Codable, Sendable {
    var markups: [CADMarkupItem]?
    var scales: [String: Double]?
    var records: [CADSurvey]?
    var fallbackFont: String?
    var references: [String: UUID]?
    var materialLinks: [String: UUID]?
    var revisionID: UUID?
    var reviewMarkups: [CADMarkupItem]?
    var reviewRecords: [CADSurvey]?

    // A replacement retains the business drawing ID and version label, but not its geometry.
    func replacingGeometry() -> Self {
        var copy = self
        copy.revisionID = UUID()
        copy.reviewMarkups = (reviewMarkups ?? []) + (markups ?? [])
        copy.reviewRecords = (reviewRecords ?? []) + (records ?? [])
        copy.markups = []
        copy.records = []
        copy.scales = [:]
        return copy
    }
}

extension AppCADDocumentView {
    var canvasSource: CADCanvasSource { CADCanvasSource(url: url, drawing: drawingIdentity) }

    // A single file can belong to different project drawings. Never share a controller,
    // undo history or calibration between those sessions, even when the URL is unchanged.
    func prepareWorkspace() async {
        let source = canvasSource
        if preparedSource != source {
            controllerRef = nil
            markupSession = CADMarkupSessionState()
            overlaySession = CADOverlaySessionState()
            uiState = CADControllerUIState()
            viewportObserver = CADViewportObserver()
            plotWarning = nil
            snapshotTask = nil
            handoffTask = nil
        }
        if preloadedSnapshot == nil {
            if projectDrawing?.cadWorkspace?.markups == nil, canUseLegacySidecar {
                await AppCADMarkupStore.prepareCache()
            }
            await AppCADViewStateStore.prepareCache()
        }
        guard !Task.isCancelled else { return }
        preparedSource = source
    }

    func configureCanvas(_ controller: AppCADCanvasController) {
        controller.onPickIssueLocation = onPickIssueLocation
        controller.onMinimapReady = { overlaySession.minimapImage = $0 }
        controller.onLoupeChange = { state, image in
            overlaySession.precisionLoupe = state
            overlaySession.precisionLoupeBackdrop = image
        }
        controller.onMarkupDrag = { phase, worldPt in
            handleMarkupDrag(phase: phase, worldPoint: worldPt)
        }
        controller.onMarkupTap = { worldPt in
            handleMarkupTap(worldPoint: worldPt)
        }
        controller.onPencilDoubleTap = {
            if uiState.interactionMode == .markup {
                markupSession.ink.eraser.toggle()
                AppHaptics.impact(.light)
            }
        }
        controllerRef = controller
        controller.setMinimapEnabled(overlaySession.showsMinimap)
        if preloadedSnapshot == nil {
            restoreWorkspace(on: controller)
        }
        onControllerReadyCallback?(controller)
    }

    var projectDrawing: ProjectDrawing? {
        guard preloadedSnapshot == nil, let projectStore else { return nil }
        return AppCADProjectContext.drawing(for: url, identity: drawingIdentity, in: projectStore)
    }

    func restoreWorkspace(on controller: AppCADCanvasController) {
        let drawing = projectDrawing
        let workspace = drawing?.cadWorkspace
        if let markups = workspace?.markups {
            markupSession.markups = markups
        } else if canUseLegacySidecar {
            markupSession.markups = AppCADMarkupStore.load(for: url)
            if drawing != nil, projectStore?.canEditBusinessData == true, !markupSession.markups.isEmpty {
                changeWorkspace { $0.markups = markupSession.markups }
            }
        } else {
            markupSession.markups = []
        }
        setFallbackFont(workspace?.fallbackFont ?? CADFontChoice.standard)
        controller.projectScales = drawingIdentity == nil ? nil : (workspace?.scales ?? [:])
        controller.restoreScale()
        rebaseInk()
    }

    // Old sidecars have no drawing identifier. Never assign them to a shared or stale path.
    var canUseLegacySidecar: Bool {
        guard let projectStore else { return drawingIdentity == nil }
        let key = AttachmentStoragePath.comparisonKey(url.lastPathComponent)
        let matches = projectStore.projectDrawings.lazy.filter {
            AttachmentStoragePath.comparisonKey($0.fileName) == key
                && DrawingStorage.fileURL(for: $0.fileName).standardizedFileURL == url.standardizedFileURL
        }.prefix(2)
        if drawingIdentity == nil { return matches.isEmpty }
        return projectDrawing != nil && matches.count == 1
    }

    var drawingTitle: String {
        guard let drawing = projectDrawing else { return url.deletingPathExtension().lastPathComponent }
        return [drawing.drawingNumber, drawing.name, drawing.version].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func changeWorkspace(_ update: (inout CADWorkspace) -> Void) {
        guard let drawing = projectDrawing, let projectStore else { return }
        guard projectStore.canEditBusinessData else {
            overlaySession.saveWarning = true
            return
        }
        if projectStore.mutateProjectDrawing(id: drawing.id, { item in
            var value = item.cadWorkspace ?? CADWorkspace()
            update(&value)
            item.cadWorkspace = value
        }) {
            projectStore.scheduleSave()
        } else { overlaySession.saveWarning = true }
    }

    var canCount: Bool {
        controllerRef?.activeLayout?.isModelSpace == true && !uiState.diagnostics.hasWarnings
    }

    var canMeasure: Bool {
        uiState.measurement.scaleVerified
    }

    var scopeWarning: String? {
        guard canCount else { return AppLocalization.string("cad_scope_partial") }
        return canMeasure ? nil : AppLocalization.string("cad_scope_units")
    }
}

struct CADGeometryReviewSection: View {
    let workspace: CADWorkspace?

    var body: some View {
        let markups = workspace?.reviewMarkups ?? []
        let records = workspace?.reviewRecords ?? []
        if !markups.isEmpty || !records.isEmpty {
            Section {
                DisclosureGroup(AppLocalization.string("旧图待复核")) {
                    ForEach(markups) { item in
                        VStack(alignment: .leading) {
                            Text([item.layoutName, item.tool.localizedTitle, item.author, item.created?.formatted(), item.text]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            if let first = item.points.first {
                                let point = first.simd + (item.origin?.simd ?? .zero)
                                Text(String(format: "X %.3f · Y %.3f", point.x, point.y))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(records) { record in
                        VStack(alignment: .leading) {
                            Text((record.subtract ? "− " : "+ ") + record.title + " · " + record.layout)
                            Text(record.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(AppLocalization.string("图纸已替换，旧批注和测量仅供复核。请在新图上重新校准和测量。"))
            }
        }
    }
}

struct CADCanvasSource: Hashable {
    let url: URL
    let drawing: CADPreviewIdentity?
}
