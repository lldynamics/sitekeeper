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
        navPanRecognizer = pan

        let markupPan = UIPanGestureRecognizer(target: self, action: #selector(handleMarkupPan(_:)))
        markupPan.minimumNumberOfTouches = 1
        markupPan.maximumNumberOfTouches = 1
        markupPan.isEnabled = (uiState.interactionMode == .markup)
        markupPan.delegate = self
        markupPanRecognizer = markupPan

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

        let precisionPlace = UILongPressGestureRecognizer(target: self, action: #selector(handlePrecisionPlace(_:)))
        precisionPlace.numberOfTapsRequired = 0
        precisionPlace.minimumPressDuration = 0.16
        precisionPlace.allowableMovement = 14
        precisionPlace.delegate = self

        mtkView.addGestureRecognizer(pan)
        mtkView.addGestureRecognizer(markupPan)
        mtkView.addGestureRecognizer(pinch)
        mtkView.addGestureRecognizer(rotate)
        mtkView.addGestureRecognizer(doubleTap)
        mtkView.addGestureRecognizer(singleTap)
        mtkView.addGestureRecognizer(oneHandZoom)
        mtkView.addGestureRecognizer(precisionPlace)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        mtkView.addInteraction(pencil)
    }

    func animateViewport(to target: CADViewportState, duration: CFTimeInterval = 0.22) {
        cameraAnimation = CADCameraAnimation(
            start: viewportState,
            target: target,
            startTime: CACurrentMediaTime(),
            duration: duration
        )
        panVelocityPoints = .zero
        renderer?.isInteracting = true
        needsDisplayLinkRender = true
        ensureDisplayLinkRunning()
    }

    private func beginNavGesture(_ recognizer: UIGestureRecognizer) {
        cancelMotionAnimations()
        activeNavGestures.insert(ObjectIdentifier(recognizer))
        renderer?.isInteracting = true
    }

    private func endNavGesture(_ recognizer: UIGestureRecognizer, triggerSettleIfIdle: Bool = true) {
        activeNavGestures.remove(ObjectIdentifier(recognizer))
        guard triggerSettleIfIdle,
              activeNavGestures.isEmpty,
              cameraAnimation == nil,
              hypot(panVelocityPoints.x, panVelocityPoints.y) <= 18.0
        else { return }
        stopAnimations()
        notifyViewportChanged()
        mtkView.setNeedsDisplay()
    }

    private func scheduleInteractiveFrame() {
        if isViewLoaded && view.window != nil && mtkView.bounds.width > 1 && mtkView.bounds.height > 1 {
            needsDisplayLinkRender = true
            ensureDisplayLinkRunning()
        } else {
            notifyViewportChanged()
            mtkView.setNeedsDisplay()
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard activeLayout != nil else { return }
        switch recognizer.state {
        case .began:
            beginNavGesture(recognizer)
        case .changed:
            let translation = recognizer.translation(in: mtkView)
            recognizer.setTranslation(.zero, in: mtkView)
            var next = viewportState
            next.panBy(viewDelta: CGSize(width: translation.x, height: translation.y))
            setViewportSilent(next)
            scheduleInteractiveFrame()
        case .ended:
            let velocity = recognizer.velocity(in: mtkView)
            let speed = hypot(velocity.x, velocity.y)
            if speed > 90.0 {
                let maxSpeed: CGFloat = 4500.0
                let factor = speed > maxSpeed ? maxSpeed / speed : 1.0
                panVelocityPoints = CGPoint(x: velocity.x * factor, y: velocity.y * factor)
                needsDisplayLinkRender = true
                ensureDisplayLinkRunning()
                endNavGesture(recognizer, triggerSettleIfIdle: false)
            } else {
                endNavGesture(recognizer)
            }
        case .cancelled, .failed:
            endNavGesture(recognizer)
        default: break
        }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard let layout = activeLayout else { return }
        switch recognizer.state {
        case .began:
            beginNavGesture(recognizer)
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
            setViewportSilent(next)
            scheduleInteractiveFrame()
        case .ended, .cancelled, .failed:
            endNavGesture(recognizer)
        default: break
        }
    }

    @objc private func handleRotation(_ recognizer: UIRotationGestureRecognizer) {
        guard activeLayout != nil else { return }
        switch recognizer.state {
        case .began:
            beginNavGesture(recognizer)
        case .changed:
            let delta = Double(recognizer.rotation)
            recognizer.rotation = 0
            var next = viewportState
            next.rotateBy(deltaRadians: delta, anchorViewPoint: recognizer.location(in: mtkView), viewSize: effectiveViewSize)
            setViewportSilent(next)
            scheduleInteractiveFrame()
        case .ended:
            var snapped = viewportState
            snapped.rotationRadians = snapCardinalRotation(snapped.rotationRadians)
            setViewportSilent(snapped)
            endNavGesture(recognizer)
        case .cancelled, .failed:
            endNavGesture(recognizer)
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
            beginNavGesture(recognizer)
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
            setViewportSilent(next)
            scheduleInteractiveFrame()
        case .ended, .cancelled, .failed:
            endNavGesture(recognizer)
        default: break
        }
    }

    @objc private func handlePrecisionPlace(_ recognizer: UILongPressGestureRecognizer) {
        guard uiState.interactionMode == .measure || uiState.interactionMode == .pinIssue else {
            clearPrecisionLoupe()
            return
        }
        let location = recognizer.location(in: mtkView)
        switch recognizer.state {
        case .began:
            cancelMotionAnimations()
            beginPrecisionPlacement(atViewPoint: location)
        case .changed:
            updatePrecisionPlacement(atViewPoint: location)
        case .ended:
            commitPrecisionPlacement(atViewPoint: location)
        case .cancelled, .failed:
            clearPrecisionLoupe()
            publishUIState()
        default: break
        }
    }

    @objc private func handleMarkupPan(_ recognizer: UIPanGestureRecognizer) {
        guard uiState.interactionMode == .markup, activeLayout != nil else { return }
        let viewPt = recognizer.location(in: mtkView)
        let worldPt = viewportState.worldPoint(fromViewPoint: viewPt, viewSize: effectiveViewSize)
        switch recognizer.state {
        case .began:
            cancelMotionAnimations()
            onMarkupDrag?(.began, worldPt)
        case .changed:
            onMarkupDrag?(.changed, worldPt)
        case .ended:
            onMarkupDrag?(.ended, worldPt)
        case .cancelled, .failed:
            onMarkupDrag?(.cancelled, worldPt)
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
        case .markup:
            onMarkupTap?(worldPt)
        }
    }

    private func ensureDisplayLinkRunning() {
        let link = makeOrGetDisplayLink()
        if link.isPaused {
            lastFrameTimestamp = CACurrentMediaTime()
            link.isPaused = false
        }
    }

    private func drawMetalFrameNow() {
        if isViewLoaded && view.window != nil && mtkView.bounds.width > 1 && mtkView.bounds.height > 1 {
            mtkView.draw()
        } else {
            mtkView.setNeedsDisplay()
        }
    }

    func stepDisplayLink(_ link: CADisplayLink) {
        let now = link.targetTimestamp > 0 ? link.targetTimestamp : link.timestamp
        let dt = min(max(now - lastFrameTimestamp, 1.0 / 240.0), 0.05)
        lastFrameTimestamp = now

        if let anim = cameraAnimation {
            stepCameraAnimation(anim, now: now)
            return
        }

        let speed = hypot(panVelocityPoints.x, panVelocityPoints.y)
        if speed > 18.0 {
            var next = viewportState
            next.panBy(viewDelta: CGSize(width: panVelocityPoints.x * dt, height: panVelocityPoints.y * dt))
            setViewportSilent(next)

            let decay = pow(0.12, dt)
            panVelocityPoints.x *= decay
            panVelocityPoints.y *= decay
            needsDisplayLinkRender = true
        } else if panVelocityPoints != .zero {
            panVelocityPoints = .zero
        }

        if needsDisplayLinkRender {
            needsDisplayLinkRender = false
            notifyViewportChanged()
            drawMetalFrameNow()
        }

        if activeNavGestures.isEmpty && cameraAnimation == nil && hypot(panVelocityPoints.x, panVelocityPoints.y) <= 18.0 {
            stopAnimations()
            notifyViewportChanged()
            mtkView.setNeedsDisplay()
        } else if !needsDisplayLinkRender && cameraAnimation == nil && hypot(panVelocityPoints.x, panVelocityPoints.y) <= 18.0 {
            detachDisplayLink()
        }
    }

    private func stepCameraAnimation(_ anim: CADCameraAnimation, now: CFTimeInterval) {
        let elapsed = max(now - anim.startTime, 0.0)
        let rawT = min(max(elapsed / max(anim.duration, 0.01), 0.0), 1.0)
        let eased = 1.0 - pow(1.0 - rawT, 3.0)
        let center = anim.start.center + (anim.target.center - anim.start.center) * eased
        let logStart = log(max(anim.start.pointsPerWorldUnit, 1e-9))
        let logTarget = log(max(anim.target.pointsPerWorldUnit, 1e-9))
        let scale = exp(logStart + (logTarget - logStart) * eased)
        let deltaRot = CADViewportState.normalizedAngle(anim.target.rotationRadians - anim.start.rotationRadians)
        let rot = CADViewportState.normalizedAngle(anim.start.rotationRadians + deltaRot * eased)
        setViewportSilent(CADViewportState(
            center: center,
            pointsPerWorldUnit: scale,
            rotationRadians: rot,
            isFitted: rawT >= 1.0 && anim.target.isFitted
        ))
        needsDisplayLinkRender = false
        notifyViewportChanged()
        drawMetalFrameNow()
        if rawT >= 1.0 {
            stopAnimations()
            mtkView.setNeedsDisplay()
        }
    }
}

extension AppCADCanvasController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === markupPanRecognizer {
            return uiState.interactionMode == .markup
        }
        if let longPress = gestureRecognizer as? UILongPressGestureRecognizer,
           longPress.numberOfTapsRequired == 0 {
            return uiState.interactionMode == .measure || uiState.interactionMode == .pinIssue
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === markupPanRecognizer || otherGestureRecognizer === markupPanRecognizer {
            return false
        }
        let isNavA = gestureRecognizer === navPanRecognizer
            || gestureRecognizer is UIPinchGestureRecognizer
            || gestureRecognizer is UIRotationGestureRecognizer
        let isNavB = otherGestureRecognizer === navPanRecognizer
            || otherGestureRecognizer is UIPinchGestureRecognizer
            || otherGestureRecognizer is UIRotationGestureRecognizer
        return isNavA && isNavB
    }
}

extension AppCADCanvasController: UIPencilInteractionDelegate {
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        onPencilDoubleTap?()
    }
}
