import UIKit

enum ScannedDocumentPDF {
    // Only the page provider accesses VisionKit. Keep one image in flight and
    // never leave a thread-local UIKit graphics context open across an await.
    static func make(pageCount: Int, imageAt: @MainActor @Sendable (Int) -> UIImage) async -> Data? {
        let data = NSMutableData()
        guard pageCount > 0, let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        var rendered = 0
        for index in 0..<pageCount {
            guard !Task.isCancelled else { break }
            let image = await imageAt(index)
            guard !Task.isCancelled, autoreleasepool(invoking: { draw(image, in: context) }) else { break }
            rendered += 1
        }
        context.closePDF()
        return !Task.isCancelled && rendered == pageCount ? data as Data : nil
    }

    private static func draw(_ image: UIImage, in context: CGContext) -> Bool {
        let page = image.resizedForDocument(longEdge: 1800)
        guard page.size.width > 0, page.size.height > 0 else { return false }
        let compressed = page.jpegData(compressionQuality: 0.7).flatMap { UIImage(data: $0) } ?? page
        var bounds = CGRect(origin: .zero, size: page.size)
        let mediaBox = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox: mediaBox] as CFDictionary)
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        compressed.draw(in: bounds)
        UIGraphicsPopContext()
        context.endPDFPage()
        return true
    }
}
