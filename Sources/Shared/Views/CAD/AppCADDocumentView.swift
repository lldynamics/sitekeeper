import SwiftUI
import UIKit

struct AppCADDocumentView: View {
    let url: URL
    var issuePins: [CADIssuePin] = []
    var initialFocusPin: CADIssuePin?
    var pinPickRequestID: UUID?
    var onPickIssueLocation: ((CADPickedLocation) -> Void)?
    var onReferenceMeasurement: ((String) -> Void)?

    @AppStorage(UserPreferenceKeys.cadViewerDarkBackground) private var isDarkBackground = true
    @AppStorage(UserPreferenceKeys.cadViewerLineWeightEnabled) private var lineWeightEnabled = true
    @State private var uiState = CADControllerUIState()
    @State private var viewportState: CADViewportState = .identity
    @State private var canvasSize: CGSize = .zero
    @State private var controllerRef: AppCADCanvasController?
    @State private var showsLayersSheet = false
    @State private var showsSearchBar = false
    @State private var showsMinimap = false
    @State private var dismissedDiagnostics = false
    @State private var searchQuery = ""
    @State private var passwordInput = ""
    @State private var showsCalibrationAlert = false
    @State private var calibrationInput = ""
    @State private var selectedPinSummary: CADIssuePin?
    @State private var exportedSnapshotURL: URL?

