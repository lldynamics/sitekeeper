import MetalKit
import UIKit

enum CADInteractionMode: Equatable, Sendable {
    case browse
    case measure
    case pinIssue
}

struct CADControllerUIState: Equatable, Sendable {
    enum LoadPhase: Equatable, Sendable {
        case loading
        case ready
        case previewOnly(previewData: Data, formatInfo: String, reason: String)
        case passwordRequired(previewData: Data?, formatInfo: String, invalidAttempt: Bool)
        case failed(String)
    }

    var phase: LoadPhase = .loading
    var formatVersion: String = ""
    var diagnostics: CADDocumentDiagnostics = .empty
    var layoutNames: [String] = []
    var currentLayoutIndex: Int = 0
    var layers: [CADLayerInfo] = []
    var visibleLayerIndices: Set<UInt16> = []
    var searchMatches: [CADSearchMatch] = []
    var selectedMatchIndex: Int = 0
    var interactionMode: CADInteractionMode = .browse
    var measurement = CADMeasurementState()
    var inspectedSegment: CADSegmentHit?
}

final class AppCADMetalView: MTKView {
    var willResize: (() -> Void)?
    var didLayout: (() -> Void)?

    override var frame: CGRect {
        willSet { if frame.size != newValue.size { willResize?() } }
    }

