import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct AppCADDocumentView: View {
    @Environment(DataStore.self) var projectStore: DataStore?
    @Environment(\.appReviewPaneIsVisible) private var isPaneVisible
    @AppStorage(UserPreferenceKeys.cadMeasureGuideDismissed) private var dismissedMeasureGuide = false
    let url: URL
    var drawingIdentity: CADPreviewIdentity?
    var xrefAliases: [String: URL] = [:]
    var defaultProjectID: UUID?
    var issuePins: [CADIssuePin] = []
    var initialFocusPin: CADIssuePin?
    var pinPickRequestID: UUID?
    var compareVersions: [CADCompareVersionOption] = []
    var preloadedSnapshot: CADDocumentSnapshot?
    var onControllerReadyCallback: ((AppCADCanvasController) -> Void)?
    var onReadyCallback: (() -> Void)?
    var onPickIssueLocation: ((CADPickedLocation) -> Void)?
    var onOpenIssueTodo: ((UUID) -> Void)?
    var onReferenceMeasurement: ((String) -> Void)?

    @AppStorage(UserPreferenceKeys.cadViewerDarkBackground) var isDarkBackground = true
    @AppStorage(UserPreferenceKeys.cadViewerLineWeightEnabled) var lineWeightEnabled = true
    @State var uiState = CADControllerUIState()
    @State var viewportObserver = CADViewportObserver()
    @State var controllerRef: AppCADCanvasController?
    @State var markupSession = CADMarkupSessionState()
    @State var overlaySession = CADOverlaySessionState()
    @State var plotWarning: String?
    @State var snapshotTask: Task<Void, Never>?
    @State var handoffTask: Task<Void, Never>?

    @State var preparedSource: CADCanvasSource?

    var body: some View {
        Group {
            if preparedSource == canvasSource {
                canvas.id(canvasSource)
            } else {
                ProgressView()
            }
        }
        .task(id: canvasSource) { await prepareWorkspace() }
    }
}

