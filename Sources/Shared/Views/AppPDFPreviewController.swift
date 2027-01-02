import PDFKit
import SwiftUI

/// Render PDFs directly rather than entering Quick Look's document/AppIntents bridge.
/// Loading waits for real bounds; state updates and rotation keep the current page and zoom.
@MainActor
final class AppPDFPreviewController: UIViewController {
    var pageDidChange: ((Int) -> Void)?
    private var reportedPage = -1
    private var pendingViewport: (destination: PDFDestination, scale: CGFloat, fits: Bool)?
    private var isRestoringViewport = false
    let pdfView = AppLayoutPDFView()
    let pageLabel = UILabel()
    let messageLabel = UILabel()
    let previousButton = UIButton(type: .system)
    let nextButton = UIButton(type: .system)
    let searchButton = UIButton(type: .system)
    let unlockButton = UIButton(type: .system)
    let searchBar = UISearchBar()
    let searchResultLabel = UILabel()
    let previousMatchButton = UIButton(type: .system)
    let nextMatchButton = UIButton(type: .system)
    private let controls = AppPDFControlRows()
    private var searchTask: Task<Void, Never>?
    private(set) var searchMatches: [PDFSelection] = []
    private(set) var selectedMatchIndex = 0
    private(set) var document: PDFDocument?
    private var url: URL
    private var loadedURL: URL?
    private var safeBottomConstraint: NSLayoutConstraint?
    private var keyboardBottomConstraint: NSLayoutConstraint?
    private var isPreviewVisible = true

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.isHidden = !isPreviewVisible
        view.isUserInteractionEnabled = isPreviewVisible
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.accessibilityIdentifier = "pdf-preview-document"
        pdfView.willResize = { [weak self] in self?.captureViewport() }
        pdfView.didLayout = { [weak self] in
            self?.loadDocumentIfReady()
            self?.restoreViewport()
        }
        configureStatusLabels()
        configure(previousButton, image: "chevron.up", label: AppLocalization.string("pdf_preview_previous_page"),
                  identifier: "pdf-preview-previous", action: #selector(previousPage))
        configure(nextButton, image: "chevron.down", label: AppLocalization.string("pdf_preview_next_page"),
                  identifier: "pdf-preview-next", action: #selector(nextPage))
        configure(searchButton, image: "magnifyingglass", label: AppLocalization.string("pdf_preview_search"),
                  identifier: "pdf-preview-search", action: #selector(findText))
        unlockButton.setTitle(AppLocalization.string("pdf_preview_unlock"), for: .normal)
        unlockButton.accessibilityIdentifier = "pdf-preview-unlock"
        unlockButton.addTarget(self, action: #selector(requestPassword), for: .touchUpInside)
        AppPDFControlRows.ensureMinimumHeight(unlockButton)
        configureSearchControls()
        let stack = UIStackView(arrangedSubviews: [controls, messageLabel, unlockButton, pdfView])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        safeBottomConstraint = stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        keyboardBottomConstraint = stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        safeBottomConstraint?.priority = UILayoutPriority(749)
        keyboardBottomConstraint?.priority = UILayoutPriority(749)
        safeBottomConstraint?.isActive = true
        pdfView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            pdfView.heightAnchor.constraint(greaterThanOrEqualToConstant: 1)
        ])
        messageLabel.isHidden = true
        unlockButton.isHidden = true
        updatePageState()
        NotificationCenter.default.addObserver(self, selector: #selector(updatePageState),
                                               name: .PDFViewPageChanged, object: pdfView)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A presenting editor's keyboard must not collapse a newly opened PDF.
        // Follow the guide only while this preview owns a usable search keyboard.
        let keyboardTop = view.keyboardLayoutGuide.layoutFrame.minY
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let usesKeyboardGuide = view.window != nil && (searchBar.isFirstResponder || searchBar.searchTextField.isFirstResponder)
            && keyboardTop.isFinite && keyboardTop > safe.minY + 44 && keyboardTop < safe.maxY
        let bottom = usesKeyboardGuide ? keyboardTop : safe.maxY
        let changed = controls.fit(width: safe.width - 24, height: bottom - safe.minY - 8)
        if keyboardBottomConstraint?.isActive != usesKeyboardGuide || changed {
            safeBottomConstraint?.isActive = !usesKeyboardGuide
            keyboardBottomConstraint?.isActive = usesKeyboardGuide
            view.layoutIfNeeded()
        }
        loadDocumentIfReady()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        searchTask?.cancel()
        searchBar.resignFirstResponder()
    }

    func update(url: URL) {
        guard self.url != url else { return }
        pendingViewport = nil
        reportedPage = -1
        self.url = url
        loadDocumentIfReady()
    }

    func setPreviewVisible(_ visible: Bool) {
        isPreviewVisible = visible
        guard isViewLoaded else { return }
        if !visible {
            searchBar.resignFirstResponder()
            pdfView.documentView?.resignFirstResponder()
            pdfView.resignFirstResponder()
        }
        // SwiftUI opacity keeps the UIKit subtree mounted and responder-eligible.
        // Hide the actual preview while retaining its document, page and zoom.
        view.isHidden = !visible
        view.isUserInteractionEnabled = visible
        if visible {
            view.setNeedsLayout()
            pdfView.setNeedsLayout()
        }
    }

    private func loadDocumentIfReady() {
        guard isViewLoaded, loadedURL != url,
              pdfView.bounds.width.isFinite, pdfView.bounds.height.isFinite,
              pdfView.bounds.width > 0, pdfView.bounds.height > 0 else { return }
        loadedURL = url
        clearSearch()
        controls.searchRow.isHidden = true
        pdfView.document = nil
        document = url.isFileURL ? PDFDocument(url: url) : nil
        guard let document, document.isLocked || document.pageCount > 0 else {
            messageLabel.text = AppLocalization.string("pdf_preview_unavailable")
            messageLabel.isHidden = false
            unlockButton.isHidden = true
            updatePageState()
            return
        }
        if document.isLocked {
            messageLabel.text = AppLocalization.string("pdf_preview_password_required")
            messageLabel.isHidden = false
            unlockButton.isHidden = false
        } else {
            display(document)
        }
        updatePageState()
    }

    @discardableResult
    func unlockDocument(password: String) -> Bool {
        guard let document, document.isLocked else { return false }
        guard document.unlock(withPassword: password) else {
            messageLabel.text = AppLocalization.string("pdf_preview_invalid_password")
            return false
        }
        display(document)
        updatePageState()
        return true
    }

    @objc private func requestPassword() {
        let prompt = UIAlertController(title: AppLocalization.string("pdf_preview_unlock"),
                                       message: AppLocalization.string("pdf_preview_password_required"), preferredStyle: .alert)
        prompt.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = AppLocalization.string("pdf_preview_password")
            field.accessibilityIdentifier = "pdf-preview-password"
        }
        prompt.addAction(UIAlertAction(title: AppLocalization.string("取消"), style: .cancel))
        prompt.addAction(UIAlertAction(title: AppLocalization.string("pdf_preview_unlock"), style: .default) { [weak self, weak prompt] _ in
            self?.unlockDocument(password: prompt?.textFields?.first?.text ?? "")
        })
        present(prompt, animated: true)
    }

