import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Stores normalized (0...1) freehand signature strokes independent of viewport size.
struct HandwrittenSignatureData: Equatable, Sendable {
    var strokes: [[CGPoint]] = []

    var isEmpty: Bool {
        strokes.allSatisfy { $0.count < 2 }
    }

    mutating func clear() {
        strokes.removeAll()
    }

    mutating func undoLastStroke() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
    }

#if canImport(UIKit)
    func renderImage(size: CGSize = CGSize(width: 480, height: 180), scale: CGFloat = 2.0) -> UIImage? {
        guard !isEmpty, size.width > 1, size.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1.0).cgColor)
            cg.setLineWidth(2.6)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in strokes where stroke.count >= 2 {
                let first = CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height)
                cg.move(to: first)
                for pt in stroke.dropFirst() {
                    cg.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
                }
                cg.strokePath()
            }
        }
    }
#endif
}

struct HandwrittenSignaturePadView: View {
    @Binding var signature: HandwrittenSignatureData
    @State private var activeStroke: [CGPoint] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(.secondarySystemGroupedBackground))
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color(.separator), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))

                    if signature.isEmpty && activeStroke.isEmpty {
                        Text(AppLocalization.string("signature_pad_placeholder"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }

                    Canvas { context, canvasSize in
                        let allStrokes = signature.strokes + (activeStroke.count >= 2 ? [activeStroke] : [])
                        for stroke in allStrokes where stroke.count >= 2 {
                            var path = Path()
                            path.move(to: CGPoint(x: stroke[0].x * canvasSize.width, y: stroke[0].y * canvasSize.height))
                            for pt in stroke.dropFirst() {
                                path.addLine(to: CGPoint(x: pt.x * canvasSize.width, y: pt.y * canvasSize.height))
                            }
                            context.stroke(
                                path,
                                with: .color(.primary),
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                            )
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard size.width > 1, size.height > 1 else { return }
                            let nx = min(max(value.location.x / size.width, 0), 1)
                            let ny = min(max(value.location.y / size.height, 0), 1)
                            let pt = CGPoint(x: nx, y: ny)
                            if let last = activeStroke.last,
                               hypot((pt.x - last.x) * size.width, (pt.y - last.y) * size.height) < 1.5 {
                                return
                            }
                            activeStroke.append(pt)
                        }
                        .onEnded { _ in
                            if activeStroke.count >= 2 {
                                signature.strokes.append(activeStroke)
                            }
                            activeStroke.removeAll()
                        }
                )
            }
            .frame(height: 148)

            HStack(spacing: 12) {
                Button(AppLocalization.string("signature_pad_undo")) {
                    signature.undoLastStroke()
                }
                .disabled(signature.strokes.isEmpty)

                Button(AppLocalization.string("signature_pad_clear"), role: .destructive) {
                    signature.clear()
                    activeStroke.removeAll()
                }
                .disabled(signature.isEmpty)

                Spacer()
            }
            .font(.caption)
            .buttonStyle(.borderless)
        }
    }
}
