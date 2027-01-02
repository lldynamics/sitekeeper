import MetalKit
import os
import UIKit

@MainActor
private final class CADDisplayLinkProxy {
    weak var target: AppCADCanvasController?
    init(target: AppCADCanvasController) { self.target = target }
    @objc func step(_ link: CADisplayLink) {
        guard let target else {
            link.invalidate()
            return
        }
        target.stepDisplayLink(link)
    }
}

private final class CADTaskBox: Sendable {
    private let state = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    var current: Task<Void, Never>? {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    deinit {
        state.withLock { $0 }?.cancel()
    }
}

@MainActor
final class AppCADCanvasController: UIViewController {
    let mtkView = AppCADMetalView()
    var renderer: AppCADRenderer?
    var onStateChange: ((CADControllerUIState) -> Void)?
    var onViewportChange: ((CADViewportState, CGSize) -> Void)?
    var onPickIssueLocation: ((CADPickedLocation) -> Void)?
    var onMinimapReady: ((UIImage?) -> Void)?
    var onLoupeChange: ((CADLoupePreviewState?, UIImage?) -> Void)?
    var onMarkupDrag: ((CADMarkupDragPhase, SIMD2<Double>) -> Void)?
    var onMarkupTap: ((SIMD2<Double>) -> Void)?
    var onPencilDoubleTap: (() -> Void)?
    var compareSyncHandler: ((CADViewportState, AppCADCanvasController, Bool) -> Void)?
    var minimapEnabled = false
    private var minimapRevision: UInt64 = 0
    private var minimapDebounceTask: Task<Void, Never>?
    private var isApplyingSyncedViewport = false
    var preloadedSnapshot: CADDocumentSnapshot?

    var url: URL
    var xrefAliases: [String: URL]
    var isDarkBackground: Bool
    var lineWeightEnabled: Bool
    var loadedURL: URL?
    private let loadTaskBox = CADTaskBox()
    var loadTask: Task<Void, Never>? {
        get { loadTaskBox.current }
        set { loadTaskBox.current = newValue }
    }
    var loadGeneration: UInt64 = 0
    var isPreviewVisible = true
    var isPresentationActive = true

    var layoutScales: [String: Double] = [:]
    var bookmarks: [CADBookmark] = []
    var projectScales: [String: Double]?
    var drawingIdentity: CADPreviewIdentity?
    var viewStateURL: URL { drawingIdentity?.cacheURL(for: url) ?? url }
    var loadedSnapshot: CADDocumentSnapshot?
    var pencilOnly = false
    var snapOptions: [CADSnapTarget] = []
    var indexTask: Task<Void, Never>?
    var roomTask: Task<Void, Never>?
    var loupeTask: Task<Void, Never>?
    var loupePoint: CGPoint?
    var summaryKey: (layout: Int, layers: Set<UInt16>)?
    var textIndex: [(Int, CADTextItem, String)]?
    var cachedSpatialIndex: (layoutId: Int, index: CADSpatialIndex)?
    var lastHapticSnap: CADSnapTarget?
    var activeLoupeBackdrop: UIImage?
    var activeLoupeRegion: (viewport: CADViewportState, size: CGSize)?
    var currentLayoutIndex: Int = 0
    var visibleLayerIndices: Set<UInt16> = []
    var fadedLayerIndices: Set<UInt16> = []
    var searchMatches: [CADSearchMatch] = []
    var selectedMatchIndex: Int = 0
    var uiState = CADControllerUIState()
    var pendingFocusPin: CADIssuePin?

    var fallbackViewportState: CADViewportState = .identity
    var pendingViewport: CADViewportState?
    var isRestoringViewport = false

    var displayLink: CADisplayLink?
    private var displayLinkProxy: CADDisplayLinkProxy?
    var lastFrameTimestamp: CFTimeInterval = 0
    var panVelocityPoints: CGPoint = .zero
    var cameraAnimation: CADCameraAnimation?
    var activeNavGestures: Set<ObjectIdentifier> = []
    weak var navPanRecognizer: UIPanGestureRecognizer?
    weak var markupPanRecognizer: UIPanGestureRecognizer?
    var needsDisplayLinkRender = false
    var oneHandAnchorView: CGPoint = .zero
    var oneHandLastY: CGFloat = 0

