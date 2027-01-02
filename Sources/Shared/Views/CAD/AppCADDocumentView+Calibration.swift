import SwiftUI

extension AppCADDocumentView {
    private func calibrationContext(destination: CalculatorDestination?) -> CADGuidedCalibration {
        CADGuidedCalibration(layout: uiState.currentLayoutIndex, original: uiState.measurement,
                             inspected: uiState.inspectedSegment, destination: destination)
    }

    func requestCalculator(_ destination: CalculatorDestination) {
        let request = calibrationContext(destination: destination)
        guard canMeasure else {
            startTwoPointCalibration(request)
            return
        }
        guard let prefill = request.prefill(using: uiState.measurement, layoutIndex: uiState.currentLayoutIndex) else { return }
        AppHaptics.success()
        overlaySession.calcLaunchContext = CADCalculatorLaunchContext(destination: destination, prefill: prefill)
    }

    private func startTwoPointCalibration(_ request: CADGuidedCalibration) {
        guard let controllerRef else { return }
        overlaySession.calibration = request
        overlaySession.showsSearchBar = false
        overlaySession.calibrationInput = ""
        controllerRef.setMeasurementMode(.distance)
    }

    private func finishCalibration(useNewScale: Bool) {
        guard let controllerRef, let request = overlaySession.calibration else { return }
        overlaySession.calibration = nil
        let state = controllerRef.uiState
        guard let restored = request.restored(using: useNewScale ? state.measurement : nil,
                                              layoutIndex: state.currentLayoutIndex) else { return }
        controllerRef.uiState.measurement = restored
        if let hit = request.inspected {
            controllerRef.uiState.inspectedSegment = hit
            controllerRef.setInteractionMode(.browse)
        } else {
            controllerRef.publishUIState()
        }
        if useNewScale, let destination = request.destination,
           let prefill = request.prefill(using: restored, layoutIndex: state.currentLayoutIndex) {
            overlaySession.queuedCalculator = CADCalculatorLaunchContext(destination: destination, prefill: prefill)
        }
    }

    var calibrationBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let calibration = overlaySession.calibration {
                if let destination = calibration.destination {
                    Text(String(format: AppLocalization.string("cad.guide.return"), calculatorLoc(destination.title)))
                        .font(.caption.weight(.semibold))
                }
                Text(AppLocalization.string(uiState.measurement.points.count >= 2
                        ? "核对两端点，然后输入这段距离的实际长度。" : "在图上点选一段已知距离的两个端点。"))
            } else {
                HStack(spacing: 8) {
                    Text(AppLocalization.string("cad_scope_units")).frame(maxWidth: .infinity, alignment: .leading)
                    Button(AppLocalization.string("两点校准")) {
                        startTwoPointCalibration(calibrationContext(destination: nil))
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("cad-start-calibration")
                }
            }
        }
        .font(.caption).padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    var calibrationActions: some View {
        CADAdaptiveToolRow {
            Button(AppLocalization.string("取消")) { finishCalibration(useNewScale: false) }
            Button { controllerRef?.undoMeasurementPoint() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel(AppLocalization.string("撤销"))
            .disabled(uiState.measurement.points.isEmpty)
            Button(uiState.measurement.unit.shortLabel) { controllerRef?.toggleMeasurementUnit() }
            Button(AppLocalization.string("输入实际长度")) { overlaySession.showsCalibrationAlert = true }
                .buttonStyle(.borderedProminent)
                .disabled(uiState.measurement.calibrationSegmentLength == nil)
                .accessibilityIdentifier("cad-enter-calibration")
        }
        .buttonStyle(.bordered)
        .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    var calibrationInputForm: some View {
        @Bindable var overlay = overlaySession
        return NavigationStack {
            Form {
                Section {
                    TextField(AppLocalization.string("cad_measure_calibrate_placeholder"), text: $overlay.calibrationInput)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("cad-known-length")
                    if !overlaySession.calibrationInput.isEmpty && !canApplyCalibration {
                        Text(AppLocalization.string("cad_calibration_invalid")).foregroundStyle(Color.appRisk)
                    }
                } footer: {
                    Text(String(format: AppLocalization.string("cad_measure_calibrate_hint"), uiState.measurement.unit.shortLabel))
                }
            }
            .navigationTitle(AppLocalization.string("cad_measure_calibrate_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { overlaySession.showsCalibrationAlert = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("确定")) {
                        guard let controllerRef, controllerRef.calibrateMeasurement(knownLengthText: overlaySession.calibrationInput) else { return }
                        let factor = controllerRef.uiState.measurement.calibrationFactor
                        changeWorkspace { workspace in
                            var scales = workspace.scales ?? [:]
                            scales[activeLayoutName] = factor
                            workspace.scales = scales
                        }
                        finishCalibration(useNewScale: true)
                        overlaySession.showsCalibrationAlert = false
                        AppHaptics.success()
                    }
                    .disabled(!canApplyCalibration)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var canApplyCalibration: Bool {
        var sample = uiState.measurement
        return sample.applyKnownLength(overlaySession.calibrationInput)
    }
}
