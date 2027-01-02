import SwiftUI
import PhotosUI
import UIKit

struct TodoPhotoTarget: Identifiable {
    let id = UUID()
    let before: Bool
    let context: CameraWatermarkContext?
}

extension SiteTodoEditSheet {
    @ViewBuilder
    func photoPickerRow(before: Bool) -> some View {
        let title = AppLocalization.string(before ? "整改前" : "整改后")
        let data = before ? beforePhotoData : afterPhotoData
        let fileName = before ? draft.record.rectificationBeforePhotoFileName : draft.record.rectificationAfterPhotoFileName
        let hasPhoto = data != nil || fileName != nil
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PhotosPicker(selection: before ? $beforePhotoItem : $afterPhotoItem, matching: .images) {
                    Label(String(format: AppLocalization.string(hasPhoto ? "替换%@照片" : "添加%@照片"), title), systemImage: "photo.on.rectangle")
                }
                Spacer()
                if hasPhoto {
                    Button(AppLocalization.string("移除"), role: .destructive) {
                        removeDraftPhoto(before: before)
                    }
                    .font(.caption)
                }
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { openCamera(before: before) } label: {
                    Label(String(format: AppLocalization.string("entry.takePhoto"), title), systemImage: "camera.fill")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(before ? "todo-before-camera" : "todo-after-camera")
            }
            if let data, let id = before ? draft.beforePhotoID : draft.afterPhotoID {
                DraftThumbnail(id: id, data: data, points: 300) { image in
                    image.resizable().scaledToFit().frame(maxHeight: 150)
                } placeholder: {
                    Color.clear.frame(height: 150)
                }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier(before ? "todo-draft-before-photo" : "todo-draft-after-photo")
            } else if fileName != nil {
                AsyncPhotoThumbnailImageView(fileName: fileName) { image in
                    image.resizable().scaledToFit().frame(maxHeight: 150).clipShape(RoundedRectangle(cornerRadius: 8))
                } placeholder: {
                    Image(systemName: "photo").frame(maxWidth: .infinity, minHeight: 88)
                }
            }
        }
        .buttonStyle(.borderless)
        .disabled(!draftLoaded || pendingRestoration != nil || dictation.isBusy)
    }

    private func removeDraftPhoto(before: Bool) {
        if before {
            beforePhotoData = nil
            draft.beforePhotoID = nil
            draft.record.rectificationBeforePhotoFileName = nil
        } else {
            afterPhotoData = nil
            draft.afterPhotoID = nil
            draft.afterPhotoSourceID = nil
            draft.record.rectificationAfterPhotoFileName = nil
        }
    }

    func openCamera(before: Bool) {
        guard !isImportingPhoto, !isSaving, draftLoaded, pendingRestoration == nil else { return }
        cameraError = nil
        cameraPermissionTask = Task { @MainActor in
            defer { cameraPermissionTask = nil }
            let allowed = await WatermarkCameraAccess.requestCameraAccessIfNeeded()
            guard !Task.isCancelled else { return }
            guard allowed else {
                cameraError = AppLocalization.string("wm_camera_permission_not_enabled_settings_error")
                return
            }
            let context = CameraWatermarkContext(
                projectName: projects.first { $0.id == draft.record.projectId }?.name,
                template: .rectification, tag: AppLocalization.string(before ? "整改前" : "整改后"),
                process: draft.record.title, issueNumber: String(draft.record.id.uuidString.prefix(8))
            )
            cameraTarget = TodoPhotoTarget(before: before, context: useWatermark ? context : nil)
        }
    }

    func receiveCameraImage(_ image: UIImage, before: Bool) {
        let work = Task { @MainActor in
            defer {
                if before { beforePhotoImportTask = nil } else { afterPhotoImportTask = nil }
            }
            let data = await DraftImageProcessor.shared.camera(image, rectification: true)
            guard !Task.isCancelled else { return }
            guard let data else {
                cameraError = AppLocalization.string("图片不可用，请重新拍摄。")
                return
            }
            do { try stageTodoPhoto(data, before: before) } catch { cameraError = String(format: AppLocalization.string("整改照片保存失败：%@"), error.localizedDescription) }
        }
        if before { beforePhotoImportTask = work } else { afterPhotoImportTask = work }
    }

    func stageTodoPhoto(_ normalized: Data, before: Bool) throws {
        let photoID = UUID()
        try draftStore.savePhoto(normalized, id: photoID, key: draftKey)
        if before {
            beforePhotoData = normalized
            draft.beforePhotoID = photoID
        } else {
            afterPhotoData = normalized
            draft.afterPhotoID = photoID
            draft.afterPhotoSourceID = nil
        }
        persistDraft()
    }

    func importTodoPhoto(_ item: PhotosPickerItem, before: Bool) async {
        defer {
            if !Task.isCancelled {
                if before, beforePhotoItem == item {
                    beforePhotoImportTask = nil
                    beforePhotoItem = nil
                } else if !before, afterPhotoItem == item {
                    afterPhotoImportTask = nil
                    afterPhotoItem = nil
                }
            }
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), !Task.isCancelled else { return }
            let normalized = await DraftImageProcessor.shared.normalize(data)
            guard !Task.isCancelled else { return }
            guard let normalized else { throw FileStorageError.invalidImageData }
            try stageTodoPhoto(normalized, before: before)
        } catch {
            guard !Task.isCancelled else { return }
            draftError = String(format: AppLocalization.string("整改照片保存失败：%@"), error.localizedDescription)
        }
    }
}
