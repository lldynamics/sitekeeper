import MetalKit
import UIKit

@MainActor
extension AppCADCanvasController {
    func setLayerVisible(_ index: UInt16, isVisible: Bool) {
        if isVisible {
            visibleLayerIndices.insert(index)
        } else {
            visibleLayerIndices.remove(index)
            fadedLayerIndices.remove(index)
        }
        syncLayerMaskAndNotify()
    }

    func setLayerFaded(_ index: UInt16, isFaded: Bool) {
        if isFaded {
            visibleLayerIndices.insert(index)
            fadedLayerIndices.insert(index)
        } else {
            fadedLayerIndices.remove(index)
        }
        syncLayerMaskAndNotify()
    }

    func isolateLayer(_ index: UInt16) {
        visibleLayerIndices = [index]
        fadedLayerIndices = []
        syncLayerMaskAndNotify()
    }

    func fadeOtherLayers(focusing index: UInt16) {
        guard let snapshot = loadedSnapshot else { return }
        let allIDs = Set(snapshot.layers.map(\.id))
        visibleLayerIndices = allIDs
        fadedLayerIndices = allIDs.subtracting([index])
        syncLayerMaskAndNotify()
    }

    func fadeOtherLayers(keeping focused: Set<UInt16>) {
        guard let snapshot = loadedSnapshot else { return }
        let allIDs = Set(snapshot.layers.map(\.id))
        visibleLayerIndices = allIDs
        fadedLayerIndices = allIDs.subtracting(focused)
        syncLayerMaskAndNotify()
    }

    func clearFadedLayers() {
        fadedLayerIndices = []
        syncLayerMaskAndNotify()
    }

    func applyLayerPreset(visible: Set<UInt16>, faded: Set<UInt16> = []) {
        visibleLayerIndices = visible
        fadedLayerIndices = faded.intersection(visible)
        syncLayerMaskAndNotify()
    }

    func hideLayer(_ index: UInt16) {
        visibleLayerIndices.remove(index)
        fadedLayerIndices.remove(index)
        if uiState.inspectedSegment?.layerIndex == index {
            uiState.inspectedSegment = nil
            renderer?.highlightedRects = []
        }
        syncLayerMaskAndNotify()
    }

    func setAllLayersVisible(_ visible: Bool) {
        guard let snapshot = loadedSnapshot else { return }
        visibleLayerIndices = visible ? Set(snapshot.layers.map(\.id)) : []
        fadedLayerIndices = []
        if !visible {
            uiState.inspectedSegment = nil
            uiState.highlightedBlockName = nil
            renderer?.highlightedRects = []
        }
        syncLayerMaskAndNotify()
    }

    func syncLayerMaskAndNotify() {
        snapOptions = []
        renderer?.updateVisibleLayers(
            visibleLayerIndices,
            fadedLayers: fadedLayerIndices,
            totalLayers: loadedSnapshot?.layerBitCount ?? 0
        )
        mtkView.setNeedsDisplay()
        scheduleMinimapRefreshDebounced()
        publishUIState()
        persistViewState()
    }

    func search(text query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let snapshot = loadedSnapshot else {
            searchMatches = []
            selectedMatchIndex = 0
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
            publishUIState()
            return
        }
        if textIndex == nil {
            textIndex = snapshot.layouts.enumerated().flatMap { index, layout in
                layout.texts.map { (index, $0, $0.text.uppercased()) }
            }
        }
        let needle = trimmed.uppercased()
        let maxMatches = 500
        var matches: [CADSearchMatch] = []
        matches.reserveCapacity(min(maxMatches, 64))
        for (idx, entry) in (textIndex ?? []).enumerated() {
            let item = entry.1
            guard visibleLayerIndices.contains(item.layerIndex), entry.2.contains(needle) else { continue }
            let lineHeight = Double(item.height)
            guard lineHeight.isFinite, lineHeight > 0 else { continue }
            let margin = lineHeight * 0.3
            let rect = item.approximateWorldBounds().insetBy(dx: -margin, dy: -margin)
            matches.append(CADSearchMatch(
                id: idx,
                layoutIndex: entry.0,
                textIndex: item.id,
                text: item.text,
                lineHeight: lineHeight,
                worldCenter: SIMD2<Double>(Double(rect.midX), Double(rect.midY)),
                focusRect: rect
            ))
            if matches.count >= maxMatches { break }
        }
        searchMatches = matches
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

    func captureSnapshotImage() async -> UIImage? {
        await renderer?.renderSnapshot(viewSize: effectiveViewSize, scale: max(mtkView.contentScaleFactor, 2.0))
    }

    func captureOverviewSnapshot(
        viewSize: CGSize = CGSize(width: 900, height: 560),
        scale: CGFloat = 2.0
    ) async -> (image: UIImage, viewport: CADViewportState)? {
        guard let layout = activeLayout else { return nil }
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: viewSize)
        guard let image = await renderer?.renderSnapshot(viewSize: viewSize, scale: scale, viewportOverride: fitted) else {
            return nil
        }
        return (image, fitted)
    }

