import SwiftUI
import Foundation

extension BackupView {
    func importPreview(preview: BackupImportPreview) -> some View {
        BackupImportPreviewView(
            preview: preview,
            localProjects: store.projects,
            importMode: $importMode,
            isOverwriteImportArmed: $isOverwriteImportArmed,
            onApplyImport: startApplyingImport,
            onCancel: {
                showPreview = false
                guard !isImportingBackup else { return }
                OperationAuditLog.record(
                    action: .import,
                    outcome: .cancelled,
                    summary: AppLocalization.string("取消导入"),
                    source: "BackupView"
                )
                cleanupPendingImportFileIfNeeded()
            }
        )
    }

    func startPreviewImport(from selectedURL: URL, onCopied: (@MainActor () -> Void)? = nil) {
        guard !isBusy else { return }
        clearStatus()
        OperationAuditLog.record(
            action: .import,
            outcome: .started,
            summary: AppLocalization.string("正在读取备份预览"),
            detail: selectedURL.lastPathComponent,
            source: "BackupView"
        )
        beginImportTask(title: AppLocalization.string("正在读取备份预览"), totalBytes: 1, currentItem: AppLocalization.string("准备读取"))
        let requestID = importRequestID
        importTask = Task {
            do {
                let copiedURL = try await FileIOTaskRunner.run(priority: .userInitiated) {
                    try BackupImportCoordinator.copySelectedBackupToSandbox(selectedURL)
                }
                guard requestID == importRequestID, !Task.isCancelled else {
                    BackupTemporaryFileCleanup.schedule(copiedURL)
                    if requestID == importRequestID { finishCancelledCopy() }
                    return
                }
                onCopied?()
                finalizeImportTask()
                startPreviewImportFromPreparedFile(copiedURL)
            } catch {
                guard !Task.isCancelled else {
                    if requestID == importRequestID { finishCancelledCopy() }
                    return
                }
                guard requestID == importRequestID else { return }
                finalizeImportTask()
                let stage = BackupImportStage.copyingSourceFile
                setStatus(stage.failureSummary(error: error))
                OperationAuditLog.record(
                    action: .import,
                    outcome: .failed,
                    summary: stage.failureSummary(error: error),
                    detail: stage.auditDetail(fileName: selectedURL.lastPathComponent),
                    source: "BackupView"
                )
                cleanupPendingImportFileIfNeeded()
            }
        }
    }

    private func finishCancelledCopy() {
        guard importTask?.isCancelled == true else { return }
        finalizeImportTask(status: AppLocalization.string("已取消导入，当前数据未变更。"))
    }

    func startPreviewImportFromPreparedFile(_ copiedURL: URL) {
        guard !isBusy else {
            if pendingImportFileURL != copiedURL { BackupTemporaryFileCleanup.schedule(copiedURL) }
            return
        }
        if pendingImportFileURL != copiedURL { cleanupPendingImportFileIfNeeded() }
        pendingImportPreview = nil
        pendingImportFileURL = copiedURL
        isOverwriteImportArmed = false

        beginImportTask(
            title: AppLocalization.string("正在读取备份预览"),
            totalBytes: 1,
            currentItem: AppLocalization.string("准备读取")
        )
        let requestID = importRequestID
        importTask = Task {
            do {
                let preview = try await readImportPreview(from: copiedURL, requestID: requestID)
                guard !Task.isCancelled else {
                    await cancelImportPreview(copiedURL, requestID: requestID)
                    return
                }
                let version = store.dataVersion
                let existingSnapshot = store.makeSnapshot(includePhotoFiles: false)
                let (enrichedPreview, byteCount) = try await FileIOTaskRunner.run(priority: .userInitiated) {
                    let impact = BackupImportCoordinator.previewWithLocalImpact(preview, previous: existingSnapshot)
                    let bytes = Int64(max(QuickNoteAttachmentStorage.fileSize(at: copiedURL), 1))
                    return (impact, bytes)
                }
                try Task.checkCancellation()
                await MainActor.run {
                    presentImportPreview(
                        enrichedPreview, byteCount: byteCount, version: version, copiedURL: copiedURL, requestID: requestID
                    )
                }
            } catch {
                guard !Task.isCancelled else {
                    await cancelImportPreview(copiedURL, requestID: requestID)
                    return
                }
                await MainActor.run {
                    reportPreviewFailure(error, copiedURL: copiedURL, requestID: requestID)
                }
            }
        }
    }

    private func reportPreviewFailure(_ error: Error, copiedURL: URL, requestID: UUID) {
        guard requestID == importRequestID else { return }
        finalizeImportTask()
        let stage = BackupImportStage.readingPreview
        setStatus(stage.failureSummary(error: error))
        OperationAuditLog.record(
            action: .import,
            outcome: .failed,
            summary: stage.failureSummary(error: error),
            detail: stage.auditDetail(fileName: copiedURL.lastPathComponent),
            source: "BackupView"
        )
        cleanupPendingImportFileIfNeeded()
    }

    private func presentImportPreview(
        _ enrichedPreview: BackupImportPreview, byteCount: Int64, version: UUID, copiedURL: URL, requestID: UUID
    ) {
        guard requestID == importRequestID else { return }
        finalizeImportTask()
        previewVersion = version
        pendingImportPreview = enrichedPreview
        pendingImportByteCount = byteCount
        if !enrichedPreview.allowsReplacement {
            importMode = .merge
            isOverwriteImportArmed = false
        }
        showPreview = true
        let detail = [
            "incoming=\(enrichedPreview.incomingFiles.totalCount)",
            "outgoing=\(enrichedPreview.overwrittenLocalFiles.totalCount)",
            "photo=\(enrichedPreview.photoFileCount)",
            "drawing=\(enrichedPreview.drawingFileCount)",
            "document=\(enrichedPreview.documentFileCount)",
            "attachment=\(enrichedPreview.quickNoteAttachmentFileCount)"
        ].joined(separator: ", ")
        OperationAuditLog.record(
            action: .import,
            outcome: .succeeded,
            summary: AppLocalization.string("正在读取备份预览"),
            detail: BackupImportStage.readingPreview.auditDetail(
                fileName: copiedURL.lastPathComponent,
                extra: detail
            ),
            source: "BackupView"
        )
    }

    private func cancelImportPreview(_ copiedURL: URL, requestID: UUID) async {
        await MainActor.run {
            guard requestID == importRequestID else { return }
            finalizeImportTask(cleanupPendingFile: true)
            OperationAuditLog.record(
                action: .import,
                outcome: .cancelled,
                summary: AppLocalization.string("取消导入"),
                detail: BackupImportStage.readingPreview.auditDetail(fileName: copiedURL.lastPathComponent),
                source: "BackupView"
            )
        }
    }

    private func readImportPreview(from copiedURL: URL, requestID: UUID) async throws -> BackupImportPreview {
        try await FileIOTaskRunner.runWithRelay(
            priority: .userInitiated,
            logContext: .init(
                event: "backup.import.preview",
                source: "BackupView.startPreviewImportFromPreparedFile",
                category: .zipArchive,
                details: ["file_name": copiedURL.lastPathComponent]
            )
        ) { relay in
            try BackupArchiveService.previewBackup(
                from: copiedURL,
                progress: { progress in
                    Task { @MainActor in
                        guard requestID == importRequestID else { return }
                        importProgress = progress
                    }
                },
                shouldCancel: { relay.isCancelled() || Task.isCancelled }
            )
        }
    }
}
