import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

struct ReceiptOCRAmountCandidate: Identifiable, Equatable {
    var amount: String
    var confidence: Double
    var sourceLine: String

    var id: String {
        "\(amount)|\(sourceLine)"
    }

    var confidencePercent: Int {
        Int((confidence * 100).rounded())
    }
}

struct ReceiptOCRLineItem: Identifiable, Equatable {
    var name: String
    var quantity: String
    var unit: String
    var unitPrice: String?
    var sourceLine: String

    var id: String {
        "\(name)|\(quantity)|\(unit)|\(sourceLine)"
    }
}

struct ReceiptQRInvoicePayload: Equatable, Sendable {
    var invoiceCode: String?
    var invoiceNumber: String
    var amount: String?
    var date: String?
}

struct ReceiptOCRResult {
    var amount: String?
    var amountCandidates: [ReceiptOCRAmountCandidate]
    var date: String?
    var counterparty: String?
    var invoiceNumber: String?
    var lineItems: [ReceiptOCRLineItem] = []
    var recognizedText: String
    var scannedPDFPageCount: Int?
    var totalPDFPageCount: Int?
    var qrInvoicePayload: ReceiptQRInvoicePayload?

    var didTruncatePDFPages: Bool {
        guard let scannedPDFPageCount, let totalPDFPageCount else { return false }
        return totalPDFPageCount > scannedPDFPageCount
    }

    var hasStructuredValue: Bool {
        !amountCandidates.isEmpty ||
        amount?.isEmpty == false ||
        date?.isEmpty == false ||
        counterparty?.isEmpty == false ||
        invoiceNumber?.isEmpty == false ||
        !lineItems.isEmpty
    }
}

enum ReceiptOCRServiceError: LocalizedError {
    case unsupportedFile
    case recognizeFailed
    case noStructuredResult

    var errorDescription: String? {
        switch self {
        case .unsupportedFile:
            return AppLocalization.string("仅支持图片或 PDF 票据识别。")
        case .recognizeFailed:
            return AppLocalization.string("未能识别票据文字，请换一张更清晰的图片。")
        case .noStructuredResult:
            return AppLocalization.string("已识别到文字，但未提取到金额/日期/单位等关键字段。")
        }
    }
}

enum ReceiptOCRService {
    private struct RecognizedSourceText {
        let text: String
        let qrPayloads: [String]
        let scannedPDFPageCount: Int?
        let totalPDFPageCount: Int?
    }

    struct RecognizedTextBox: Sendable {
        let text: String
        let minX: Double
        let midY: Double
        let height: Double
    }

    static func recognize(from url: URL) async throws -> ReceiptOCRResult {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // URL errors can include the provider's original file name. The caller logs only a code.
        let recognized = try await FileIOTaskRunner.run(priority: .userInitiated) {
            try recognizeTextSynchronously(from: url)
        }
        var result = parseStructuredResult(from: recognized.text, qrPayloads: recognized.qrPayloads)
        result.scannedPDFPageCount = recognized.scannedPDFPageCount
        result.totalPDFPageCount = recognized.totalPDFPageCount
        guard result.hasStructuredValue else {
            throw ReceiptOCRServiceError.noStructuredResult
        }
        return result
    }

    static func recognize(pdfData: Data, suggestedName: String = "scan.pdf") async throws -> ReceiptOCRResult {
        let recognized = try await FileIOTaskRunner.run(
            priority: .userInitiated,
            logContext: .init(
                event: "receipt_ocr.recognize_pdf_data",
                source: "ReceiptOCRService.recognize(pdfData:)",
                category: .fileStorage,
                details: ["bytes": "\(pdfData.count)"]
            )
        ) {
            let output = try recognizeFromPDFData(pdfData)
            guard !output.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !output.qrPayloads.isEmpty else {
                throw ReceiptOCRServiceError.recognizeFailed
            }
            return output
        }
        var result = parseStructuredResult(from: recognized.text, qrPayloads: recognized.qrPayloads)
        result.scannedPDFPageCount = recognized.scannedPageCount
        result.totalPDFPageCount = recognized.totalPageCount
        guard result.hasStructuredValue else {
            throw ReceiptOCRServiceError.noStructuredResult
        }
        return result
    }

