import CoreGraphics
import Foundation
import simd
import UIKit

@MainActor
enum AppCADIssuePDFBuilder {
    static func build(
        fileName: String,
        activeLayoutName: String,
        layoutOrigin: SIMD2<Double>,
        issuePins: [CADIssuePin],
        markups: [CADMarkupItem] = [],
        controller: AppCADCanvasController?
    ) async -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 32
        let maxWidth = pageRect.width - margin * 2
        let overviewImage = await buildOverviewImage(
            fileName: fileName,
            activeLayoutName: activeLayoutName,
            layoutOrigin: layoutOrigin,
            issuePins: issuePins,
            markups: markups,
            controller: controller
        )
        let crops = await pinCrops(for: issuePins, layout: activeLayoutName, origin: layoutOrigin, controller: controller)
        guard !Task.isCancelled else { return Data() }
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        return renderer.pdfData { context in
            context.beginPage()
            ReportBuilder.drawPDFBrandingFooterIfEnabled(in: pageRect, margin: margin, context: context)
            var y = drawHeader(
                fileName: fileName,
                activeLayoutName: activeLayoutName,
                issuePins: issuePins,
                margin: margin,
                maxWidth: maxWidth
            )
            if let overviewImage {
                y = drawOverviewImage(overviewImage, atY: y, margin: margin, maxWidth: maxWidth)
            }
            for (idx, pin) in issuePins.enumerated() {
                let neededHeight = pinHeight(pin, activeLayoutName: activeLayoutName)
                if y + neededHeight > pageRect.height - margin {
                    context.beginPage()
                    ReportBuilder.drawPDFBrandingFooterIfEnabled(in: pageRect, margin: margin, context: context)
                    y = margin
                }
                y = drawPinEntry(
                    number: idx + 1,
                    pin: pin,
                    activeLayoutName: activeLayoutName,
                    layoutOrigin: layoutOrigin,
                    crop: crops[idx],
                    allPins: issuePins,
                    markups: markups,
                    atY: y,
                    margin: margin,
                    maxWidth: maxWidth
                )
            }
        }
    }

    private static func pinHeight(_ pin: CADIssuePin, activeLayoutName: String) -> CGFloat {
        let hasPhotos = pin.beforePhotoFileName != nil || pin.afterPhotoFileName != nil
        let isSameLayout = pin.layoutName.isEmpty
            || pin.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
        return (isSameLayout || hasPhotos) ? 176 : 74
    }

    private static func pinCrops(
        for issuePins: [CADIssuePin], layout activeLayoutName: String,
        origin layoutOrigin: SIMD2<Double>, controller: AppCADCanvasController?
    ) async -> [Int: (image: UIImage, viewport: CADViewportState)] {
        // Handoff renders batches of up to eight pins. Finish their GPU work
        // before entering the synchronous PDF graphics context.
        var crops: [Int: (image: UIImage, viewport: CADViewportState)] = [:]
        if let controller {
            for (index, pin) in issuePins.enumerated() {
                guard !Task.isCancelled else { return [:] }
                guard pin.layoutName.isEmpty ||
                    pin.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame else { continue }
                crops[index] = await controller.captureRegionSnapshot(
                    aroundLocalPoint: pin.worldPoint - layoutOrigin,
                    viewSize: CGSize(width: 300, height: 200), zoomMultiplier: 6.0, scale: 2.0
                )
            }
        }
        return crops
    }
}

extension AppCADIssuePDFBuilder {
    private static func buildOverviewImage(
        fileName: String,
        activeLayoutName: String,
        layoutOrigin: SIMD2<Double>,
        issuePins: [CADIssuePin],
        markups: [CADMarkupItem],
        controller: AppCADCanvasController?
    ) async -> UIImage? {
        guard let controller else { return nil }
        if let overview = await controller.captureOverviewSnapshot(viewSize: CGSize(width: 840, height: 500), scale: 2.0) {
            return AppCADSnapshotCompositor.composite(
                baseImage: overview.image,
                options: .init(
                    viewport: overview.viewport,
                    activeLayoutName: activeLayoutName,
                    layoutOrigin: layoutOrigin,
                    measurement: nil,
                    markups: markups,
                    issuePins: issuePins,
                    highlightedPinID: nil,
                    watermarkTitle: "\(fileName) · \(activeLayoutName)"
                )
            )
        }
        return await controller.captureSnapshotImage()
    }

