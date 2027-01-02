import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import CoreTransferable
import PhotosUI
import SwiftUI

enum ImageDownsampleService {
    private static let maximumSourceBytes: UInt64 = 64 * 1024 * 1024
    private static let maximumSourcePixels: Int64 = 64_000_000

    private struct PickerImage: Transferable {
        let image: UIImage

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { received in
                guard let image = ImageDownsampleService.downsampledImage(at: received.file, maxPixelSize: 2_400) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return PickerImage(image: image)
            }
        }
    }

    static func pickerImage(_ item: PhotosPickerItem) async -> UIImage? {
        guard !Task.isCancelled,
              let transfer = try? await item.loadTransferable(type: PickerImage.self),
              !Task.isCancelled else { return nil }
        return transfer.image
    }

    private static func sourceByteCountIsAllowed(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return false }
        return (1...maximumSourceBytes).contains(size)
    }

    static func downsampledJPEGData(
        at url: URL,
        maxPixelSize: CGFloat,
        compressionQuality: CGFloat
    ) -> Data? {
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard sourceByteCountIsAllowed(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }
        return downsampledJPEGData(
            source: source,
            maxPixelSize: maxPixelSize,
            compressionQuality: compressionQuality
        )
    }

    static func downsampledJPEGData(
        _ data: Data,
        maxPixelSize: CGFloat,
        compressionQuality: CGFloat
    ) -> Data? {
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard UInt64(data.count) <= maximumSourceBytes,
              let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }
        return downsampledJPEGData(
            source: source,
            maxPixelSize: maxPixelSize,
            compressionQuality: compressionQuality
        )
    }

    private static func downsampledJPEGData(
        source: CGImageSource,
        maxPixelSize: CGFloat,
        compressionQuality: CGFloat
    ) -> Data? {
        guard let image = downsampledCGImage(
            source: source,
            maxPixelSize: maxPixelSize,
            shouldCacheImmediately: false
        ) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: CFDictionary = [
            kCGImageDestinationLossyCompressionQuality: compressionQuality
        ] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return output as Data
    }

    static func downsampledJPEGData(
        _ image: UIImage,
        maxPixelSize: CGFloat,
        compressionQuality: CGFloat
    ) -> Data? {
        let pixelSize = CGSize(
            width: image.size.width * image.scale,
            height: image.size.height * image.scale
        )
        guard maxPixelSize.isFinite, maxPixelSize >= 1,
              pixelSize.width.isFinite, pixelSize.height.isFinite,
              pixelSize.width > 0, pixelSize.height > 0 else { return nil }

        let scale = min(1, maxPixelSize / max(pixelSize.width, pixelSize.height))
        let targetSize = CGSize(
            width: max(1, (pixelSize.width * scale).rounded(.down)),
            height: max(1, (pixelSize.height * scale).rounded(.down))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        // Draw decoded pixels directly, applying UIImage orientation and mirroring.
        // Only the target-sized result is JPEG encoded; no intermediate lossy data.
        return renderer.jpegData(withCompressionQuality: compressionQuality) { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    static func downsampledImage(_ data: Data, maxPixelSize: CGFloat) -> UIImage? {
        guard let image = downsampledCGImage(
            data,
            maxPixelSize: maxPixelSize,
            shouldCacheImmediately: true
        ) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    static func downsampledImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard maxPixelSize > 0 else { return nil }
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard sourceByteCountIsAllowed(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }
        guard let image = downsampledCGImage(
            source: source,
            maxPixelSize: maxPixelSize,
            shouldCacheImmediately: true
        ) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    static func downsampledImageAsync(
        at url: URL,
        maxPixelSize: CGFloat,
        source: String
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        do {
            return try await FileIOTaskRunner.runWithRelay(
                priority: .utility,
                logContext: .init(
                    event: "image.downsample",
                    source: source,
                    category: .fileStorage,
                    details: ["file": url.lastPathComponent]
                )
            ) { relay in
                guard !relay.isCancelled(), !Task.isCancelled else { return nil }
                let image = downsampledImage(at: url, maxPixelSize: maxPixelSize)
                guard !relay.isCancelled(), !Task.isCancelled else { return nil }
                return image
            }
        } catch {
            return nil
        }
    }

    private static func downsampledCGImage(
        _ data: Data,
        maxPixelSize: CGFloat,
        shouldCacheImmediately: Bool
    ) -> CGImage? {
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard UInt64(data.count) <= maximumSourceBytes,
              let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }
        return downsampledCGImage(
            source: source,
            maxPixelSize: maxPixelSize,
            shouldCacheImmediately: shouldCacheImmediately
        )
    }

    private static func downsampledCGImage(
        source: CGImageSource,
        maxPixelSize: CGFloat,
        shouldCacheImmediately: Bool
    ) -> CGImage? {
        guard maxPixelSize.isFinite, maxPixelSize >= 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.int64Value,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.int64Value,
              width > 0, height > 0, width <= maximumSourcePixels / height else { return nil }
        let thumbnailOptions: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: shouldCacheImmediately
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions)
    }
}

/// Editor imports are bounded independently of the on-disk thumbnail cache.
/// Never run more than one full-size image conversion at a time.
actor DraftImageProcessor {
    static let shared = DraftImageProcessor()

    func normalize(_ bytes: Data) -> Data? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            ImageDownsampleService.downsampledJPEGData(bytes, maxPixelSize: 1600, compressionQuality: 0.8)
        }
    }

    func camera(_ image: UIImage, rectification: Bool = false) -> Data? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            if rectification {
                guard let jpeg = image.jpegData(compressionQuality: 0.92) else { return nil }
                return normalize(jpeg)
            }
            return ImageDownsampleService.downsampledJPEGData(image, maxPixelSize: 1600, compressionQuality: 0.8)
        }
    }

    func preview(_ bytes: Data, pixels: CGFloat) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return ImageDownsampleService.downsampledImage(bytes, maxPixelSize: pixels)
    }
}