    var viewportState: CADViewportState {
        get { renderer?.viewportState ?? fallbackViewportState }
        set {
            fallbackViewportState = newValue
            renderer?.viewportState = newValue
            notifyViewportChanged()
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
        xrefAliases: [String: URL] = [:],
        isDarkBackground: Bool = true,
        lineWeightEnabled: Bool = true,
        initialFocusPin: CADIssuePin? = nil,
        preloadedSnapshot: CADDocumentSnapshot? = nil
    ) {
        self.url = url
        self.xrefAliases = xrefAliases
        self.isDarkBackground = isDarkBackground
        self.lineWeightEnabled = lineWeightEnabled
        self.pendingFocusPin = initialFocusPin
        self.preloadedSnapshot = preloadedSnapshot
        super.init(nibName: nil, bundle: nil)
        AppCADShaderLibrary.prewarmAsync()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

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
        if loadedURL == url {
            renderer?.resumeTextIfNeeded()
            if let layout = activeLayout, cachedSpatialIndex == nil, indexTask == nil {
                prepareIndex(layout)
            }
        }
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
        roomTask?.cancel()
        loupeTask?.cancel()
        minimapDebounceTask?.cancel()
        minimapDebounceTask = nil
        indexTask?.cancel()
        indexTask = nil
        invalidateDisplayLink()
        AppCADViewStateStore.flushPendingInBackground()
    }

    func detachDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    func invalidateDisplayLink() {
        stopAnimations()
        detachDisplayLink()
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

    func update(
        url: URL,
        xrefAliases: [String: URL]? = nil,
        isDarkBackground: Bool,
        lineWeightEnabled: Bool = true
    ) {
        let appearanceChanged = self.isDarkBackground != isDarkBackground
        let lineWeightChanged = self.lineWeightEnabled != lineWeightEnabled
        let aliasesChanged = xrefAliases.map { self.xrefAliases != $0 } ?? false
        self.isDarkBackground = isDarkBackground
        self.lineWeightEnabled = lineWeightEnabled
        if let xrefAliases {
            self.xrefAliases = xrefAliases
        }
        if appearanceChanged {
            updateBackgroundAppearance()
            refreshMinimapThumbnailIfNeeded()
        }
        if lineWeightChanged {
            renderer?.lineWeightEnabled = lineWeightEnabled
            mtkView.setNeedsDisplay()
        }
        guard self.url != url || aliasesChanged else { return }
        cancelDocumentLoad()
        persistViewState()
        stopAnimations()
        pendingViewport = nil
        loadedSnapshot = nil
        textIndex = nil
        roomTask?.cancel()
        loupeTask?.cancel()
        indexTask?.cancel()
        indexTask = nil
        summaryKey = nil
        cachedSpatialIndex = nil
        loadedURL = nil
        currentLayoutIndex = 0
        fadedLayerIndices = []
        searchMatches = []
        selectedMatchIndex = 0
        uiState.inspectedSegment = nil
        uiState.highlightedBlockName = nil
        uiState.measurement.points = []
        uiState.interactionMode = .browse
        self.url = url
        renderer?.setLayout(nil, layerCount: 0, visibleLayers: [])
        renderer?.highlightedRects = []
        onMinimapReady?(nil)
        loadDocumentIfReady()
    }

    func setPreviewVisible(_ visible: Bool) {
        let visibilityChanged = isPreviewVisible != visible
        isPreviewVisible = visible
        if !visible { cancelDocumentLoad() }
        guard isViewLoaded else { return }
        view.isHidden = !visible
        view.isUserInteractionEnabled = visible
        guard visibilityChanged else { return }
        if !visible {
            stopAnimations()
            persistViewState()
        } else {
            view.setNeedsLayout()
            mtkView.setNeedsLayout()
            mtkView.setNeedsDisplay()
        }
    }
}

extension AppCADCanvasController {
    func selectLayout(at index: Int) {
        guard let snapshot = loadedSnapshot,
              snapshot.layouts.indices.contains(index),
              index != currentLayoutIndex
        else { return }
        stopAnimations()
        snapOptions = []
        currentLayoutIndex = index
        uiState.measurement.pickRoom = false
        uiState.measurement.noRoom = false
        restoreScale()
        cachedSpatialIndex = nil
        searchMatches = []
        selectedMatchIndex = 0
        uiState.inspectedSegment = nil
        uiState.highlightedBlockName = nil
        uiState.measurement.points = []
        renderer?.highlightedRects = []
        applyActiveLayout(resetViewport: true)
        publishUIState()
        persistViewState()
    }

    func setMinimapEnabled(_ enabled: Bool) {
        guard minimapEnabled != enabled else { return }
        minimapEnabled = enabled
        minimapDebounceTask?.cancel()
        minimapDebounceTask = nil
        if enabled {
            refreshMinimapThumbnailIfNeeded()
        } else {
            minimapRevision &+= 1
            onMinimapReady?(nil)
        }
    }

    func scheduleMinimapRefreshDebounced() {
        guard minimapEnabled else { return }
        minimapDebounceTask?.cancel()
        minimapDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            self.minimapDebounceTask = nil
            self.refreshMinimapThumbnailIfNeeded()
        }
    }

    func refreshMinimapThumbnailIfNeeded() {
        guard minimapEnabled, let renderer, activeLayout != nil else { return }
        minimapRevision &+= 1
        let revision = minimapRevision
        renderer.renderMinimapThumbnailAsync { [weak self] image in
            guard let self, self.minimapEnabled, self.minimapRevision == revision else { return }
            self.onMinimapReady?(image)
        }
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

    func publishUIState() {
        uiState.currentLayoutIndex = currentLayoutIndex
        uiState.visibleLayerIndices = visibleLayerIndices
        uiState.fadedLayerIndices = fadedLayerIndices
        uiState.searchMatches = searchMatches
        uiState.selectedMatchIndex = selectedMatchIndex
        let included = visibleLayerIndices.subtracting(fadedLayerIndices)
        if summaryKey?.layout != currentLayoutIndex || summaryKey?.layers != included {
            uiState.blockSummaries = CADBlockSummaryGroup.summarize(activeLayout?.blockInserts ?? [], visibleLayers: included)
            summaryKey = (currentLayoutIndex, included)
        }
        onStateChange?(uiState)
        onViewportChange?(viewportState, effectiveViewSize)
    }

    func setViewportSilent(_ next: CADViewportState) {
        fallbackViewportState = next
        renderer?.viewportState = next
    }

    func notifyViewportChanged() {
        let current = viewportState
        onViewportChange?(current, effectiveViewSize)
        if !isApplyingSyncedViewport {
            compareSyncHandler?(current, self, renderer?.isInteracting ?? false)
        }
    }

    func applySyncedViewport(_ next: CADViewportState, isInteractive: Bool) {
        guard !isApplyingSyncedViewport else { return }
        isApplyingSyncedViewport = true
        defer { isApplyingSyncedViewport = false }
        cancelMotionAnimations()
        renderer?.isInteracting = isInteractive
        setViewportSilent(next)
        onViewportChange?(next, effectiveViewSize)
        if isViewLoaded && view.window != nil && mtkView.bounds.width > 1 && mtkView.bounds.height > 1 {
            mtkView.draw()
        } else {
            mtkView.setNeedsDisplay()
        }
    }

    var effectiveViewSize: CGSize {
        let size = mtkView.bounds.size
        if size.width > 1, size.height > 1 { return size }
        let viewBounds = view.bounds.size
        if viewBounds.width > 1, viewBounds.height > 1 { return viewBounds }
        return CGSize(width: 600, height: 800)
    }
}