    private static func drawHeader(
        fileName: String,
        activeLayoutName: String,
        issuePins: [CADIssuePin],
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = margin
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 19),
            .foregroundColor: UIColor.label
        ]
        let metaAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5),
            .foregroundColor: UIColor.secondaryLabel
        ]
        let title = AppLocalization.string("cad_export_issue_pdf")
        (title as NSString).draw(in: CGRect(x: margin, y: y, width: maxWidth, height: 26), withAttributes: titleAttrs)
        y += 26
        let openCount = issuePins.filter { !$0.isDone }.count
        let doneCount = issuePins.count - openCount
        let summary = String(
            format: AppLocalization.string("cad_issue_pdf_summary"),
            fileName,
            activeLayoutName,
            Formatters.displayNow(),
            Int64(openCount),
            Int64(doneCount)
        )
        (summary as NSString).draw(in: CGRect(x: margin, y: y, width: maxWidth, height: 18), withAttributes: metaAttrs)
        return y + 22
    }

    private static func drawOverviewImage(
        _ image: UIImage,
        atY startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        guard image.size.width > 0, image.size.height > 0 else { return startY }
        let ratio = min(maxWidth / image.size.width, 280 / image.size.height)
        let imgSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let rect = CGRect(x: margin, y: startY, width: imgSize.width, height: imgSize.height)
        image.draw(in: rect)
        UIColor.separator.setStroke()
        UIBezierPath(rect: rect).stroke()
        return rect.maxY + 16
    }

    private static func drawPinEntry(
        number: Int,
        pin: CADIssuePin,
        activeLayoutName: String,
        layoutOrigin: SIMD2<Double>,
        crop: (image: UIImage, viewport: CADViewportState)?,
        allPins: [CADIssuePin],
        markups: [CADMarkupItem],
        atY startY: CGFloat,
        margin: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        var y = drawPinDescription(number: number, pin: pin, atY: startY, margin: margin, maxWidth: maxWidth)
        var stripImages: [(String, UIImage)] = []
        if let crop {
            let composited = AppCADSnapshotCompositor.composite(
                baseImage: crop.image,
                options: .init(
                    viewport: crop.viewport,
                    activeLayoutName: activeLayoutName,
                    layoutOrigin: layoutOrigin,
                    measurement: nil,
                    markups: markups,
                    issuePins: allPins,
                    highlightedPinID: pin.id,
                    watermarkTitle: nil
                )
            )
            stripImages.append((AppLocalization.string("cad_issue_pdf_crop"), composited))
        }
        if let beforeFile = pin.beforePhotoFileName, let img = loadPhotoImage(fileName: beforeFile) {
            stripImages.append((AppLocalization.string("整改前"), img))
        }
        if let afterFile = pin.afterPhotoFileName, let img = loadPhotoImage(fileName: afterFile) {
            stripImages.append((AppLocalization.string("整改后"), img))
        }

        if !stripImages.isEmpty {
            let thumbH: CGFloat = 92
            let gap: CGFloat = 8
            let slotW = min((maxWidth - gap * CGFloat(stripImages.count - 1)) / CGFloat(stripImages.count), 170)
            for (idx, (caption, img)) in stripImages.enumerated() {
                let x = margin + CGFloat(idx) * (slotW + gap)
                let rect = CGRect(x: x, y: y, width: slotW, height: thumbH)
                drawAspectFit(img, in: rect)
                UIColor.separator.setStroke()
                UIBezierPath(rect: rect).stroke()
                (caption as NSString).draw(
                    in: CGRect(x: x, y: rect.maxY + 2, width: slotW, height: 13),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.secondaryLabel]
                )
            }
            y += thumbH + 18
        }

        UIColor.separator.withAlphaComponent(0.45).setStroke()
        let line = UIBezierPath()
        line.move(to: CGPoint(x: margin, y: y))
        line.addLine(to: CGPoint(x: margin + maxWidth, y: y))
        line.lineWidth = 0.5
        line.stroke()
        return y + 10
    }

    private static func drawPinDescription(number: Int, pin: CADIssuePin, atY startY: CGFloat, margin: CGFloat, maxWidth: CGFloat) -> CGFloat {
        var y = startY
        let rowTitleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 12),
            .foregroundColor: UIColor.label
        ]
        let rowMetaAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10),
            .foregroundColor: UIColor.secondaryLabel
        ]
        let status = pin.stateTitle
        let displayTitle = pin.title.isEmpty ? AppLocalization.string("未命名待办") : pin.title
        ("#\(number) [\(status)] \(displayTitle)" as NSString).draw(
            in: CGRect(x: margin, y: y, width: maxWidth, height: 18),
            withAttributes: rowTitleAttrs
        )
        y += 18

        let coord = CADIssuePinCodec.formatLocation(layoutName: pin.layoutName, worldX: pin.worldX, worldY: pin.worldY)
        let metaParts = [
            coord,
            pin.layerName.isEmpty ? nil : pin.layerName,
            pin.owner.isEmpty ? nil : String(format: AppLocalization.string("责任人 %@"), pin.owner),
            pin.dueDateText.isEmpty ? nil : String(format: AppLocalization.string("截止 %@"), pin.dueDateText),
            pin.priorityText.isEmpty ? nil : pin.priorityText,
            pin.measurementText.isEmpty ? nil : String(format: AppLocalization.string("测量: %@"), pin.measurementText)
        ].compactMap { $0 }
        (metaParts.joined(separator: " · ") as NSString).draw(
            in: CGRect(x: margin + 8, y: y, width: maxWidth - 8, height: 26),
            withAttributes: rowMetaAttrs
        )
        y += 24

        if !pin.closeEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let evidence = String(format: AppLocalization.string("关闭证据: %@"), pin.closeEvidence)
            (evidence as NSString).draw(
                in: CGRect(x: margin + 8, y: y, width: maxWidth - 8, height: 16),
                withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.systemGreen]
            )
            y += 16
        }
        return y
    }

    private static func loadPhotoImage(fileName: String) -> UIImage? {
        guard let data = PhotoStorage.data(for: fileName) else { return nil }
        return ImageDownsampleService.downsampledImage(data, maxPixelSize: 640)
    }

    private static func drawAspectFit(_ image: UIImage, in bounds: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        UIColor.secondarySystemBackground.setFill()
        UIBezierPath(rect: bounds).fill()
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let w = image.size.width * scale
        let h = image.size.height * scale
        let dest = CGRect(
            x: bounds.midX - w * 0.5,
            y: bounds.midY - h * 0.5,
            width: w,
            height: h
        )
        image.draw(in: dest)
    }
}
