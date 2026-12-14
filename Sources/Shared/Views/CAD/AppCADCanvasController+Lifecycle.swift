import UIKit

extension AppCADCanvasController {
    func loadDocumentIfReady() {
        guard isPresentationActive, isPreviewVisible, isViewLoaded,
              loadedURL != url,
              mtkView.bounds.width.isFinite,
              mtkView.bounds.height.isFinite,
              mtkView.bounds.width > 0,
              mtkView.bounds.height > 0
        else { return }
        loadDocument(password: nil)
    }

    func loadDocument(password: String?) {
        guard isPresentationActive, isPreviewVisible else { return }
        cancelDocumentLoad()
        loadedURL = url
        loadGeneration &+= 1
        let generation = loadGeneration
        let targetURL = url

        uiState = CADControllerUIState(phase: .loading)
        loadTask = Task { [weak self] in
            let outcome = await AppCADLoader.load(url: targetURL, password: password)
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.loadTask = nil
            self.applyLoadOutcome(outcome)
        }
        onStateChange?(uiState)
    }

    func cancelDocumentLoad() {
        guard let loadTask else { return }
        self.loadTask = nil
        loadedURL = nil
        loadGeneration &+= 1
        loadTask.cancel()
    }

    func applyLoadOutcome(_ outcome: CADDocumentLoadOutcome) {
        switch outcome {
        case .loaded(let snapshot):
            applyLoadedSnapshot(snapshot)
        case .cancelled:
            loadedURL = nil
        case .previewImageOnly(let data, let formatInfo, let reason):
            loadedSnapshot = nil
            uiState = CADControllerUIState(
                phase: .previewOnly(previewData: data, formatInfo: formatInfo, reason: reason)
            )
            onStateChange?(uiState)
        case .passwordRequired(let data, let formatInfo):
            loadedSnapshot = nil
            uiState = CADControllerUIState(
                phase: .passwordRequired(previewData: data, formatInfo: formatInfo, invalidAttempt: false)
            )
            onStateChange?(uiState)
        case .invalidPassword(let data, let formatInfo):
            loadedSnapshot = nil
            uiState = CADControllerUIState(
                phase: .passwordRequired(previewData: data, formatInfo: formatInfo, invalidAttempt: true)
            )
            onStateChange?(uiState)
        case .failed(let message):
            loadedSnapshot = nil
            uiState = CADControllerUIState(phase: .failed(message))
            onStateChange?(uiState)
        }
    }

    private func applyLoadedSnapshot(_ snapshot: CADDocumentSnapshot) {
        loadedSnapshot = snapshot
        let savedState = AppCADViewStateStore.load(for: url)
        let focusPin = pendingFocusPin
        pendingFocusPin = nil

        currentLayoutIndex = resolveInitialLayoutIndex(snapshot: snapshot, saved: savedState, focusPin: focusPin)
        visibleLayerIndices = resolveInitialVisibleLayers(snapshot: snapshot, saved: savedState)

        var measurement = CADMeasurementState()
        measurement.insunits = snapshot.diagnostics.insunits
        if let savedState,
           let savedUnit = CADMeasurementUnit(rawValue: savedState.measurementUnitRaw) {
            measurement.unit = savedUnit
            measurement.calibrationFactor = max(savedState.calibrationFactor, 1e-6)
        } else {
            measurement.unit = CADMeasurementUnit.defaultUnit(forInsunits: snapshot.diagnostics.insunits)
        }

        uiState = CADControllerUIState(
            phase: .ready,
            formatVersion: snapshot.formatVersion,
            diagnostics: snapshot.diagnostics,
            layoutNames: snapshot.layouts.map(\.name),
            currentLayoutIndex: currentLayoutIndex,
            layers: snapshot.layers,
            visibleLayerIndices: visibleLayerIndices,
            measurement: measurement
        )

        if let focusPin {
            applyActiveLayout(resetViewport: true)
            flyTo(pin: focusPin, animated: false)
        } else if let savedState, savedState.layoutIndex == currentLayoutIndex, !savedState.isFitted {
            applyActiveLayout(resetViewport: false)
            viewportState = savedState.toViewportState()
            mtkView.setNeedsDisplay()
        } else {
            applyActiveLayout(resetViewport: true)
        }
        onStateChange?(uiState)
        onViewportChange?(viewportState, effectiveViewSize)
    }

