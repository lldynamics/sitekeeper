import SwiftUI
import PhotosUI
import UIKit

extension QuickNoteAttachmentPickerBar {
    @ViewBuilder
    var toolRow: some View {
        if mode == .compact {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    compactCameraButton
                    compactAudioButton
                    compactPhotoButton
                    compactDrawingButton
                    compactFileButton
                    if onDiscardDraftRequest != nil {
                        compactMoreMenu(includesAttachmentActions: false)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                HStack(alignment: .top, spacing: 12) {
                    compactCameraButton
                    compactAudioButton
                    compactMoreMenu(includesAttachmentActions: true)
                }
            }
            .buttonStyle(.plain)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    PhotosPicker(selection: $selectedMediaItems, maxSelectionCount: 9, matching: .any(of: [.images, .videos])) {
                        toolLabel(AppLocalization.string("quick_note_media_tool_photo"), systemImage: "photo.stack")
                    }
                    .disabled(isImportingMedia)
                    .accessibilityLabel(AppLocalization.string("quick_note_media_add_photo_accessibility_label"))
                    .accessibilityHint(AppLocalization.string("quick_note_media_add_photo_accessibility_hint"))
                    Button { openCamera() } label: {
                        toolLabel(AppLocalization.string("quick_note_media_tool_camera"), systemImage: "camera")
                    }
                    .accessibilityLabel(AppLocalization.string("quick_note_media_take_photo_accessibility_label"))
                    .accessibilityHint(AppLocalization.string("quick_note_media_take_photo_accessibility_hint"))
                    Button {
                        Task { await toggleAudioRecording() }
                    } label: {
                        toolLabel(
                            audioRecorder.isRecording
                            ? AppLocalization.string("quick_note_media_tool_stop_record")
                            : AppLocalization.string("quick_note_media_tool_record"),
                            systemImage: audioRecorder.isRecording ? "stop.fill" : "waveform"
                        )
                    }
                    .tint(audioRecorder.isRecording ? Color.appRisk : Color.appPrimaryAction)
                    .accessibilityLabel(
                        audioRecorder.isRecording
                        ? AppLocalization.string("quick_note_media_stop_recording_accessibility_label")
                        : AppLocalization.string("quick_note_media_start_recording_accessibility_label")
                    )
                    .accessibilityHint(
                        audioRecorder.isRecording
                        ? AppLocalization.string("quick_note_media_stop_recording_accessibility_hint")
                        : AppLocalization.string("quick_note_media_start_recording_accessibility_hint")
                    )
                    Button { showDrawing = true } label: {
                        toolLabel(AppLocalization.string("quick_note_media_tool_drawing"), systemImage: "pencil.and.outline")
                    }
                    .accessibilityLabel(AppLocalization.string("quick_note_media_add_drawing_accessibility_label"))
                    .accessibilityHint(AppLocalization.string("quick_note_media_add_drawing_accessibility_hint"))
                    Button { showFileImporter = true } label: {
                        toolLabel(AppLocalization.string("quick_note_media_tool_file"), systemImage: "paperclip")
                    }
                    .accessibilityLabel(AppLocalization.string("quick_note_media_import_file_accessibility_label"))
                    .accessibilityHint(AppLocalization.string("quick_note_media_import_file_accessibility_hint"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var compactCameraButton: some View {
        Button { openCamera() } label: {
            compactToolLabel(AppLocalization.string("quick_note_media_tool_camera"), systemImage: "camera")
        }
        .accessibilityIdentifier("quick-note-take-photo")
        .accessibilityLabel(AppLocalization.string("quick_note_media_take_photo_accessibility_label"))
        .accessibilityHint(AppLocalization.string("quick_note_media_take_photo_accessibility_hint"))
    }

    private var compactAudioButton: some View {
        Button {
            Task { await toggleAudioRecording() }
        } label: {
            compactToolLabel(
                AppLocalization.string(audioRecorder.isRecording ? "quick_note_media_tool_stop_record" : "quick_note_media_tool_voice"),
                systemImage: audioRecorder.isRecording ? "stop.fill" : "waveform",
                isActive: audioRecorder.isRecording
            )
        }
        .accessibilityIdentifier("quick-note-record-audio")
        .accessibilityLabel(
            audioRecorder.isRecording
            ? AppLocalization.string("quick_note_media_stop_recording_accessibility_label")
            : AppLocalization.string("quick_note_media_start_recording_accessibility_label")
        )
        .accessibilityHint(
            audioRecorder.isRecording
            ? AppLocalization.string("quick_note_media_stop_recording_accessibility_hint")
            : AppLocalization.string("quick_note_media_start_recording_accessibility_hint")
        )
    }

    private var compactPhotoButton: some View {
        Button { showPhotoLibrary = true } label: {
            compactToolLabel(AppLocalization.string("quick_note_media_tool_photo"), systemImage: "photo.stack")
        }
        .disabled(isImportingMedia)
        .accessibilityLabel(AppLocalization.string("quick_note_media_add_photo_accessibility_label"))
        .accessibilityHint(AppLocalization.string("quick_note_media_add_photo_accessibility_hint"))
    }

    private var compactDrawingButton: some View {
        Button { showDrawing = true } label: {
            compactToolLabel(AppLocalization.string("quick_note_media_tool_drawing"), systemImage: "pencil.and.outline")
        }
        .accessibilityIdentifier("quick-note-add-drawing")
        .accessibilityLabel(AppLocalization.string("quick_note_media_add_drawing_accessibility_label"))
        .accessibilityHint(AppLocalization.string("quick_note_media_add_drawing_accessibility_hint"))
    }

    private var compactFileButton: some View {
        Button { showFileImporter = true } label: {
            compactToolLabel(AppLocalization.string("quick_note_media_tool_file"), systemImage: "paperclip")
        }
        .accessibilityLabel(AppLocalization.string("quick_note_media_import_file_accessibility_label"))
        .accessibilityHint(AppLocalization.string("quick_note_media_import_file_accessibility_hint"))
    }

    private func compactMoreMenu(includesAttachmentActions: Bool) -> some View {
        Menu {
            if includesAttachmentActions {
                Button { showPhotoLibrary = true } label: {
                    Label(AppLocalization.string("quick_note_media_tool_photo"), systemImage: "photo.stack")
                }
                .disabled(isImportingMedia)
                .accessibilityLabel(AppLocalization.string("quick_note_media_add_photo_accessibility_label"))
                .accessibilityHint(AppLocalization.string("quick_note_media_add_photo_accessibility_hint"))

                Button { showDrawing = true } label: {
                    Label(AppLocalization.string("quick_note_media_tool_drawing"), systemImage: "pencil.and.outline")
                }
                .accessibilityIdentifier("quick-note-add-drawing")

                Button { showFileImporter = true } label: {
                    Label(AppLocalization.string("quick_note_media_tool_file"), systemImage: "paperclip")
                }
                .accessibilityLabel(AppLocalization.string("quick_note_media_import_file_accessibility_label"))
                .accessibilityHint(AppLocalization.string("quick_note_media_import_file_accessibility_hint"))
            }

            if let onDiscardDraftRequest {
                if includesAttachmentActions { Divider() }
                Button(role: .destructive, action: onDiscardDraftRequest) {
                    Label(AppLocalization.string("quick_note_composer_discard_draft_button"), systemImage: "trash")
                }
            }
        } label: {
            compactToolLabel(AppLocalization.string("quick_note_media_tool_more"), systemImage: "ellipsis")
        }
        .accessibilityLabel(AppLocalization.string("quick_note_media_more_accessibility_label"))
        .accessibilityIdentifier("quick-note-more-tools")
    }

    nonisolated private func compactToolLabel(_ title: String, systemImage: String, isActive: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.title2.weight(.medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isActive ? Color.appRisk : Color.appPrimaryAction)
            Text(title)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 44, minHeight: 52)
        .contentShape(Rectangle())
    }

    nonisolated private func toolLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
    }
}
