import Foundation
import CoreGraphics
import ImageIO

/// The immutable decoded pixels are shared across readers; no drawing context is shared.
final class DecodedThumbnail: @unchecked Sendable {
    let image: CGImage

    init(image: CGImage) { self.image = image }

    var decodedByteCost: Int {
        let bytes = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        return bytes.overflow ? Int.max : bytes.partialValue
    }
}

enum ThumbnailImageDecoder {
    static func decode(at url: URL, maxPixelSize: Int) -> DecodedThumbnail? {
        guard maxPixelSize > 0, !Task.isCancelled,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0, bytes <= 128 * 1024 * 1024 else { return nil }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 120_000_000 / height,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary), !Task.isCancelled else { return nil }
        return DecodedThumbnail(image: image)
    }
}

struct ThumbnailCacheKey: Hashable, Sendable {
    let resource: String
    let pixelSize: Int
    let variant: String

    init(resourceURL: URL, maxPixelSize: Double, variant: String = "image") {
        resource = ThumbnailCachePath.canonicalPath(for: resourceURL)
        pixelSize = Self.normalizedPixelSize(maxPixelSize)
        self.variant = variant
    }

    /// Pure in-memory key initializer when the parent directory's canonical path is already known.
    init(canonicalPath: String, maxPixelSize: Double, variant: String = "image") {
        resource = canonicalPath
        pixelSize = Self.normalizedPixelSize(maxPixelSize)
        self.variant = variant
    }

    private static func normalizedPixelSize(_ value: Double) -> Int {
        value.isFinite ? Int(min(2_048, max(1, value.rounded(.up)))) : 1
    }
}
