import SwiftUI
import QuickLook

enum AppFilePreviewRoute: Equatable {
    case pdf
    case cad
    case quickLook

    static func route(for url: URL) -> Self {
        switch url.pathExtension.lowercased() {
        case "pdf":
            return .pdf
        case "dwg", "dxf":
            return .cad
        default:
            return .quickLook
        }
    }

    static func dismiss(_ route: Self, selection: inout URL?) {
        guard let current = selection, Self.route(for: current) == route else { return }
        selection = nil
    }
}

extension View {
    func appFilePreview(_ selection: Binding<URL?>) -> some View {
        modifier(AppFilePreviewModifier(selection: selection))
    }
}

private struct AppPreviewItem: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct AppFilePreviewModifier: ViewModifier {
    @Environment(DataStore.self) private var store: DataStore?
    @Binding var selection: URL?

    func body(content: Content) -> some View {
        content
            .sheet(item: pdfSelection) { item in
                AppPDFPreviewSheet(url: item.url)
            }
            .sheet(item: cadSelection) { item in
                AppCADPreviewSheet(url: item.url, issuePins: resolvedIssuePins(for: item.url))
            }
            .quickLookPreview(quickLookSelection)
    }

    private func resolvedIssuePins(for url: URL) -> [CADIssuePin] {
        guard let store else { return [] }
        let fileKey = AttachmentStoragePath.comparisonKey(url.lastPathComponent)
        let linkedTodoIDs = Set(
            store.projectDrawings
                .filter { AttachmentStoragePath.comparisonKey($0.fileName) == fileKey }
                .flatMap(\.linkedTodoIDs)
        )
        guard !linkedTodoIDs.isEmpty else { return [] }
        let linkedTodos = store.siteTodos.filter { linkedTodoIDs.contains($0.id) }
        return CADIssuePinCodec.makePins(from: linkedTodos)
    }

    private var pdfSelection: Binding<AppPreviewItem?> {
        selectionBinding(for: .pdf)
    }

    private var cadSelection: Binding<AppPreviewItem?> {
        selectionBinding(for: .cad)
    }

    private func selectionBinding(for route: AppFilePreviewRoute) -> Binding<AppPreviewItem?> {
        Binding(
            get: {
                guard let selection, AppFilePreviewRoute.route(for: selection) == route else { return nil }
                return AppPreviewItem(url: selection)
            },
            set: { item in
                if let item { selection = item.url } else {
                    AppFilePreviewRoute.dismiss(route, selection: &selection)
                }
            }
        )
    }

    private var quickLookSelection: Binding<URL?> {
        Binding(
            get: {
                guard let selection, AppFilePreviewRoute.route(for: selection) == .quickLook else { return nil }
                return selection
            },
            set: { url in
                if let url { selection = url } else {
                    AppFilePreviewRoute.dismiss(.quickLook, selection: &selection)
                }
            }
        )
    }
}

private struct AppPDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        NavigationStack {
            AppPDFDocumentView(url: url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppLocalization.string("关闭")) { dismiss() }
                            .accessibilityIdentifier("app-pdf-preview-close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) {
                            Label(AppLocalization.string("分享/打开"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("app-pdf-preview-share")
                    }
                }
        }
    }
}

struct AppCADPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    var issuePins: [CADIssuePin] = []
    var initialFocusPin: CADIssuePin?

    var body: some View {
        NavigationStack {
            AppCADDocumentView(url: url, issuePins: issuePins, initialFocusPin: initialFocusPin)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppLocalization.string("关闭")) { dismiss() }
                            .accessibilityIdentifier("app-cad-preview-close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) {
                            Label(AppLocalization.string("外部看图/分享"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("app-cad-preview-share")
                    }
                }
        }
    }
}
