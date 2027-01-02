import SwiftUI
import PDFKit

enum CADFieldAction {
    case locate(CADIssuePin, previous: Bool)
    case open(UUID)
    case export([CADIssuePin], zip: Bool)
}

extension CADIssuePin {
    func matches(_ term: String, status: String) -> Bool {
        (status.isEmpty || stateTitle == status) &&
        (term.isEmpty || [title, owner, dueDateText, layerName, layoutName].contains { $0.localizedCaseInsensitiveContains(term) })
    }
}

private struct CADPinPhotos: View {
    let pin: CADIssuePin
    @State private var before: UIImage?
    @State private var after: UIImage?

    var body: some View {
        HStack {
            if let before { Image(uiImage: before).resizable().scaledToFit() }
            if let after { Image(uiImage: after).resizable().scaledToFit() }
        }.frame(height: before != nil || after != nil ? 92 : 0)
        .task(id: pin.id) {
            before = await PhotoStorage.thumbnailAsync(for: pin.beforePhotoFileName)
            after = await PhotoStorage.thumbnailAsync(for: pin.afterPhotoFileName)
        }
    }
}

struct CADFieldSheet: View {
    let pins: [CADIssuePin]
    let older: [(CADCompareVersionOption, [CADIssuePin])]
    let layouts: [String]
    let canOpen: Bool
    let send: (CADFieldAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var status = ""

    var body: some View {
        let filtered = pins.filter { $0.matches(search, status: status) }
        NavigationStack {
            List {
                Section {
                    Picker(AppLocalization.string("cad_field_list"), selection: $status) {
                        Text(AppLocalization.string("cad_field_all")).tag("")
                        ForEach(Set(pins.map(\.stateTitle)).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Button(AppLocalization.string("cad_export_issue_pdf")) { send(.export(filtered, zip: false)) }
                        .disabled(filtered.isEmpty)
                    Button(AppLocalization.string("cad_field_zip")) { send(.export(filtered, zip: true)) }
                } footer: { Text(AppLocalization.string("cad_field_hint")) }
                ForEach(filtered) { pin in
                    VStack(alignment: .leading) {
                        Text(pin.title).font(.headline)
                        Text([pin.stateTitle, pin.owner, pin.dueDateText, pin.layoutName, pin.layerName]
                            .filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                        CADPinPhotos(pin: pin)
                        HStack {
                            Button(AppLocalization.string("cad_field_pick")) { send(.locate(pin, previous: false)) }
                            if canOpen {
                                Button(AppLocalization.string("cad_pin_view_todo")) { send(.open(pin.id)) }
                            }
                        }.buttonStyle(.bordered)
                    }
                }
                if !older.isEmpty {
                    Section(AppLocalization.string("cad_field_previous")) {
                        Text(AppLocalization.string("cad_field_review")).font(.caption)
                        ForEach(older, id: \.0.id) { version, items in
                            DisclosureGroup(version.label) {
                                ForEach(items) { pin in
                                    Button(pin.title + " · " + pin.layoutName) { send(.locate(pin, previous: true)) }
                                        .disabled(!layouts.contains(pin.layoutName))
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: AppLocalization.string("cad_field_query"))
            .navigationTitle(AppLocalization.string("cad_field_list") + " (\(filtered.count))")
            .toolbar { Button(AppLocalization.string("关闭")) { dismiss() } }
        }
    }
}

extension AppCADDocumentView {
    var fieldSheet: some View {
        let previous = compareVersions.filter { $0.isSameDrawingFamily }.compactMap { version -> (CADCompareVersionOption, [CADIssuePin])? in
            guard let projectStore, let projectDrawing, onPickIssueLocation != nil else { return nil }
            let identity = CADPreviewIdentity(projectID: projectDrawing.projectId, drawingID: version.id)
            let open = AppCADProjectContext.issuePins(for: version.url, identity: identity, in: projectStore).filter { !$0.isDone }
            return open.isEmpty ? nil : (version, open)
        }
        return CADFieldSheet(pins: issuePins, older: previous, layouts: uiState.layoutNames, canOpen: onOpenIssueTodo != nil) {
            overlaySession.pendingFieldAction = $0
            overlaySession.showFieldSheet = false
        }
    }

    func performFieldAction() {
        defer { overlaySession.pendingFieldAction = nil }
        switch overlaySession.pendingFieldAction {
        case .locate(let pin, let previous):
            controllerRef?.flyTo(pin: pin)
            overlaySession.reviewPin = previous ? pin : nil
        case .open(let id): onOpenIssueTodo?(id)
        case .export(let pins, let zip): startHandoff(pins, package: zip)
        case nil: break
        }
    }

    func startHandoff(_ pins: [CADIssuePin], package: Bool) {
        guard handoffTask == nil, let snapshot = controllerRef?.loadedSnapshot else { return }
        overlaySession.exportProgress = 0
        let name = drawingTitle
        let annotations = markupSession.showMarkups ? visibleInk : []
        let font = controllerRef?.renderer?.fallbackFont ?? CADFontChoice.standard
        let payload = archive
        handoffTask = Task { @MainActor in
            defer { handoffTask = nil }
            do {
                let pdf = try await CADHandoff.report(url: url, name: name, snapshot: snapshot, pins: pins,
                    annotations: annotations, font: font) { overlaySession.exportProgress = $0 }
                try Task.checkCancellation()
                let source = url
                let job = Task.detached(priority: .userInitiated) {
                    try CADHandoff.write(source: source, pdf: pdf, ink: package ? payload : nil)
                }
                let file = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                if Task.isCancelled { CADHandoff.remove(file) } else { overlaySession.exportedSnapshotURL = file }
            } catch {
                if !Task.isCancelled { overlaySession.saveWarning = true }
            }
        }
    }
}

enum CADHandoff {
    @MainActor static func report(url: URL, name: String, snapshot: CADDocumentSnapshot, pins: [CADIssuePin],
                                  annotations: [CADMarkupItem], font: String = CADFontChoice.standard, progress: (Double) -> Void) async throws -> Data? {
        guard !pins.isEmpty else { return nil }
        // A separate rendering surface keeps the operator's zoom, visibility and measurements intact.
        let preview = AppCADCanvasController(url: url, isDarkBackground: false, preloadedSnapshot: snapshot)
        preview.loadViewIfNeeded()
        defer { preview.endPreviewPresentation() }
        preview.view.frame = CGRect(x: 0, y: 0, width: 840, height: 500)
        preview.view.layoutIfNeeded()
        preview.loadDocumentIfReady()
        await preview.loadTask?.value
        try Task.checkCancellation()
        guard preview.loadedSnapshot != nil, preview.renderer != nil else { throw CocoaError(.fileReadUnknown) }
        if preview.renderer?.fallbackFont != font {
            preview.renderer?.fallbackFont = font
            preview.applyActiveLayout(resetViewport: false)
        }
        let output = PDFDocument()
        let groups = Dictionary(grouping: pins) { $0.layoutName.isEmpty ? "Model" : $0.layoutName }
        var count = 0
        for layout in groups.keys.sorted() {
            guard let issues = groups[layout] else { continue }
            let index = snapshot.layouts.firstIndex { $0.name.caseInsensitiveCompare(layout) == .orderedSame }
            if let index {
                preview.selectLayout(at: index)
                if !snapshot.layouts[index].texts.isEmpty && preview.renderer?.baseTextAtlas == nil {
                    await waitForTextAtlas(on: preview)
                    try Task.checkCancellation()
                }
            }
            let origin = index.map { SIMD2(snapshot.layouts[$0].originX, snapshot.layouts[$0].originY) } ?? .zero
            for start in stride(from: 0, to: issues.count, by: 8) {
                try Task.checkCancellation()
                let chunk = Array(issues.dropFirst(start).prefix(8))
                let bytes = await AppCADIssuePDFBuilder.build(fileName: name, activeLayoutName: layout, layoutOrigin: origin,
                    issuePins: chunk, markups: annotations, controller: index == nil ? nil : preview)
                try appendPages(bytes, to: output)
                count += chunk.count
                progress(Double(count) / Double(pins.count))
                await Task.yield()
            }
        }
        guard let data = output.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        AppReviewPrompter.shared.recordCompletedMilestone(.cadTakeoffOrMeasurement)
        return data
    }

    @MainActor private static func appendPages(_ bytes: Data, to output: PDFDocument) throws {
        guard let part = PDFDocument(data: bytes), part.pageCount > 0 else { throw CocoaError(.fileWriteUnknown) }
        for i in 0..<part.pageCount {
            guard let page = part.page(at: i) else { throw CocoaError(.fileWriteUnknown) }
            output.insert(page, at: output.pageCount)
        }
    }

    @MainActor private static func waitForTextAtlas(on preview: AppCADCanvasController) async {
        guard let renderer = preview.renderer, renderer.baseTextAtlas == nil else { return }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while renderer.baseTextAtlas == nil, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
    }

    static func remove(_ url: URL) {
        _ = try? FileOps.removeIfExists(at: url, context: .init(event: "cad.handoff.cleanup", category: .fileStorage, source: "CADHandoff"))
    }

    static func write(source: URL, pdf: Data?, ink: CADInkArchive?) throws -> URL {
        let stem = CADTakeoffBuilder.sanitizedExportFileStem(source.deletingPathExtension().lastPathComponent)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(stem)-\(UUID().uuidString.prefix(8))." + (ink == nil ? "pdf" : "zip"))
        do {
            if let ink {
                let accessed = source.startAccessingSecurityScopedResource()
                defer { if accessed { source.stopAccessingSecurityScopedResource() } }
                var writer = try StreamingZipArchiveWriter(fileURL: output)
                try writer.addFile(path: "drawing." + source.pathExtension.lowercased(), sourceFileURL: source)
                try Task.checkCancellation()
                try writer.addFile(path: "markup.json", data: JSONEncoder().encode(ink))
                if let pdf { try writer.addFile(path: "issues.pdf", data: pdf) }
                _ = try writer.finish()
            } else if let pdf {
                try pdf.write(to: output, options: .atomic)
            } else { throw CocoaError(.fileWriteUnknown) }
            try Task.checkCancellation()
            _ = BackupArchiveSecurity.applyDataProtection(to: output)
            return output
        } catch {
            remove(output)
            throw error
        }
    }
}
