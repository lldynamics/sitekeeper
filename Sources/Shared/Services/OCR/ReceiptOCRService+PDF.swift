import Foundation
import PDFKit
import UIKit
import Vision

extension ReceiptOCRService {
    static let maximumPDFPagesToScan = 8

    struct PDFRecognitionOutput: Equatable {
        let text: String
        let scannedPageCount: Int
        let totalPageCount: Int
        let qrPayloads: [String]

        init(text: String, scannedPageCount: Int, totalPageCount: Int, qrPayloads: [String] = []) {
            self.text = text
            self.scannedPageCount = scannedPageCount
            self.totalPageCount = totalPageCount
            self.qrPayloads = qrPayloads
        }
    }

    static func recognizeFromPDF(
        _ url: URL,
        maxPages: Int = maximumPDFPagesToScan
    ) throws -> PDFRecognitionOutput {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw ReceiptOCRServiceError.recognizeFailed
        }
        return try recognizeText(in: document, maxPages: maxPages)
    }

    static func recognizeFromPDFData(
        _ data: Data,
        maxPages: Int = maximumPDFPagesToScan
    ) throws -> PDFRecognitionOutput {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else {
            throw ReceiptOCRServiceError.recognizeFailed
        }
        return try recognizeText(in: document, maxPages: maxPages)
    }

    static func usableEmbeddedPDFPageLines(from rawText: String?) -> [String]? {
        guard let rawText else { return nil }
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { normalizeLine($0) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let joined = lines.joined(separator: "\n")
        guard !joined.contains("\u{FFFD}") else { return nil }
        let parsed = parseStructuredResult(from: joined)
        let hasFinancialDetail = parsed.amount?.isEmpty == false
            || !parsed.amountCandidates.isEmpty
            || !parsed.lineItems.isEmpty
        return hasFinancialDetail ? lines : nil
    }

    static func recognizeText(
        in document: PDFDocument,
        maxPages: Int = maximumPDFPagesToScan,
        visionRecognizePage: ((PDFPage) -> [String])? = nil
    ) throws -> PDFRecognitionOutput {
        let totalPages = document.pageCount
        let pagesToScan = min(totalPages, max(1, maxPages))
        var lines = [String]()
        var payloads = [String]()
        for index in 0..<pagesToScan {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let embedded = page.string
                if let usable = usableEmbeddedPDFPageLines(from: embedded) {
                    lines.append(contentsOf: usable)
                    return
                }
                let fallback = embedded?.components(separatedBy: .newlines) ?? []
                let recognized: [String]
                if let visionRecognizePage {
                    recognized = visionRecognizePage(page)
                } else if let image = renderedImage(for: page)?.cgImage, !Task.isCancelled {
                    let result = performVisionOCR(on: image)
                    recognized = result.lines
                    payloads.append(contentsOf: result.qrPayloads)
                } else {
                    recognized = []
                }
                lines.append(contentsOf: recognized.isEmpty ? fallback : recognized)
            }
        }
        try Task.checkCancellation()
        return PDFRecognitionOutput(
            text: lines.joined(separator: "\n"),
            scannedPageCount: pagesToScan,
            totalPageCount: totalPages,
            qrPayloads: payloads
        )
    }

    private static func performVisionOCR(on cgImage: CGImage) -> (lines: [String], qrPayloads: [String]) {
        (try? recognizeCGImage(cgImage)) ?? ([], [])
    }

    static func renderedImage(for page: PDFPage) -> UIImage? {
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return nil }
        let normalizedRotation = ((page.rotation % 360) + 360) % 360
        let isQuarterTurn = normalizedRotation == 90 || normalizedRotation == 270
        let orientedWidth = isQuarterTurn ? pageBounds.height : pageBounds.width
        let orientedHeight = isQuarterTurn ? pageBounds.width : pageBounds.height
        let maxSide: CGFloat = 2_000
        let scale = min(maxSide / max(orientedWidth, orientedHeight), 2)
        let targetSize = CGSize(width: max(orientedWidth * scale, 1), height: max(orientedHeight * scale, 1))
        let thumbnail = page.thumbnail(of: targetSize, for: .mediaBox)
        let renderSize = (thumbnail.size.width > 0 && thumbnail.size.height > 0) ? thumbnail.size : targetSize
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: renderSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: renderSize))
            thumbnail.draw(in: CGRect(origin: .zero, size: renderSize))
        }
    }
}
