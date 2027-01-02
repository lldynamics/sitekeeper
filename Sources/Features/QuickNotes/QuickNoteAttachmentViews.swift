import SwiftUI
import AVFoundation
import AVKit
import UIKit
import QuickLook

struct QuickNoteAttachmentStrip: View {
    let attachments: [QuickNoteAttachment]
    var showsRemoveButton = true
    let onPreview: (QuickNoteAttachment) -> Void
    let onRemove: (QuickNoteAttachment) -> Void

    @ScaledMetric(relativeTo: .caption2) private var fileCardWidth: CGFloat = 130

    var body: some View {
        // A list of documents needs the names to distinguish identical icons.
        // Keep the horizontal strip for mixed media and removable attachments.
        if !showsRemoveButton, attachments.allSatisfy({ $0.attachmentKind == .file }) {
            VStack(alignment: .leading, spacing: 6) {
                attachmentButtons(asRows: true)
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    attachmentButtons(asRows: false)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func attachmentButtons(asRows: Bool) -> some View {
        ForEach(attachments) { attachment in
            ZStack(alignment: .topTrailing) {
                Button { onPreview(attachment) } label: {
                    if asRows {
                        fileRow(attachment)
                    } else {
                        attachmentCard(attachment)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    attachment.attachmentKind == .audio
                    ? AppLocalization.string("quick_note_attachment_play_audio_accessibility_label")
                    : AppLocalization.string("quick_note_attachment_preview_accessibility_label")
                )
                .accessibilityValue("\(attachment.attachmentKind.title) \(label(for: attachment))")
                .accessibilityHint(
                    attachment.attachmentKind == .audio
                    ? AppLocalization.string("quick_note_attachment_play_audio_accessibility_hint")
                    : AppLocalization.string("quick_note_attachment_preview_accessibility_hint")
                )

                if showsRemoveButton {
                    Button { onRemove(attachment) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.55))
                    }
                    .offset(x: 5, y: -5)
                    .accessibilityLabel(AppLocalization.string("quick_note_attachment_remove_accessibility_label"))
                    .accessibilityValue("\(attachment.attachmentKind.title) \(label(for: attachment))")
                    .accessibilityHint(AppLocalization.string("quick_note_attachment_remove_accessibility_hint"))
                }
            }
        }
    }

    private func fileRow(_ attachment: QuickNoteAttachment) -> some View {
        HStack(spacing: 8) {
            Image(systemName: attachment.attachmentKind.systemImage)
                .foregroundStyle(.appWarning)
            Text(label(for: attachment))
                .lineLimit(3)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    private func attachmentCard(_ attachment: QuickNoteAttachment) -> some View {
        let isFile = attachment.attachmentKind == .file
        return VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.secondarySystemBackground))
                attachmentPreview(attachment)
                if attachment.attachmentKind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.45))
                }
            }
            .frame(width: 78, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(label(for: attachment))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(isFile ? 2 : 1)
                .truncationMode(isFile ? .middle : .tail)
        }
        .frame(width: isFile ? min(260, fileCardWidth) : 82)
    }

    private func attachmentPreview(_ attachment: QuickNoteAttachment) -> some View {
        QuickNoteAttachmentThumbnail(attachment: attachment, maxPointSize: 120) {
            Image(systemName: attachment.attachmentKind.systemImage)
                .font(.title2)
                .foregroundStyle(.appWarning)
        }
    }

    private func label(for attachment: QuickNoteAttachment) -> String {
        if attachment.attachmentKind == .audio, let duration = attachment.displayDurationSeconds {
            return String(
                format: AppLocalization.string("quick_note_attachment_audio_duration_format"),
                Int64(duration)
            )
        }
        if attachment.attachmentKind == .video,
           let size = QuickNoteAttachmentStorage.formattedFileSize(for: attachment.fileName) {
            return String(
                format: AppLocalization.string("quick_note_attachment_video_size_format"),
                size
            )
        }
        if attachment.attachmentKind == .file {
            return attachment.displayName
        }
        return attachment.attachmentKind.title
    }
}

