import simd
import SwiftUI
import UIKit

struct CADSnapGlyphView: View {
    let kind: CADSnapKind
    var size: CGFloat = 16

    var body: some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize).insetBy(dx: 2, dy: 2)
            let midX = rect.midX
            let midY = rect.midY
            var path = Path()
            let strokeColor: Color
            switch kind {
            case .endpoint:
                strokeColor = .yellow
                path.addRect(rect)
            case .midpoint:
                strokeColor = .yellow
                path.move(to: CGPoint(x: midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            case .intersection:
                strokeColor = .yellow
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            case .perpendicular:
                strokeColor = .mint
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.move(to: CGPoint(x: midX, y: rect.minY))
                path.addLine(to: CGPoint(x: midX, y: rect.maxY))
                path.move(to: CGPoint(x: midX, y: midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            case .center:
                strokeColor = .yellow
                path.addEllipse(in: rect)
                let dot = CGRect(x: midX - 1.5, y: midY - 1.5, width: 3, height: 3)
                context.fill(Path(ellipseIn: dot), with: .color(.yellow))
            case .polar:
                strokeColor = .cyan
                path.move(to: CGPoint(x: rect.minX, y: midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: midY))
                path.move(to: CGPoint(x: midX, y: rect.minY))
                path.addLine(to: CGPoint(x: midX, y: rect.maxY))
            case .nearest:
                strokeColor = .orange
                path.move(to: CGPoint(x: midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: midY))
                path.addLine(to: CGPoint(x: midX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: midY))
                path.closeSubpath()
            }
            context.stroke(path, with: .color(strokeColor), lineWidth: 2.0)
        }
        .frame(width: size, height: size)
    }
}

struct AppCADMagnifierLoupe: View {
    let backdrop: UIImage
    let canvasSize: CGSize
    let focusPoint: CGPoint
    let snapKind: CADSnapKind?
    var readout: String?

    private let loupeDiameter: CGFloat = 112
    private let magnification: CGFloat = 2.8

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
                    .fill(crosshairColor.opacity(0.85))
                    .frame(width: 24, height: 1.2)
                Rectangle()
                    .fill(crosshairColor.opacity(0.85))
                    .frame(width: 1.2, height: 24)

                if let snapKind {
                    CADSnapGlyphView(kind: snapKind, size: 18)
                }
            }
            .frame(width: loupeDiameter, height: loupeDiameter)
            .clipShape(Circle())
            .overlay(Circle().stroke(crosshairColor, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.4), radius: 8, y: 2)

            if snapKind != nil || readout != nil {
                HStack(spacing: 5) {
                    if let snapKind {
                        Text(snapKind.localizedTitle)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(crosshairColor, in: Capsule())
                    }
                    if let readout, !readout.isEmpty {
                        Text(readout)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.78), in: Capsule())
                    }
                }
            }
        }
    }

    private var crosshairColor: Color {
        switch snapKind {
        case .perpendicular: return .mint
        case .polar: return .cyan
        case .nearest: return .orange
        case .some: return .yellow
        case .none: return .white
        }
    }
}
