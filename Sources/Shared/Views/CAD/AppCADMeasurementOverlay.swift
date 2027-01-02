import simd
import SwiftUI
import UIKit

struct AppCADAnnotationOverlay: View {
    let viewportObserver: CADViewportObserver
    let activeLayoutName: String
    var layoutOrigin: SIMD2<Double> = .zero
    let measurement: CADMeasurementState
    let issuePins: [CADIssuePin]
    var precisionLoupe: CADLoupePreviewState?
    var precisionLoupeBackdrop: UIImage?
    let onDragVertex: (Int, CGPoint) -> Void
    let onEndVertexDrag: () -> Void
    let onTapIssuePin: (CADIssuePin) -> Void
    let captureLoupeSnapshot: () async -> UIImage?

    @State private var draggedVertexIndex: Int?
    @State private var dragScreenPoint: CGPoint?
    @State private var loupeSnapshot: UIImage?
    @State private var captureTask: Task<Void, Never>?

    private var visiblePins: [CADIssuePin] {
        issuePins.filter {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }
    }

    var body: some View {
        let pins = visiblePins
        let hasDynamicContent = !measurement.points.isEmpty
            || !pins.isEmpty
            || measurement.activeSnap != nil
            || measurement.previewPoint != nil
            || dragScreenPoint != nil
            || precisionLoupe != nil
        if hasDynamicContent {
            let canvasSize = viewportObserver.canvasSize
            let viewportState = viewportObserver.viewportState
            if canvasSize.width > 1, canvasSize.height > 1 {
                ZStack {
                    measurementCanvas(viewportState: viewportState, canvasSize: canvasSize)
                    segmentLabels(viewportState: viewportState, canvasSize: canvasSize)
                    vertexHandles(viewportState: viewportState, canvasSize: canvasSize)
                    issuePinMarkers(pins: pins, viewportState: viewportState, canvasSize: canvasSize)
                    if let snap = measurement.activeSnap {
                        snapIndicator(for: snap, viewportState: viewportState, canvasSize: canvasSize)
                    }
                    activeLoupeView(canvasSize: canvasSize)
                }
                .frame(width: canvasSize.width, height: canvasSize.height)
            }
        }
    }

    @ViewBuilder
    private func activeLoupeView(canvasSize: CGSize) -> some View {
        if let dragPt = dragScreenPoint, let loupeSnapshot {
            loupePositioned(
                backdrop: loupeSnapshot,
                canvasSize: canvasSize,
                focusPoint: dragPt,
                snapKind: measurement.activeSnap?.kind,
                readout: measurement.segmentWorldLengths.isEmpty ? nil : measurement.formattedPrimaryResult
            )
        } else if let precisionLoupe, let backdrop = precisionLoupeBackdrop {
            let mapped = loupeMapping(for: precisionLoupe, canvasSize: canvasSize)
            loupePositioned(
                backdrop: backdrop,
                canvasSize: canvasSize,
                backdropSize: mapped.backdropSize,
                focusPoint: precisionLoupe.screenPoint,
                focusInBackdrop: mapped.focusInBackdrop,
                snapKind: precisionLoupe.snapKind,
                readout: precisionLoupe.readout
            )
        }
    }

    private func loupeMapping(
        for state: CADLoupePreviewState,
        canvasSize: CGSize
    ) -> (focusInBackdrop: CGPoint, backdropSize: CGSize) {
        if let regionVP = state.regionViewport, let regionSize = state.regionSize {
            let focusWorld = viewportObserver.viewportState.worldPoint(fromViewPoint: state.screenPoint, viewSize: canvasSize)
            return (regionVP.viewPoint(fromWorldPoint: focusWorld, viewSize: regionSize), regionSize)
        }
        return (state.screenPoint, canvasSize)
    }

    private func loupePositioned(
        backdrop: UIImage,
        canvasSize: CGSize,
        backdropSize: CGSize? = nil,
        focusPoint: CGPoint,
        focusInBackdrop: CGPoint? = nil,
        snapKind: CADSnapKind?,
        readout: String?
    ) -> some View {
        let showBelow = focusPoint.y < 146
        let posX = min(max(focusPoint.x, 66), max(canvasSize.width - 66, 66))
        let posY = showBelow
            ? min(focusPoint.y + 98, max(canvasSize.height - 76, 76))
            : max(focusPoint.y - 98, 76)
        return AppCADMagnifierLoupe(
            backdrop: backdrop,
            canvasSize: backdropSize ?? canvasSize,
            focusPoint: focusInBackdrop ?? focusPoint,
            snapKind: snapKind,
            readout: readout
        )
        .position(x: posX, y: posY)
        .allowsHitTesting(false)
    }
}