    @objc private func previousPage() { pdfView.goToPreviousPage(nil) }
    @objc private func nextPage() { pdfView.goToNextPage(nil) }
}

extension AppPDFPreviewController: UISearchBarDelegate {
    @objc private func findText() {
        guard pdfView.document != nil else { return }
        controls.searchRow.isHidden = false
        updateSearchResults()
        searchBar.becomeFirstResponder()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        search(text: searchBar.text ?? "")
        searchBar.resignFirstResponder()
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // Clear stale selections immediately; perform the full document search on Search.
        clearSearch(keepQuery: true)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        clearSearch()
        controls.searchRow.isHidden = true
        searchBar.resignFirstResponder()
    }

    func search(text: String) {
        clearSearch(keepQuery: true)
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let document = pdfView.document else { return }
        if document.pageCount <= 3 {
            searchMatches = document.findString(query, withOptions: .caseInsensitive)
            selectSearchMatch()
            return
        }
        searchTask = Task { @MainActor [weak self, weak document] in
            guard let document else { return }
            var matches: [PDFSelection] = []
            for index in 0..<document.pageCount {
                guard !Task.isCancelled, self?.pdfView.document === document else { return }
                if let page = document.page(at: index), let text = page.string as NSString? {
                    var start = 0
                    while start < text.length {
                        let range = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
                        guard range.location != NSNotFound, range.length > 0 else { break }
                        if NSMaxRange(range) <= page.numberOfCharacters, let selection = page.selection(for: range) {
                            matches.append(selection)
                        }
                        start = NSMaxRange(range)
                    }
                }
                await Task.yield()
            }
            guard let self, !Task.isCancelled, pdfView.document === document else { return }
            searchMatches = matches
            selectSearchMatch()
        }
    }

