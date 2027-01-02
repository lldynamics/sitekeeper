import SwiftUI
import PhotosUI
import UIKit

extension PhotoWallItem {
    static func apply(_ tag: PhotoTag, to selection: [PhotoWallItem], in logs: inout [DailyLog]) -> Bool {
        guard !selection.isEmpty else { return false }
        var pending = Dictionary(grouping: selection, by: \.logId)
        var changed = false
        for index in logs.indices {
            guard let targets = pending.removeValue(forKey: logs[index].id) else { continue }
            let projectID = logs[index].projectId
            let ids = Set(targets.lazy.filter { $0.projectId == projectID }.map(\.id))
            for photoIndex in logs[index].photos.indices {
                let photo = logs[index].photos[photoIndex]
                if ids.contains(photo.id), photo.tag != tag {
                    logs[index].photos[photoIndex].tag = tag
                    changed = true
                }
            }
            // Promote a legacy attachment only when that exact photo was selected.
            if let legacy = logs[index].photoFileName, !logs[index].photos.contains(where: { $0.fileName == legacy }),
               var photo = logs[index].photoAttachments.first(where: { $0.fileName == legacy }),
               ids.contains(photo.id), photo.tag != tag {
                photo.tag = tag
                logs[index].photos.append(photo)
                changed = true
            }
            if pending.isEmpty { break }
        }
        return changed
    }
}

extension DailyLogView {
    func importSelectedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }

        photoImportTask?.cancel()
        let token = photoImportSession.beginImport()
        let remainingSlots = max(6 - composer.photoDrafts.count, 0)
        photoImportTask = Task { @MainActor in
            var drafts: [PhotoDraft] = []
            for item in items.prefix(remainingSlots) {
                guard !Task.isCancelled else { return }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                    guard !Task.isCancelled else { return }
                    if let normalizedData = await DraftImageProcessor.shared.normalize(data) {
                        drafts.append(PhotoDraft(data: normalizedData))
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    StorageIssueLog.recordEvent(
                        "daily_log.photo_import_failed",
                        category: .fileStorage,
                        details: [
                            "source": "DailyLogView.composeLogForm.photoPicker"
                        ],
                        error: error
                    )
                }
            }

            guard !Task.isCancelled, photoImportSession.accepts(token) else { return }
            let availableSlots = max(6 - composer.photoDrafts.count, 0)
            composer.photoDrafts.append(contentsOf: drafts.prefix(availableSlots))
            composer.selectedPhotos = []
            photoImportSession.finishImport(token)
            photoImportTask = nil
        }
    }

    func cancelPhotoImportAndResetSession() {
        photoImportTask?.cancel()
        photoImportTask = nil
        photoImportSession.reset()
    }

    func updatePhoto(context: SelectedPhotoContext, note: String, tag: PhotoTag) {
        guard store.updateDailyLogPhoto(
            logId: context.logId,
            photoId: context.photoId,
            legacyFileName: context.legacyFileName,
            note: note,
            tag: tag
        ) else { return }
        store.scheduleSave()
    }

    func deletePhoto(context: SelectedPhotoContext) {
        let snapshot = store.dailyLogs
        guard let deletedFileName = store.removeDailyLogPhoto(
            logId: context.logId,
            photoId: context.photoId,
            legacyFileName: context.legacyFileName
        ) else { return }
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除日志照片"),
            commit: {
                DataStoreDeferredFileCleanup.photoFiles(
                    store.unreferencedPhotos([deletedFileName]), summary: "dailyLog.photoFiles.single"
                )?.perform()
                store.scheduleSave()
            },
            undo: {
                store.replaceDailyLogs(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.dailyLogs,
                    deletedIDs: Set([context.logId])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除施工日志照片"),
                detail: deletedFileName,
                source: "DailyLogView"
            )
        )
    }

    func appendCameraPhoto(_ image: UIImage, capturedAt: Date) {
        guard composer.photoDrafts.count < 6, !photoImportSession.isImporting else {
            draftError = AppLocalization.string("照片已满或正在导入，本次拍摄未加入日志。")
            return
        }
        let token = photoImportSession.beginImport(camera: true)
        let tag = composer.cameraPhotoTag
        let note = logWatermarkPhotoNote(capturedAt: capturedAt)
        photoImportTask = Task { @MainActor in
            let data = await DraftImageProcessor.shared.camera(image)
            guard !Task.isCancelled, photoImportSession.accepts(token) else { return }
            if let data, composer.photoDrafts.count < 6 {
                composer.photoDrafts.append(PhotoDraft(data: data, note: note, tag: tag))
            }
            photoImportSession.finishImport(token)
            photoImportTask = nil
        }
    }
}

@MainActor
@Observable
final class DailyLogPhotoSelection {
    var filter: PhotoTag?
    var isSelecting = false
    var keys: Set<String> = []
    var batchTag: PhotoTag = .general

    func toggle(_ item: PhotoWallItem) {
        let key = item.selectionKey
        if !keys.insert(key).inserted { keys.remove(key) }
    }

    func prune(for request: DailyLogQuery, in model: DailyLogQueryModel) {
        guard !keys.isEmpty else { return }
        let visible = model.selectedPhotos(for: request, tag: filter, keys: keys)
        keys.formIntersection(visible.map(\.selectionKey))
    }

    func applyBatchTag(for request: DailyLogQuery, in model: DailyLogQueryModel, to logs: inout [DailyLog]) -> Bool {
        guard !keys.isEmpty else { return false }
        let selection = model.selectedPhotos(for: request, tag: filter, keys: keys)
        keys.removeAll()
        return PhotoWallItem.apply(batchTag, to: selection, in: &logs)
    }
}

extension DailyLogView {
    func handleExportCompletion(_ result: Result<URL, Error>) {
        let outcome = ExportCompletionHandler.evaluate(result, source: "DailyLogView.photoWall")
        operationNotice = ExportCompletionHandler.notice(for: outcome) {
            guard exportPayload != nil else { return }
            showExporter = true
        }
    }

    func applyBatchTagToSelectedPhotos() {
        var dailyLogs = store.dailyLogs
        guard photoSelection.applyBatchTag(for: queryRequest, in: queryModel, to: &dailyLogs) else { return }
        store.replaceDailyLogs(dailyLogs)
        store.scheduleSave()
    }

    func exportPhotoWallPDF(items: [PhotoWallItem]) {
        let projectName: String
        if let projectID = queryModel.projectID, let project = store.projects.first(where: { $0.id == projectID }) {
            projectName = project.name
        } else {
            projectName = AppLocalization.string("全部项目")
        }
        let payloads = items.map { item in
            ReportPhotoItem(
                date: item.logDate,
                projectName: item.projectId.flatMap { pid in store.projects.first(where: { $0.id == pid })?.name } ?? AppLocalization.string("未归属"),
                tag: item.photo.tag.displayName,
                note: item.photo.note,
                fileName: item.photo.fileName
            )
        }
        photoWallExportTask?.cancel()
        photoWallExportTask = Task {
            let data = await ReportBuilder.makePhotoWallPDFAsync(
                title: String(format: AppLocalization.string("%@-现场照片页"), projectName),
                items: payloads
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                exportPayload = ExportPayload(
                    data: data,
                    contentType: .pdf,
                    defaultFilename: String(format: AppLocalization.string("%@_现场照片页.pdf"), projectName)
                )
                showExporter = true
                photoWallExportTask = nil
            }
        }
    }
}