struct QuickNoteAttachmentPreview: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: QuickNoteAttachment
    @State private var previewImage: UIImage?
    @State private var attemptedImageLoad = false
    @State private var videoPlayer: AVPlayer?
    @State private var videoPlayerID = UUID()
    @State private var videoObservation: NSKeyValueObservation?
    @State private var videoError: String?

    var body: some View {
        NavigationStack {
            Group {
                switch attachment.attachmentKind {
                case .photo, .drawing:
                    imagePreview
                case .video:
                    videoPreview
                case .audio:
                    audioPreview
                case .file:
                    filePreview
                }
            }
            .navigationTitle(inAppPreviewURL == nil ? attachment.attachmentKind.title : attachment.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("quick_note_attachment_close_button")) { dismiss() }
                        .accessibilityIdentifier("quick-note-attachment-close")
                }
                if let inAppPreviewURL {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: inAppPreviewURL) {
                            Label(AppLocalization.string("quick_note_attachment_open_or_share"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("quick-note-pdf-share")
                    }
                }
            }
        }
    }

    private var inAppPreviewURL: URL? {
        guard attachment.attachmentKind == .file else { return nil }
        let url = QuickNoteAttachmentStorage.fileURL(for: attachment.fileName)
        let route = AppFilePreviewRoute.route(for: url)
        return (route == .pdf || route == .cad) ? url : nil
    }

    @ViewBuilder
    private var imagePreview: some View {
        if let previewImage {
            QuickNoteImagePreviewController(image: previewImage)
                .ignoresSafeArea(edges: .bottom)
        } else if attemptedImageLoad {
            ContentUnavailableView(AppLocalization.string("quick_note_attachment_file_missing"), systemImage: "exclamationmark.triangle")
        } else {
            ProgressView(AppLocalization.string("quick_note_attachment_loading"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: attachment.fileName) {
                    await loadImagePreview()
                }
        }
    }

    private func loadImagePreview() async {
        attemptedImageLoad = false
        guard let data = await QuickNoteAttachmentStorage.dataAsync(for: attachment.fileName),
              let image = UIImage(data: data) else {
            previewImage = nil
            attemptedImageLoad = true
            return
        }
        previewImage = image
        attemptedImageLoad = true
    }

    @ViewBuilder
    private var videoPreview: some View {
        if QuickNoteAttachmentStorage.exists(fileName: attachment.fileName) {
            VideoPlayer(player: videoPlayer)
                .onAppear {
                    if videoPlayer == nil {
                        let player = AVPlayer(url: QuickNoteAttachmentStorage.fileURL(for: attachment.fileName))
                        videoPlayer = player
                        videoObservation = player.observe(\.timeControlStatus, options: [.new]) { player, _ in
                            Task { @MainActor [weak player] in
                                guard let player, videoPlayer === player else { return }
                                let coordinator = QuickNoteAudioPlaybackCoordinator.shared
                                if player.timeControlStatus == .paused {
                                    coordinator.endPlayback(id: videoPlayerID)
                                } else if !coordinator.beginPlayback(id: videoPlayerID, onStop: { [weak player] in player?.pause() }) {
                                    player.pause()
                                    videoError = coordinator.playbackError ?? AppLocalization.string("操作失败")
                                } else {
                                    videoError = nil
                                }
                            }
                        }
                    }
                }
                .overlay { if let videoError { Text(videoError) } }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
                    if QuickNoteAudioPlaybackCoordinator.lostOutput(notification) { videoPlayer?.pause() }
                }
                .onDisappear {
                    videoObservation = nil
                    QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: videoPlayerID)
                    videoPlayer?.pause()
                    videoPlayer = nil
                }
        } else {
            ContentUnavailableView(AppLocalization.string("quick_note_attachment_video_missing"), systemImage: "exclamationmark.triangle")
        }
    }

    @ViewBuilder
    private var audioPreview: some View {
        if QuickNoteAttachmentStorage.exists(fileName: attachment.fileName) {
            QuickNoteAudioPlayer(url: QuickNoteAttachmentStorage.fileURL(for: attachment.fileName))
                .padding()
        } else {
            ContentUnavailableView(AppLocalization.string("quick_note_attachment_audio_missing"), systemImage: "exclamationmark.triangle")
        }
    }

    @ViewBuilder
    private var filePreview: some View {
        if QuickNoteAttachmentStorage.exists(fileName: attachment.fileName) {
            let url = QuickNoteAttachmentStorage.fileURL(for: attachment.fileName)
            VStack(spacing: 0) {
                QuickNoteFilePreviewController(url: url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if inAppPreviewURL == nil {
                    fileDetails(url: url)
                }
            }
        } else {
            ContentUnavailableView(AppLocalization.string("quick_note_attachment_file_missing"), systemImage: "exclamationmark.triangle")
        }
    }

    private func fileDetails(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(attachment.displayName, systemImage: attachment.attachmentKind.systemImage)
                .font(.callout.weight(.semibold))
                .lineLimit(2)
            if let size = QuickNoteAttachmentStorage.formattedFileSize(for: attachment.fileName) {
                Text(size)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ShareLink(item: url) {
                Label(AppLocalization.string("quick_note_attachment_open_or_share"), systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.appProminent())
        }
        .padding()
        .background(Color(.systemGroupedBackground))
    }
}

struct QuickNoteInlineAudioAttachmentPlayer: View {
    let attachment: QuickNoteAttachment
    var onClose: () -> Void = {}

    var body: some View {
        if QuickNoteAttachmentStorage.exists(fileName: attachment.fileName) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(title, systemImage: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(AppLocalization.string("quick_note_attachment_collapse_audio_player_accessibility_label"))
                }

                QuickNoteAudioPlayer(
                    url: QuickNoteAttachmentStorage.fileURL(for: attachment.fileName),
                    style: .inline
                )
            }
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Label(AppLocalization.string("quick_note_attachment_audio_missing"), systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var title: String {
        guard let duration = attachment.displayDurationSeconds else {
            return AppLocalization.string("quick_note_attachment_audio_title")
        }
        return String(
            format: AppLocalization.string("quick_note_attachment_audio_duration_format"),
            Int64(duration)
        )
    }
}
