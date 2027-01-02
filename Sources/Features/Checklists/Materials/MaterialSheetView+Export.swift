import SwiftUI

extension MaterialSheetView {
    func exportAsPDF() { prepareExport(.pdf) }
    func exportAsCSV() { prepareExport(.csv) }
    func exportAsImage() { prepareExport(.images) }

    private enum Output: Sendable { case pdf, csv, images }

    private func prepareExport(_ format: Output) {
        guard !isExporting else { return }
        guard MaterialSheetLogicHelpers.canExport(sheetItems) else {
            operationNotice = .info(AppLocalization.string("金额待核对"))
            return
        }
        cleanupExportFileIfNeeded()
        isExporting = true
        let items = sheetItems, options = exportOptions, project = exportProjectName, preparer = exportPreparer
        exportTask = Task { @MainActor in
            defer {
                isExporting = false
                exportTask = nil
            }
            let worker = Task.detached(priority: .userInitiated) { () throws -> URL in
                if format == .images {
                    return try MaterialSheetExportRenderer.writeImages(items, options: options, project: project, preparer: preparer)
                }
                let data = format == .pdf
                    ? MaterialSheetExportRenderer.generatePDF(sheetItems: items, options: options,
                                                              exportProjectName: project, exportPreparer: preparer)
                    : Data(MaterialSheetExportRenderer.generateCSV(sheetItems: items, options: options).utf8)
                try Task.checkCancellation()
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("material_sheet_\(MaterialSheetExportRenderer.timestampToken())_\(UUID().uuidString.prefix(6))")
                    .appendingPathExtension(format == .pdf ? "pdf" : "csv")
                try data.write(to: url, options: .atomic)
                _ = BackupArchiveSecurity.applyDataProtection(to: url)
                return url
            }
            do {
                exportFileURL = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                if Task.isCancelled { cleanupExportFileIfNeeded() } else { showExportChoice = true }
            } catch {
                if !Task.isCancelled { operationNotice = .info(AppLocalization.string("报表文件写入失败，请重试。")) }
            }
        }
    }

    func cleanupExportFileIfNeeded() {
        guard let exportFileURL else { return }
        do {
            _ = try FileOps.removeIfExists(
                at: exportFileURL,
                context: .init(
                    event: "material_sheet.cleanup_export_file",
                    category: .fileStorage,
                    source: "MaterialSheetView.cleanupExportFileIfNeeded"
                )
            )
        } catch {
            StorageIssueLog.recordEvent(
                "material_sheet.cleanup_export_file_failed",
                category: .fileStorage,
                details: ["file": exportFileURL.lastPathComponent],
                error: error
            )
        }
        self.exportFileURL = nil
        showExportChoice = false
    }
}
