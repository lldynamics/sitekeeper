import CoreGraphics
import simd
import SwiftUI
import UIKit

enum CADMarkupGeometry {
    private static let maxRevisionCloudEdgeSteps = 48
    private static let maxCachedCloudEntries = 128

    private struct CloudCacheKey: Hashable {
        let wHalf: Int
        let hHalf: Int
    }

    private final class RevisionCloudCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [CloudCacheKey: CGPath] = [:]

        func path(for key: CloudCacheKey, builder: () -> CGPath) -> CGPath {
            lock.lock()
            if let hit = entries[key] {
                lock.unlock()
                return hit
            }
            lock.unlock()

            let built = builder()
            lock.lock()
            if entries.count >= maxCachedCloudEntries {
                entries.removeAll(keepingCapacity: true)
            }
            entries[key] = built
            lock.unlock()
            return built
        }
    }

    private static let cloudCache = RevisionCloudCache()

    static func revisionCloudPath(in rect: CGRect) -> CGPath {
        guard !rect.isNull, !rect.isInfinite else { return CGMutablePath() }
        let normalized = rect.standardized
        let w = normalized.width
        let h = normalized.height
        guard normalized.minX.isFinite, normalized.minY.isFinite, w.isFinite, h.isFinite else {
            return CGMutablePath()
        }
        guard w > 4, h > 4 else {
            let path = CGMutablePath()
            path.addRect(normalized)
            return path
        }
        // Cache unit-origin cloud geometry keyed by half-point size so panning reuses paths.
        if w < 20_000, h < 20_000 {
            let key = CloudCacheKey(wHalf: Int((w * 2).rounded()), hHalf: Int((h * 2).rounded()))
            let originPath = cloudCache.path(for: key) {
                buildRevisionCloudPath(width: CGFloat(key.wHalf) * 0.5, height: CGFloat(key.hHalf) * 0.5)
            }
            var transform = CGAffineTransform(translationX: normalized.minX, y: normalized.minY)
            return originPath.copy(using: &transform) ?? originPath
        }
        let originPath = buildRevisionCloudPath(width: w, height: h)
        var transform = CGAffineTransform(translationX: normalized.minX, y: normalized.minY)
        return originPath.copy(using: &transform) ?? originPath
    }

    private static func buildRevisionCloudPath(width w: CGFloat, height h: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let normalized = CGRect(x: 0, y: 0, width: w, height: h)
        let targetArc: CGFloat = min(max(min(w, h) * 0.26, 12), 24)
        let perimeterPoints = perimeterVertices(for: normalized, step: targetArc)
        guard perimeterPoints.count >= 2 else {
            path.addRect(normalized)
            return path
        }
        path.move(to: perimeterPoints[0])
        for i in 0..<perimeterPoints.count {
            let a = perimeterPoints[i]
            let b = perimeterPoints[(i + 1) % perimeterPoints.count]
            let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
            let dx = b.x - a.x
            let dy = b.y - a.y
            let bulge: CGFloat = 0.48
            // Outward normal for clockwise screen-space perimeter
            let ctrl = CGPoint(x: mid.x + dy * bulge, y: mid.y - dx * bulge)
            path.addQuadCurve(to: b, control: ctrl)
        }
        path.closeSubpath()
        return path.copy() ?? path
    }

    private static func perimeterVertices(for rect: CGRect, step: CGFloat) -> [CGPoint] {
        guard step.isFinite, step > 0 else { return [] }
        let rawH = (Double(rect.width) / Double(step)).rounded()
        let rawV = (Double(rect.height) / Double(step)).rounded()
        guard rawH.isFinite, rawV.isFinite else { return [] }
        let maxSteps = Double(maxRevisionCloudEdgeSteps)
        let hSteps = Int(min(max(rawH, 2.0), maxSteps))
        let vSteps = Int(min(max(rawV, 2.0), maxSteps))
        var pts: [CGPoint] = []
        pts.reserveCapacity((hSteps + vSteps) * 2)
        for i in 0..<hSteps {
            let t = CGFloat(i) / CGFloat(hSteps)
            pts.append(CGPoint(x: rect.minX + rect.width * t, y: rect.minY))
        }
        for i in 0..<vSteps {
            let t = CGFloat(i) / CGFloat(vSteps)
            pts.append(CGPoint(x: rect.maxX, y: rect.minY + rect.height * t))
        }
        for i in 0..<hSteps {
            let t = CGFloat(i) / CGFloat(hSteps)
            pts.append(CGPoint(x: rect.maxX - rect.width * t, y: rect.maxY))
        }
        for i in 0..<vSteps {
            let t = CGFloat(i) / CGFloat(vSteps)
            pts.append(CGPoint(x: rect.minX, y: rect.maxY - rect.height * t))
        }
        return pts
    }

    static func arrowHeadWings(from start: CGPoint, to end: CGPoint, length: CGFloat = 14) -> (CGPoint, CGPoint)? {
        let angle = atan2(end.y - start.y, end.x - start.x)
        guard hypot(end.x - start.x, end.y - start.y) > 4 else { return nil }
        let spread: CGFloat = .pi / 6.5
        let left = CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread))
        let right = CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))
        return (left, right)
    }

    static func projectedPath(_ item: CADMarkupItem, viewport: CADViewportState, size: CGSize) -> CGPath? {
        guard let first = item.points.first?.simd, let last = item.points.last?.simd,
              first.x.isFinite, first.y.isFinite, last.x.isFinite, last.y.isFinite else { return nil }
        let left = min(first.x, last.x), right = max(first.x, last.x)
        let top = max(first.y, last.y), bottom = min(first.y, last.y)
        let origin = viewport.viewPoint(fromWorldPoint: [left, top], viewSize: size)
        let x = viewport.viewPoint(fromWorldPoint: [right, top], viewSize: size)
        let y = viewport.viewPoint(fromWorldPoint: [left, bottom], viewSize: size)
        let width = hypot(x.x - origin.x, x.y - origin.y)
        let height = hypot(y.x - origin.x, y.y - origin.y)
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        var transform = CGAffineTransform(
            a: (x.x - origin.x) / width, b: (x.y - origin.y) / width,
            c: (y.x - origin.x) / height, d: (y.y - origin.y) / height,
            tx: origin.x, ty: origin.y
        )
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let shape = item.tool == .cloud ? revisionCloudPath(in: rect) : CGPath(rect: rect, transform: nil)
        return shape.copy(using: &transform)
    }

    static func drawMarkups(
        _ items: [CADMarkupItem],
        activeLayoutName: String,
        viewport: CADViewportState,
        viewSize: CGSize,
        in cg: CGContext
    ) {
        let visible = items.filter {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }
        guard !visible.isEmpty else { return }
        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        for item in visible {
            drawMarkupItem(item, viewport: viewport, viewSize: viewSize, in: cg)
        }
        cg.restoreGState()
    }

    private static func drawMarkupItem(
        _ item: CADMarkupItem,
        viewport: CADViewportState,
        viewSize: CGSize,
        in cg: CGContext
    ) {
        let pts = item.points.map { viewport.viewPoint(fromWorldPoint: $0.simd, viewSize: viewSize) }
        guard !pts.isEmpty else { return }
        let color = item.color.uiColor.withAlphaComponent(item.opacity ?? 1)
        let lineWidth = CGFloat(item.lineWidth)
        color.setStroke()
        cg.setLineWidth(lineWidth)

        switch item.tool {
        case .freehand:
            guard pts.count >= 2 else { return }
            cg.beginPath()
            cg.move(to: pts[0])
            for pt in pts.dropFirst() { cg.addLine(to: pt) }
            cg.strokePath()
        case .arrow:
            drawArrow(pts, in: cg)
        case .rectangle, .cloud:
            guard let path = projectedPath(item, viewport: viewport, size: viewSize) else { return }
            color.withAlphaComponent(item.tool == .cloud ? 0.08 : 0.10).setFill()
            cg.addPath(path)
            cg.drawPath(using: .fillStroke)
        case .text:
            guard let anchor = pts.first, !item.text.isEmpty else { return }
            drawTextBadge(item.text, color: color, at: anchor, in: cg)
        }
    }

    private static func drawArrow(_ pts: [CGPoint], in cg: CGContext) {
        guard let first = pts.first, let last = pts.last, pts.count >= 2 else { return }
        cg.beginPath()
        cg.move(to: first)
        cg.addLine(to: last)
        if let (left, right) = arrowHeadWings(from: first, to: last) {
            cg.move(to: left)
            cg.addLine(to: last)
            cg.addLine(to: right)
        }
        cg.strokePath()
    }

    private static func drawTextBadge(_ text: String, color: UIColor, at anchor: CGPoint, in cg: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 11.5),
            .foregroundColor: UIColor.white
        ]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let pill = CGRect(
            x: anchor.x - size.width * 0.5 - 8,
            y: anchor.y - size.height * 0.5 - 4,
            width: size.width + 16,
            height: size.height + 8
        )
        cg.saveGState()
        color.withAlphaComponent(0.92).setFill()
        UIBezierPath(roundedRect: pill, cornerRadius: 6).fill()
        ns.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 4), withAttributes: attrs)
        cg.restoreGState()
    }
}

