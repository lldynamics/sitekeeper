import MetalKit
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
        loadDocument()
    }

    func loadDocument() {
        guard isPresentationActive, isPreviewVisible else { return }
        cancelDocumentLoad()
        loadedURL = url
        loadGeneration &+= 1
        let generation = loadGeneration
        let targetURL = url
        let aliases = xrefAliases
        let preloaded = preloadedSnapshot
        // Pipeline setup and parsing are independent. A closing canvas cancels its
        // load only, never the shared compiler used by another open drawing.
        let device = renderer == nil ? mtkView.device : nil
        let cached = device.flatMap {
            AppCADShaderLibrary.cachedPipelines(device: $0, pixelFormat: mtkView.colorPixelFormat)
        }
        let preparation = cached == nil ? device.map {
            AppCADShaderLibrary.preparePipelines(device: $0, pixelFormat: mtkView.colorPixelFormat)
        } : nil

        uiState = CADControllerUIState(phase: .loading)
        loadTask = Task { [weak self] in
            let outcome: CADDocumentLoadOutcome
            if let preloaded {
                outcome = .loaded(preloaded)
            } else {
                outcome = await AppCADLoader.load(url: targetURL, xrefAliases: aliases)
            }
            guard !Task.isCancelled else { return }
            var pipelines = cached
            if case .loaded = outcome, let preparation { pipelines = await preparation.value }
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.loadTask = nil
            if case .loaded = outcome, self.renderer == nil {
                self.installRenderer(pipelines)
            }
            self.applyLoadOutcome(outcome)
        }
        onStateChange?(uiState)
    }

    func cancelDocumentLoad() {
        renderer?.cancelPendingWork()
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
                phase: .passwordRequired(previewData: data, formatInfo: formatInfo)
            )
            onStateChange?(uiState)
        case .failed(let message):
            loadedSnapshot = nil
            uiState = CADControllerUIState(phase: .failed(message))
            onStateChange?(uiState)
        }
    }

    private func applyLoadedSnapshot(_ snapshot: CADDocumentSnapshot) {
        guard renderer != nil else {
            loadedSnapshot = nil
            uiState = CADControllerUIState(phase: .failed(AppLocalization.string("cad_preview_load_failed")))
            onStateChange?(uiState)
            return
        }
        loadedSnapshot = snapshot
        textIndex = nil
        summaryKey = nil
        cachedSpatialIndex = nil
        let savedState = preloadedSnapshot == nil ? AppCADViewStateStore.load(for: viewStateURL) : nil
        let focusPin = pendingFocusPin
        pendingFocusPin = nil

        currentLayoutIndex = resolveInitialLayoutIndex(snapshot: snapshot, saved: savedState, focusPin: focusPin)
        visibleLayerIndices = resolveInitialVisibleLayers(snapshot: snapshot, saved: savedState)
        fadedLayerIndices = []

        initializeUI(snapshot: snapshot, savedState: savedState)

        bookmarks = savedState?.bookmarks ?? []
        layoutScales = savedState?.scales ?? [:]
        if let savedState, savedState.scales == nil, savedState.calibrationFactor != 1,
           snapshot.layouts.indices.contains(savedState.layoutIndex) {
            layoutScales[snapshot.layouts[savedState.layoutIndex].name] = savedState.calibrationFactor
        }
        restoreScale()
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

    private func initializeUI(snapshot: CADDocumentSnapshot, savedState: CADPersistedViewState?) {
        var measurement = CADMeasurementState()
        measurement.insunits = snapshot.diagnostics.insunits
        if let savedState,
           let savedUnit = CADMeasurementUnit(rawValue: savedState.measurementUnitRaw) {
            measurement.unit = savedUnit

        } else {
            measurement.unit = CADMeasurementUnit.defaultUnit(forInsunits: snapshot.diagnostics.insunits)
        }

        let initialLayout = snapshot.layouts.indices.contains(currentLayoutIndex)
            ? snapshot.layouts[currentLayoutIndex]
            : nil
        uiState = CADControllerUIState(
            phase: .ready,
            formatVersion: snapshot.formatVersion,
            diagnostics: snapshot.diagnostics,
            layoutNames: snapshot.layouts.map(\.name),
            currentLayoutIndex: currentLayoutIndex,
            layers: snapshot.layers,
            visibleLayerIndices: visibleLayerIndices,
            fadedLayerIndices: fadedLayerIndices,
            measurement: measurement,
            blockSummaries: initialLayout.map {
                CADBlockSummaryGroup.summarize($0.blockInserts, visibleLayers: visibleLayerIndices)
            } ?? []
        )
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
        prepareIndex(layout)
        renderer?.setLayout(
            layout,
            layerCount: snapshot.layerBitCount,
            visibleLayers: visibleLayerIndices,
            fadedLayers: fadedLayerIndices
        )
        if resetViewport {
            viewportState = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        }
        refreshMinimapThumbnailIfNeeded()
        mtkView.setNeedsDisplay()
    }

    func restoreScale() {
        guard let layout = activeLayout else { return }
        let scale = (projectScales ?? layoutScales)[layout.name].flatMap { (1e-9...1e9).contains($0) ? $0 : nil }
        let units = uiState.measurement.insunits
        uiState.measurement.calibrationFactor = scale ?? 1
        uiState.measurement.scaleVerified = scale != nil || (layout.isModelSpace && ((1...10).contains(units) || [13, 14, 21].contains(units)))
        onStateChange?(uiState)
    }

    func persistViewState() {
        guard preloadedSnapshot == nil, let snapshot = loadedSnapshot, case .ready = uiState.phase else { return }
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
            updatedAt: Date().timeIntervalSinceReferenceDate,
            scales: layoutScales, bookmarks: bookmarks
        )
        AppCADViewStateStore.scheduleSave(persisted, for: viewStateURL)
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

        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.device = MTLCreateSystemDefaultDevice()
        mtkView.colorPixelFormat = .bgra8Unorm
    }

    private func installRenderer(_ pipelines: CADRenderPipelines?) {
        guard let pipelines, let prepared = AppCADRenderer(mtkView: mtkView, pipelines: pipelines) else {
            StorageIssueLog.recordEvent(
                "cad.metal.pipeline_failed", category: .fileStorage,
                details: ["pixelFormat": "\(mtkView.colorPixelFormat.rawValue)"]
            )
            return
        }
        renderer = prepared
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
