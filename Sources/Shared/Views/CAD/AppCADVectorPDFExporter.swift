import Foundation
import simd
import UIKit

enum CADVectorPaperSize: String, CaseIterable, Sendable {
    case a4
    case a3
    case a1

    /// Landscape dimensions in PDF points (72 pt/in).
    var pageSizePoints: CGSize {
        switch self {
        case .a4: return CGSize(width: 841.89, height: 595.28)
        case .a3: return CGSize(width: 1190.55, height: 841.89)
        case .a1: return CGSize(width: 2383.94, height: 1683.78)
        }
    }

    var label: String {
        switch self {
        case .a4: return "A4"
        case .a3: return "A3"
        case .a1: return "A1"
        }
    }
}

enum CADVectorPlotScale: String, CaseIterable, Sendable {
    case fit
    case s50
    case s100
    case s200

    var denominator: Double? {
        switch self {
        case .fit: return nil
        case .s50: return 50.0
        case .s100: return 100.0
        case .s200: return 200.0
        }
    }

    var label: String {
        switch self {
        case .fit: return AppLocalization.string("自适应")
        case .s50: return "1:50"
        case .s100: return "1:100"
        case .s200: return "1:200"
        }
    }
}

enum AppCADVectorPDFExporter {
    struct Options: Sendable {
        var drawingTitle: String
        var paper: CADVectorPaperSize = .a3
        var plotScale: CADVectorPlotScale = .fit
        var insunits: Int16 = 4
        var calibrationFactor: Double = 1.0
        var scaleVerified: Bool? = nil
        var visibleLayers: Set<UInt16>
        var fadedLayers: Set<UInt16> = []
        var lineWeightEnabled: Bool = true
        var markups: [CADMarkupItem] = []
        var issuePins: [CADIssuePin] = []
    }

    static func plotWarning(layout: CADLayoutSnapshot, options: Options) -> String? {
        guard let divisor = options.plotScale.denominator else { return nil }
        let known = (1...10).contains(options.insunits) || [13, 14, 21].contains(options.insunits)
        guard options.scaleVerified ?? (known && layout.isModelSpace),
              options.calibrationFactor > 0, options.calibrationFactor.isFinite else {
            return AppLocalization.string("cad_scope_units")
        }
        let scale = CADMeasurementUnit.millimeters.convert(worldLength: 1, insunits: options.insunits,
                                                           calibrationFactor: options.calibrationFactor) / divisor * (72 / 25.4)
        let plot = plotRect(options.paper)
        guard layout.boundsRect.width * scale <= plot.width, layout.boundsRect.height * scale <= plot.height
        else { return AppLocalization.string("cad.plot.overflow") }
        return nil
    }

    private static func plotRect(_ paper: CADVectorPaperSize) -> CGRect {
        let size = paper.pageSizePoints
        return CGRect(x: 28, y: 28, width: size.width - 56, height: size.height - 90)
    }