struct AppCADMarkupOverlay: View {
    let viewportObserver: CADViewportObserver
    let activeLayoutName: String
    let items: [CADMarkupItem]
    let draftItem: CADMarkupItem?

    private var activeItems: [CADMarkupItem] {
        var list = items.filter {
            $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        }
        if let draftItem { list.append(draftItem) }
        return list
    }

    var body: some View {
        let renderItems = activeItems
        if !renderItems.isEmpty {
            let canvasSize = viewportObserver.canvasSize
            let viewportState = viewportObserver.viewportState
            if canvasSize.width > 1, canvasSize.height > 1 {
                ZStack {
                    Canvas { context, _ in
                        for item in renderItems where item.tool != .text {
                            drawVectorItem(item, viewportState: viewportState, canvasSize: canvasSize, in: &context)
                        }
                    }
                    ForEach(renderItems.filter { $0.tool == .text && !$0.text.isEmpty }) { item in
                        if let first = item.points.first {
                            let pt = viewportState.viewPoint(fromWorldPoint: first.simd, viewSize: canvasSize)
                            Text(item.text)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(item.color.swiftUIColor.opacity(0.92 * (item.opacity ?? 1)), in: RoundedRectangle(cornerRadius: 6))
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                                .position(pt)
                        }
                    }
                }
                .frame(width: canvasSize.width, height: canvasSize.height)
                .allowsHitTesting(false)
            }
        }
    }