extension AppCADDocumentView {
    private var canvas: some View {
        @Bindable var markup = markupSession
        @Bindable var overlay = overlaySession
        return ZStack(alignment: .top) {
            AppCADCanvasRepresentable(
                url: url,
                drawingIdentity: drawingIdentity,
                xrefAliases: xrefAliases,
                isDarkBackground: isDarkBackground,
                lineWeightEnabled: lineWeightEnabled,
                initialFocusPin: initialFocusPin,
                preloadedSnapshot: preloadedSnapshot,
                onControllerReady: configureCanvas,
                onStateChange: { newState in
                    let becameReady: Bool
                    if case .ready = newState.phase, case .ready = uiState.phase {
                        becameReady = false
                    } else if case .ready = newState.phase {
                        becameReady = true
                    } else {
                        becameReady = false
                    }
                    uiState = newState
                    if becameReady { rebaseInk() }
                    if becameReady {
                        onReadyCallback?()
                    }
                },
                onViewportChange: { [viewportObserver] vp, size in
                    viewportObserver.update(viewport: vp, canvasSize: size)
                }
            )
            // Canvas-sized annotations must not feed their measured height back into the sheet.
            .overlay(alignment: .topLeading) {
                if case .ready = uiState.phase {
                    if markupSession.showMarkups {
                        AppCADMarkupOverlay(
                            viewportObserver: viewportObserver,
                            activeLayoutName: activeLayoutName,
                            items: visibleInk,
                            draftItem: markupSession.draftMarkup
                        )
                    }

                    AppCADAnnotationOverlay(
                        viewportObserver: viewportObserver,
                        activeLayoutName: activeLayoutName,
                        layoutOrigin: activeLayoutOrigin,
                        measurement: uiState.measurement,
                        issuePins: issuePins,
                        precisionLoupe: overlaySession.precisionLoupe,
                        precisionLoupeBackdrop: overlaySession.precisionLoupeBackdrop,
                        onDragVertex: { controllerRef?.dragMeasurementVertex(at: $0, toViewPoint: $1) },
                        onEndVertexDrag: { controllerRef?.endMeasurementVertexDrag() },
                        onTapIssuePin: { pin in
                            overlaySession.selectedPinSummary = pin
                            controllerRef?.flyTo(pin: pin, animated: true)
                        },
                        captureLoupeSnapshot: { await controllerRef?.captureSnapshotImage() }
                    )
                }
            }
            .ignoresSafeArea(edges: .bottom)

            overlayContent
            if handoffTask != nil {
                VStack(spacing: 8) {
                    let percent = Int((min(max(overlaySession.exportProgress, 0), 1) * 100).rounded())
                    Text(String(format: AppLocalization.string("cad.export.progressFormat"), Int64(percent)))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                    ProgressView(value: overlaySession.exportProgress).frame(width: 180)
                    Button(AppLocalization.string("取消")) { handoffTask?.cancel() }
                }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.15))
            }
        }
        .coordinateSpace(name: "cad-canvas-space")
        .allowsLandscapeOnPhone(isPaneVisible)
        .background { keyboardShortcutTriggers }
        .onChange(of: pinPickRequestID) { _, newID in
            if newID != nil {
                controllerRef?.setInteractionMode(.pinIssue)
            }
        }
        .onChange(of: overlaySession.showsMinimap) { _, enabled in
            controllerRef?.setMinimapEnabled(enabled)
        }
        .onDisappear {
            handoffTask?.cancel()
            snapshotTask?.cancel()
            AppCADMarkupStore.flushPendingInBackground()
            if let old = overlaySession.exportedSnapshotURL {
                CADHandoff.remove(old)
                overlaySession.exportedSnapshotURL = nil
            }
        }
        .sheet(isPresented: $overlay.showCompatibility) { compatibilitySheet }
        .sheet(isPresented: $overlay.showFieldSheet, onDismiss: performFieldAction) { fieldSheet }
        .sheet(isPresented: $markup.showInkList) { inkManager }
        .fileImporter(isPresented: $markup.importInk, allowedContentTypes: [.json]) { result in
            do { try loadInk(result.get()) } catch { overlaySession.importWarningMessage = error.localizedDescription }
        }
        .sheet(isPresented: $overlay.surveyOpen) {
            CADSurveySheet(drawingID: canCount && canMeasure && projectStore?.canEditBusinessData == true ? projectDrawing?.id : nil, drawingTitle: drawingTitle, layout: activeLayoutName, origin: activeLayoutOrigin,
                measurement: uiState.measurement, canSave: projectDrawing != nil && projectStore?.canEditBusinessData == true,
                records: projectDrawing?.cadWorkspace?.records ?? [],
                reviewWorkspace: projectDrawing?.cadWorkspace,
                onUpdate: { records in changeWorkspace { $0.records = records } },
                onFocus: { controllerRef?.showSurvey($0) })
        }
        .sheet(isPresented: $overlay.showsLayersSheet) {
            AppCADLayerSheet(
                layers: uiState.layers,
                visibleLayerIndices: uiState.visibleLayerIndices,
                fadedLayerIndices: uiState.fadedLayerIndices,
                isDarkBackground: isDarkBackground,
                onToggleLayer: { controllerRef?.setLayerVisible($0, isVisible: $1) },
                onFadeOthersFocusing: { controllerRef?.fadeOtherLayers(focusing: $0) },
                onToggleLayerFade: { controllerRef?.setLayerFaded($0, isFaded: $1) },
                onClearFaded: { controllerRef?.clearFadedLayers() },
                onApplyPreset: { controllerRef?.applyLayerPreset(visible: $0, faded: $1) },
                onSetAll: { controllerRef?.setAllLayersVisible($0) }
            )
        }
        .sheet(isPresented: $overlay.showsBlockCountSheet) {
            AppCADBlockCountSheet(
                drawingName: drawingTitle,
                activeLayoutName: activeLayoutName,
                defaultProjectID: defaultProjectID,
                drawingID: projectDrawing?.id,
                polygon: uiState.measurement.mode == .area ? uiState.measurement.points : [],
                canImport: canCount,
                summaries: uiState.blockSummaries,
                highlightedBlockName: uiState.highlightedBlockName,
                onHighlightBlock: { controllerRef?.highlightBlock(named: $0) }
            )
        }
        .sheet(isPresented: $overlay.showsTakeoffSheet, onDismiss: { overlaySession.takeoffReport = nil }) {
            if let report = overlaySession.takeoffReport {
                AppCADTakeoffSheet(
                    drawingName: drawingTitle,
                    activeLayoutName: activeLayoutName,
                    defaultProjectID: defaultProjectID,
                    calibrationFactor: uiState.measurement.calibrationFactor,
                    isDarkBackground: isDarkBackground,
                    drawingID: projectDrawing?.id,
                    warning: scopeWarning ?? (report.excludedCount > 0
                        ? String(format: AppLocalization.string("cad.zone.uncertain"), Int64(report.excludedCount)) : nil),
                    report: report,
                    referenceLayout: controllerRef?.activeLayout,
                    referenceLayers: uiState.visibleLayerIndices,
                    onFadeFocusLayer: { controllerRef?.fadeOtherLayers(focusing: $0) },
                    onHighlightBlock: { controllerRef?.highlightBlock(named: $0) }
                )
            } else {
                ProgressView().task { await buildCurrentTakeoffReport() }
            }
        }
        .sheet(item: snapshotShareItemBinding) { item in
            NavigationStack {
                AppCADShareSnapshotSheetView(url: item.url, dxfSummary: overlaySession.dxfSummary)
            }
        }
        .sheet(item: $overlay.calcLaunchContext) { context in
            CADCalculatorSheetView(context: context)
        }
        .sheet(item: $overlay.selectedCompareVersion) { compareOption in
            CADVersionCompareSheet(
                currentURL: url,
                drawingIdentity: drawingIdentity,
                initialOption: compareOption,
                compareOptions: compareVersions,
                xrefAliases: xrefAliases
            )
        }
        .operationToast(notice: $overlay.measurementNotice)
        .alert(AppLocalization.string("矢量 PDF 出图"), isPresented: Binding(
            get: { plotWarning != nil }, set: { if !$0 { plotWarning = nil } }
        )) { Button(AppLocalization.string("知道了")) {} } message: { Text(plotWarning ?? "") }
        .alert(AppLocalization.string("cad_save_failed"), isPresented: $overlay.saveWarning) { Button(AppLocalization.string("知道了")) {} }
        .alert(
            AppLocalization.string("cad_import_markup_failed"),
            isPresented: Binding(
                get: { overlaySession.importWarningMessage != nil },
                set: { if !$0 { overlaySession.importWarningMessage = nil } }
            )
        ) {
            Button(AppLocalization.string("知道了")) {}
        } message: {
            Text(overlaySession.importWarningMessage ?? "")
        }
        .sheet(isPresented: $overlay.showsCalibrationAlert, onDismiss: {
            overlaySession.calibrationInput = ""
            if let queuedCalculator = overlaySession.queuedCalculator {
                overlaySession.calcLaunchContext = queuedCalculator
                overlaySession.queuedCalculator = nil
            }
        }) {
            calibrationInputForm
        }
        .onChange(of: uiState.currentLayoutIndex) { _, _ in
            overlaySession.calibration = nil
            overlaySession.queuedCalculator = nil
            overlaySession.showsCalibrationAlert = false
        }
        .alert(AppLocalization.string("cad_markup_text_title"), isPresented: markupTextAlertBinding) {
            TextField(AppLocalization.string("cad_markup_text_placeholder"), text: $markup.markupTextInput)
            Button(AppLocalization.string("取消"), role: .cancel) {
                markupSession.pendingMarkupTextPoint = nil
                markupSession.markupTextInput = ""
            }
            Button(AppLocalization.string("确定")) {
                commitPendingTextMarkup()
            }
        }
    }
}

