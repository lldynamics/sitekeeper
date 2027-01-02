import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension WatermarkCameraWorkspace {
    var logStatuses: [UUID: String] {
        var statuses = Dictionary(uniqueKeysWithValues: pendingLogPhotoIDs.map { ($0, AppLocalization.string("已加入日志草稿")) })
        for log in store.dailyLogs {
            for attachment in log.photos {
                if let id = attachment.sourcePhotoID {
                    statuses[id] = String(format: AppLocalization.string("已保存到日志：%@"), log.date.storageText)
                }
            }
        }
        return statuses
    }

    func refreshLogDraftStatus() async {
        let url = store.storeURL
        let projects = Set(captures.photos.map(\.projectId))
        do {
            pendingLogPhotoIDs = try await FileIOTaskRunner.run {
                let drafts = BusinessDraftStore.scoped(to: url)
                var ids = Set<UUID>()
                for project in projects { ids.formUnion(try drafts.dailyLogDraftSourcePhotoIDs(projectID: project)) }
                return ids
            }
        } catch { pendingLogPhotoIDs = [] }
    }

    @ViewBuilder var recoverySection: some View {
        if !captures.recoveryItems.isEmpty {
            Text(AppLocalization.string("发现可恢复的照片文件")).font(.headline)
            ForEach(captures.recoveryItems) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.summary).font(.caption)
                    Text(item.availableFileNames.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                    HStack {
                        Button(AppLocalization.string("导出恢复文件")) {
                            isWorking = true
                            exportTask = Task { @MainActor in
                                defer { isWorking = false
                                    exportTask = nil }
                                do {
                                    let url = try await captures.exportRecovery(id: item.id)
                                    let cleanup = url.deletingLastPathComponent()
                                    guard !Task.isCancelled else {
                                        WatermarkCameraBatchService.cleanupExport(at: cleanup)
                                        return
                                    }
                                    exportCleanupURL = cleanup
                                    preparedExport = WatermarkPreparedExport(url: url, cleanupURL: cleanup)
                                } catch { presentBlockingError(error.localizedDescription) }
                            }
                        }
                        Button(AppLocalization.string("删除未完成草稿"), role: .destructive) { recoveryToDelete = item }
                    }.buttonStyle(.borderless).disabled(busy)
                }
            }
        }
    }

    func prepareLog(_ photos: [WatermarkCapturedPhoto]) {
        guard !isWorking else { return }
        isWorking = true
        let quality = settings.exportQuality.compression
        Task {
            defer { isWorking = false }
            do {
                let projectId = try WatermarkCameraBatchService.logProject(for: photos)
                if let projectId, !store.projects.contains(where: { $0.id == projectId }) { throw WatermarkCameraBatchError.missingProject }
                let data = try await FileIOTaskRunner.run { try photos.map { try WatermarkCameraBatchService.jpeg($0, compression: quality) } }
                logProjectId = projectId
                logPhotos = zip(photos, data).map { photo, data in
                    DailyLogSeedPhoto(data: data, note: WatermarkCameraLogDraftCoordinator.photoNote(for: photo),
                        tag: PhotoTag(rawValue: photo.context.tag) ?? .general, capturedAt: photo.capturedAt, sourcePhotoID: photo.id)
                }
                logContent = photos.first.map { WatermarkCameraTextBuilder.logDraftContent(tag: $0.context.tag) } ?? ""
                showLogDraft = true
            } catch { presentBlockingError(error.localizedDescription) }
        }
    }

    func prepareTodo() {
        guard let photo = selectedPhotos.first else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                todoData = try await FileIOTaskRunner.run { try WatermarkCameraBatchService.jpeg(photo, compression: 0.94) }
                todoProjectId = photo.projectId
                showTodo = true
            } catch { presentBlockingError(error.localizedDescription) }
        }
    }

    func exportSelected(_ type: UTType) {
        guard !busy else { return }
        let photos = selectedPhotos
        let quality = settings.exportQuality.compression
        let format: WatermarkCameraBatchService.FileFormat = type == .pdf ? .pdf : (type == .zip ? .zip : .jpeg)
        let name = photos.count == 1 ? WatermarkCameraTextBuilder.exportFileName(projectName: photos.first?.context.projectName, capturedAt: photos.first?.capturedAt) : AppLocalization.string("现场照片")
        isWorking = true
        workProgress = (0, photos.count)
        let token = UUID()
        operationID = token
        exportTask = Task { @MainActor in
            defer { operationID = UUID()
            isWorking = false
            exportTask = nil
            workProgress = (0, 0) }
            let worker = Task.detached(priority: .userInitiated) {
                try WatermarkCameraBatchService.exportFile(photos, format: format, compression: quality, name: name) { done, total in
                    Task { @MainActor in if operationID == token { workProgress = (done, total) } }
                }
            }
            do {
                let file = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard !Task.isCancelled else { WatermarkCameraBatchService.cleanupExport(at: file.cleanupURL)
                return }
                exportCleanupURL = file.cleanupURL
                preparedExport = file
            } catch is CancellationError {
                presentInfo(AppLocalization.string("已取消处理，照片草稿已保留。"))
            } catch {
                presentBlockingError(error.localizedDescription)
            }
        }
    }

    func cleanupExport() {
        if let url = exportCleanupURL { WatermarkCameraBatchService.cleanupExport(at: url) }
        exportCleanupURL = nil
    }

    func archiveSelected() {
        guard !busy else { return }
        let photos = selectedPhotos
        isWorking = true
        workProgress = (0, photos.count)
        batchTask = Task { @MainActor in
            defer { isWorking = false
            batchTask = nil
            workProgress = (0, 0) }
            var failures = [String]()
            for (index, photo) in photos.enumerated() {
                if Task.isCancelled { break }
                do {
                    try await WatermarkCameraBatchService.archive(photo, in: store)
                    await captures.markArchived(id: photo.id)
                } catch {
                    failures.append(error.localizedDescription)
                    await captures.markArchiveFailed(id: photo.id, message: error.localizedDescription)
                }
                workProgress = (index + 1, photos.count)
            }
            if Task.isCancelled {
                presentInfo(AppLocalization.string("已取消处理，已完成的归档保留。"))
            } else if let failure = failures.first {
                presentBlockingError("\(AppLocalization.string("部分照片未归档，草稿已保留。"))\n\(failure)")
            } else {
                presentInfo(AppLocalization.string("所选照片已按拍摄项目归档。"))
            }
        }
    }

    func saveToAlbum(_ photos: [WatermarkCapturedPhoto], deferError: Bool = false) async {
        guard !savingAlbumBatch else { return }
        savingAlbumBatch = true
        defer { savingAlbumBatch = false }
        for candidate in photos {
            guard let photo = captures.photos.first(where: { $0.id == candidate.id }), photo.albumStatus != .completed else { continue }
            let result = await captures.saveToAlbum(photo: photo, quality: settings.exportQuality)
            switch result {
            case .success: break
            case .blockingError(let message, let url):
                if deferError { pendingAlbumError = (message, url) } else { presentBlockingError(message, settingsURL: url) }
                return
            case .error(let message):
                if deferError { pendingAlbumError = (message, nil) } else { presentBlockingError(message) }
                return
            }
        }
    }
}