    override var bounds: CGRect {
        willSet { if bounds.size != newValue.size { willResize?() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }
}

@MainActor
private final class CADDisplayLinkProxy {
    weak var target: AppCADCanvasController?
    init(target: AppCADCanvasController) { self.target = target }
    @objc func step(_ link: CADisplayLink) {
        target?.stepDisplayLink(link)
    }
}

@MainActor
final class AppCADCanvasController: UIViewController {
    let mtkView = AppCADMetalView()
    var renderer: AppCADRenderer?
    var onStateChange: ((CADControllerUIState) -> Void)?
    var onViewportChange: ((CADViewportState, CGSize) -> Void)?
    var onPickIssueLocation: ((CADPickedLocation) -> Void)?

    var url: URL
    var isDarkBackground: Bool
    var lineWeightEnabled: Bool
    var loadedURL: URL?
    nonisolated(unsafe) var loadTask: Task<Void, Never>?
    var loadGeneration: UInt64 = 0
    var isPreviewVisible = true
    var isPresentationActive = true

    var loadedSnapshot: CADDocumentSnapshot?
    var currentLayoutIndex: Int = 0
    var visibleLayerIndices: Set<UInt16> = []
    var searchMatches: [CADSearchMatch] = []
    var selectedMatchIndex: Int = 0
    var uiState = CADControllerUIState()
    var pendingFocusPin: CADIssuePin?

    var fallbackViewportState: CADViewportState = .identity
    var pendingViewport: CADViewportState?
    var isRestoringViewport = false

    nonisolated(unsafe) var displayLink: CADisplayLink?
    private var displayLinkProxy: CADDisplayLinkProxy?
    var lastFrameTimestamp: CFTimeInterval = 0
    var panVelocityPoints: CGPoint = .zero
    var cameraAnimation: CADCameraAnimation?
    var oneHandAnchorView: CGPoint = .zero
    var oneHandLastY: CGFloat = 0

    var viewportState: CADViewportState {
        get { renderer?.viewportState ?? fallbackViewportState }
        set {
            fallbackViewportState = newValue
            renderer?.viewportState = newValue
            onViewportChange?(newValue, effectiveViewSize)
        }
    }

    var activeLayout: CADLayoutSnapshot? {
        guard let snapshot = loadedSnapshot, snapshot.layouts.indices.contains(currentLayoutIndex) else {
            return nil
        }
        return snapshot.layouts[currentLayoutIndex]
    }

    init(
        url: URL,
        isDarkBackground: Bool = true,
        lineWeightEnabled: Bool = true,
        initialFocusPin: CADIssuePin? = nil
    ) {
        self.url = url
        self.isDarkBackground = isDarkBackground
        self.lineWeightEnabled = lineWeightEnabled
        self.pendingFocusPin = initialFocusPin
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        loadTask?.cancel()
        displayLink?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureMetalView()
        configureGestures()
        updateBackgroundAppearance()
        loadDocumentIfReady()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        loadDocumentIfReady()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isPresentationActive = true
        loadDocumentIfReady()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        persistViewState()
        endPreviewPresentation()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            endPreviewPresentation()
        }
    }

    func endPreviewPresentation() {
        isPresentationActive = false
        cancelDocumentLoad()
        invalidateDisplayLink()
    }

    func invalidateDisplayLink() {
        stopAnimations()
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    func makeOrGetDisplayLink() -> CADisplayLink {
        if let displayLink { return displayLink }
        let proxy = CADDisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(CADDisplayLinkProxy.step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.displayLinkProxy = proxy
        self.displayLink = link
        return link
    }

    func update(url: URL, isDarkBackground: Bool, lineWeightEnabled: Bool = true) {
        let appearanceChanged = self.isDarkBackground != isDarkBackground
        let lineWeightChanged = self.lineWeightEnabled != lineWeightEnabled
        self.isDarkBackground = isDarkBackground
        self.lineWeightEnabled = lineWeightEnabled
        if appearanceChanged {
            updateBackgroundAppearance()
        }
        if lineWeightChanged {
            renderer?.lineWeightEnabled = lineWeightEnabled
            mtkView.setNeedsDisplay()
        }
        guard self.url != url else { return }
        cancelDocumentLoad()
        persistViewState()
        stopAnimations()
        pendingViewport = nil
        loadedSnapshot = nil
        loadedURL = nil
        currentLayoutIndex = 0
        searchMatches = []
        selectedMatchIndex = 0
        uiState.inspectedSegment = nil
        uiState.measurement.points = []
        uiState.interactionMode = .browse
        self.url = url
        renderer?.setLayout(nil, layerCount: 0, visibleLayers: [])
        renderer?.highlightedRect = nil
        loadDocumentIfReady()
    }

    func setPreviewVisible(_ visible: Bool) {
        isPreviewVisible = visible
        if !visible { cancelDocumentLoad() }
        guard isViewLoaded else { return }
        view.isHidden = !visible
        view.isUserInteractionEnabled = visible
        if !visible {
            stopAnimations()
            persistViewState()
        } else {
            view.setNeedsLayout()
            mtkView.setNeedsLayout()
            mtkView.setNeedsDisplay()
        }
    }

    func unlockDocument(password: String) {
        loadDocument(password: password)
    }

    func selectLayout(at index: Int) {
        guard let snapshot = loadedSnapshot,
              snapshot.layouts.indices.contains(index),
              index != currentLayoutIndex
        else { return }
        stopAnimations()
        currentLayoutIndex = index
        searchMatches = []
        selectedMatchIndex = 0
        uiState.inspectedSegment = nil
        uiState.measurement.points = []
        renderer?.highlightedRect = nil
        applyActiveLayout(resetViewport: true)
        publishUIState()
        persistViewState()
    }

    func setLayerVisible(_ index: UInt16, isVisible: Bool) {
        if isVisible {
            visibleLayerIndices.insert(index)
        } else {
            visibleLayerIndices.remove(index)
        }
        syncLayerMaskAndNotify()
    }

    func isolateLayer(_ index: UInt16) {
        visibleLayerIndices = [index]
        syncLayerMaskAndNotify()
    }

    func hideLayer(_ index: UInt16) {
        visibleLayerIndices.remove(index)
        if uiState.inspectedSegment?.layerIndex == index {
            uiState.inspectedSegment = nil
            renderer?.highlightedRect = nil
        }
        syncLayerMaskAndNotify()
    }

    func setAllLayersVisible(_ visible: Bool) {
        guard let snapshot = loadedSnapshot else { return }
        visibleLayerIndices = visible ? Set(snapshot.layers.map(\.id)) : []
        if !visible {
            uiState.inspectedSegment = nil
            renderer?.highlightedRect = nil
        }
        syncLayerMaskAndNotify()
    }

    private func syncLayerMaskAndNotify() {
        renderer?.updateVisibleLayers(visibleLayerIndices, totalLayers: loadedSnapshot?.layers.count ?? 0)
        mtkView.setNeedsDisplay()
        publishUIState()
        persistViewState()
    }

    func search(text query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let layout = activeLayout else {
            searchMatches = []
            selectedMatchIndex = 0
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
            publishUIState()
            return
        }
        searchMatches = layout.texts.enumerated().compactMap { idx, item -> CADSearchMatch? in
            guard visibleLayerIndices.contains(item.layerIndex),
                  item.text.localizedCaseInsensitiveContains(trimmed)
            else { return nil }
            let rect = item.approximateWorldBounds()
            return CADSearchMatch(
                id: idx,
                textIndex: item.id,
                text: item.text,
                worldCenter: SIMD2<Double>(Double(rect.midX), Double(rect.midY)),
                focusRect: rect
            )
        }
        selectedMatchIndex = 0
        focusCurrentSearchMatch(animated: true)
        publishUIState()
    }

    func selectNextMatch() {
        guard !searchMatches.isEmpty else { return }
        selectedMatchIndex = (selectedMatchIndex + 1) % searchMatches.count
        focusCurrentSearchMatch(animated: true)
        publishUIState()
    }

    func selectPreviousMatch() {
        guard !searchMatches.isEmpty else { return }
        selectedMatchIndex = (selectedMatchIndex + searchMatches.count - 1) % searchMatches.count
        focusCurrentSearchMatch(animated: true)
        publishUIState()
    }

    func fitToView(animated: Bool = true) {
        guard let layout = activeLayout else { return }
        let target = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        moveViewport(to: target, animated: animated)
    }

    func resetRotation(animated: Bool = true) {
        var target = viewportState
        target.rotationRadians = 0
        moveViewport(to: target, animated: animated)
    }

    func recenterViewport(to worldPoint: SIMD2<Double>) {
        stopAnimations()
        var next = viewportState
        next.center = worldPoint
        next.isFitted = false
        viewportState = next
        mtkView.setNeedsDisplay()
    }

    func captureSnapshotImage() -> UIImage? {
        renderer?.renderSnapshot(viewSize: effectiveViewSize, scale: max(mtkView.contentScaleFactor, 2.0))
    }

    func publishUIState() {
        uiState.currentLayoutIndex = currentLayoutIndex
        uiState.visibleLayerIndices = visibleLayerIndices
        uiState.searchMatches = searchMatches
        uiState.selectedMatchIndex = selectedMatchIndex
        onStateChange?(uiState)
        onViewportChange?(viewportState, effectiveViewSize)
    }

    var effectiveViewSize: CGSize {
        let size = mtkView.bounds.size
        if size.width > 1, size.height > 1 { return size }
        let viewBounds = view.bounds.size
        if viewBounds.width > 1, viewBounds.height > 1 { return viewBounds }
        return CGSize(width: 600, height: 800)
    }
}
