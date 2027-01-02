import Foundation
import Metal
import UIKit

extension AppCADRenderer {
    private func offscreenTarget(
        device: MTLDevice, commandQueue: MTLCommandQueue, pxW: Int, pxH: Int
    ) -> (MTLTexture, MTLCommandBuffer, MTLRenderCommandEncoder)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].clearColor = isDarkBackground
            ? MTLClearColor(red: 0.067, green: 0.086, blue: 0.114, alpha: 1.0)
            : MTLClearColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1.0)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        else { return nil }
        return (texture, commandBuffer, encoder)
    }

    func renderMinimapThumbnailAsync(
        viewSize: CGSize = CGSize(width: 118, height: 86),
        scale: CGFloat = 2.0,
        completion: @escaping @MainActor @Sendable (UIImage?) -> Void
    ) {
        guard let device,
              let commandQueue,
              let layout = activeLayout,
              viewSize.width > 1,
              viewSize.height > 1
        else {
            completion(nil)
            return
        }
        let effScale = max(min(scale, 3.0), 1.0)
        let pxW = max(Int((viewSize.width * effScale).rounded()), 2)
        let pxH = max(Int((viewSize.height * effScale).rounded()), 2)
        guard let (texture, commandBuffer, encoder) = offscreenTarget(
            device: device, commandQueue: commandQueue, pxW: pxW, pxH: pxH
        ) else {
            completion(nil)
            return
        }
        let fitted = CADViewportState.fitted(bounds: layout.boundsRect, viewSize: viewSize)
        let minimapLOD = layout.lineCount > 150_000 ? 2 : (layout.lineCount > 45_000 ? 1 : 0)
        encodeGeometry(
            encoder: encoder,
            viewSize: viewSize,
            drawableSize: CGSize(width: pxW, height: pxH),
            contentScale: Float(effScale),
            layout: layout,
            viewportOverride: fitted,
            includeTextAndHighlight: false,
            forcedLOD: minimapLOD
        )
        encoder.endEncoding()
        let textureBox = CADTextureSendableBox(texture)
        commandBuffer.addCompletedHandler { buffer in
            let image: UIImage?
            if buffer.status == .completed {
                image = Self.makeSnapshotImage(from: textureBox.texture, width: pxW, height: pxH, scale: effScale)
            } else {
                image = nil
            }
            Task { @MainActor in
                completion(image)
            }
        }
        commandBuffer.commit()
    }

    func renderSnapshot(
        viewSize: CGSize,
        scale: CGFloat = 2.0,
        viewportOverride: CADViewportState? = nil
    ) async -> UIImage? {
        guard !Task.isCancelled, scale.isFinite, viewSize.width.isFinite, viewSize.height.isFinite,
              let device,
              let commandQueue,
              let layout = activeLayout,
              viewSize.width > 1,
              viewSize.height > 1
        else {
            return nil
        }
        let effScale = max(min(scale, 3.0), 1.0)
        let maxDimension: CGFloat = 4096
        let rawW = max(viewSize.width * effScale, 2)
        let rawH = max(viewSize.height * effScale, 2)
        guard rawW.isFinite, rawH.isFinite else { return nil }
        let clampFactor = min(1.0, maxDimension / max(rawW, rawH))
        let pxW = max(Int((rawW * clampFactor).rounded()), 2)
        let pxH = max(Int((rawH * clampFactor).rounded()), 2)
        let snapshotScale = effScale * clampFactor

        guard let (texture, commandBuffer, encoder) = offscreenTarget(
            device: device, commandQueue: commandQueue, pxW: pxW, pxH: pxH
        ) else { return nil }
        encodeGeometry(
            encoder: encoder,
            viewSize: viewSize,
            drawableSize: CGSize(width: pxW, height: pxH),
            contentScale: Float(snapshotScale),
            layout: layout,
            viewportOverride: viewportOverride
        )
        encoder.endEncoding()
        let completed = await withCheckedContinuation { continuation in
            commandBuffer.addCompletedHandler { buffer in
                continuation.resume(returning: buffer.status == .completed)
            }
            commandBuffer.commit()
        }
        guard completed, !Task.isCancelled else { return nil }
        return Self.makeSnapshotImage(from: texture, width: pxW, height: pxH, scale: snapshotScale)
    }

    nonisolated private static func makeSnapshotImage(
        from texture: MTLTexture,
        width pxW: Int,
        height pxH: Int,
        scale effScale: CGFloat
    ) -> UIImage? {
        let bytesPerRow = pxW * 4
        let totalBytes = bytesPerRow * pxH
        var pixelData = Data(count: totalBytes)
        pixelData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.getBytes(
                base,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, pxW, pxH),
                mipmapLevel: 0
            )
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: pixelData as CFData),
              let cgImage = CGImage(
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: effScale, orientation: .up)
    }
}

private final class CADTextureSendableBox: @unchecked Sendable {
    let texture: MTLTexture
    init(_ texture: MTLTexture) { self.texture = texture }
}