    var body: some View {
        ZStack(alignment: .top) {
            AppCADCanvasRepresentable(
                url: url,
                isDarkBackground: isDarkBackground,
                lineWeightEnabled: lineWeightEnabled,
                initialFocusPin: initialFocusPin,
                onControllerReady: { controller in
                    controller.onPickIssueLocation = onPickIssueLocation
                    controllerRef = controller
                },
                onStateChange: { uiState = $0 },
                onViewportChange: { vp, size in
                    viewportState = vp
                    canvasSize = size
                }
            )
            .ignoresSafeArea(edges: .bottom)

            if case .ready = uiState.phase, canvasSize.width > 1, canvasSize.height > 1 {
                AppCADAnnotationOverlay(
                    viewportState: viewportState,
                    canvasSize: canvasSize,
                    activeLayoutName: activeLayoutName,
                    layoutOrigin: activeLayoutOrigin,
                    measurement: uiState.measurement,
                    issuePins: issuePins,
                    onDragVertex: { controllerRef?.dragMeasurementVertex(at: $0, toViewPoint: $1) },
                    onEndVertexDrag: { controllerRef?.endMeasurementVertexDrag() },
                    onTapIssuePin: { pin in
                        selectedPinSummary = pin
                        controllerRef?.flyTo(pin: pin, animated: true)
                    },
                    captureLoupeSnapshot: { controllerRef?.captureSnapshotImage() }
                )
                .ignoresSafeArea(edges: .bottom)
            }

            overlayContent
        }
        .coordinateSpace(name: "cad-canvas-space")
        .onChange(of: pinPickRequestID) { _, newID in
            if newID != nil {
                controllerRef?.setInteractionMode(.pinIssue)
            }
        }
        .sheet(isPresented: $showsLayersSheet) {
            AppCADLayerSheet(
                layers: uiState.layers,
                visibleLayerIndices: uiState.visibleLayerIndices,
                isDarkBackground: isDarkBackground,
                onToggleLayer: { controllerRef?.setLayerVisible($0, isVisible: $1) },
                onSetAll: { controllerRef?.setAllLayersVisible($0) }
            )
        }
        .sheet(item: snapshotShareItemBinding) { item in
            NavigationStack {
                AppCADShareSnapshotSheetView(url: item.url)
            }
        }
        .alert(AppLocalization.string("cad_measure_calibrate_title"), isPresented: $showsCalibrationAlert) {
            TextField(AppLocalization.string("cad_measure_calibrate_placeholder"), text: $calibrationInput)
                .keyboardType(.decimalPad)
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("确定")) {
                controllerRef?.calibrateMeasurement(knownLengthText: calibrationInput)
                calibrationInput = ""
            }
        } message: {
            Text(String(format: AppLocalization.string("cad_measure_calibrate_hint"), uiState.measurement.unit.shortLabel))
        }
    }

    @ViewBuilder
    private var overlayContent: some View {
        switch uiState.phase {
        case .loading:
            loadingOverlay
        case .ready:
            readyOverlay
        case .previewOnly(let data, let formatInfo, let reason):
            AppCADFallbackCard(url: url, previewData: data, formatInfo: formatInfo, message: reason).padding()
        case .passwordRequired(let data, let formatInfo, let invalidAttempt):
            AppCADEncryptedCard(
                url: url,
                previewData: data,
                formatInfo: formatInfo,
                invalidAttempt: invalidAttempt,
                passwordInput: $passwordInput,
                onUnlock: { controllerRef?.unlockDocument(password: passwordInput) }
            )
            .padding()
        case .failed(let message):
            AppCADFallbackCard(
                url: url,
                previewData: nil,
                formatInfo: url.pathExtension.uppercased(),
                message: message
            )
            .padding()
        }
    }

    private var readyOverlay: some View {
        VStack(spacing: 8) {
            AppCADControlBar(
                uiState: uiState,
                isDarkBackground: $isDarkBackground,
                lineWeightEnabled: $lineWeightEnabled,
                showsSearchBar: $showsSearchBar,
                showsMinimap: $showsMinimap,
                isMeasureActive: uiState.interactionMode == .measure,
                onSelectLayout: { controllerRef?.selectLayout(at: $0) },
                onShowLayers: { showsLayersSheet = true },
                onToggleMeasure: {
                    let next: CADInteractionMode = uiState.interactionMode == .measure ? .browse : .measure
                    controllerRef?.setInteractionMode(next)
                },
                onFitView: { controllerRef?.fitToView(animated: true) },
                onExportSnapshot: exportSnapshotToShareSheet
            )

            if showsSearchBar {
                AppCADSearchBar(
                    query: $searchQuery,
                    matchCount: uiState.searchMatches.count,
                    selectedIndex: uiState.selectedMatchIndex,
                    onSubmit: { controllerRef?.search(text: searchQuery) },
                    onPrevious: { controllerRef?.selectPreviousMatch() },
                    onNext: { controllerRef?.selectNextMatch() },
                    onClose: {
                        showsSearchBar = false
                        searchQuery = ""
                        controllerRef?.search(text: "")
                    }
                )
            }

            if uiState.diagnostics.hasWarnings && !dismissedDiagnostics {
                AppCADDiagnosticsBanner(diagnostics: uiState.diagnostics) {
                    dismissedDiagnostics = true
                }
            }

            if uiState.interactionMode == .pinIssue {
                pinIssuePromptBanner
            }

            if abs(viewportState.rotationRadians) > 0.02 {
                rotationResetPill
            }

            Spacer(minLength: 0)
            bottomOverlayArea
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var activeLayoutName: String {
        guard uiState.layoutNames.indices.contains(uiState.currentLayoutIndex) else { return "Model" }
        return uiState.layoutNames[uiState.currentLayoutIndex]
    }

    private var activeLayoutOrigin: SIMD2<Double> {
        guard let layout = controllerRef?.activeLayout else { return .zero }
        return SIMD2<Double>(layout.originX, layout.originY)
    }

    private var snapshotShareItemBinding: Binding<AppCADSnapshotShareItem?> {
        Binding(
            get: { exportedSnapshotURL.map(AppCADSnapshotShareItem.init(url:)) },
            set: { item in
                if item == nil, let old = exportedSnapshotURL {
                    try? FileManager.default.removeItem(at: old)
                    exportedSnapshotURL = nil
                }
            }
        )
    }

    private func exportSnapshotToShareSheet() {
        guard let image = controllerRef?.captureSnapshotImage(),
              let pngData = image.pngData()
        else { return }
        let stem = url.deletingPathExtension().lastPathComponent
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).png")
        try? pngData.write(to: tempURL, options: .atomic)
        exportedSnapshotURL = tempURL
    }
}