    private func drawVectorItem(
        _ item: CADMarkupItem,
        viewportState: CADViewportState,
        canvasSize: CGSize,
        in context: inout GraphicsContext
    ) {
        let pts = item.points.map { viewportState.viewPoint(fromWorldPoint: $0.simd, viewSize: canvasSize) }
        guard pts.count >= 2 else { return }
        let color = item.color.swiftUIColor.opacity(item.opacity ?? 1)
        let style = StrokeStyle(lineWidth: CGFloat(item.lineWidth), lineCap: .round, lineJoin: .round)

        switch item.tool {
        case .freehand:
            var path = Path()
            path.move(to: pts[0])
            for pt in pts.dropFirst() { path.addLine(to: pt) }
            context.stroke(path, with: .color(color), style: style)
        case .arrow:
            var path = Path()
            path.move(to: pts[0])
            path.addLine(to: pts[pts.count - 1])
            if let (left, right) = CADMarkupGeometry.arrowHeadWings(from: pts[0], to: pts[pts.count - 1]) {
                path.move(to: left)
                path.addLine(to: pts[pts.count - 1])
                path.addLine(to: right)
            }
            context.stroke(path, with: .color(color), style: style)
        case .rectangle, .cloud:
            guard let projected = CADMarkupGeometry.projectedPath(item, viewport: viewportState, size: canvasSize) else { return }
            let path = Path(projected)
            context.fill(path, with: .color(color.opacity(item.tool == .cloud ? 0.08 : 0.10)))
            context.stroke(path, with: .color(color), style: style)
        case .text:
            break
        }
    }
}

struct AppCADMarkupToolbar: View {
    @Binding var selectedTool: CADMarkupTool
    @Binding var selectedColor: CADMarkupColor
    let markupCount: Int
    let onUndo: () -> Void
    let onClear: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(CADMarkupTool.allCases, id: \.self) { tool in
                    Button {
                        selectedTool = tool
                        AppHaptics.impact(.light, intensity: 0.65)
                    } label: {
                        Image(systemName: tool.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(selectedTool == tool ? .white : .primary)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                selectedTool == tool ? selectedColor.swiftUIColor : Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.localizedTitle)
                    .accessibilityAddTraits(selectedTool == tool ? .isSelected : [])
                }
                Spacer(minLength: 4)
                Button {
                    AppHaptics.impact(.light)
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalization.string("关闭"))
            }

            CADAdaptiveToolRow {
                HStack(spacing: 2) {
                    ForEach(CADMarkupColor.allCases, id: \.self) { color in
                        Button {
                            AppHaptics.impact(.light)
                            selectedColor = color
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: selectedColor == color ? 2 : 0)
                                        .padding(-2)
                                )
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(color.localizedTitle)
                        .accessibilityAddTraits(selectedColor == color ? .isSelected : [])
                        .accessibilityIdentifier("cad-markup-color-\(color.rawValue)")
                    }
                }
                if markupCount > 0 {
                    Button {
                        AppHaptics.impact(.light)
                        onUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(AppLocalization.string("撤销"))
                    Button {
                        AppHaptics.impact(.light)
                        onClear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(AppLocalization.string("清空"))
                }
                Spacer(minLength: 4)
                Text(AppLocalization.string("cad_markup_two_finger_hint"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cad-markup-toolbar")
    }
}
