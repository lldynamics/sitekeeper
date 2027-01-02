import SwiftUI

enum PDFBlueprintToolMode: String, CaseIterable, Identifiable {
    case browse
    case calibrateScale
    case measureDistance
    case measureArea
    case redline
    case pinIssue

    var id: String { rawValue }

    var title: String {
        switch self {
        case .browse: return AppLocalization.string("pdf.blueprint.mode.browse")
        case .calibrateScale: return AppLocalization.string("pdf.blueprint.mode.scale")
        case .measureDistance: return AppLocalization.string("pdf.blueprint.mode.distance")
        case .measureArea: return AppLocalization.string("pdf.blueprint.mode.area")
        case .redline: return AppLocalization.string("pdf.blueprint.mode.redline")
        case .pinIssue: return AppLocalization.string("pdf.blueprint.mode.pin")
        }
    }

    var systemImage: String {
        switch self {
        case .browse: return "hand.draw"
        case .calibrateScale: return "ruler"
        case .measureDistance: return "point.topleft.down.to.point.bottomright.curvepath"
        case .measureArea: return "square.dashed"
        case .redline: return "scribble.variable"
        case .pinIssue: return "mappin.and.ellipse"
        }
    }
}

struct PDFBlueprintPinBadgeItem: Identifiable {
    let pin: PDFBlueprintIssuePin
    let number: Int
    var id: UUID { pin.id }
}

struct PDFBlueprintOverlayView: View {
    let pageIndex: Int
    let workspace: PDFBlueprintWorkspace
    let activeTool: PDFBlueprintToolMode
    let draftPoints: [PDFNormalizedPoint]
    let activeStrokePoints: [PDFNormalizedPoint]
    let activeStrokeColorHex: String
    let canvasSize: CGSize
    let onTapPin: (PDFBlueprintIssuePin) -> Void

    private var pageScale: PDFBlueprintPageScale? {
        workspace.scale(forPage: pageIndex)
    }

    private var pageStrokes: [PDFBlueprintStroke] {
        workspace.strokes.filter { $0.pageIndex == pageIndex }
    }

    private var pageMeasurements: [PDFBlueprintMeasurement] {
        workspace.measurements.filter { $0.pageIndex == pageIndex }
    }

    private var numberedPins: [PDFBlueprintPinBadgeItem] {
        let filtered = workspace.issuePins.filter { $0.pageIndex == pageIndex }
        return zip(filtered.indices, filtered).map { idx, pin in
            PDFBlueprintPinBadgeItem(pin: pin, number: idx + 1)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let shortSide = min(size.width, size.height)
                for stroke in pageStrokes {
                    drawPolyline(
                        stroke.points,
                        color: swiftUIColor(fromHex: stroke.colorHex),
                        lineWidth: max(2, CGFloat(stroke.lineWidthRatio) * shortSide),
                        closed: false,
                        fillColor: nil,
                        in: &context,
                        size: size
                    )
                }
                if activeStrokePoints.count >= 2 {
                    drawPolyline(
                        activeStrokePoints,
                        color: swiftUIColor(fromHex: activeStrokeColorHex),
                        lineWidth: max(2.5, 0.0045 * shortSide),
                        closed: false,
                        fillColor: nil,
                        in: &context,
                        size: size
                    )
                }
                for measurement in pageMeasurements {
                    let color: Color = measurement.kind == .area ? .teal : .blue
                    drawPolyline(
                        measurement.points,
                        color: color,
                        lineWidth: 2.2,
                        closed: measurement.kind == .area && measurement.points.count >= 3,
                        fillColor: measurement.kind == .area ? color.opacity(0.16) : nil,
                        in: &context,
                        size: size
                    )
                    drawVertices(measurement.points, color: color, in: &context, size: size)
                }
                if !draftPoints.isEmpty {
                    let draftColor: Color = activeTool == .calibrateScale ? .orange : (activeTool == .measureArea ? .teal : .blue)
                    drawPolyline(
                        draftPoints,
                        color: draftColor,
                        lineWidth: 2.5,
                        closed: activeTool == .measureArea && draftPoints.count >= 3,
                        fillColor: activeTool == .measureArea ? draftColor.opacity(0.12) : nil,
                        in: &context,
                        size: size
                    )
                    drawVertices(draftPoints, color: draftColor, in: &context, size: size)
                }
            }
            .allowsHitTesting(false)

            ForEach(pageMeasurements) { measurement in
                let text = measurement.formattedValue(using: pageScale) ?? AppLocalization.string("pdf.blueprint.uncalibrated")
                let anchor = centroidPoint(of: measurement.points, in: canvasSize)
                Text(measurement.label.isEmpty ? text : "\(measurement.label) \(text)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(measurement.kind == .area ? Color.teal : Color.blue, in: Capsule())
                    .position(anchor)
                    .allowsHitTesting(false)
            }

            ForEach(numberedPins) { item in
                let pos = CGPoint(
                    x: CGFloat(item.pin.point.x) * canvasSize.width,
                    y: CGFloat(item.pin.point.y) * canvasSize.height
                )
                Button {
                    onTapPin(item.pin)
                } label: {
                    Text("\(item.number)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.appOnRisk)
                        .frame(width: 24, height: 24)
                        .background(Color.appRisk, in: Circle())
                        .overlay(Circle().stroke(Color.appOnRisk, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .position(pos)
                .accessibilityLabel(item.pin.title.isEmpty ? AppLocalization.string("pdf.blueprint.pinLabel") : item.pin.title)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func drawPolyline(
        _ points: [PDFNormalizedPoint],
        color: Color,
        lineWidth: CGFloat,
        closed: Bool,
        fillColor: Color?,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard points.count >= 2 else { return }
        var path = Path()
        path.move(to: CGPoint(x: CGFloat(points[0].x) * size.width, y: CGFloat(points[0].y) * size.height))
        for pt in points.dropFirst() {
            path.addLine(to: CGPoint(x: CGFloat(pt.x) * size.width, y: CGFloat(pt.y) * size.height))
        }
        if closed { path.closeSubpath() }
        if let fillColor {
            context.fill(path, with: .color(fillColor))
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    private func drawVertices(
        _ points: [PDFNormalizedPoint],
        color: Color,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        for pt in points {
            let center = CGPoint(x: CGFloat(pt.x) * size.width, y: CGFloat(pt.y) * size.height)
            let dot = Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
            context.fill(dot, with: .color(color))
            context.stroke(dot, with: .color(.white), lineWidth: 1)
        }
    }

    private func centroidPoint(of points: [PDFNormalizedPoint], in size: CGSize) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let avgX = points.reduce(0.0) { $0 + $1.x } / Double(points.count)
        let avgY = points.reduce(0.0) { $0 + $1.y } / Double(points.count)
        return CGPoint(x: CGFloat(avgX) * size.width, y: CGFloat(avgY) * size.height)
    }

    private func swiftUIColor(fromHex hex: String) -> Color {
        Color(uiColor: PDFBlueprintRenderer.uiColor(fromHex: hex))
    }
}
