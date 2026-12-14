import UIKit

struct CADCameraAnimation {
    let start: CADViewportState
    let target: CADViewportState
    let startTime: CFTimeInterval
    let duration: CFTimeInterval
}

extension AppCADCanvasController {
    func configureGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 2
        pan.delegate = self

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self

        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(handleRotation(_:)))
        rotate.delegate = self

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)

        let oneHandZoom = UILongPressGestureRecognizer(target: self, action: #selector(handleOneHandZoom(_:)))
        oneHandZoom.numberOfTapsRequired = 1
        oneHandZoom.minimumPressDuration = 0.14
        oneHandZoom.allowableMovement = 25

        mtkView.addGestureRecognizer(pan)
        mtkView.addGestureRecognizer(pinch)
        mtkView.addGestureRecognizer(rotate)
        mtkView.addGestureRecognizer(doubleTap)
        mtkView.addGestureRecognizer(singleTap)
        mtkView.addGestureRecognizer(oneHandZoom)
    }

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
        guard searchMatches.indices.contains(selectedMatchIndex), let layout = activeLayout else {
            renderer?.highlightedRect = nil
            mtkView.setNeedsDisplay()
            return
        }
        let match = searchMatches[selectedMatchIndex]
        renderer?.highlightedRect = match.focusRect

        let viewSize = effectiveViewSize
        let boxW = max(Double(match.focusRect.width) * 4.5, layout.span * 0.04)
        let boxH = max(Double(match.focusRect.height) * 4.5, layout.span * 0.04)
        let targetScale = min(Double(viewSize.width) * 0.35 / boxW, Double(viewSize.height) * 0.35 / boxH)
        let target = CADViewportState(
            center: match.worldCenter,
            pointsPerWorldUnit: clampScale(targetScale, for: layout),
            rotationRadians: viewportState.rotationRadians,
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
            currentLayoutIndex = targetLayoutIdx
            applyActiveLayout(resetViewport: false)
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

    func stopAnimations() {
        cameraAnimation = nil
        panVelocityPoints = .zero
        displayLink?.isPaused = true
        renderer?.isInteracting = false
    }

    func animateViewport(to target: CADViewportState, duration: CFTimeInterval = 0.22) {
        cameraAnimation = CADCameraAnimation(
            start: viewportState,
            target: target,
            startTime: CACurrentMediaTime(),
            duration: duration
        )
        panVelocityPoints = .zero
        ensureDisplayLinkRunning()
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard activeLayout != nil else { return }
        switch recognizer.state {
        case .began:
            stopAnimations()
            renderer?.isInteracting = true
        case .changed:
            let translation = recognizer.translation(in: mtkView)
            recognizer.setTranslation(.zero, in: mtkView)
            var next = viewportState
            next.panBy(viewDelta: CGSize(width: translation.x, height: translation.y))
            viewportState = next
            mtkView.setNeedsDisplay()
        case .ended:
            let velocity = recognizer.velocity(in: mtkView)
            if hypot(velocity.x, velocity.y) > 90.0 {
                panVelocityPoints = velocity
                ensureDisplayLinkRunning()
            } else {
                renderer?.isInteracting = false
                mtkView.setNeedsDisplay()
            }
        case .cancelled, .failed:
            renderer?.isInteracting = false
            mtkView.setNeedsDisplay()
        default: break
        }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard let layout = activeLayout else { return }
        switch recognizer.state {
        case .began:
            stopAnimations()
            renderer?.isInteracting = true
        case .changed:
            let scale = Double(recognizer.scale)
            recognizer.scale = 1.0
            let bounds = zoomScaleBounds(for: layout)
            var next = viewportState
            next.zoomBy(
                factor: scale,
                anchorViewPoint: recognizer.location(in: mtkView),
                viewSize: effectiveViewSize,
                minScale: bounds.min,
                maxScale: bounds.max
            )
            viewportState = next
            mtkView.setNeedsDisplay()
        case .ended, .cancelled, .failed:
            renderer?.isInteracting = false
            mtkView.setNeedsDisplay()
        default: break
        }
    }

    @objc private func handleRotation(_ recognizer: UIRotationGestureRecognizer) {
        guard activeLayout != nil else { return }
        switch recognizer.state {
        case .began:
            stopAnimations()
            renderer?.isInteracting = true
        case .changed:
            let delta = Double(recognizer.rotation)
            recognizer.rotation = 0
            var next = viewportState
            next.rotateBy(deltaRadians: delta, anchorViewPoint: recognizer.location(in: mtkView), viewSize: effectiveViewSize)
            viewportState = next
            mtkView.setNeedsDisplay()
        case .ended:
            var snapped = viewportState
            snapped.rotationRadians = snapCardinalRotation(snapped.rotationRadians)
            viewportState = snapped
            renderer?.isInteracting = false
            mtkView.setNeedsDisplay()
        case .cancelled, .failed:
            renderer?.isInteracting = false
            mtkView.setNeedsDisplay()
        default: break
        }
    }

    private func snapCardinalRotation(_ radians: Double) -> Double {
        let cardinals = [0.0, .pi * 0.5, -.pi * 0.5, .pi, -.pi]
        let tolerance = 0.055 // ~3.1 deg
        for target in cardinals where abs(radians - target) < tolerance {
            return target == -.pi ? .pi : target
        }
        return radians
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let layout = activeLayout else { return }
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: effectiveViewSize)
        if !viewportState.isFitted && viewportState.pointsPerWorldUnit > fitted.pointsPerWorldUnit * 1.4 {
            var resetFit = fitted
            resetFit.rotationRadians = viewportState.rotationRadians
            animateViewport(to: resetFit)
            return
        }
        let bounds = zoomScaleBounds(for: layout)
        var target = viewportState
        target.zoomBy(
            factor: 3.0,
            anchorViewPoint: recognizer.location(in: mtkView),
            viewSize: effectiveViewSize,
            minScale: bounds.min,
            maxScale: bounds.max
        )
        animateViewport(to: target)
    }

    @objc private func handleOneHandZoom(_ recognizer: UILongPressGestureRecognizer) {
        guard let layout = activeLayout else { return }
        let location = recognizer.location(in: mtkView)
        switch recognizer.state {
        case .began:
            stopAnimations()
            renderer?.isInteracting = true
            oneHandAnchorView = location
            oneHandLastY = location.y
        case .changed:
            let deltaY = Double(location.y - oneHandLastY)
            oneHandLastY = location.y
            let factor = exp(deltaY * 0.0085)
            let bounds = zoomScaleBounds(for: layout)
            var next = viewportState
            next.zoomBy(
                factor: factor,
                anchorViewPoint: oneHandAnchorView,
                viewSize: effectiveViewSize,
                minScale: bounds.min,
                maxScale: bounds.max
            )
            viewportState = next
            mtkView.setNeedsDisplay()
        case .ended, .cancelled, .failed:
            renderer?.isInteracting = false
            mtkView.setNeedsDisplay()
        default: break
        }
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        guard let layout = activeLayout else { return }
        let viewPt = recognizer.location(in: mtkView)
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPt, viewSize: effectiveViewSize)
        let scale = max(viewportState.pointsPerWorldUnit, 1e-9)

        switch uiState.interactionMode {
        case .browse:
            handleBrowseTap(worldPt: worldPt, layout: layout, scale: scale)
        case .measure:
            handleMeasureTap(worldPt: worldPt, layout: layout, scale: scale)
        case .pinIssue:
            handlePinIssueTap(worldPt: worldPt, layout: layout, scale: scale)
        }
    }

    private func ensureDisplayLinkRunning() {
        let link = makeOrGetDisplayLink()
        lastFrameTimestamp = CACurrentMediaTime()
        link.isPaused = false
    }

    func stepDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = min(max(now - lastFrameTimestamp, 1.0 / 240.0), 0.05)
        lastFrameTimestamp = now

        if let anim = cameraAnimation {
            stepCameraAnimation(anim, now: now)
            return
        }

        guard hypot(panVelocityPoints.x, panVelocityPoints.y) > 18.0 else {
            stopAnimations()
            mtkView.setNeedsDisplay()
            return
        }

        var next = viewportState
        next.panBy(viewDelta: CGSize(width: panVelocityPoints.x * dt, height: panVelocityPoints.y * dt))
        viewportState = next

        let decay = pow(0.08, dt)
        panVelocityPoints.x *= decay
        panVelocityPoints.y *= decay
        mtkView.setNeedsDisplay()
    }

    private func stepCameraAnimation(_ anim: CADCameraAnimation, now: CFTimeInterval) {
        let rawT = min(max((now - anim.startTime) / max(anim.duration, 0.01), 0.0), 1.0)
        let eased = 1.0 - pow(1.0 - rawT, 3.0)
        let center = anim.start.center + (anim.target.center - anim.start.center) * eased
        let logStart = log(max(anim.start.pointsPerWorldUnit, 1e-9))
        let logTarget = log(max(anim.target.pointsPerWorldUnit, 1e-9))
        let scale = exp(logStart + (logTarget - logStart) * eased)
        let deltaRot = CADViewportState.normalizedAngle(anim.target.rotationRadians - anim.start.rotationRadians)
        let rot = CADViewportState.normalizedAngle(anim.start.rotationRadians + deltaRot * eased)
        viewportState = CADViewportState(
            center: center,
            pointsPerWorldUnit: scale,
            rotationRadians: rot,
            isFitted: rawT >= 1.0 && anim.target.isFitted
        )
        mtkView.setNeedsDisplay()
        if rawT >= 1.0 {
            stopAnimations()
        }
    }
}

extension AppCADCanvasController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        let isNavA = gestureRecognizer is UIPanGestureRecognizer
            || gestureRecognizer is UIPinchGestureRecognizer
            || gestureRecognizer is UIRotationGestureRecognizer
        let isNavB = otherGestureRecognizer is UIPanGestureRecognizer
            || otherGestureRecognizer is UIPinchGestureRecognizer
            || otherGestureRecognizer is UIRotationGestureRecognizer
        return isNavA && isNavB
    }
}
