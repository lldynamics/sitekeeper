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
    func appFilePreview(_ selection: Binding<URL?>, drawingIdentity: CADPreviewIdentity? = nil) -> some View {
        modifier(AppFilePreviewModifier(selection: selection, drawingIdentity: drawingIdentity))
    }
}

private struct AppPreviewItem: Identifiable {
    let url: URL
    let drawingIdentity: CADPreviewIdentity?
    var id: URL { drawingIdentity?.cacheURL(for: url) ?? url }
}

private struct AppFilePreviewModifier: ViewModifier {
    @Binding var selection: URL?
    let drawingIdentity: CADPreviewIdentity?

    func body(content: Content) -> some View {
        content
            .sheet(item: pdfSelection) { item in
                AppPDFPreviewSheet(url: item.url, drawingIdentity: item.drawingIdentity)
            }
            .sheet(item: cadSelection) { item in
                AppCADPreviewSheet(url: item.url, drawingIdentity: item.drawingIdentity)
            }
            .quickLookPreview(quickLookSelection)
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
                return AppPreviewItem(url: selection, drawingIdentity: drawingIdentity)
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

struct AppPDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store: DataStore?
    let url: URL
    var title: String?
    var shareablePDF: ShareablePDF?
    var drawingIdentity: CADPreviewIdentity?
    var onClose: (() -> Void)?
    @State private var isMarkupMode = false

    private var currentDrawing: ProjectDrawing? {
        guard let store else { return nil }
        return AppCADProjectContext.drawing(for: url, identity: drawingIdentity, in: store)
    }

    private var resolvedTitle: String {
        if let title, !title.isEmpty { return title }
        if let drawingName = currentDrawing?.name, !drawingName.isEmpty { return drawingName }
        return url.lastPathComponent
    }

    var body: some View {
        NavigationStack {
            Group {
                if isMarkupMode, let drawing = currentDrawing {
                    PDFBlueprintCanvasView(
                        url: url,
                        drawingID: drawing.id,
                        projectID: drawing.projectId
                    )
                } else {
                    AppPDFDocumentView(url: url)
                }
            }
            .navigationTitle(resolvedTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) {
                        if let onClose {
                            onClose()
                        } else {
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("app-pdf-preview-close")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if currentDrawing != nil {
                        Button {
                            isMarkupMode.toggle()
                        } label: {
                            Label(
                                isMarkupMode
                                    ? AppLocalization.string("pdf.blueprint.exitMarkup")
                                    : AppLocalization.string("pdf.blueprint.enterMarkup"),
                                systemImage: isMarkupMode ? "doc.text.viewfinder" : "pencil.and.ruler"
                            )
                        }
                        .accessibilityIdentifier("app-pdf-preview-markup-toggle")
                    }
                    if let shareablePDF {
                        ShareLink(item: shareablePDF, preview: SharePreview(resolvedTitle)) {
                            Label(AppLocalization.string("分享/打开"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("app-pdf-preview-share")
                    } else {
                        ShareLink(item: url) {
                            Label(AppLocalization.string("分享/打开"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("app-pdf-preview-share")
                    }
                }
            }
        }
    }
}

struct CADPreviewIdentity: Hashable, Sendable {
    let projectID: UUID
    let drawingID: UUID

    init(_ drawing: ProjectDrawing) {
        projectID = drawing.projectId
        drawingID = drawing.id
    }

    init(projectID: UUID, drawingID: UUID) {
        self.projectID = projectID
        self.drawingID = drawingID
    }

    // Only for view state keys. The original file may be shared by multiple drawings.
    func cacheURL(for url: URL) -> URL {
        url.appendingPathComponent(projectID.uuidString).appendingPathComponent(drawingID.uuidString)
    }
}

@MainActor
enum AppCADProjectContext {
    static func drawing(for url: URL, identity: CADPreviewIdentity?, in store: DataStore) -> ProjectDrawing? {
        guard let identity,
              let drawing = store.projectDrawings.first(where: { $0.id == identity.drawingID }),
              drawing.projectId == identity.projectID,
              DrawingStorage.fileURL(for: drawing.fileName).standardizedFileURL == url.standardizedFileURL
        else { return nil }
        return drawing
    }

    static func issuePins(for url: URL, identity: CADPreviewIdentity?, in store: DataStore) -> [CADIssuePin] {
        guard let drawing = drawing(for: url, identity: identity, in: store) else { return [] }
        let linkedTodoIDs = Set(drawing.linkedTodoIDs)
        guard !linkedTodoIDs.isEmpty else { return [] }
        let linkedTodos = store.siteTodos.filter {
            $0.projectId == drawing.projectId && linkedTodoIDs.contains($0.id)
                && ($0.cadAnchor?.drawingID ?? drawing.id) == drawing.id
        }
        return CADIssuePinCodec.makePins(from: linkedTodos)
    }

    private static func registerAliases(for candidate: ProjectDrawing, in map: inout [String: URL]) {
        let targetURL = DrawingStorage.fileURL(for: candidate.fileName)
        guard FileManager.default.fileExists(atPath: targetURL.path) else { return }
        let ext = candidate.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !base.isEmpty {
            let withExt = base.hasSuffix(".\(ext)") ? base : "\(base).\(ext)"
            if map[withExt] == nil { map[withExt] = targetURL }
            if map[base] == nil { map[base] = targetURL }
        }
        if let zipEntry = ProjectDetailDrawingHelper.zipEntryPath(for: candidate) {
            let leaf = (zipEntry as NSString).lastPathComponent.lowercased()
            if !leaf.isEmpty && map[leaf] == nil {
                map[leaf] = targetURL
            }
        }
    }

    static func xrefAliases(for drawing: ProjectDrawing, in store: DataStore) -> [String: URL] {
        var map: [String: URL] = [:]
        let candidates = store.projectDrawings.filter {
            $0.projectId == drawing.projectId
                && $0.id != drawing.id
                && ProjectDetailDrawingHelper.isCADDrawingFile($0.fileType)
        }
        // Prefer current versions when multiple versions share a drawing name.
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.isCurrentVersion != rhs.isCurrentVersion {
                return lhs.isCurrentVersion && !rhs.isCurrentVersion
            }
            return lhs.importedAt.storageText > rhs.importedAt.storageText
        }
        for candidate in ordered {
            registerAliases(for: candidate, in: &map)
        }
        for (leaf, id) in drawing.cadWorkspace?.references ?? [:] {
            guard let candidate = candidates.first(where: { $0.id == id }) else { continue }
            let url = DrawingStorage.fileURL(for: candidate.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            map[leaf.lowercased()] = url
        }
        return map
    }

    static func compareVersions(for url: URL, identity: CADPreviewIdentity?, in store: DataStore) -> [CADCompareVersionOption] {
        guard let currentDrawing = drawing(for: url, identity: identity, in: store) else { return [] }
        let currentNameKey = ProjectDetailDrawingHelper.normalizedDrawingNameKey(currentDrawing.name)
        let candidates = store.projectDrawings.filter {
            $0.projectId == currentDrawing.projectId
                && $0.id != currentDrawing.id
                && ProjectDetailDrawingHelper.isCADDrawingFile($0.fileType)
        }
        return candidates
            .compactMap { candidate -> CADCompareVersionOption? in
                let targetURL = DrawingStorage.fileURL(for: candidate.fileName)
                guard FileManager.default.fileExists(atPath: targetURL.path) else { return nil }
                let sameFamily = !currentNameKey.isEmpty
                    && ProjectDetailDrawingHelper.normalizedDrawingNameKey(candidate.name) == currentNameKey
                let displayName = candidate.name.isEmpty ? candidate.fileName : candidate.name
                let label = candidate.version.isEmpty ? displayName : "\(displayName) · \(candidate.version)"
                return CADCompareVersionOption(
                    id: candidate.id,
                    label: label,
                    url: targetURL,
                    isSameDrawingFamily: sameFamily
                )
            }
            .sorted { lhs, rhs in
                if lhs.isSameDrawingFamily != rhs.isSameDrawingFamily {
                    return lhs.isSameDrawingFamily && !rhs.isSameDrawingFamily
                }
                return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
            }
    }
}

private struct CADPickedLocationDraft: Identifiable {
    let id = UUID()
    let picked: CADPickedLocation
}

struct AppCADPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store: DataStore?
    let url: URL
    var drawingIdentity: CADPreviewIdentity?
    var issuePins: [CADIssuePin] = []
    var initialFocusPin: CADIssuePin?
    var compareVersions: [CADCompareVersionOption] = []

    @State private var pendingPickedLocation: CADPickedLocationDraft?
    @State private var editingTodo: SiteTodo?

    private var currentDrawing: ProjectDrawing? {
        guard let store else { return nil }
        return AppCADProjectContext.drawing(for: url, identity: drawingIdentity, in: store)
    }

    private var effectiveIssuePins: [CADIssuePin] {
        guard let store else { return issuePins }
        return AppCADProjectContext.issuePins(for: url, identity: drawingIdentity, in: store)
    }

    private var effectiveCompareVersions: [CADCompareVersionOption] {
        if !compareVersions.isEmpty { return compareVersions }
        guard let store else { return [] }
        return AppCADProjectContext.compareVersions(for: url, identity: drawingIdentity, in: store)
    }

    private var effectiveXrefAliases: [String: URL] {
        guard let store, let currentDrawing else { return [:] }
        return AppCADProjectContext.xrefAliases(for: currentDrawing, in: store)
    }

    var body: some View {
        NavigationStack {
            AppCADDocumentView(
                url: url,
                drawingIdentity: drawingIdentity,
                xrefAliases: effectiveXrefAliases,
                defaultProjectID: currentDrawing?.projectId,
                issuePins: effectiveIssuePins,
                initialFocusPin: initialFocusPin.flatMap { pin in effectiveIssuePins.first { $0.id == pin.id } },
                compareVersions: effectiveCompareVersions,
                onPickIssueLocation: currentDrawing != nil ? { picked in
                    pendingPickedLocation = CADPickedLocationDraft(picked: picked)
                } : nil,
                onOpenIssueTodo: store != nil ? { todoID in
                    if let drawing = currentDrawing, drawing.linkedTodoIDs.contains(todoID),
                       let found = store?.siteTodos.first(where: { $0.id == todoID && $0.projectId == drawing.projectId }) {
                        editingTodo = found
                    }
                } : nil
            )
            .navigationTitle(currentDrawing?.name.isEmpty == false ? (currentDrawing?.name ?? url.lastPathComponent) : url.lastPathComponent)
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
            .fullScreenCover(item: $pendingPickedLocation) { draft in
                if let drawing = currentDrawing, let store {
                    ProjectDrawingIssueSheet(
                        drawing: drawing,
                        existingIssuePins: effectiveIssuePins,
                        initialPoint: draft.picked,
                        initialLocation: draft.picked.formattedLocationText,
                        initialLayerOrPage: draft.picked.formattedLayerOrPageText
                    ) { todo in
                        try await DrawingIssueSaveService.save(todo, drawing: drawing, store: store)
                    }
                }
            }
            .sheet(item: $editingTodo) { todo in
                if let store {
                    SiteTodoEditSheet(
                        todo: todo,
                        projects: store.projects,
                        constructionMethods: store.constructionMethods,
                        initialProjectId: todo.projectId,
                        onSave: { updated in
                            store.updateSiteTodo(updated)
                            store.scheduleSave()
                        }
                    )
                }
            }
        }
    }
}