    func captureRegionSnapshot(
        aroundLocalPoint localPoint: SIMD2<Double>,
        viewSize: CGSize = CGSize(width: 420, height: 280),
        zoomMultiplier: Double = 5.5,
        scale: CGFloat = 2.0
    ) async -> (image: UIImage, viewport: CADViewportState)? {
        guard let layout = activeLayout else { return nil }
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: viewSize)
        let targetScale = clampScale(fitted.pointsPerWorldUnit * zoomMultiplier, for: layout)
        let vp = CADViewportState(center: localPoint, pointsPerWorldUnit: targetScale, rotationRadians: 0, isFitted: false)
        guard let image = await renderer?.renderSnapshot(viewSize: viewSize, scale: scale, viewportOverride: vp) else {
            return nil
        }
        return (image, vp)
    }

    static func highlightedBlocks(
        _ blocks: [CADBlockInsertItem], named name: String, visible: Set<UInt16>, faded: Set<UInt16>
    ) -> [CADBlockInsertItem] {
        let included = visible.subtracting(faded)
        let key = name.uppercased()
        return blocks.filter { included.contains($0.layerIndex) && $0.name.uppercased() == key }
    }

    func highlightBlock(named blockName: String?, focusAll: Bool = true) {
        guard let blockName, !blockName.isEmpty, let layout = activeLayout else {
            uiState.highlightedBlockName = nil
            renderer?.highlightedRects = []
            mtkView.setNeedsDisplay()
            publishUIState()
            return
        }
        let matches = Self.highlightedBlocks(
            layout.blockInserts, named: blockName, visible: visibleLayerIndices, faded: fadedLayerIndices
        )
        guard !matches.isEmpty else {
            uiState.highlightedBlockName = nil
            renderer?.highlightedRects = []
            mtkView.setNeedsDisplay()
            publishUIState()
            return
        }
        uiState.highlightedBlockName = matches.first?.name ?? blockName
        uiState.inspectedSegment = nil
        let pad = max(layout.span * 0.004, 1.0)
        let rects = matches.map { item -> CGRect in
            let r = item.boundsRect
            return r.insetBy(dx: -pad, dy: -pad)
        }
        renderer?.highlightedRects = rects
        if focusAll, let combined = rects.reduce(nil as CGRect?, { acc, r in acc?.union(r) ?? r }) {
            let target = CADViewportState.fitted(
                bounds: combined.insetBy(dx: -combined.width * 0.15, dy: -combined.height * 0.15),
                viewSize: effectiveViewSize
            )
            moveViewport(to: target, animated: true)
        } else {
            mtkView.setNeedsDisplay()
        }
        publishUIState()
    }

    func flyTo(localRect: CGRect, animated: Bool = true) {
        guard let layout = activeLayout else { return }
        renderer?.highlightedRect = localRect
        let boxW = max(Double(localRect.width) * 3.5, layout.span * 0.04)
        let boxH = max(Double(localRect.height) * 3.5, layout.span * 0.04)
        let viewSize = effectiveViewSize
        let targetScale = min(Double(viewSize.width) * 0.45 / boxW, Double(viewSize.height) * 0.45 / boxH)
        let target = CADViewportState(
            center: SIMD2<Double>(Double(localRect.midX), Double(localRect.midY)),
            pointsPerWorldUnit: clampScale(targetScale, for: layout),
            rotationRadians: viewportState.rotationRadians,
            isFitted: false
        )
        moveViewport(to: target, animated: animated)
    }
}