    private static func recognizeTextSynchronously(from url: URL) throws -> RecognizedSourceText {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            let output = try recognizeFromPDF(url)
            guard !output.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !output.qrPayloads.isEmpty else {
                throw ReceiptOCRServiceError.recognizeFailed
            }
            return RecognizedSourceText(
                text: output.text,
                qrPayloads: output.qrPayloads,
                scannedPDFPageCount: output.scannedPageCount,
                totalPDFPageCount: output.totalPageCount
            )
        }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .image) {
            let (text, qrPayloads) = try recognizeFromImageURL(url)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !qrPayloads.isEmpty else {
                throw ReceiptOCRServiceError.recognizeFailed
            }
            return RecognizedSourceText(text: text, qrPayloads: qrPayloads, scannedPDFPageCount: nil, totalPDFPageCount: nil)
        }
        throw ReceiptOCRServiceError.unsupportedFile
    }

    private static func recognizeFromImageURL(_ url: URL) throws -> (text: String, qrPayloads: [String]) {
        guard let image = ImageDownsampleService.downsampledImage(at: url, maxPixelSize: 3_200),
              let cgImage = image.cgImage else { throw ReceiptOCRServiceError.recognizeFailed }
        let page = try recognizeCGImage(cgImage)
        return (page.lines.joined(separator: "\n"), page.qrPayloads)
    }

    static func preferredRecognitionLanguages() -> [String] {
        if AppLanguage.current.resourceLanguageCode == "zh-Hant" {
            return ["zh-Hant", "zh-Hans", "en-US"]
        }
        return ["zh-Hans", "zh-Hant", "en-US"]
    }
}

extension ReceiptOCRService {
    static func recognizeCGImage(_ cgImage: CGImage) throws -> (lines: [String], qrPayloads: [String]) {
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.recognitionLanguages = preferredRecognitionLanguages()

        let barcodeRequest = VNDetectBarcodesRequest()
        barcodeRequest.symbologies = [.qr]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([textRequest, barcodeRequest])

        let boxes: [RecognizedTextBox] = (textRequest.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let normalized = normalizeLine(text)
            guard !normalized.isEmpty else { return nil }
            let rect = observation.boundingBox
            return RecognizedTextBox(
                text: normalized,
                minX: Double(rect.minX),
                midY: Double(rect.midY),
                height: Double(rect.height)
            )
        }
        let lines = clusterTextBoxesIntoLines(boxes)
        let qrPayloads = (barcodeRequest.results ?? [])
            .compactMap(\.payloadStringValue)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (lines, qrPayloads)
    }

    /// Reconstruct visual table rows from 2D Vision bounding boxes (top-to-bottom, left-to-right)
    /// so multi-column delivery slips keep item name, quantity, unit and price on the same line.
    static func clusterTextBoxesIntoLines(_ boxes: [RecognizedTextBox]) -> [String] {
        guard !boxes.isEmpty else { return [] }
        let sorted = boxes.sorted { lhs, rhs in
            if abs(lhs.midY - rhs.midY) > 1e-4 { return lhs.midY > rhs.midY }
            return lhs.minX < rhs.minX
        }
        var rows: [(avgY: Double, avgH: Double, items: [RecognizedTextBox])] = []
        for box in sorted {
            if let lastIdx = rows.indices.last {
                let row = rows[lastIdx]
                let tolerance = max(min(box.height, row.avgH) * 0.55, 0.008)
                if abs(box.midY - row.avgY) <= tolerance {
                    let count = Double(row.items.count)
                    rows[lastIdx].items.append(box)
                    rows[lastIdx].avgY = (row.avgY * count + box.midY) / (count + 1)
                    rows[lastIdx].avgH = (row.avgH * count + box.height) / (count + 1)
                    continue
                }
            }
            rows.append((avgY: box.midY, avgH: box.height, items: [box]))
        }
        return rows.map { row in
            row.items
                .sorted { $0.minX < $1.minX }
                .map(\.text)
                .joined(separator: " ")
        }
    }
}