    private func clearSearch(keepQuery: Bool = false) {
        searchTask?.cancel()
        searchTask = nil
        searchMatches = []
        selectedMatchIndex = 0
        pdfView.highlightedSelections = nil
        pdfView.clearSelection()
        if !keepQuery { searchBar.text = nil }
        updateSearchResults()
    }

    @objc private func previousMatch() {
        guard !searchMatches.isEmpty else { return }
        selectedMatchIndex = (selectedMatchIndex + searchMatches.count - 1) % searchMatches.count
        selectSearchMatch()
    }

    @objc private func nextMatch() {
        guard !searchMatches.isEmpty else { return }
        selectedMatchIndex = (selectedMatchIndex + 1) % searchMatches.count
        selectSearchMatch()
    }

    private func selectSearchMatch() {
        if !searchMatches.isEmpty {
            let selection = searchMatches[selectedMatchIndex]
            // A newly replaced/unlocked document may not have a laid-out document view yet.
            // Resolve its pages before navigating; selection alone can leave currentPage stale.
            pdfView.layoutDocumentView()
            if let page = selection.pages.first {
                pdfView.go(to: page)
                pdfView.go(to: selection.bounds(for: page), on: page)
            }
            pdfView.setCurrentSelection(selection, animate: false)
        }
        updateSearchResults()
        updatePageState()
    }

    private func updateSearchResults() {
        searchResultLabel.text = "\(searchMatches.isEmpty ? 0 : selectedMatchIndex + 1) / \(searchMatches.count)"
        previousMatchButton.isEnabled = searchMatches.count > 1
        nextMatchButton.isEnabled = searchMatches.count > 1
    }

    @objc private func updatePageState() {
        let count = pdfView.document?.pageCount ?? 0
        let candidate = pdfView.currentPage.flatMap { pdfView.document?.index(for: $0) } ?? 0
        let index = (0..<count).contains(candidate) ? candidate : 0
        pageLabel.text = String(format: AppLocalization.string("pdf_preview_page_format"), Int64(count == 0 ? 0 : index + 1), Int64(count))
        previousButton.isEnabled = count > 0 && pdfView.canGoToPreviousPage
        nextButton.isEnabled = count > 0 && pdfView.canGoToNextPage
        let singlePage = count <= 1
        previousButton.alpha = singlePage ? 0.35 : 1
        nextButton.alpha = singlePage ? 0.35 : 1
        searchButton.isEnabled = count > 0
        let visiblePage = count == 0 ? 0 : index + 1
        if reportedPage != visiblePage {
            reportedPage = visiblePage
            // PDFKit can notify during a SwiftUI layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reportedPage == visiblePage else { return }
                self.pageDidChange?(visiblePage)
            }
        }
    }
}

private extension AppPDFPreviewController {
    func makeControlsBar() -> UIStackView {
        let pageGroup = UIStackView(arrangedSubviews: [previousButton, pageLabel, nextButton])
        pageGroup.spacing = 4
        pageGroup.alignment = .center
        let spacer = self.controls.spacer
        let controls = UIStackView(arrangedSubviews: [pageGroup, spacer, searchButton])
        controls.spacing = 8
        controls.alignment = .center
        controls.backgroundColor = .secondarySystemGroupedBackground
        controls.layer.cornerRadius = 12
        controls.layer.borderWidth = 0.5
        controls.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        controls.layer.masksToBounds = true
        controls.isLayoutMarginsRelativeArrangement = true
        controls.layoutMargins = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
        return controls
    }