extension AppCADDocumentView {
    @ViewBuilder
    private var overlayContent: some View {
        @Bindable var overlay = overlaySession
        switch uiState.phase {
        case .loading:
            loadingOverlay
        case .ready:
            readyOverlay
        case .previewOnly(let data, let formatInfo, let reason):
            AppCADFallbackCard(url: url, previewData: data, formatInfo: formatInfo, message: reason).padding()
        case .passwordRequired(let data, let formatInfo):
            AppCADEncryptedCard(
                url: url,
                previewData: data,
                formatInfo: formatInfo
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
        @Bindable var overlay = overlaySession
        return VStack(spacing: 8) {
            AppCADControlBar(
                uiState: uiState,
                isDarkBackground: $isDarkBackground,
                lineWeightEnabled: $lineWeightEnabled,
                showsSearchBar: $overlay.showsSearchBar,
                showsMinimap: $overlay.showsMinimap,
                isMeasureActive: uiState.interactionMode == .measure,
                isMarkupActive: uiState.interactionMode == .markup,
                onSelectLayout: { controllerRef?.selectLayout(at: $0) },
                onShowLayers: { overlaySession.showsLayersSheet = true },
                onToggleMeasure: {
                    let next: CADInteractionMode = uiState.interactionMode == .measure ? .browse : .measure
                    controllerRef?.setInteractionMode(next)
                },
                onToggleMarkup: {
                    let next: CADInteractionMode = uiState.interactionMode == .markup ? .browse : .markup
                    if next == .markup { markupSession.showMarkups = true }
                    controllerRef?.setInteractionMode(next)
                },
                onFitView: { controllerRef?.fitToView(animated: true) },
                markupCount: activeLayoutMarkupCount,
                showMarkups: markupSession.showMarkups,
                onToggleShowMarkups: { markupSession.showMarkups.toggle() }
            )

            .disabled(overlaySession.calibration != nil)

            if overlaySession.showsSearchBar {
                AppCADSearchBar(
                    query: $overlay.searchQuery,
                    matchCount: uiState.searchMatches.count,
                    selectedIndex: uiState.selectedMatchIndex,
                    onSubmit: { controllerRef?.search(text: overlaySession.searchQuery) },
                    onPrevious: { controllerRef?.selectPreviousMatch() },
                    onNext: { controllerRef?.selectNextMatch() },
                    onClose: {
                        overlaySession.showsSearchBar = false
                        overlaySession.searchQuery = ""
                        controllerRef?.search(text: "")
                    }
                )
            }

            if uiState.diagnostics.hasWarnings && !overlaySession.dismissedDiagnostics {
                AppCADDiagnosticsBanner(diagnostics: uiState.diagnostics) {
                    overlaySession.dismissedDiagnostics = true
                }
            }

            if uiState.interactionMode == .measure {
                if !canMeasure { calibrationBanner }
                if !dismissedMeasureGuide && overlaySession.calibration == nil && !overlaySession.showsSearchBar {
                    CADMeasurementTips { dismissedMeasureGuide = true }
                }
            }
            if uiState.interactionMode == .pinIssue {
                pinIssuePromptBanner
            }

            if let blockName = uiState.highlightedBlockName {
                highlightedBlockBanner(blockName)
            }

            CADRotationResetPill(viewportObserver: viewportObserver) {
                controllerRef?.resetRotation(animated: true)
            }

            Spacer(minLength: 0)
            if let pin = overlaySession.reviewPin {
                HStack {
                    Button(AppLocalization.string("cad_field_confirm")) {
                        overlaySession.reviewPin = nil
                        onPickIssueLocation?(.init(layoutName: pin.layoutName, worldX: pin.worldX, worldY: pin.worldY, layerName: pin.layerName))
                    }.disabled(pin.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) != .orderedSame)
                    Button(AppLocalization.string("取消")) { overlaySession.reviewPin = nil }
                }.buttonStyle(.bordered).padding(6).background(.regularMaterial, in: Capsule())
            }
            bottomOverlayArea
            if uiState.interactionMode == .browse, uiState.inspectedSegment == nil {
                fieldActions
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}
