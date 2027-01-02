import SwiftUI
import UniformTypeIdentifiers

struct DashboardCADShortcut: View {
    @State private var pickingFile = false
    @State private var drawing: DashboardCADFile?
    @State private var openError: String?

    var body: some View {
        Button(AppLocalization.string("dashboard.cad.open")) {
            pickingFile = true
        }
        .accessibilityIdentifier("dashboard-cad-open")
        .accessibilityHint(AppLocalization.string("dashboard.cad.hint"))
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: DashboardCADFile.contentTypes) { result in
            switch result {
            case .success(let url):
                guard let file = DashboardCADFile(url: url) else {
                    openError = AppLocalization.string("dashboard.cad.invalidType")
                    return
                }
                drawing = file
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    openError = error.localizedDescription
                }
            }
        }
        .fullScreenCover(item: $drawing) { file in
            // A file from Files must never inherit a project drawing's context by name.
            AppCADPreviewSheet(url: file.url)
                .environment(DataStore?.none)
        }
        .alert(AppLocalization.string("cad_preview_load_failed"), isPresented: Binding(
            get: { openError != nil }, set: { if !$0 { openError = nil } }
        )) {
            Button(AppLocalization.string("确定"), role: .cancel) {}
        } message: {
            Text(openError ?? "")
        }
    }
}

final class DashboardCADFile: Identifiable {
    // Some file providers report unregistered drawing formats as generic data.
    static let contentTypes: [UTType] = {
        let types = ["dwg", "dxf"].compactMap { UTType(filenameExtension: $0) }
        return types.count == 2 && !types.contains(where: \.isDynamic) ? types : [.data]
    }()

    let url: URL
    private let hasAccess: Bool

    init?(url: URL) {
        guard url.isFileURL, !url.hasDirectoryPath, AppFilePreviewRoute.route(for: url) == .cad else { return nil }
        self.url = url
        // Keep the provider open for the viewer's reload and share actions.
        hasAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if hasAccess { url.stopAccessingSecurityScopedResource() }
    }
}
