import UIKit

extension AppCADCanvasController {
    func captureViewportForResize() {
        guard !isRestoringViewport,
              pendingViewport == nil,
              activeLayout != nil,
              mtkView.bounds.width > 1,
              mtkView.bounds.height > 1
        else { return }
        pendingViewport = viewportState
    }

    func restoreViewportAfterResize() {
        guard isPreviewVisible,
              !isRestoringViewport,
              let saved = pendingViewport,
              let layout = activeLayout,
              mtkView.bounds.width > 1,
              mtkView.bounds.height > 1
        else { return }
        pendingViewport = nil
        isRestoringViewport = true
        defer { isRestoringViewport = false }
        if saved.isFitted {
            viewportState = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        } else {
            viewportState = saved
        }
        mtkView.setNeedsDisplay()
    }

    func focusCurrentSearchMatch(animated: Bool) {
        guard searchMatches.indices.contains(selectedMatchIndex) else {
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
            return
        }
        let match = searchMatches[selectedMatchIndex]
        if match.layoutIndex != currentLayoutIndex {
            let hits = searchMatches
            let selected = selectedMatchIndex
            selectLayout(at: match.layoutIndex)
            searchMatches = hits
            selectedMatchIndex = selected
        }
        guard let layout = activeLayout else { return }
        renderer?.highlightedRect = match.focusRect

        let viewSize = effectiveViewSize
        // Aim for a legible line, keeping the whole highlight in view even after rotation.
        let angle = viewportState.rotationRadians
        let c = abs(cos(angle))
        let s = abs(sin(angle))
        let w = Double(match.focusRect.width)
        let h = Double(match.focusRect.height)
        let targetScale = min(
            28 / match.lineHeight,
            Double(viewSize.width) * 0.8 / (w * c + h * s),
            Double(viewSize.height) * 0.66 / (w * s + h * c)
        )
        let target = CADViewportState(
            center: match.worldCenter,
            pointsPerWorldUnit: clampScale(targetScale, for: layout),
            rotationRadians: angle,
            isFitted: false
        )
        moveViewport(to: target, animated: animated)
    }

    func flyTo(pin: CADIssuePin, animated: Bool = true) {
        guard let snapshot = loadedSnapshot else {
            pendingFocusPin = pin
            return
        }
        if let targetLayoutIdx = snapshot.layouts.firstIndex(where: {
            $0.name.localizedCaseInsensitiveCompare(pin.layoutName) == .orderedSame
        }), targetLayoutIdx != currentLayoutIndex {
            selectLayout(at: targetLayoutIdx)
        }
        guard let layout = activeLayout else { return }
        let localPoint = SIMD2<Double>(pin.worldX - layout.originX, pin.worldY - layout.originY)
        let radius = max(layout.span * 0.025, 200.0)
        renderer?.highlightedRect = CGRect(
            x: localPoint.x - radius * 0.3,
            y: localPoint.y - radius * 0.3,
            width: radius * 0.6,
            height: radius * 0.6
        )
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        let targetScale = clampScale(max(fitted.pointsPerWorldUnit * 5.0, viewportState.pointsPerWorldUnit), for: layout)
        let target = CADViewportState(
            center: localPoint,
            pointsPerWorldUnit: targetScale,
            rotationRadians: viewportState.rotationRadians,
            isFitted: false
        )
        moveViewport(to: target, animated: animated)
        publishUIState()
    }

    func moveViewport(to target: CADViewportState, animated: Bool) {
        if animated && isViewLoaded && view.window != nil {
            animateViewport(to: target)
        } else {
            stopAnimations()
            viewportState = target
            mtkView.setNeedsDisplay()
        }
    }

    func zoomScaleBounds(for layout: CADLayoutSnapshot) -> (min: Double, max: Double) {
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        return (max(fitted.pointsPerWorldUnit * 0.15, 1e-8), max(fitted.pointsPerWorldUnit * 5000.0, 100.0))
    }

    func clampScale(_ value: Double, for layout: CADLayoutSnapshot) -> Double {
        let bounds = zoomScaleBounds(for: layout)
        return min(max(value, bounds.min), bounds.max)
    }

    func cancelMotionAnimations() {
        cameraAnimation = nil
        panVelocityPoints = .zero
    }

    func stopAnimations() {
        cancelMotionAnimations()
        activeNavGestures.removeAll()
        needsDisplayLinkRender = false
        detachDisplayLink()
        renderer?.isInteracting = false
    }
}
