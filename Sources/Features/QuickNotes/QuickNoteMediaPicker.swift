import SwiftUI
import PhotosUI
import UIKit

struct QuickNoteAttachmentPickerBar: View {
    let projectName: String
    var mode: QuickNoteMediaPickerMode = .full
    var onDiscardDraftRequest: (() -> Void)? = nil
    var discardRecordingOnExit = false
    var onActivityChange: (Bool) -> Void = { _ in }
    let onAppend: (QuickNoteAttachment) -> Void
    @State var selectedMediaItems: [PhotosPickerItem] = []
    @State var showPhotoLibrary = false
    @State private var showCamera = false
    @State var showDrawing = false
    @State var showFileImporter = false
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State var isImportingMedia = false
    @State private var mediaImportMessage = ""
    @State private var mediaImportTask: Task<Void, Never>?
    @State private var importID = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @State var audioRecorder = QuickNoteAudioRecorder()

    private var hasAttachmentActivity: Bool {
        audioRecorder.isRecording || isImportingMedia || !selectedMediaItems.isEmpty || showPhotoLibrary || showCamera
            || showDrawing || showFileImporter || isRequestingAudio
    }

    @State private var isRequestingAudio = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            toolRow
            if isImportingMedia {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(mediaImportMessage.isEmpty ? AppLocalization.string("quick_note_media_importing_default_text") : mediaImportMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if audioRecorder.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color.appRisk)
                    Text(AppLocalization.string("quick_note_media_recording_hint_text"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: selectedMediaItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let token = beginImport(message: AppLocalization.string("quick_note_media_importing_default_text"))
            mediaImportTask = Task { await importMediaItems(newItems, token: token) }
        }
        .onChange(of: hasAttachmentActivity) { _, isActive in onActivityChange(isActive) }
        .photosPicker(
            isPresented: $showPhotoLibrary,
            selection: $selectedMediaItems,
            maxSelectionCount: 4,
            matching: .any(of: [.images, .videos])
        )
        .sheet(isPresented: $showCamera) {
            ImagePickerView(
                sourceType: .camera,
                onPicked: appendCameraImage(_:)
            )
        }
        .sheet(isPresented: $showDrawing) {
            QuickNoteDrawingSheet { image in
                appendImage(image, kind: .drawing)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: QuickNoteFileAttachmentImport.allowedContentTypes,
            allowsMultipleSelection: true,
            onCompletion: handleFileImportResult(_:)
        )
        .alert(AppLocalization.string("quick_note_media_alert_title"), isPresented: $showAlert) {
            Button(AppLocalization.string("quick_note_media_alert_ack_button"), role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { audioRecorder.finishInterruptedRecording() }
        }
        .onDisappear {
            mediaImportTask?.cancel()
            endImport(token: importID)
            if discardRecordingOnExit {
                audioRecorder.cancelRecording()
            } else {
                audioRecorder.finishInterruptedRecording()
            }
            audioRecorder.onInterrupted = nil
            onActivityChange(false)
        }
    }
}

extension QuickNoteAttachmentPickerBar {
    func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            showError(AppLocalization.string("quick_note_media_camera_unavailable_error"))
            return
        }
        showCamera = true
    }

    private func beginImport(message: String) -> UUID {
        mediaImportTask?.cancel()
        importID = UUID()
        isImportingMedia = true
        mediaImportMessage = message
        return importID
    }

    private func endImport(token: UUID) {
        guard token == importID else { return }
        importID = UUID()
        isImportingMedia = false
        mediaImportMessage = ""
        selectedMediaItems = []
        mediaImportTask = nil
    }

    private func importMediaItems(_ items: [PhotosPickerItem], token: UUID) async {
        defer { endImport(token: token) }
        for item in items {
            guard token == importID, !Task.isCancelled else { return }
            if isVideoItem(item) {
                await importVideoItem(item, token: token)
                continue
            }
            let image = await ImageDownsampleService.pickerImage(item)
            guard token == importID, !Task.isCancelled else { return }
            guard let image else {
                showError(AppLocalization.string("quick_note_media_import_failed_single_item_error"))
                continue
            }
            appendImage(image, kind: .photo)
        }
    }

    private func importVideoItem(_ item: PhotosPickerItem, token: UUID) async {
        mediaImportMessage = AppLocalization.string("quick_note_media_check_video_message")
        do {
            guard let transfer = try await item.loadTransferable(type: QuickNoteVideoTransfer.self) else {
                guard token == importID, !Task.isCancelled else { return }
                showError(AppLocalization.string("quick_note_media_video_import_failed_error"))
                return
            }
            guard token == importID, !Task.isCancelled else {
                DataStoreDeferredFileCleanup.quickNoteAttachmentFiles(
                    [transfer.fileName],
                    summary: "quickNoteMediaPicker.cancelledVideoImport"
                )?.perform()
                return
            }
            onAppend(QuickNoteAttachment(kind: .video, fileName: transfer.fileName, originalName: transfer.originalName, durationSeconds: transfer.durationSeconds))
        } catch {
            guard token == importID, !Task.isCancelled else { return }
            showError((error as? QuickNoteVideoTransferError)?.userMessage ?? AppLocalization.string("quick_note_media_video_import_failed_error"))
        }
    }

    private func isVideoItem(_ item: PhotosPickerItem) -> Bool {
        item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
    }

    private func appendCameraImage(_ image: UIImage) {
        appendImage(image, kind: .photo)
    }

    private func appendImage(_ image: UIImage, kind: QuickNoteAttachmentKind) {
        let fileName: String
        do {
            fileName = try QuickNoteAttachmentStorage.saveImageOrThrow(image)
        } catch {
            showError(
                String(
                    format: AppLocalization.string("quick_note_media_image_save_failed_error_format"),
                    error.localizedDescription
                )
            )
            return
        }
        onAppend(QuickNoteAttachment(kind: kind, fileName: fileName))
    }

    @MainActor
    func toggleAudioRecording() async {
        guard !isRequestingAudio else { return }
        audioRecorder.onInterrupted = onAppend
        isRequestingAudio = true
        defer { isRequestingAudio = false }
        do {
            if let attachment = try await audioRecorder.toggleRecording() {
                onAppend(attachment)
            }
        } catch let error as QuickNoteAudioRecorderError {
            showError(error.userMessage)
        } catch {
            showError(AppLocalization.string("quick_note_media_recording_failed_error"))
        }
    }

    private func handleFileImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            let token = beginImport(message: AppLocalization.string("quick_note_media_importing_files_message"))
            mediaImportTask = Task {
                defer { endImport(token: token) }
                for (index, url) in urls.enumerated() {
                    guard token == importID, !Task.isCancelled else { return }
                    mediaImportMessage = String(
                        format: AppLocalization.string("quick_note_media_importing_files_progress_format"),
                        Int64(index + 1),
                        Int64(urls.count)
                    )
                    do {
                        let attachment = try await Self.copyAttachment(from: url)
                        guard token == importID, !Task.isCancelled else {
                            DataStoreDeferredFileCleanup.quickNoteAttachmentFiles(
                                [attachment.fileName],
                                summary: "quickNoteMediaPicker.cancelledFileImport"
                            )?.perform()
                            return
                        }
                        onAppend(attachment)
                    } catch {
                        guard token == importID, !Task.isCancelled else { return }
                        showError((error as? QuickNoteFileAttachmentImportError)?.userMessage ?? AppLocalization.string("quick_note_media_file_import_failed_error"))
                    }
                }
            }
        case .failure(let error):
            guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
            showError(AppLocalization.string("quick_note_media_file_import_failed_error"))
        }
    }

    private static func copyAttachment(from url: URL) async throws -> QuickNoteAttachment {
        try await FileIOTaskRunner.run(
            priority: .utility,
            logContext: .init(
                event: "quick_note.file_import",
                source: "QuickNoteMediaPicker.handleFileImportResult",
                category: .fileStorage,
                details: ["source_file": url.lastPathComponent]
            )
        ) {
            try QuickNoteFileAttachmentImport.copyFile(from: url)
        }
    }

    private func showError(_ message: String) {
        alertMessage = message
        showAlert = true
    }
}

enum QuickNoteMediaPickerMode {
    case full
    case compact
}