    static func buildPDF(layout: CADLayoutSnapshot, options: Options) -> Data {
        guard plotWarning(layout: layout, options: options) == nil else { return Data() }
        let pageSize = options.paper.pageSizePoints
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        let margin: CGFloat = 28
        let footerH: CGFloat = 34
        let plotRect = plotRect(options.paper)

        let viewport = plotViewport(layout: layout, options: options, plotRect: plotRect)
        let ptsPerWorld = viewport.pointsPerWorldUnit
        let scaleDescription = options.plotScale.label
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext

            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(pageBounds)

            // Clip geometry to plot area.
            cg.saveGState()
            cg.clip(to: plotRect)
            let localTransform = { (wx: Double, wy: Double) -> CGPoint in
                let p = viewport.viewPoint(fromWorldPoint: SIMD2<Double>(wx, wy), viewSize: plotRect.size)
                return CGPoint(x: plotRect.minX + p.x, y: plotRect.minY + p.y)
            }

            drawTriangles(layout: layout, options: options, wipeoutPass: false, map: localTransform, in: cg)
            drawLines(layout: layout, options: options, ptsPerWorld: ptsPerWorld, map: localTransform, in: cg)
            drawTriangles(layout: layout, options: options, wipeoutPass: true, map: localTransform, in: cg)
            drawTexts(layout: layout, options: options, ptsPerWorld: ptsPerWorld, map: localTransform, in: cg)

            drawAnnotations(layout: layout, options: options, viewport: viewport, plotRect: plotRect, in: cg)
            cg.restoreGState()

            // Engineering border & title strip.
            cg.setStrokeColor(UIColor(white: 0.2, alpha: 1.0).cgColor)
            cg.setLineWidth(1.0)
            cg.stroke(plotRect)

            let footerRect = CGRect(x: margin, y: plotRect.maxY, width: plotRect.width, height: footerH)
            cg.stroke(footerRect)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let titleText = "\(options.drawingTitle)  ·  \(layout.name)  ·  \(options.paper.label)  ·  \(scaleDescription)  ·  \(formatter.string(from: Date()))"
            (titleText as NSString).draw(
                in: footerRect.insetBy(dx: 10, dy: 9),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: UIColor(white: 0.12, alpha: 1.0)
                ]
            )
        }
    }

    private static func plotViewport(layout: CADLayoutSnapshot, options: Options, plotRect: CGRect) -> CADViewportState {
        let bounds = layout.boundsRect
        let ptsPerWorld: Double
        if let denom = options.plotScale.denominator {
            // Convert 1 world unit -> millimeters -> paper mm -> PDF points (72 / 25.4).
            let mmPerWorldUnit = CADMeasurementUnit.millimeters.convert(
                worldLength: 1.0,
                insunits: options.insunits,
                calibrationFactor: options.calibrationFactor
            )
            ptsPerWorld = (mmPerWorldUnit / denom) * (72.0 / 25.4)
        } else {
            ptsPerWorld = max(
                min(Double(plotRect.width) * 0.94 / max(bounds.width, 1e-4),
                    Double(plotRect.height) * 0.94 / max(bounds.height, 1e-4)),
                1e-6
            )
        }

        return CADViewportState(
            center: SIMD2<Double>(Double(bounds.midX), Double(bounds.midY)),
            pointsPerWorldUnit: ptsPerWorld,
            rotationRadians: 0.0,
            isFitted: options.plotScale == .fit
        )
    }
}