    func configure(_ button: UIButton, image: String, label: String, identifier: String, action: Selector) {
        let symbolConfig = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        button.setImage(UIImage(systemName: image, withConfiguration: symbolConfig), for: .normal)
        button.setPreferredSymbolConfiguration(symbolConfig, forImageIn: .normal)
        button.imageView?.contentMode = .scaleAspectFit
        button.setContentHuggingPriority(UILayoutPriority(999), for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.addTarget(self, action: action, for: .touchUpInside)
        AppPDFControlRows.ensureMinimumHeight(button)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    func configureStatusLabels() {
        pageLabel.font = .preferredFont(forTextStyle: .footnote)
        pageLabel.adjustsFontForContentSizeCategory = true
        pageLabel.textAlignment = .center
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        pageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pageLabel.accessibilityIdentifier = "pdf-preview-page"
        messageLabel.font = .preferredFont(forTextStyle: .body)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.accessibilityIdentifier = "pdf-preview-error"
    }

    func configureSearchControls() {
        searchBar.placeholder = AppLocalization.string("pdf_preview_search")
        searchBar.accessibilityIdentifier = "pdf-preview-search-field"
        searchBar.searchTextField.accessibilityIdentifier = "pdf-preview-search-input"
        searchBar.delegate = self
        searchBar.showsCancelButton = true
        searchResultLabel.accessibilityIdentifier = "pdf-preview-search-results"
        searchResultLabel.font = .preferredFont(forTextStyle: .caption1)
        searchResultLabel.adjustsFontForContentSizeCategory = true
        configure(previousMatchButton, image: "chevron.up", label: AppLocalization.string("pdf_preview_previous_match"),
                  identifier: "pdf-preview-previous-match", action: #selector(previousMatch))
        configure(nextMatchButton, image: "chevron.down", label: AppLocalization.string("pdf_preview_next_match"),
                  identifier: "pdf-preview-next-match", action: #selector(nextMatch))
        controls.configure(navigation: makeControlsBar(), searchBar: searchBar,
                           matches: [previousMatchButton, searchResultLabel, nextMatchButton])
    }
}

private extension AppPDFPreviewController {
    func display(_ document: PDFDocument) {
        messageLabel.isHidden = true
        unlockButton.isHidden = true
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.layoutDocumentView()
        // Fitting can center a newly opened PDF below its first line in a short pane.
        // Only reset a fresh document. Resizes preserve the user's reading position.
        if let scroll = documentScrollView { scroll.contentOffset.y = -scroll.adjustedContentInset.top }
    }

    func captureViewport() {
        guard !isRestoringViewport, pendingViewport == nil,
              loadedURL == url, let page = pdfView.currentPage else { return }
        // PDFKit's currentDestination can describe the bottom edge on the next page.
        // Anchor the visible top to the current page so a shorter viewport cannot jump ahead.
        let visibleTop = pdfView.convert(pdfView.bounds.origin, to: page)
        let pageBounds = page.bounds(for: pdfView.displayBox)
        let point = CGPoint(x: min(max(visibleTop.x, pageBounds.minX), pageBounds.maxX),
                            y: min(max(visibleTop.y, pageBounds.minY), pageBounds.maxY))
        let position = PDFDestination(page: page, at: point)
        position.zoom = kPDFDestinationUnspecifiedValue
        pendingViewport = (position, pdfView.scaleFactor, pdfView.autoScales)
    }

    func restoreViewport() {
        guard isPreviewVisible, !isRestoringViewport, let viewport = pendingViewport,
              pdfView.bounds.width > 0, pdfView.bounds.height > 0 else { return }
        pendingViewport = nil
        isRestoringViewport = true
        defer { isRestoringViewport = false }
        // Fit-to-page follows the new width; a user's manual zoom stays unchanged.
        pdfView.autoScales = viewport.fits
        if !viewport.fits { pdfView.scaleFactor = viewport.scale }
        pdfView.layoutDocumentView()
        // Automatic resizing only restores the viewport, without adding a PDF
        // navigation action or transferring focus away from a neighbouring editor.
        if let page = viewport.destination.page, let scroll = documentScrollView {
            let point = pdfView.convert(viewport.destination.point, from: page)
            let proposed = CGPoint(x: scroll.contentOffset.x + point.x - pdfView.bounds.minX,
                                   y: scroll.contentOffset.y + point.y - pdfView.bounds.minY)
            let inset = scroll.adjustedContentInset
            let maxX = max(-inset.left, scroll.contentSize.width - scroll.bounds.width + inset.right)
            let maxY = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
            scroll.setContentOffset(CGPoint(x: min(max(proposed.x, -inset.left), maxX),
                                            y: min(max(proposed.y, -inset.top), maxY)), animated: false)
        }
        updatePageState()
    }

    var documentScrollView: UIScrollView? {
        let root = pdfView
        guard let start = root.documentView?.superview else { return nil }
        return sequence(first: start, next: { $0 === root ? nil : $0.superview }).compactMap { $0 as? UIScrollView }.first
    }
}
