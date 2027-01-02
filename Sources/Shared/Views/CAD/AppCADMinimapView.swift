import simd
import SwiftUI

struct AppCADMinimapView: View {
    let layout: CADLayoutSnapshot
    let viewportObserver: CADViewportObserver
    var thumbnail: UIImage?
    let isDarkBackground: Bool
    let onRecenter: (SIMD2<Double>) -> Void

    private let mapSize = CGSize(width: 118, height: 86)

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: mapSize.width, height: mapSize.height)
                    .clipped()
            }
            Canvas { context, size in
                let viewportState = viewportObserver.viewportState
                let canvasSize = viewportObserver.canvasSize
                let bounds = layout.boundsRect
                let pad: CGFloat = thumbnail == nil ? 6 : (6 * 0.90)
                let drawW = max(size.width - pad * 2, 1)
                let drawH = max(size.height - pad * 2, 1)
                let scale: CGFloat
                let originX: CGFloat
                let originY: CGFloat
                if thumbnail == nil {
                    scale = min(drawW / max(bounds.width, 1), drawH / max(bounds.height, 1))
                    originX = pad + (drawW - bounds.width * scale) * 0.5
                    originY = pad + (drawH - bounds.height * scale) * 0.5
                } else {
                    let fitted = CADViewportState.fitted(bounds: bounds, viewSize: size)
                    scale = CGFloat(fitted.pointsPerWorldUnit)
                    originX = size.width * 0.5 - CGFloat(fitted.center.x - bounds.minX) * scale
                    originY = size.height * 0.5 - CGFloat(bounds.maxY - fitted.center.y) * scale
                }

                func mapPoint(_ world: SIMD2<Double>) -> CGPoint {
                    let x = originX + (world.x - bounds.minX) * scale
                    let y = originY + (bounds.maxY - world.y) * scale
                    return CGPoint(x: x, y: y)
                }

                if thumbnail == nil {
                    let chunkStroke: Color = isDarkBackground ? .white.opacity(0.28) : .black.opacity(0.24)
                    let chunkFill: Color = isDarkBackground ? .white.opacity(0.08) : .black.opacity(0.06)
                    var chunksPath = Path()
                    for chunk in layout.chunks {
                        let topLeft = mapPoint(SIMD2<Double>(Double(chunk.minX), Double(chunk.maxY)))
                        let bottomRight = mapPoint(SIMD2<Double>(Double(chunk.maxX), Double(chunk.minY)))
                        let rect = CGRect(
                            x: min(topLeft.x, bottomRight.x),
                            y: min(topLeft.y, bottomRight.y),
                            width: max(abs(bottomRight.x - topLeft.x), 1),
                            height: max(abs(bottomRight.y - topLeft.y), 1)
                        )
                        chunksPath.addRect(rect)
                    }
                    context.fill(chunksPath, with: .color(chunkFill))
                    context.stroke(chunksPath, with: .color(chunkStroke), lineWidth: 0.7)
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
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        if thumbnail != nil {
            let fitted = CADViewportState.fitted(bounds: bounds, viewSize: mapSize)
            let world = fitted.worldPoint(fromViewPoint: pt, viewSize: mapSize)
            return SIMD2<Double>(
                min(max(world.x, bounds.minX), bounds.maxX),
                min(max(world.y, bounds.minY), bounds.maxY)
            )
        }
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