extension AppCADVectorPDFExporter {
    private static func drawAnnotations(
        layout: CADLayoutSnapshot, options: Options, viewport: CADViewportState, plotRect: CGRect, in cg: CGContext
    ) {
        if !options.markups.isEmpty || !options.issuePins.isEmpty {
            cg.saveGState()
            cg.translateBy(x: plotRect.minX, y: plotRect.minY)
            if !options.markups.isEmpty {
                CADMarkupGeometry.drawMarkups(
                    options.markups,
                    activeLayoutName: layout.name,
                    viewport: viewport,
                    viewSize: plotRect.size,
                    in: cg
                )
            }
            if !options.issuePins.isEmpty {
                let matching = options.issuePins.filter {
                    $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(layout.name) == .orderedSame
                }.enumerated().map { ($0.offset + 1, $0.element) }
                for (num, pin) in matching {
                    let local = pin.worldPoint - SIMD2<Double>(layout.originX, layout.originY)
                    let pt = viewport.viewPoint(fromWorldPoint: local, viewSize: plotRect.size)
                    guard pt.x >= -16, pt.x <= plotRect.width + 16, pt.y >= -16, pt.y <= plotRect.height + 16 else { continue }
                    let badge = CGRect(x: pt.x - 8, y: pt.y - 8, width: 16, height: 16)
                    cg.setFillColor((pin.isDone ? UIColor.systemGreen : UIColor.systemRed).cgColor)
                    cg.fillEllipse(in: badge)
                    cg.setStrokeColor(UIColor.white.cgColor)
                    cg.setLineWidth(1.0)
                    cg.strokeEllipse(in: badge)
                    let label = "\(num)" as NSString
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 8),
                        .foregroundColor: UIColor.white
                    ]
                    let sz = label.size(withAttributes: attrs)
                    label.draw(at: CGPoint(x: pt.x - sz.width * 0.5, y: pt.y - sz.height * 0.5), withAttributes: attrs)
                }
            }
            cg.restoreGState()
        }
    }

    private static func drawTriangles(
        layout: CADLayoutSnapshot,
        options: Options,
        wipeoutPass: Bool,
        map: (Double, Double) -> CGPoint,
        in cg: CGContext
    ) {
        let triStride = 20
        let triCount = min(layout.triCount, layout.triData.count / triStride)
        guard triCount >= 3 else { return }
        layout.triData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var i = 0
            while i + 2 < triCount {
                let p0 = base.advanced(by: i * triStride)
                let flags = UInt16(littleEndian: p0.loadUnaligned(fromByteOffset: 18, as: UInt16.self))
                let isWipeout = (flags & 1) != 0
                guard isWipeout == wipeoutPass else { i += 3
                continue }
                let layerIdx = UInt16(littleEndian: p0.loadUnaligned(fromByteOffset: 16, as: UInt16.self))
                guard options.visibleLayers.contains(layerIdx) else { i += 3
                continue }
                if isWipeout {
                    cg.setFillColor(UIColor.white.cgColor)
                } else {
                    let colorPacked = UInt32(littleEndian: p0.loadUnaligned(fromByteOffset: 12, as: UInt32.self))
                    let alpha: CGFloat = options.fadedLayers.contains(layerIdx) ? 0.18 : 0.72
                    cg.setFillColor(cgColor(fromPackedRGBA: colorPacked, alphaScale: alpha))
                }
                let p1 = base.advanced(by: (i + 1) * triStride)
                let p2 = base.advanced(by: (i + 2) * triStride)
                let a = map(Double(p0.loadUnaligned(fromByteOffset: 0, as: Float.self)), Double(p0.loadUnaligned(fromByteOffset: 4, as: Float.self)))
                let b = map(Double(p1.loadUnaligned(fromByteOffset: 0, as: Float.self)), Double(p1.loadUnaligned(fromByteOffset: 4, as: Float.self)))
                let c = map(Double(p2.loadUnaligned(fromByteOffset: 0, as: Float.self)), Double(p2.loadUnaligned(fromByteOffset: 4, as: Float.self)))
                cg.beginPath()
                cg.move(to: a)
                cg.addLine(to: b)
                cg.addLine(to: c)
                cg.closePath()
                cg.fillPath()
                i += 3
            }
        }
    }

    private static func drawLines(
        layout: CADLayoutSnapshot,
        options: Options,
        ptsPerWorld: Double,
        map: (Double, Double) -> CGPoint,
        in cg: CGContext
    ) {
        let stride = CADLineLayout.stride
        let count = min(layout.lineCount, layout.lineData.count / stride)
        guard count > 0 else { return }
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for i in 0..<count {
                let p = base.advanced(by: i * stride)
                let layerIdx = UInt16(littleEndian: p.loadUnaligned(fromByteOffset: 28, as: UInt16.self))
                guard options.visibleLayers.contains(layerIdx) else { continue }
                let x0 = Double(p.loadUnaligned(fromByteOffset: 0, as: Float.self))
                let y0 = Double(p.loadUnaligned(fromByteOffset: 4, as: Float.self))
                let x1 = Double(p.loadUnaligned(fromByteOffset: 8, as: Float.self))
                let y1 = Double(p.loadUnaligned(fromByteOffset: 12, as: Float.self))
                guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite else { continue }
                let colorPacked = UInt32(littleEndian: p.loadUnaligned(fromByteOffset: 20, as: UInt32.self))
                let flags = UInt16(littleEndian: p.loadUnaligned(fromByteOffset: 30, as: UInt16.self))
                let alpha: CGFloat = options.fadedLayers.contains(layerIdx) ? 0.22 : 1.0
                cg.setStrokeColor(cgColor(fromPackedRGBA: colorPacked, alphaScale: alpha))

                let weightCode = Int((flags >> 4) & 63)
                let widthPt: CGFloat = (options.lineWeightEnabled && weightCode > 0)
                    ? max(CGFloat(weightCode) * 0.05 * (72.0 / 25.4), 0.35)
                    : 0.45
                cg.setLineWidth(widthPt)

                let pattern = flags & 15
                if pattern != 0 {
                    let dashOffsetW = Double(p.loadUnaligned(fromByteOffset: 32, as: Float.self))
                    let dashPeriodW = Double(p.loadUnaligned(fromByteOffset: 36, as: Float.self))
                    let periodPt = (dashPeriodW > 1e-4 && dashPeriodW * ptsPerWorld >= 3.0)
                        ? CGFloat(dashPeriodW * ptsPerWorld)
                        : 10.0
                    let phasePt = CGFloat((dashOffsetW * ptsPerWorld).truncatingRemainder(dividingBy: Double(max(periodPt, 1.0))))
                    cg.setLineDash(phase: phasePt, lengths: dashLengths(pattern: pattern, period: periodPt))
                } else {
                    cg.setLineDash(phase: 0, lengths: [])
                }

                let a = map(x0, y0)
                let b = map(x1, y1)
                cg.beginPath()
                cg.move(to: a)
                cg.addLine(to: b)
                cg.strokePath()
            }
        }
        cg.setLineDash(phase: 0, lengths: [])
    }

    private static func drawTexts(
        layout: CADLayoutSnapshot,
        options: Options,
        ptsPerWorld: Double,
        map: (Double, Double) -> CGPoint,
        in cg: CGContext
    ) {
        for item in layout.texts where options.visibleLayers.contains(item.layerIndex) {
            let fontPt = CGFloat(Double(item.height) * ptsPerWorld)
            guard fontPt >= 1.5, fontPt <= 500 else { continue }
            let anchor = map(Double(item.posX), Double(item.posY))
            let alpha: CGFloat = options.fadedLayers.contains(item.layerIndex) ? 0.25 : 1.0
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontPt),
                .foregroundColor: UIColor(cgColor: cgColor(fromPackedRGBA: item.colorLightRGBA, alphaScale: alpha))
            ]
            let lines = item.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let lineStep = fontPt * 1.25
            cg.saveGState()
            cg.translateBy(x: anchor.x, y: anchor.y)
            if abs(item.rotationRad) > 1e-4 {
                cg.rotate(by: -CGFloat(item.rotationRad))
            }
            if abs(item.widthFactor - 1.0) > 0.05, item.widthFactor.isFinite, item.widthFactor > 0.1 {
                cg.scaleBy(x: CGFloat(item.widthFactor), y: 1.0)
            }
            let totalH = fontPt + CGFloat(max(lines.count - 1, 0)) * lineStep
            let yBase = textBaseline(for: item, totalH: totalH)
            for (idx, line) in lines.enumerated() where !line.isEmpty {
                let ns = line as NSString
                let sz = ns.size(withAttributes: attrs)
                let xOff: CGFloat
                switch item.hAlign {
                case 1: xOff = -sz.width * 0.5
                case 2: xOff = -sz.width
                default: xOff = 0
                }
                ns.draw(at: CGPoint(x: xOff, y: yBase + CGFloat(idx) * lineStep), withAttributes: attrs)
            }
            cg.restoreGState()
        }
    }

    private static func textBaseline(for item: CADTextItem, totalH: CGFloat) -> CGFloat {
        let yBase: CGFloat
        switch item.vAlign {
        case 1: yBase = -totalH * 0.5
        case 2: yBase = 0
        default: yBase = -totalH
        }
        return yBase
    }

    private static func dashLengths(pattern: UInt16, period: CGFloat) -> [CGFloat] {
        switch pattern {
        case 1: return [period * 0.64, period * 0.36]
        case 2: return [period * 0.58, period * 0.15, period * 0.12, period * 0.15]
        case 3: return [period * 0.56, period * 0.16, period * 0.12, period * 0.16]
        case 4: return [period * 0.40, period * 0.60]
        default: return [period * 0.625, period * 0.375]
        }
    }

    private static func cgColor(fromPackedRGBA packed: UInt32, alphaScale: CGFloat) -> CGColor {
        let r = CGFloat(packed & 0xFF) / 255.0
        let g = CGFloat((packed >> 8) & 0xFF) / 255.0
        let b = CGFloat((packed >> 16) & 0xFF) / 255.0
        let a = (CGFloat((packed >> 24) & 0xFF) / 255.0) * alphaScale
        return CGColor(red: r, green: g, blue: b, alpha: a)
    }
}
