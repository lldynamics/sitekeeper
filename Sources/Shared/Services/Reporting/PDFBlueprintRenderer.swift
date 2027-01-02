import Foundation
import PDFKit
import UIKit

// Serializing rasterization bounds memory even when PDFKit is still drawing a cancelled page.
actor PDFBlueprintPreviewRenderer {
    static let shared = PDFBlueprintPreviewRenderer()

    struct Preview: Sendable {
        let image: UIImage
        let pageSize: CGSize
        let pageCount: Int
        let index: Int
    }

    func render(url: URL, pageIndex: Int) -> Preview? {
        guard !Task.isCancelled else { return nil }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        let index = min(max(pageIndex, 0), document.pageCount - 1)
        guard let page = document.page(at: index), !Task.isCancelled,
              let size = PDFBlueprintRenderer.displaySize(for: page) else { return nil }
        let scale = min(2000 / max(size.width, size.height), 3)
        let pixels = CGSize(width: max(1, min(2000, ceil(size.width * scale))),
                            height: max(1, min(2000, ceil(size.height * scale))))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            PDFBlueprintRenderer.draw(page, in: context.cgContext, size: pixels, scale: scale)
        }
        guard !Task.isCancelled else { return nil }
        return Preview(image: image, pageSize: size, pageCount: document.pageCount, index: index)
    }
}

enum PDFBlueprintRenderer {
    static func displaySize(for page: PDFPage) -> CGSize? {
        let box = page.bounds(for: .cropBox)
        guard box.width.isFinite, box.height.isFinite, !box.isEmpty else { return nil }
        return page.rotation.isMultiple(of: 180) ? box.size : CGSize(width: box.height, height: box.width)
    }

