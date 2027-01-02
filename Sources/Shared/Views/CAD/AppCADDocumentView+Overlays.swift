import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension AppCADDocumentView {
    @ViewBuilder
    var keyboardShortcutTriggers: some View {
        Group {
            Button("") { controllerRef?.fitToView(animated: true) }
                .keyboardShortcut("0", modifiers: .command)
            Button("") { overlaySession.showsSearchBar.toggle() }
                .keyboardShortcut("f", modifiers: .command)
            Button("") {
                guard let c = controllerRef, let layout = c.activeLayout else { return }
                var next = c.viewportState
                let bounds = c.zoomScaleBounds(for: layout)
                next.zoomBy(
                    factor: 1.35,
                    anchorViewPoint: CGPoint(x: c.effectiveViewSize.width * 0.5, y: c.effectiveViewSize.height * 0.5),
                    viewSize: c.effectiveViewSize,
                    minScale: bounds.min,
                    maxScale: bounds.max
                )
                c.moveViewport(to: next, animated: true)
            }
            .keyboardShortcut("=", modifiers: .command)
            Button("") {
                guard let c = controllerRef, let layout = c.activeLayout else { return }
                var next = c.viewportState
                let bounds = c.zoomScaleBounds(for: layout)
                next.zoomBy(
                    factor: 1.0 / 1.35,
                    anchorViewPoint: CGPoint(x: c.effectiveViewSize.width * 0.5, y: c.effectiveViewSize.height * 0.5),
                    viewSize: c.effectiveViewSize,
                    minScale: bounds.min,
                    maxScale: bounds.max
                )
                c.moveViewport(to: next, animated: true)
            }
            .keyboardShortcut("-", modifiers: .command)
            Button("") {
                if uiState.interactionMode == .markup {
                    undoLastMarkup()
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            Button("") {
                if uiState.interactionMode == .markup, let redone = markupSession.history.redo() {
                    markupSession.markups = redone
                    storeInk()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            Button("") {
                if uiState.interactionMode != .browse {
                    controllerRef?.setInteractionMode(.browse)
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CADCompareVersionOption: Identifiable, Equatable {
    let id: UUID
    let label: String
    let url: URL
    var isSameDrawingFamily: Bool = true
}

extension AppCADDocumentView {
    @ViewBuilder
    var bottomOverlayArea: some View {
        @Bindable var markup = markupSession
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if let pin = overlaySession.selectedPinSummary {
                    pinSummaryCard(pin)
                }
                if overlaySession.calibration != nil {
                    calibrationActions
                } else if uiState.interactionMode == .measure {
                    surveyControls
                    AppCADMeasurementPanel(
                        measurement: uiState.measurement,
                        hasReferenceMeasurementCallback: onReferenceMeasurement != nil,
                        onOpenCalculator: requestCalculator,
                        onSelectMode: { controllerRef?.setMeasurementMode($0) },
                        onToggleOrtho: { controllerRef?.toggleMeasurementOrtho() },
                        onToggleSnapFlag: { controllerRef?.toggleSnapFlag($0) },
                        onToggleUnit: { controllerRef?.toggleMeasurementUnit() },
                        onCalibrate: { overlaySession.showsCalibrationAlert = true },
                        onUndo: { controllerRef?.undoMeasurementPoint() },
                        onClear: { controllerRef?.clearMeasurement() },
                        onCopyOrReference: { result in
                            if let onReferenceMeasurement {
                                onReferenceMeasurement(result)
                            } else {
                                UIPasteboard.general.string = result
                                overlaySession.measurementNotice = .info(AppLocalization.string("已复制到剪贴板"))
                            }
                        },
                        onClose: { controllerRef?.setInteractionMode(.browse) }
                    )
                } else if uiState.interactionMode == .markup {
                    inkControls
                    AppCADMarkupToolbar(
                        selectedTool: $markup.markupTool,
                        selectedColor: $markup.markupColor,
                        markupCount: activeLayoutMarkupCount,
                        onUndo: undoLastMarkup,
                        onClear: clearActiveLayoutMarkups,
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
                        scaleVerified: canMeasure,
                        isDarkBackground: isDarkBackground,
                        isIsolated: uiState.visibleLayerIndices.count <= 1,
                        hasFadedLayers: !uiState.fadedLayerIndices.isEmpty,
                        onOpenCalculator: requestCalculator,
                        onHighlightSameBlock: { blockName in
                            controllerRef?.highlightBlock(named: blockName, focusAll: true)
                        },
                        onHideLayer: { controllerRef?.hideLayer(hit.layerIndex) },
                        onIsolateLayer: { controllerRef?.isolateLayer(hit.layerIndex) },
                        onFadeOtherLayers: { controllerRef?.fadeOtherLayers(focusing: hit.layerIndex) },
                        onRestoreAllLayers: { controllerRef?.setAllLayersVisible(true) },
                        onDismiss: { controllerRef?.dismissInspectedSegment() }
                    )
                }
            }
            if overlaySession.showsMinimap, let activeLayout = controllerRef?.activeLayout {
                AppCADMinimapView(
                    layout: activeLayout,
                    viewportObserver: viewportObserver,
                    thumbnail: overlaySession.minimapImage,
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

    func highlightedBlockBanner(_ blockName: String) -> some View {
        let count = uiState.blockSummaries.first(where: { $0.id == blockName.uppercased() })?.count ?? 0
        return HStack(spacing: 8) {
            Image(systemName: "square.grid.2x2.fill").foregroundStyle(Color.appPrimaryAction)
            Text(String(format: AppLocalization.string("cad_block_highlight_banner"), blockName, Int64(count)))
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(AppLocalization.string("cad_block_count_title")) {
                overlaySession.showsBlockCountSheet = true
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            CADOverlayDismissButton(
                identifier: "cad-block-highlight-clear", context: blockName,
                title: AppLocalization.string("cad_block_clear_highlight")
            ) {
                controllerRef?.highlightBlock(named: nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }

    private func pinSummaryCard(_ pin: CADIssuePin) -> some View {
        let livePin = issuePins.first(where: { $0.id == pin.id }) ?? pin
        let title = livePin.title.isEmpty ? AppLocalization.string("未命名待办") : livePin.title
        return HStack(spacing: 8) {
            Image(systemName: livePin.isDone ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(livePin.isDone ? Color.appSuccess : Color.appRisk)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                let meta = [
                    livePin.stateTitle,
                    livePin.owner.isEmpty ? nil : livePin.owner,
                    livePin.dueDateText.isEmpty ? nil : livePin.dueDateText,
                    livePin.layerName.isEmpty ? nil : livePin.layerName
                ].compactMap { $0 }.joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let onOpenIssueTodo {
                Button(AppLocalization.string("cad_pin_view_todo")) {
                    onOpenIssueTodo(livePin.id)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            CADOverlayDismissButton(identifier: "cad-pin-summary-close", context: title) {
                overlaySession.selectedPinSummary = nil
            }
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

extension AppCADDocumentView {
    var activeLayoutName: String {
        guard uiState.layoutNames.indices.contains(uiState.currentLayoutIndex) else { return "Model" }
        return uiState.layoutNames[uiState.currentLayoutIndex]
    }

    var activeLayoutOrigin: SIMD2<Double> {
        guard let layout = controllerRef?.activeLayout else { return .zero }
        return SIMD2<Double>(layout.originX, layout.originY)
    }

    var snapshotShareItemBinding: Binding<AppCADSnapshotShareItem?> {
        Binding(
            get: { overlaySession.exportedSnapshotURL.map(AppCADSnapshotShareItem.init(url:)) },
            set: { item in
                if item == nil, let old = overlaySession.exportedSnapshotURL {
                    CADHandoff.remove(old)
                    overlaySession.exportedSnapshotURL = nil
                }
            }
        )
    }
}
