import simd
import SwiftUI

struct AppCADMinimapView: View {
    let layout: CADLayoutSnapshot
    let viewportState: CADViewportState
    let canvasSize: CGSize
    let isDarkBackground: Bool
    let onRecenter: (SIMD2<Double>) -> Void

    private let mapSize = CGSize(width: 118, height: 86)

    var body: some View {
        Canvas { context, size in
            let bounds = layout.boundsRect
            let pad: CGFloat = 6
            let drawW = max(size.width - pad * 2, 1)
            let drawH = max(size.height - pad * 2, 1)
            let scale = min(drawW / max(bounds.width, 1), drawH / max(bounds.height, 1))
            let originX = pad + (drawW - bounds.width * scale) * 0.5
            let originY = pad + (drawH - bounds.height * scale) * 0.5

            func mapPoint(_ world: SIMD2<Double>) -> CGPoint {
                let x = originX + (world.x - bounds.minX) * scale
                let y = originY + (bounds.maxY - world.y) * scale
                return CGPoint(x: x, y: y)
            }

            let chunkStroke: Color = isDarkBackground ? .white.opacity(0.28) : .black.opacity(0.24)
            let chunkFill: Color = isDarkBackground ? .white.opacity(0.08) : .black.opacity(0.06)
            for chunk in layout.chunks {
                let topLeft = mapPoint(SIMD2<Double>(Double(chunk.minX), Double(chunk.maxY)))
                let bottomRight = mapPoint(SIMD2<Double>(Double(chunk.maxX), Double(chunk.minY)))
                let rect = CGRect(
                    x: min(topLeft.x, bottomRight.x),
                    y: min(topLeft.y, bottomRight.y),
                    width: max(abs(bottomRight.x - topLeft.x), 1),
                    height: max(abs(bottomRight.y - topLeft.y), 1)
                )
                context.fill(Path(rect), with: .color(chunkFill))
                context.stroke(Path(rect), with: .color(chunkStroke), lineWidth: 0.7)
            }

            let corners = [
                CGPoint(x: 0, y: 0),
                CGPoint(x: canvasSize.width, y: 0),
                CGPoint(x: canvasSize.width, y: canvasSize.height),
                CGPoint(x: 0, y: canvasSize.height)
            ].map { mapPoint(viewportState.worldPoint(fromViewPoint: $0, viewSize: canvasSize)) }

            var vpPath = Path()
            if let first = corners.first {
                vpPath.move(to: first)
                for pt in corners.dropFirst() {
                    vpPath.addLine(to: pt)
                }
                vpPath.closeSubpath()
                context.fill(vpPath, with: .color(Color.accentColor.opacity(0.18)))
                context.stroke(vpPath, with: .color(Color.accentColor), lineWidth: 1.5)
            }
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    onRecenter(worldPoint(forMapPoint: value.location))
                }
        )
        .accessibilityIdentifier("cad-preview-minimap")
    }

    private func worldPoint(forMapPoint pt: CGPoint) -> SIMD2<Double> {
        let bounds = layout.boundsRect
        let pad: CGFloat = 6
        let drawW = max(mapSize.width - pad * 2, 1)
        let drawH = max(mapSize.height - pad * 2, 1)
        let scale = min(drawW / max(bounds.width, 1), drawH / max(bounds.height, 1))
        let originX = pad + (drawW - bounds.width * scale) * 0.5
        let originY = pad + (drawH - bounds.height * scale) * 0.5
        let wx = bounds.minX + Double((pt.x - originX) / max(scale, 1e-9))
        let wy = bounds.maxY - Double((pt.y - originY) / max(scale, 1e-9))
        return SIMD2<Double>(
            min(max(wx, bounds.minX), bounds.maxX),
            min(max(wy, bounds.minY), bounds.maxY)
        )
    }
}
