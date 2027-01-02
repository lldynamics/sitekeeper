import SwiftUI
import PhotosUI
import UIKit

extension ConstructionMethodEditSheet {
    var basicInfoSection: some View {
        Section(AppLocalization.string("工艺信息")) {
            TextField(AppLocalization.string("标题"), text: $title)
            TextField(AppLocalization.string("专业/工种"), text: $trade)
            TextField(AppLocalization.string("版本号"), text: $versionName)
            Picker(AppLocalization.string("发布状态"), selection: $publishStatus) {
                ForEach(ConstructionMethod.PublishStatus.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
        }
    }

    var tutorialSections: some View {
        ConstructionMethodTutorialEditorSections(
            didRestoreDraft: didRestoreDraft,
            tutorialBody: $tutorialBody,
            selectedTutorialMediaItems: $selectedTutorialMediaItems,
            isImportingTutorialMedia: isImportingTutorialMedia,
            tutorialMediaImportMessage: tutorialMediaImportMessage,
            tutorialAttachments: tutorialAttachments,
            onInsertBlock: appendTutorialBlock,
            onOpenCamera: openTutorialCamera,
            onPreviewAttachment: { previewAttachment = $0 },
            onRemoveAttachment: removeTutorialAttachment
        )
    }

    func appendTutorialBlock(_ block: String) {
        let content = tutorialBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.isEmpty {
            tutorialBody = block
        } else if tutorialBody.hasSuffix("\n") {
            tutorialBody += block
        } else {
            tutorialBody += "\n\(block)"
        }
    }

    func openTutorialCamera() {
        guard ConstructionMethodMediaImportSupport.isCameraAvailable else {
            showError(AppLocalization.string("当前设备不可用相机。"))
            return
        }
        Task { @MainActor in
            guard await ConstructionMethodMediaImportSupport.requestCameraAccessIfNeeded() else {
                showError(AppLocalization.string("未获得相机权限，无法拍摄。"))
                return
            }
            showTutorialCamera = true
        }
    }

    func appendTutorialCameraImageAttachment(_ image: UIImage) {
        guard !didSave, !didCancel else { return }
        do {
            let attachment = try ConstructionMethodMediaImportSupport.makeImageAttachment(from: image)
            tutorialAttachments.append(attachment)
            sessionAddedFileNames.insert(attachment.fileName)
        } catch {
            showError(ConstructionMethodMediaImportSupport.imageSaveFailedMessage(error))
        }
    }

    func removeTutorialAttachment(_ attachment: QuickNoteAttachment) {
        tutorialAttachments.removeAll { $0.id == attachment.id }
        guard sessionAddedFileNames.remove(attachment.fileName) != nil else { return }
        DataStoreDeferredFileCleanup.quickNoteAttachments(
            store.unusedNoteAttachments([attachment], drafts: tutorialAttachments),
            summary: "constructionMethodEditor.removeTutorialAttachment"
        )?.perform()
        persistDraftImmediately()
    }

    func cancelMediaImport() {
        mediaImportTask?.cancel()
        mediaImportTask = nil
        finishTutorialMediaImport()
    }

    func startTutorialMediaImport() {
        isImportingTutorialMedia = true
        tutorialMediaImportMessage = ConstructionMethodMediaImportSupport.importingMessage
    }

    func finishTutorialMediaImport() {
        isImportingTutorialMedia = false
        tutorialMediaImportMessage = ""
        selectedTutorialMediaItems = []
    }

    func importTutorialMediaItems(_ items: [PhotosPickerItem]) async {
        guard !Task.isCancelled, !items.isEmpty else { return }
        startTutorialMediaImport()
        defer {
            if !Task.isCancelled { finishTutorialMediaImport() }
        }

        await ConstructionMethodMediaImportSupport.importMediaItems(
            items,
            setProgressMessage: { message in
                if !Task.isCancelled { tutorialMediaImportMessage = message }
            },
            appendAttachment: { attachment in
                guard !Task.isCancelled, !didSave, !didCancel else {
                    DataStoreDeferredFileCleanup.quickNoteAttachments(
                        [attachment], summary: "constructionMethodEditor.cancelImport"
                    )?.perform()
                    return
                }
                sessionAddedFileNames.insert(attachment.fileName)
                tutorialAttachments.append(attachment)
            },
            reportError: { message in
                if !Task.isCancelled { showError(message) }
            }
        )
    }

    func showError(_ message: String) {
        alertMessage = message
        showAlert = true
    }
}
