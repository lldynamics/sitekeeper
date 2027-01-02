#if canImport(UIKit)
import Foundation
import UIKit
import PDFKit

/// One process-wide budget for photo, project-file and quick-note thumbnails.
enum StorageThumbnailCache {
    private final class Storage: @unchecked Sendable {
        let cache = BudgetedResourceCache<ThumbnailCacheKey, DecodedThumbnail>(
            costLimit: 64 * 1_024 * 1_024, countLimit: 256, cost: { $0.decodedByteCost }
        )
        private var memoryWarningObserver: NSObjectProtocol?

        init() {
            memoryWarningObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
            ) { [weak self] _ in self?.cache.purgeRetainedValues() }
        }

        deinit {
            if let memoryWarningObserver { NotificationCenter.default.removeObserver(memoryWarningObserver) }
        }
    }

    private static let storage = Storage()

    // Internal read-only diagnostics used by isolated runtime validation.
    static var statistics: BudgetedResourceCache<ThumbnailCacheKey, DecodedThumbnail>.Statistics {
        storage.cache.statistics
    }

    static var costLimit: Int { storage.cache.costLimit }
    static var countLimit: Int { storage.cache.countLimit }

    static func cachedImage(for key: ThumbnailCacheKey) -> UIImage? {
        storage.cache.cachedValue(for: key).map { UIImage(cgImage: $0.image) }
    }

    static func image(for key: ThumbnailCacheKey, sourceURL: URL) async -> UIImage? {
        await image(for: key) {
            ThumbnailImageDecoder.decode(at: sourceURL, maxPixelSize: key.pixelSize)
        }
    }

    static func image(
        for key: ThumbnailCacheKey,
        loader: @escaping @Sendable () async -> DecodedThumbnail?
    ) async -> UIImage? {
        let value = await storage.cache.value(for: key, loader: loader)
        guard !Task.isCancelled else { return nil }
        return value.map { UIImage(cgImage: $0.image) }
    }

    static func imageSynchronously(for key: ThumbnailCacheKey, sourceURL: URL) -> UIImage? {
        storage.cache.synchronousValue(for: key) {
            ThumbnailImageDecoder.decode(at: sourceURL, maxPixelSize: key.pixelSize)
        }.map { UIImage(cgImage: $0.image) }
    }

    /// Keep PDF and photo previews under the same decoded-byte budget. A
    /// replacement at the same path must never inherit its predecessor's image.
    static func preview(
        url: URL, size: CGSize, variant: String, isPDF: Bool,
        image: @escaping @Sendable () async -> CGImage?
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let load: @Sendable () async -> DecodedThumbnail? = {
            if isPDF { return await PDFRenderer.shared.firstPage(url: url, size: size) }
            return await image().map(DecodedThumbnail.init(image:))
        }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let stamp = attrs[.modificationDate] as? Date,
              let inode = attrs[.systemFileNumber] as? NSNumber,
              let length = attrs[.size] as? NSNumber else {
            // A provider without revision metadata can still supply a usable image.
            return await load().map { UIImage(cgImage: $0.image) }
        }
        let key = ThumbnailCacheKey(
            resourceURL: url, maxPixelSize: max(size.width, size.height),
            variant: "\(variant)-\(isPDF)-\(size.width)x\(size.height)-\(inode)-\(length)-\(stamp.timeIntervalSince1970)"
        )
        return await self.image(for: key, loader: load)
    }

    private actor PDFRenderer {
        static let shared = PDFRenderer()

        func firstPage(url: URL, size: CGSize) -> DecodedThumbnail? {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                guard let page = PDFDocument(url: url)?.page(at: 0),
                      let pixels = page.thumbnail(of: size, for: .cropBox).cgImage else { return nil }
                return DecodedThumbnail(image: pixels)
            }
        }
    }

    static func invalidate(resourceURL: URL) {
        let path = ThumbnailCachePath.canonicalPath(for: resourceURL)
        storage.cache.invalidate { $0.resource == path }
        notify(.resource(resourceURL))
    }

    static func invalidate(directoryURL: URL) {
        let directory = ThumbnailCachePath.canonicalPath(for: directoryURL)
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        storage.cache.invalidate { $0.resource.hasPrefix(prefix) }
        notify(.directory(directoryURL))
    }

    static func clear() {
        storage.cache.clear()
        notify(.all)
    }

    private static func notify(_ invalidation: ThumbnailCacheInvalidation) {
        NotificationCenter.default.post(name: ThumbnailCacheInvalidation.notificationName, object: invalidation)
    }
}
#endif