    private func resolveInitialLayoutIndex(
        snapshot: CADDocumentSnapshot,
        saved: CADPersistedViewState?,
        focusPin: CADIssuePin?
    ) -> Int {
        if let focusPin,
           let matchedIdx = snapshot.layouts.firstIndex(where: {
               $0.name.localizedCaseInsensitiveCompare(focusPin.layoutName) == .orderedSame
           }) {
            return matchedIdx
        }
        if let saved, snapshot.layouts.indices.contains(saved.layoutIndex) {
            return saved.layoutIndex
        }
        return 0
    }

    private func resolveInitialVisibleLayers(
        snapshot: CADDocumentSnapshot,
        saved: CADPersistedViewState?
    ) -> Set<UInt16> {
        if let saved {
            let hidden = Set(saved.hiddenLayerNames.map { $0.uppercased() })
            return Set(snapshot.layers.filter { !hidden.contains($0.name.uppercased()) }.map(\.id))
        }
        let defaults = Set(snapshot.layers.filter(\.defaultVisible).map(\.id))
        return defaults.isEmpty ? Set(snapshot.layers.map(\.id)) : defaults
    }

    func applyActiveLayout(resetViewport: Bool) {
        guard let snapshot = loadedSnapshot, let layout = activeLayout else { return }
        renderer?.setLayout(layout, layerCount: snapshot.layers.count, visibleLayers: visibleLayerIndices)
        if resetViewport {
            viewportState = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        }
        mtkView.setNeedsDisplay()
    }

    func persistViewState() {
        guard let snapshot = loadedSnapshot, case .ready = uiState.phase else { return }
        let hiddenNames = snapshot.layers
            .filter { !visibleLayerIndices.contains($0.id) }
            .map(\.name)
        let persisted = CADPersistedViewState(
            layoutIndex: currentLayoutIndex,
            centerX: viewportState.center.x,
            centerY: viewportState.center.y,
            pointsPerWorldUnit: viewportState.pointsPerWorldUnit,
            rotationRadians: viewportState.rotationRadians,
            isFitted: viewportState.isFitted,
            hiddenLayerNames: hiddenNames,
            measurementUnitRaw: uiState.measurement.unit.rawValue,
            calibrationFactor: uiState.measurement.calibrationFactor,
            updatedAt: Date().timeIntervalSinceReferenceDate
        )
        AppCADViewStateStore.save(persisted, for: url)
    }

    func configureMetalView() {
        view.addSubview(mtkView)
        mtkView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: view.topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        mtkView.accessibilityIdentifier = "cad-preview-canvas"
        mtkView.willResize = { [weak self] in self?.captureViewportForResize() }
        mtkView.didLayout = { [weak self] in
            self?.loadDocumentIfReady()
            self?.restoreViewportAfterResize()
        }

        renderer = AppCADRenderer(mtkView: mtkView)
        renderer?.isDarkBackground = isDarkBackground
        renderer?.lineWeightEnabled = lineWeightEnabled
        renderer?.onTextAtlasReady = { [weak self] in
            self?.mtkView.setNeedsDisplay()
        }
        mtkView.delegate = renderer
    }

    func updateBackgroundAppearance() {
        let bgColor = isDarkBackground
            ? UIColor(red: 0.067, green: 0.086, blue: 0.114, alpha: 1.0)
            : UIColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1.0)
        view.backgroundColor = bgColor
        mtkView.backgroundColor = bgColor
        renderer?.isDarkBackground = isDarkBackground
        mtkView.setNeedsDisplay()
    }
}
