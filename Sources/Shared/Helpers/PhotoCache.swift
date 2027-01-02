import UIKit
import Foundation

/// Photo compatibility entry points share the same decoded-byte budget as other thumbnails.
final class PhotoCache: Sendable {
    static let shared = PhotoCache()

    func key(for fileName: String, maxPixelSize: CGFloat = 512) -> ThumbnailCacheKey {
        ThumbnailCacheKey(
            canonicalPath: PhotoStorage.cacheCanonicalPath(for: fileName),
            maxPixelSize: Double(maxPixelSize)
        )
    }

    func cachedThumbnail(for fileName: String, maxPixelSize: CGFloat = 512) -> UIImage? {
        StorageThumbnailCache.cachedImage(for: key(for: fileName, maxPixelSize: maxPixelSize))
    }

    func thumbnail(for fileName: String) -> UIImage? {
        StorageThumbnailCache.imageSynchronously(
            for: key(for: fileName), sourceURL: PhotoStorage.thumbnailURL(for: fileName)
        )
    }

    func thumbnailAsync(for fileName: String, maxPixelSize: CGFloat = 512) async -> UIImage? {
        let cacheKey = key(for: fileName, maxPixelSize: maxPixelSize)
        return await StorageThumbnailCache.image(for: cacheKey) {
            let sourceURL = PhotoStorage.thumbnailURL(for: fileName)
            return ThumbnailImageDecoder.decode(at: sourceURL, maxPixelSize: cacheKey.pixelSize)
        }
    }

    func invalidate(fileName: String) {
        StorageThumbnailCache.invalidate(resourceURL: PhotoStorage.fileURL(for: fileName))
    }

    func clear() { StorageThumbnailCache.invalidate(directoryURL: PhotoStorage.photoDir) }
}