extension AppCADAnnotationOverlay {
    private func measurementCanvas(viewportState: CADViewportState, canvasSize: CGSize) -> some View {
        Canvas { context, _ in
            let viewPoints = measurement.points.map {
                viewportState.viewPoint(fromWorldPoint: $0, viewSize: canvasSize)
            }
            drawGuideLine(context: &context, viewportState: viewportState, canvasSize: canvasSize)
            drawCommittedMeasurement(context: &context, viewPoints: viewPoints)
            drawLivePreview(context: &context, viewPoints: viewPoints, viewportState: viewportState, canvasSize: canvasSize)
            drawAngleArcIfNeeded(context: &context, viewPoints: viewPoints, viewportState: viewportState, canvasSize: canvasSize)
        }
        .allowsHitTesting(false)
    }

    private func drawGuideLine(
        context: inout GraphicsContext,
        viewportState: CADViewportState,
        canvasSize: CGSize
    ) {
        guard let snap = measurement.activeSnap, let origin = snap.guideOrigin else { return }
        let a = viewportState.viewPoint(fromWorldPoint: origin, viewSize: canvasSize)
        let b = viewportState.viewPoint(fromWorldPoint: snap.point, viewSize: canvasSize)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 2 else { return }
        let extend: CGFloat = snap.kind == .polar ? 48 : 0
        let endPt = CGPoint(x: b.x + (dx / len) * extend, y: b.y + (dy / len) * extend)
        var guide = Path()
        guide.move(to: a)
        guide.addLine(to: endPt)
        let color: Color = snap.kind == .perpendicular ? .mint : .yellow
        context.stroke(
            guide,
            with: .color(color.opacity(0.85)),
            style: StrokeStyle(lineWidth: 1.4, dash: [5, 4])
        )
    }

    private func drawCommittedMeasurement(context: inout GraphicsContext, viewPoints: [CGPoint]) {
        guard !viewPoints.isEmpty else { return }
        if measurement.mode == .area && viewPoints.count >= 3 {
            var poly = Path()
            poly.move(to: viewPoints[0])
            for pt in viewPoints.dropFirst() { poly.addLine(to: pt) }
            poly.closeSubpath()
            context.fill(poly, with: .color(Color.cyan.opacity(0.16)))
            context.stroke(poly, with: .color(Color.cyan), lineWidth: 2.2)
        } else if viewPoints.count >= 2 {
            var line = Path()
            line.move(to: viewPoints[0])
            for pt in viewPoints.dropFirst() { line.addLine(to: pt) }
            context.stroke(line, with: .color(Color.cyan), lineWidth: 2.4)
        }
    }

