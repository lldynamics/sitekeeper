import CoreGraphics
import Foundation
import simd
import UIKit

enum AppCADSnapshotCompositor {
    struct OverlayOptions {
        var viewport: CADViewportState
        var activeLayoutName: String
        var layoutOrigin: SIMD2<Double>
        var measurement: CADMeasurementState?
        var markups: [CADMarkupItem] = []
        var issuePins: [CADIssuePin]
        var highlightedPinID: UUID?
        var watermarkTitle: String?
    }

    static func composite(baseImage: UIImage, options: OverlayOptions) -> UIImage {
        let size = baseImage.size
        guard size.width > 1, size.height > 1 else { return baseImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(baseImage.scale, 1.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            baseImage.draw(in: CGRect(origin: .zero, size: size))
            let cg = ctx.cgContext
            if !options.markups.isEmpty {
                CADMarkupGeometry.drawMarkups(
                    options.markups,
                    activeLayoutName: options.activeLayoutName,
                    viewport: options.viewport,
                    viewSize: size,
                    in: cg
                )
            }
            if let measurement = options.measurement, !measurement.points.isEmpty {
                drawMeasurement(measurement, viewport: options.viewport, viewSize: size, in: cg)
            }
            let matchingPins = filteredPins(options.issuePins, layoutName: options.activeLayoutName)
            drawIssuePins(
                matchingPins,
                highlightedPinID: options.highlightedPinID,
                viewport: options.viewport,
                layoutOrigin: options.layoutOrigin,
                viewSize: size,
                in: cg
            )
            if let title = options.watermarkTitle, !title.isEmpty {
                drawWatermark(title, measurement: options.measurement, viewSize: size, in: cg)
            }
        }
    }

    private static func filteredPins(_ pins: [CADIssuePin], layoutName: String) -> [(Int, CADIssuePin)] {
        let matching = pins.filter { pin in
            pin.layoutName.isEmpty
                || pin.layoutName.localizedCaseInsensitiveCompare(layoutName) == .orderedSame
        }
        return matching.enumerated().map { ($0.offset + 1, $0.element) }
    }

    private static func drawMeasurement(
        _ measurement: CADMeasurementState,
        viewport: CADViewportState,
        viewSize: CGSize,
        in cg: CGContext
    ) {
        let viewPoints = measurement.points.map { viewport.viewPoint(fromWorldPoint: $0, viewSize: viewSize) }
        guard !viewPoints.isEmpty else { return }

        cg.saveGState()
        let path = UIBezierPath()
        path.move(to: viewPoints[0])
        for pt in viewPoints.dropFirst() { path.addLine(to: pt) }
        if measurement.mode == .area && viewPoints.count >= 3 {
            path.close()
            UIColor.systemCyan.withAlphaComponent(0.18).setFill()
            path.fill()
        }
        if viewPoints.count >= 2 {
            UIColor.systemCyan.setStroke()
            path.lineWidth = 2.4
            path.stroke()
        }

        let lengths = measurement.segmentWorldLengths
        if measurement.mode == .angle {
            if viewPoints.count >= 3, let degrees = measurement.angleDegrees {
                drawAngle(degrees, viewPoints: viewPoints, in: cg)
            }
        } else if viewPoints.count >= 2 {
            for idx in 0..<lengths.count {
                let a = viewPoints[idx]
                let b = viewPoints[(idx + 1) % viewPoints.count]
                let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                let label = CADMeasurementState.formatLength(
                    measurement.displayLength(ofSegmentAt: idx),
                    unit: measurement.unit
                )
                drawPillLabel(label, centeredAt: mid, in: cg)
            }
        }
        for pt in viewPoints {
            let dotRect = CGRect(x: pt.x - 5.5, y: pt.y - 5.5, width: 11, height: 11)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: dotRect).fill()
            UIColor.systemCyan.setStroke()
            let ring = UIBezierPath(ovalIn: dotRect)
            ring.lineWidth = 2.2
            ring.stroke()
        }
        cg.restoreGState()
    }

