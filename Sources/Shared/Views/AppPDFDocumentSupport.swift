import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Only the preview needs the temporary URL. Share extensions may request
/// bytes after dismissal, so the transfer owns its PDF independently.
struct ShareablePDF: Identifiable, Transferable {
    let url: URL
    let data: Data
    var id: URL { url }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName { $0.url.lastPathComponent }
    }
}

/// SwiftUI can finish arranging the PDF after its controller's layout callback.
/// Notify the controller when PDFKit receives its actual usable bounds.
final class AppLayoutPDFView: PDFView {
    var willResize: (() -> Void)?
    var didLayout: (() -> Void)?

    override var frame: CGRect {
        willSet {
            if frame.size != newValue.size { willResize?() }
        }
    }

    override var bounds: CGRect {
        willSet {
            if bounds.size != newValue.size { willResize?() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }

    // PDFKit can finish drawing a tile after a document replacement. PDFPage
    // holds its document weakly, so keep it alive throughout the draw.
    override func draw(_ page: PDFPage, to context: CGContext) {
        guard let document = page.document else { return }
        withExtendedLifetime(document) {
            super.draw(page, to: context)
        }
    }
}

/// Keep one search field mounted while the keyboard or rotation changes the space above the document.
final class AppPDFControlRows: UIStackView {
    let spacer = UIView()
    let searchRow = UIStackView()
    private let matchRow = UIStackView()

    static func ensureMinimumHeight(_ view: UIView) {
        let constraint = view.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        constraint.priority = UILayoutPriority(999) // UIStackView must still be able to collapse hidden controls.
        constraint.isActive = true
    }

    func configure(navigation: UIStackView, searchBar: UISearchBar, matches: [UIView]) {
        axis = .vertical
        spacing = 8
        addArrangedSubview(navigation)
        addArrangedSubview(searchRow)
        searchRow.axis = .vertical
        searchRow.addArrangedSubview(searchBar)
        searchRow.addArrangedSubview(matchRow)
        matchRow.alignment = .center
        matchRow.distribution = .equalSpacing
        matchRow.spacing = 6
        for item in matches {
            item.setContentHuggingPriority(UILayoutPriority(999), for: .horizontal)
            item.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
            matchRow.addArrangedSubview(item)
        }
        searchBar.setContentCompressionResistancePriority(UILayoutPriority(999), for: .vertical)
        searchBar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        Self.ensureMinimumHeight(searchBar)
        searchRow.isHidden = true
    }

    func fit(width: CGFloat, height: CGFloat) -> Bool {
        guard let navigation = arrangedSubviews.first else { return false }
        let short = height < 220 && !searchRow.isHidden
        let inputWidth = max(240, 10 * UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).pointSize)
        let matchesWidth = matchRow.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let pageWidth = navigation.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let inlineMatches = short && width >= inputWidth + matchesWidth + spacing
        let inlinePages = inlineMatches && width >= inputWidth + matchesWidth + pageWidth + 2 * spacing
        guard inlinePages != (axis == .horizontal) || inlineMatches != (searchRow.axis == .horizontal) else { return false }
        spacer.isHidden = inlinePages
        axis = inlinePages ? .horizontal : .vertical
        alignment = inlinePages ? .center : .fill
        searchRow.axis = inlineMatches ? .horizontal : .vertical
        searchRow.alignment = inlineMatches ? .center : .fill
        searchRow.spacing = inlineMatches ? spacing : 0
        matchRow.distribution = inlineMatches ? .fill : .equalSpacing
        return true
    }
}
