import Foundation
import SwiftUI

extension AppCADDocumentView {
    func exportSnapshotToShareSheet() {
        snapshotTask?.cancel()
        snapshotTask = Task { @MainActor in await exportCurrentSnapshot() }
    }

    private func exportCurrentSnapshot() async {
        guard let controller = controllerRef else { return }
        let viewport = controller.viewportState
        let layout = controller.activeLayout?.id
        guard let baseImage = await controller.captureSnapshotImage(), !Task.isCancelled,
              controllerRef === controller, controller.activeLayout?.id == layout,
              controller.viewportState == viewport else { return }
        let options = AppCADSnapshotCompositor.OverlayOptions(
            viewport: controller.viewportState,
            activeLayoutName: activeLayoutName,
            layoutOrigin: activeLayoutOrigin,
            measurement: uiState.measurement.points.isEmpty ? nil : uiState.measurement,
            markups: markupSession.showMarkups ? visibleInk : [],
            issuePins: issuePins,
            highlightedPinID: overlaySession.selectedPinSummary?.id,
            watermarkTitle: "\(url.deletingPathExtension().lastPathComponent) · \(activeLayoutName)"
        )
        let stem = CADTakeoffBuilder.sanitizedExportFileStem(url.deletingPathExtension().lastPathComponent)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).png")
        let written: Bool = await Task.detached(priority: .userInitiated) {
            let composited = AppCADSnapshotCompositor.composite(baseImage: baseImage, options: options)
            guard !Task.isCancelled, let pngData = composited.pngData() else { return false }
            do {
                try pngData.write(to: tempURL, options: .atomic)
                _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
                return true
            } catch {
                StorageIssueLog.recordEvent(
                    "cad.snapshot.export_failed",
                    category: .fileStorage,
                    details: ["file": tempURL.lastPathComponent],
                    error: error
                )
                return false
            }
        }.cancellationLinkedValue
        guard written, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: tempURL)
            return
        }
        overlaySession.exportedSnapshotURL = tempURL
    }

    func exportVectorPDF(paper: CADVectorPaperSize, scale: CADVectorPlotScale) {
        snapshotTask?.cancel()
        guard let controller = controllerRef, let layout = controller.activeLayout else { return }
        let options = AppCADVectorPDFExporter.Options(
            drawingTitle: drawingTitle,
            paper: paper,
            plotScale: scale,
            insunits: uiState.diagnostics.insunits,
            calibrationFactor: uiState.measurement.calibrationFactor,
            scaleVerified: canMeasure,
            visibleLayers: uiState.visibleLayerIndices,
            fadedLayers: uiState.fadedLayerIndices,
            lineWeightEnabled: lineWeightEnabled,
            markups: markupSession.showMarkups ? visibleInk : [],
            issuePins: issuePins
        )
        if let warning = AppCADVectorPDFExporter.plotWarning(layout: layout, options: options) {
            plotWarning = warning
            return
        }
        let stem = CADTakeoffBuilder.sanitizedExportFileStem(drawingTitle)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-\(paper.label)-\(UUID().uuidString.prefix(6)).pdf")
        snapshotTask = Task { @MainActor in
            let written: Bool = await Task.detached(priority: .userInitiated) {
                let data = AppCADVectorPDFExporter.buildPDF(layout: layout, options: options)
                guard !Task.isCancelled, !data.isEmpty else { return false }
                do {
                    try data.write(to: tempURL, options: .atomic)
                    _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
                    return true
                } catch {
                    StorageIssueLog.recordEvent(
                        "cad.vector_pdf.export_failed",
                        category: .fileStorage,
                        details: ["file": tempURL.lastPathComponent],
                        error: error
                    )
                    return false
                }
            }.cancellationLinkedValue
            guard written, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: tempURL)
                return
            }
            overlaySession.exportedSnapshotURL = tempURL
        }
    }

    func exportDXFWithMarkups() {
        snapshotTask?.cancel()
        guard let controller = controllerRef,
              let layouts = controller.loadedSnapshot?.layouts,
              !layouts.isEmpty else { return }
        let items = visibleInk
        guard !items.isEmpty else { return }
        let sourceURL = url
        let activeSpan = controller.activeLayout?.span ?? 10_000.0
        let screenHeight = 14.0 / max(controller.viewportState.pointsPerWorldUnit, 1e-6)
        let textHeight = max(screenHeight, activeSpan * 0.006)
        let stem = CADTakeoffBuilder.sanitizedExportFileStem(drawingTitle)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-markup-\(UUID().uuidString.prefix(6)).dxf")
        snapshotTask = Task { @MainActor in
            let outcome = await AppCADLoader.exportDXFWithMarkups(
                sourceURL: sourceURL,
                outputURL: tempURL,
                markups: items,
                layouts: layouts,
                defaultTextHeight: textHeight
            )
            switch outcome {
            case .exported(let written, let skipped):
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
                overlaySession.dxfSummary = String(
                    format: AppLocalization.string("写入 %1$lld 项批注，跳过 %2$lld 项"), Int64(written), Int64(skipped)
                )
                overlaySession.exportedSnapshotURL = tempURL
            case .cancelled:
                try? FileManager.default.removeItem(at: tempURL)
            case .failed(let message):
                try? FileManager.default.removeItem(at: tempURL)
                if !Task.isCancelled {
                    overlaySession.measurementNotice = .info(message)
                }
            }
        }
    }

    func exportIssuePinsPDFToShareSheet() {
        startHandoff(issuePins, package: false)
    }
}
