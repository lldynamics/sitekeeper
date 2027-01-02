import SwiftUI
import UIKit
import Combine

struct AsyncPhotoThumbnailImageView<Content: View, Placeholder: View>: View {
    @Environment(\.displayScale) private var displayScale
    let fileName: String?
    var maxPointSize: CGFloat = 120
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: (key: ThumbnailCacheKey, revision: UInt64, image: UIImage)?
    @State private var reloadRevision: UInt64 = 0

    var body: some View {
        let key = requestKey
        let request = ThumbnailViewRequest(key: key, revision: reloadRevision)
        let displayedImage = resolvedImage(for: key)
        Group {
            if let displayedImage {
                content(Image(uiImage: displayedImage))
            } else {
                placeholder()
            }
        }
        .reloadThumbnail(onInvalidationOfCanonicalPath: key?.resource) {
            loaded = nil
            reloadRevision &+= 1
        }
        .task(id: request) {
            guard let fileName, let key else {
                loaded = nil
                return
            }
            if let cached = StorageThumbnailCache.cachedImage(for: key) {
                loaded = (key, reloadRevision, cached)
                return
            }
            if loaded?.key != key {
                loaded = nil
            }
            let loadedImage = await PhotoStorage.thumbnailAsync(
                for: fileName, maxPixelSize: maxPointSize * displayScale
            )
            guard !Task.isCancelled else { return }
            loaded = loadedImage.map { (key, reloadRevision, $0) }
        }
    }

    private func resolvedImage(for key: ThumbnailCacheKey?) -> UIImage? {
        guard let key else { return nil }
        if let loaded, loaded.key == key, loaded.revision == reloadRevision {
            return loaded.image
        }
        return StorageThumbnailCache.cachedImage(for: key)
    }

    private var requestKey: ThumbnailCacheKey? {
        fileName.map { PhotoCache.shared.key(for: $0, maxPixelSize: maxPointSize * displayScale) }
    }
}

struct AsyncQuickNoteAttachmentImageView<Content: View, Placeholder: View>: View {
    @Environment(\.displayScale) private var displayScale
    let fileName: String
    var isVideo = false
    var maxPointSize: CGFloat = 120
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: (key: ThumbnailCacheKey, revision: UInt64, image: UIImage)?
    @State private var reloadRevision: UInt64 = 0

    var body: some View {
        let key = requestKey
        let request = ThumbnailViewRequest(key: key, revision: reloadRevision)
        let displayedImage = resolvedImage(for: key)
        Group {
            if let displayedImage {
                content(Image(uiImage: displayedImage))
            } else {
                placeholder()
            }
        }
        .reloadThumbnail(onInvalidationOfCanonicalPath: key.resource) {
            loaded = nil
            reloadRevision &+= 1
        }
        .task(id: request) {
            if let cached = StorageThumbnailCache.cachedImage(for: key) {
                loaded = (key, reloadRevision, cached)
                return
            }
            if loaded?.key != key {
                loaded = nil
            }
            let loadedImage: UIImage?
            if isVideo {
                loadedImage = await QuickNoteAttachmentStorage.videoThumbnail(for: fileName)
            } else {
                loadedImage = await QuickNoteAttachmentStorage.thumbnailAsync(
                    for: fileName,
                    maxPixelSize: maxPointSize * displayScale
                )
            }
            guard !Task.isCancelled else { return }
            loaded = loadedImage.map { (key, reloadRevision, $0) }
        }
    }

    private func resolvedImage(for key: ThumbnailCacheKey) -> UIImage? {
        if let loaded, loaded.key == key, loaded.revision == reloadRevision {
            return loaded.image
        }
        return StorageThumbnailCache.cachedImage(for: key)
    }

    private var requestKey: ThumbnailCacheKey {
        QuickNoteAttachmentStorage.thumbnailCacheKey(
            for: fileName,
            maxPixelSize: maxPointSize * displayScale,
            isVideo: isVideo
        )
    }
}

struct QuickNoteAttachmentThumbnail<Placeholder: View>: View {
    let attachment: QuickNoteAttachment
    let maxPointSize: CGFloat
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        switch attachment.attachmentKind {
        case .photo, .drawing, .video:
            AsyncQuickNoteAttachmentImageView(
                fileName: attachment.fileName,
                isVideo: attachment.attachmentKind == .video,
                maxPointSize: maxPointSize
            ) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                placeholder()
            }
        case .audio, .file:
            placeholder()
        }
    }
}

private struct ThumbnailViewRequest: Hashable {
    let key: ThumbnailCacheKey?
    let revision: UInt64
}

extension View {
    func reloadThumbnail(onInvalidationOf resourceURL: URL?, perform action: @escaping () -> Void) -> some View {
        let canonicalPath = resourceURL.map(ThumbnailCachePath.canonicalPath(for:))
        return reloadThumbnail(onInvalidationOfCanonicalPath: canonicalPath, perform: action)
    }

    func reloadThumbnail(onInvalidationOfCanonicalPath canonicalPath: String?, perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: ThumbnailCacheInvalidation.notificationName)
            .receive(on: RunLoop.main)) { notification in
            guard let canonicalPath,
                  let invalidation = notification.object as? ThumbnailCacheInvalidation,
                  invalidation.affects(canonicalPath: canonicalPath) else { return }
            action()
        }
    }
}

/// Draft IDs refer to immutable bytes. Caption and tag edits keep the decoded image.
struct DraftThumbnail<Content: View, Placeholder: View>: View {
    let id: UUID
    let data: Data
    let points: CGFloat
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @Environment(\.displayScale) private var scale
    @State private var loaded: (Request, UIImage)?

    private struct Request: Hashable {
        let id: UUID
        let pixels: CGFloat
    }

    var body: some View {
        let request = Request(id: id, pixels: points * scale)
        Group {
            if let loaded, loaded.0 == request { content(Image(uiImage: loaded.1)) } else { placeholder() }
        }
        .task(id: request) {
            guard loaded?.0 != request else { return }
            let preview = await DraftImageProcessor.shared.preview(data, pixels: request.pixels)
            guard !Task.isCancelled else { return }
            loaded = preview.map { (request, $0) }
        }
    }
}