    static func draw(_ page: PDFPage, in ctx: CGContext, size: CGSize, scale: CGFloat = 1) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: scale, y: -scale)
        // PDFKit applies /Rotate and the crop origin itself. Annotations use displayed coordinates.
        page.draw(with: .cropBox, to: ctx)
    }

    static func exportAnnotatedPDF(
        sourceURL: URL,
        workspace: PDFBlueprintWorkspace
    ) -> Data? {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: sourceURL), let first = document.page(at: 0),
              let firstSize = displaySize(for: first) else { return nil }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: firstSize))
        var complete = true
        let data = renderer.pdfData { pdfContext in
            for pageIndex in 0..<document.pageCount {
                guard !Task.isCancelled, let page = document.page(at: pageIndex),
                      let size = displaySize(for: page) else {
                    complete = false
                    return
                }
                pdfContext.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                draw(page, in: pdfContext.cgContext, size: size)
                drawAnnotations(on: pageIndex, pageSize: size, workspace: workspace, in: pdfContext.cgContext)
            }
        }
        return complete ? data : nil
    }

    private static func drawAnnotations(
        on pageIndex: Int,
        pageSize: CGSize,
        workspace: PDFBlueprintWorkspace,
        in ctx: CGContext
    ) {
        let scale = workspace.scale(forPage: pageIndex)
        let shortSide = min(pageSize.width, pageSize.height)

        for stroke in workspace.strokes where stroke.pageIndex == pageIndex {
            drawStroke(stroke, pageSize: pageSize, shortSide: shortSide, in: ctx)
        }
        for measurement in workspace.measurements where measurement.pageIndex == pageIndex {
            drawMeasurement(measurement, scale: scale, pageSize: pageSize, shortSide: shortSide, in: ctx)
        }
        let pins = workspace.issuePins.filter { $0.pageIndex == pageIndex }
        for (offset, pin) in pins.enumerated() {
            drawIssuePin(pin, number: offset + 1, pageSize: pageSize, shortSide: shortSide, in: ctx)
        }
    }

    private static func drawStroke(
        _ stroke: PDFBlueprintStroke,
        pageSize: CGSize,
        shortSide: CGFloat,
        in ctx: CGContext
    ) {
        guard stroke.points.count >= 2 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(uiColor(fromHex: stroke.colorHex).cgColor)
        ctx.setLineWidth(max(1.5, CGFloat(stroke.lineWidthRatio) * shortSide))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let first = cgPoint(stroke.points[0], in: pageSize)
        ctx.move(to: first)
        for pt in stroke.points.dropFirst() {
            ctx.addLine(to: cgPoint(pt, in: pageSize))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawMeasurement(
        _ measurement: PDFBlueprintMeasurement,
        scale: PDFBlueprintPageScale?,
        pageSize: CGSize,
        shortSide: CGFloat,
        in ctx: CGContext
    ) {
        guard measurement.points.count >= 2 else { return }
        let cgPoints = measurement.points.map { cgPoint($0, in: pageSize) }
        let strokeColor = measurement.kind == .area
            ? UIColor(red: 0.08, green: 0.52, blue: 0.44, alpha: 1)
            : UIColor(red: 0.11, green: 0.46, blue: 0.85, alpha: 1)

        ctx.saveGState()
        if measurement.kind == .area, cgPoints.count >= 3 {
            ctx.beginPath()
            ctx.move(to: cgPoints[0])
            for pt in cgPoints.dropFirst() { ctx.addLine(to: pt) }
            ctx.closePath()
            ctx.setFillColor(strokeColor.withAlphaComponent(0.16).cgColor)
            ctx.fillPath()
        }
        ctx.beginPath()
        ctx.move(to: cgPoints[0])
        for pt in cgPoints.dropFirst() { ctx.addLine(to: pt) }
        if measurement.kind == .area, cgPoints.count >= 3 { ctx.closePath() }
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(max(1.6, shortSide * 0.0028))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        let dotRadius = max(2.5, shortSide * 0.0045)
        ctx.setFillColor(strokeColor.cgColor)
        for pt in cgPoints {
            ctx.fillEllipse(in: CGRect(x: pt.x - dotRadius, y: pt.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
        }
        ctx.restoreGState()

        let valueText = measurement.formattedValue(using: scale) ?? AppLocalization.string("pdf.blueprint.uncalibrated")
        let badgeText = measurement.label.isEmpty ? valueText : "\(measurement.label): \(valueText)"
        let anchor = centroid(of: cgPoints)
        drawPillLabel(badgeText, at: anchor, background: strokeColor, shortSide: shortSide, in: ctx)
    }

    private static func drawIssuePin(
        _ pin: PDFBlueprintIssuePin,
        number: Int,
        pageSize: CGSize,
        shortSide: CGFloat,
        in ctx: CGContext
    ) {
        let center = cgPoint(pin.point, in: pageSize)
        let radius = max(9, shortSide * 0.015)
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.setFillColor(UIColor(red: 0.85, green: 0.21, blue: 0.18, alpha: 1).cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: circleRect)
        ctx.restoreGState()

        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: max(8, radius * 0.95)),
            .foregroundColor: UIColor.white
        ]
        let numStr = "\(number)" as NSString
        let numSize = numStr.size(withAttributes: numAttrs)
        numStr.draw(
            at: CGPoint(x: center.x - numSize.width / 2, y: center.y - numSize.height / 2),
            withAttributes: numAttrs
        )

        if !pin.title.isEmpty {
            let trimmed = String(pin.title.prefix(20))
            drawPillLabel(
                trimmed,
                at: CGPoint(x: center.x, y: center.y + radius + 11),
                background: UIColor(red: 0.85, green: 0.21, blue: 0.18, alpha: 0.92),
                shortSide: shortSide,
                in: ctx
            )
        }
    }

    private static func drawPillLabel(
        _ text: String,
        at center: CGPoint,
        background: UIColor,
        shortSide: CGFloat,
        in ctx: CGContext
    ) {
        let fontSize = max(8.5, min(12, shortSide * 0.016))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: UIColor.white
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attrs)
        let padX: CGFloat = 5
        let padY: CGFloat = 2.5
        let rect = CGRect(
            x: center.x - textSize.width / 2 - padX,
            y: center.y - textSize.height / 2 - padY,
            width: textSize.width + padX * 2,
            height: textSize.height + padY * 2
        )
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 4)
        ctx.saveGState()
        ctx.setFillColor(background.cgColor)
        ctx.addPath(path.cgPath)
        ctx.fillPath()
        ctx.restoreGState()
        nsText.draw(at: CGPoint(x: rect.minX + padX, y: rect.minY + padY), withAttributes: attrs)
    }

    private static func cgPoint(_ normalized: PDFNormalizedPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(normalized.x) * size.width, y: CGFloat(normalized.y) * size.height)
    }

    private static func centroid(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sumX = points.reduce(0) { $0 + $1.x }
        let sumY = points.reduce(0) { $0 + $1.y }
        return CGPoint(x: sumX / CGFloat(points.count), y: sumY / CGFloat(points.count))
    }

    static func uiColor(fromHex hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&rgb) else {
            return .systemRed
        }
        return UIColor(
            red: CGFloat((rgb & 0xFF0000) >> 16) / 255,
            green: CGFloat((rgb & 0x00FF00) >> 8) / 255,
            blue: CGFloat(rgb & 0x0000FF) / 255,
            alpha: 1
        )
    }
}