    private func drawLivePreview(
        context: inout GraphicsContext,
        viewPoints: [CGPoint],
        viewportState: CADViewportState,
        canvasSize: CGSize
    ) {
        guard let previewWorld = measurement.previewPoint else { return }
        let previewView = viewportState.viewPoint(fromWorldPoint: previewWorld, viewSize: canvasSize)
        if let last = viewPoints.last,
           !(measurement.mode == .distance && viewPoints.count >= 2),
           !(measurement.mode == .angle && viewPoints.count >= 3) {
            var dash = Path()
            dash.move(to: last)
            dash.addLine(to: previewView)
            context.stroke(
                dash,
                with: .color(Color.cyan.opacity(0.9)),
                style: StrokeStyle(lineWidth: 1.8, dash: [6, 4])
            )
        }
        let dotRect = CGRect(x: previewView.x - 4, y: previewView.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: dotRect), with: .color(.yellow))
    }

    private func drawAngleArcIfNeeded(
        context: inout GraphicsContext,
        viewPoints: [CGPoint],
        viewportState: CADViewportState,
        canvasSize: CGSize
    ) {
        guard measurement.mode == .angle else { return }
        let p0: CGPoint
        let vertex: CGPoint
        let p2: CGPoint
        if viewPoints.count >= 3 {
            p0 = viewPoints[0]
            vertex = viewPoints[1]
            p2 = viewPoints[2]
        } else if viewPoints.count == 2, let preview = measurement.previewPoint {
            p0 = viewPoints[0]
            vertex = viewPoints[1]
            p2 = viewportState.viewPoint(fromWorldPoint: preview, viewSize: canvasSize)
        } else {
            return
        }
        let a1 = atan2(p0.y - vertex.y, p0.x - vertex.x)
        let a2 = atan2(p2.y - vertex.y, p2.x - vertex.x)
        var delta = a2 - a1
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        let radius = min(max(min(hypot(p0.x - vertex.x, p0.y - vertex.y), hypot(p2.x - vertex.x, p2.y - vertex.y)) * 0.35, 18), 36)
        var arc = Path()
        arc.addArc(
            center: vertex,
            radius: radius,
            startAngle: .radians(a1),
            endAngle: .radians(a1 + delta),
            clockwise: delta < 0
        )
        context.stroke(arc, with: .color(Color.yellow), lineWidth: 2.0)
    }

    @ViewBuilder
    private func segmentLabels(viewportState: CADViewportState, canvasSize: CGSize) -> some View {
        let viewPoints = measurement.points.map {
            viewportState.viewPoint(fromWorldPoint: $0, viewSize: canvasSize)
        }
        if measurement.mode == .angle, viewPoints.count >= 3, let deg = measurement.angleDegrees {
            let v = viewPoints[1]
            Text(String(format: "%.1f°", deg))
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.yellow, in: Capsule())
                .position(x: v.x, y: max(v.y - 24, 18))
                .allowsHitTesting(false)
        } else {
            let lengths = measurement.segmentWorldLengths
            if viewPoints.count >= 2 {
                let segments = lengths.indices.map { SegmentLabelItem(index: $0) }
                ForEach(segments) { segment in
                    let index = segment.index
                    let a = viewPoints[index]
                    let b = viewPoints[(index + 1) % viewPoints.count]
                    let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                    let displayLen = measurement.displayLength(ofSegmentAt: index)
                    Text(CADMeasurementState.formatLength(displayLen, unit: measurement.unit))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .position(mid)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private struct SegmentLabelItem: Identifiable {
        let index: Int
        var id: String { "seg-\(index)" }
    }

    private struct VertexHandleItem: Identifiable {
        let index: Int
        var id: String { "vtx-\(index)" }
    }

    private func vertexHandles(viewportState: CADViewportState, canvasSize: CGSize) -> some View {
        let handles = measurement.points.indices.map { VertexHandleItem(index: $0) }
        return ForEach(handles) { handle in
            let index = handle.index
            let worldPt = measurement.points[index]
            let pt = viewportState.viewPoint(fromWorldPoint: worldPt, viewSize: canvasSize)
            Circle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.cyan, lineWidth: 3))
                .shadow(radius: 2)
                .frame(width: 38, height: 38)
                .contentShape(Circle())
                .position(pt)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("cad-canvas-space"))
                        .onChanged { value in
                            if draggedVertexIndex == nil {
                                draggedVertexIndex = index
                                captureTask?.cancel()
                                captureTask = Task { @MainActor in
                                    let image = await captureLoupeSnapshot()
                                    guard !Task.isCancelled, draggedVertexIndex == index else { return }
                                    loupeSnapshot = image
                                }
                            }
                            dragScreenPoint = value.location
                            onDragVertex(index, value.location)
                        }
                        .onEnded { _ in
                            captureTask?.cancel()
                            draggedVertexIndex = nil
                            dragScreenPoint = nil
                            loupeSnapshot = nil
                            onEndVertexDrag()
                        }
                )
        }
    }

    private func issuePinMarkers(pins: [CADIssuePin], viewportState: CADViewportState, canvasSize: CGSize) -> some View {
        let cullRect = CGRect(origin: .zero, size: canvasSize).insetBy(dx: -48, dy: -48)
        let visibleIndexed = pins.enumerated().compactMap { index, pin -> (Int, CADIssuePin, CGPoint)? in
            let localPoint = pin.worldPoint - layoutOrigin
            let pt = viewportState.viewPoint(fromWorldPoint: localPoint, viewSize: canvasSize)
            guard cullRect.contains(pt) else { return nil }
            return (index, pin, pt)
        }
        return ForEach(visibleIndexed, id: \.1.id) { index, pin, pt in
            let tone: StatusChipTone = pin.isDone ? .success : (pin.review == .awaitingReview ? .warning : .risk)
            Button {
                onTapIssuePin(pin)
            } label: {
                VStack(spacing: 2) {
                    Text("\(index + 1)")
                        .font(.caption2.bold())
                        .foregroundStyle(tone.onProminentForeground)
                        .frame(width: 24, height: 24)
                        .background(tone.tint, in: Circle())
                        .overlay(Circle().stroke(tone.onProminentForeground, lineWidth: 1.5))
                        .shadow(radius: 2)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(pt)
            .accessibilityLabel("\(AppLocalization.string("问题")) \(index + 1): \(pin.title)")
            .accessibilityIdentifier("cad-issue-pin-\(index)")
        }
    }

    private func snapIndicator(
        for snap: CADSnapTarget,
        viewportState: CADViewportState,
        canvasSize: CGSize
    ) -> some View {
        let pt = viewportState.viewPoint(fromWorldPoint: snap.point, viewSize: canvasSize)
        return CADSnapGlyphView(kind: snap.kind, size: 16)
            .position(pt)
            .allowsHitTesting(false)
    }
}