    private static func drawAngle(_ degrees: Double, viewPoints: [CGPoint], in cg: CGContext) {
        let vertex = viewPoints[1]
        let a = viewPoints[0]
        let c = viewPoints[2]
        let angA = atan2(a.y - vertex.y, a.x - vertex.x)
        let angC = atan2(c.y - vertex.y, c.x - vertex.x)
        var delta = angC - angA
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        let radius: CGFloat = 24
        let arc = UIBezierPath(
            arcCenter: vertex,
            radius: radius,
            startAngle: angA,
            endAngle: angA + delta,
            clockwise: delta >= 0
        )
        UIColor.systemCyan.setStroke()
        arc.lineWidth = 2.0
        arc.stroke()
        let midAngle = angA + delta * 0.5
        let labelCenter = CGPoint(
            x: vertex.x + cos(midAngle) * (radius + 20),
            y: vertex.y + sin(midAngle) * (radius + 20)
        )
        drawPillLabel(String(format: "%.1f°", degrees), centeredAt: labelCenter, in: cg)
    }

    private static func drawIssuePins(
        _ indexedPins: [(Int, CADIssuePin)],
        highlightedPinID: UUID?,
        viewport: CADViewportState,
        layoutOrigin: SIMD2<Double>,
        viewSize: CGSize,
        in cg: CGContext
    ) {
        guard !indexedPins.isEmpty else { return }
        let bounds = CGRect(origin: .zero, size: viewSize).insetBy(dx: -24, dy: -24)
        cg.saveGState()
        for (number, pin) in indexedPins {
            let localPt = pin.worldPoint - layoutOrigin
            let pt = viewport.viewPoint(fromWorldPoint: localPt, viewSize: viewSize)
            guard bounds.contains(pt) else { continue }
            let isHighlighted = highlightedPinID == pin.id
            if isHighlighted {
                let reticle = UIBezierPath(ovalIn: CGRect(x: pt.x - 22, y: pt.y - 22, width: 44, height: 44))
                UIColor.systemYellow.setStroke()
                reticle.lineWidth = 2.2
                reticle.stroke()
            }
            let radius: CGFloat = isHighlighted ? 13 : 11
            let circleRect = CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
            let fillColor = pin.isDone ? UIColor.systemGreen : (pin.review == .awaitingReview ? .systemOrange : .systemRed)
            fillColor.setFill()
            let circle = UIBezierPath(ovalIn: circleRect)
            circle.fill()
            UIColor.white.setStroke()
            circle.lineWidth = 1.8
            circle.stroke()

            let text = "\(number)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: isHighlighted ? 11 : 10),
                .foregroundColor: UIColor.white
            ]
            let textSize = text.size(withAttributes: attrs)
            text.draw(
                at: CGPoint(x: pt.x - textSize.width * 0.5, y: pt.y - textSize.height * 0.5),
                withAttributes: attrs
            )
        }
        cg.restoreGState()
    }

    private static func drawPillLabel(_ text: String, centeredAt center: CGPoint, in cg: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: UIColor.white
        ]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let pillRect = CGRect(
            x: center.x - size.width * 0.5 - 6,
            y: center.y - size.height * 0.5 - 2.5,
            width: size.width + 12,
            height: size.height + 5
        )
        cg.saveGState()
        UIColor.black.withAlphaComponent(0.76).setFill()
        UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height * 0.5).fill()
        ns.draw(
            at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 2.5),
            withAttributes: attrs
        )
        cg.restoreGState()
    }

    private static func drawWatermark(
        _ title: String,
        measurement: CADMeasurementState?,
        viewSize: CGSize,
        in cg: CGContext
    ) {
        var parts = [title, Formatters.displayNow()]
        if let measurement, !measurement.segmentWorldLengths.isEmpty {
            parts.append(measurement.formattedPrimaryResult)
        }
        let banner = parts.joined(separator: " · ") as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: UIColor.white
        ]
        let textSize = banner.size(withAttributes: attrs)
        let barHeight = textSize.height + 10
        let barRect = CGRect(x: 0, y: viewSize.height - barHeight, width: viewSize.width, height: barHeight)
        cg.saveGState()
        UIColor.black.withAlphaComponent(0.62).setFill()
        cg.fill(barRect)
        banner.draw(
            in: CGRect(x: 10, y: barRect.minY + 5, width: viewSize.width - 20, height: textSize.height),
            withAttributes: attrs
        )
        cg.restoreGState()
    }
}
