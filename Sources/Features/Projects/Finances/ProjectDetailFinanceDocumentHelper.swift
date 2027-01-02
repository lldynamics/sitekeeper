import Foundation
import UIKit
import CoreGraphics

enum ProjectDetailFinanceDocumentHelper {
    static func compressedJPEGData(from image: UIImage) -> Data? {
        let resized = resize(image, longEdge: 1800)
        return resized.jpegData(compressionQuality: 0.78)
    }

    static func pdfPageCount(at url: URL) -> Int {
        guard let doc = CGPDFDocument(url as CFURL) else { return 1 }
        return max(doc.numberOfPages, 1)
    }

    static func documentCategory(for financialCategory: ProjectFinancialCategory) -> ProjectDocumentCategory {
        switch financialCategory {
        case .paymentRequest:
            return .paymentRequest
        case .collection, .invoice:
            return .invoice
        case .refund, .receipt, .reimbursement:
            return .receipt
        case .material, .labor, .other:
            return .other
        }
    }

    static func documentIcon(_ category: ProjectDocumentCategory) -> String {
        category.documentPresentation.systemImage
    }

    private static func resize(_ image: UIImage, longEdge: CGFloat) -> UIImage {
        let currentLongEdge = max(image.size.width, image.size.height)
        guard currentLongEdge > longEdge, currentLongEdge > 0 else { return image }
        let ratio = longEdge / currentLongEdge
        let newSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
