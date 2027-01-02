import PDFKit
import SwiftUI

struct AppPDFDocumentView: View {
    @Environment(\.appReviewPaneIsVisible) private var isPaneVisible
    let url: URL
    var allowsLandscapeOnPhone = true
    var onPageChange: ((Int) -> Void)?

    var body: some View {
        AppPDFDocumentRepresentable(url: url, isPaneVisible: isPaneVisible, onPageChange: onPageChange)
            .allowsLandscapeOnPhone(allowsLandscapeOnPhone && isPaneVisible)
    }
}

private struct AppPDFDocumentRepresentable: UIViewControllerRepresentable {
    let url: URL
    let isPaneVisible: Bool
    var onPageChange: ((Int) -> Void)?

    func makeUIViewController(context: Context) -> AppPDFPreviewController {
        let controller = AppPDFPreviewController(url: url)
        controller.pageDidChange = onPageChange
        controller.setPreviewVisible(isPaneVisible)
        return controller
    }

    func updateUIViewController(_ controller: AppPDFPreviewController, context: Context) {
        controller.pageDidChange = onPageChange
        controller.setPreviewVisible(isPaneVisible)
        controller.update(url: url)
    }
}