private extension AppCADDocumentView {
    @ViewBuilder
    var bottomOverlayArea: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if let pin = selectedPinSummary {
                    pinSummaryCard(pin)
                }
                if uiState.interactionMode == .measure {
                    AppCADMeasurementPanel(
                        measurement: uiState.measurement,
                        hasReferenceMeasurementCallback: onReferenceMeasurement != nil,
                        onSelectMode: { controllerRef?.setMeasurementMode($0) },
                        onToggleUnit: { controllerRef?.toggleMeasurementUnit() },
                        onCalibrate: { showsCalibrationAlert = true },
                        onUndo: { controllerRef?.undoMeasurementPoint() },
                        onClear: { controllerRef?.clearMeasurement() },
                        onCopyOrReference: { result in
                            if let onReferenceMeasurement {
                                onReferenceMeasurement(result)
                            } else {
                                UIPasteboard.general.string = result
                            }
                        },
                        onClose: { controllerRef?.setInteractionMode(.browse) }
                    )
                } else if let hit = uiState.inspectedSegment {
                    let layer = uiState.layers.first(where: { $0.id == hit.layerIndex })
                    AppCADEntityInspectorCard(
                        hit: hit,
                        layer: layer,
                        unit: uiState.measurement.unit,
                        insunits: uiState.diagnostics.insunits,
                        calibrationFactor: uiState.measurement.calibrationFactor,
                        isDarkBackground: isDarkBackground,
                        isIsolated: uiState.visibleLayerIndices.count <= 1,
                        onHideLayer: { controllerRef?.hideLayer(hit.layerIndex) },
                        onIsolateLayer: { controllerRef?.isolateLayer(hit.layerIndex) },
                        onRestoreAllLayers: { controllerRef?.setAllLayersVisible(true) },
                        onDismiss: { controllerRef?.dismissInspectedSegment() }
                    )
                }
            }
            if showsMinimap, let activeLayout = controllerRef?.activeLayout {
                AppCADMinimapView(
                    layout: activeLayout,
                    viewportState: viewportState,
                    canvasSize: canvasSize,
                    isDarkBackground: isDarkBackground,
                    onRecenter: { controllerRef?.recenterViewport(to: $0) }
                )
            }
        }
    }

    var pinIssuePromptBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(Color.accentColor)
            Text(AppLocalization.string("cad_pin_issue_prompt")).font(.caption.weight(.medium))
            Spacer(minLength: 4)
            Button(AppLocalization.string("取消")) {
                controllerRef?.setInteractionMode(.browse)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }

    var rotationResetPill: some View {
        let degrees = Int((viewportState.rotationRadians * 180.0 / .pi).rounded())
        return HStack {
            Spacer()
            Button {
                controllerRef?.resetRotation(animated: true)
            } label: {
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

    func pinSummaryCard(_ pin: CADIssuePin) -> some View {
        HStack(spacing: 8) {
            Image(systemName: pin.isDone ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(pin.isDone ? Color.appSuccess : Color.appRisk)
            Text(pin.title.isEmpty ? AppLocalization.string("未命名待办") : pin.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                selectedPinSummary = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    var loadingOverlay: some View {
        VStack(spacing: 12) {
            Spacer()
            VStack(spacing: 10) {
                ProgressView()
                Text(AppLocalization.string("cad_preview_loading")).font(.subheadline.weight(.medium))
                Text(url.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AppCADCanvasRepresentable: UIViewControllerRepresentable {
    @Environment(\.appReviewPaneIsVisible) private var isPaneVisible
    let url: URL
    let isDarkBackground: Bool
    let lineWeightEnabled: Bool
    let initialFocusPin: CADIssuePin?
    let onControllerReady: (AppCADCanvasController) -> Void
    let onStateChange: (CADControllerUIState) -> Void
    let onViewportChange: (CADViewportState, CGSize) -> Void

    func makeUIViewController(context: Context) -> AppCADCanvasController {
        let controller = AppCADCanvasController(
            url: url,
            isDarkBackground: isDarkBackground,
            lineWeightEnabled: lineWeightEnabled,
            initialFocusPin: initialFocusPin
        )
        controller.onStateChange = onStateChange
        controller.onViewportChange = onViewportChange
        controller.setPreviewVisible(isPaneVisible)
        DispatchQueue.main.async { onControllerReady(controller) }
        return controller
    }

    func updateUIViewController(_ controller: AppCADCanvasController, context: Context) {
        controller.onStateChange = onStateChange
        controller.onViewportChange = onViewportChange
        controller.setPreviewVisible(isPaneVisible)
        controller.update(url: url, isDarkBackground: isDarkBackground, lineWeightEnabled: lineWeightEnabled)
    }

    static func dismantleUIViewController(_ controller: AppCADCanvasController, coordinator: ()) {
        controller.endPreviewPresentation()
        controller.onStateChange = nil
        controller.onViewportChange = nil
        controller.onPickIssueLocation = nil
    }
}
