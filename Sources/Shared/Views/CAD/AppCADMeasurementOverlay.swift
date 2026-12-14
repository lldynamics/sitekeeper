import simd
import SwiftUI
import UIKit

struct AppCADAnnotationOverlay: View {
    let viewportState: CADViewportState
    let canvasSize: CGSize
    let activeLayoutName: String
    var layoutOrigin: SIMD2<Double> = .zero
    let measurement: CADMeasurementState
    let issuePins: [CADIssuePin]
    let onDragVertex: (Int, CGPoint) -> Void
    let onEndVertexDrag: () -> Void
    let onTapIssuePin: (CADIssuePin) -> Void
    let captureLoupeSnapshot: () -> UIImage?

    @State private var draggedVertexIndex: Int?
    @State private var dragScreenPoint: CGPoint?
    @State private var loupeSnapshot: UIImage?

    private var visiblePins: [CADIssuePin] {
        issuePins.filter {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }
    }

    var body: some View {
        ZStack {
            measurementCanvas
            segmentLabels
            vertexHandles
            issuePinMarkers
            if let snap = measurement.activeSnap {
                snapIndicator(for: snap)
            }
            if let dragPt = dragScreenPoint, let loupeSnapshot {
                AppCADMagnifierLoupe(
                    backdrop: loupeSnapshot,
                    canvasSize: canvasSize,
                    focusPoint: dragPt,
                    snapKind: measurement.activeSnap?.kind
                )
                .position(
                    x: min(max(dragPt.x, 56), max(canvasSize.width - 56, 56)),
                    y: max(dragPt.y - 84, 72)
                )
                .allowsHitTesting(false)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var measurementCanvas: some View {
        Canvas { context, _ in
            let viewPoints = measurement.points.map {
                viewportState.viewPoint(fromWorldPoint: $0, viewSize: canvasSize)
            }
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
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var segmentLabels: some View {
        let viewPoints = measurement.points.map {
            viewportState.viewPoint(fromWorldPoint: $0, viewSize: canvasSize)
        }
        let lengths = measurement.segmentWorldLengths
        if viewPoints.count >= 2 {
            ForEach(0..<lengths.count, id: \.self) { index in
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

    private var vertexHandles: some View {
        ForEach(0..<measurement.points.count, id: \.self) { index in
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
                                loupeSnapshot = captureLoupeSnapshot()
                            }
                            dragScreenPoint = value.location
                            onDragVertex(index, value.location)
                        }
                        .onEnded { _ in
                            draggedVertexIndex = nil
                            dragScreenPoint = nil
                            loupeSnapshot = nil
                            onEndVertexDrag()
                        }
                )
        }
    }

    private var issuePinMarkers: some View {
        ForEach(Array(zip(visiblePins.indices, visiblePins)), id: \.1.id) { index, pin in
            let localPoint = pin.worldPoint - layoutOrigin
            let pt = viewportState.viewPoint(fromWorldPoint: localPoint, viewSize: canvasSize)
            Button {
                onTapIssuePin(pin)
            } label: {
                VStack(spacing: 2) {
                    Text("\(index + 1)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(pin.isDone ? Color.appSuccess : Color.appRisk, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .shadow(radius: 2)
                }
                .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .position(pt)
            .accessibilityIdentifier("cad-issue-pin-\(index)")
        }
    }

    private func snapIndicator(for snap: CADSnapTarget) -> some View {
        let pt = viewportState.viewPoint(fromWorldPoint: snap.point, viewSize: canvasSize)
        return ZStack {
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color.yellow, lineWidth: 2)
                .frame(width: 14, height: 14)
        }
        .position(pt)
        .allowsHitTesting(false)
    }
}

struct AppCADMagnifierLoupe: View {
    let backdrop: UIImage
    let canvasSize: CGSize
    let focusPoint: CGPoint
    let snapKind: CADSnapKind?

    private let loupeDiameter: CGFloat = 96
    private let magnification: CGFloat = 2.4

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Image(uiImage: backdrop)
                    .resizable()
                    .frame(
                        width: canvasSize.width * magnification,
                        height: canvasSize.height * magnification
                    )
                    .position(
                        x: loupeDiameter * 0.5 + (canvasSize.width * 0.5 - focusPoint.x) * magnification,
                        y: loupeDiameter * 0.5 + (canvasSize.height * 0.5 - focusPoint.y) * magnification
                    )

                Rectangle()
                    .fill(Color.yellow.opacity(0.9))
                    .frame(width: 16, height: 1.5)
                Rectangle()
                    .fill(Color.yellow.opacity(0.9))
                    .frame(width: 1.5, height: 16)
            }
            .frame(width: loupeDiameter, height: loupeDiameter)
            .clipShape(Circle())
            .overlay(Circle().stroke(snapKind == nil ? Color.white : Color.yellow, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)

            if let snapKind {
                Text(snapKind.localizedTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.yellow, in: Capsule())
            }
        }
    }
}
