import SwiftUI
import simd

struct CADInkSettings {
    var eraser = false
    var straight = false
    var width = 2.6
    var opacity = 1.0
    var author = ""
    var group = ""
    var pencil = false
}

private struct CADInkLayouts {
    private let exact: [String: CADLayoutSnapshot]
    private let folded: [String: [CADLayoutSnapshot]]

    init(_ layouts: [CADLayoutSnapshot]) {
        exact = Dictionary(layouts.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        folded = Dictionary(grouping: layouts, by: { $0.name.uppercased() })
    }

    subscript(name: String) -> CADLayoutSnapshot? {
        if let match = exact[name] { return match }
        guard let candidates = folded[name.uppercased()], candidates.count == 1 else { return nil }
        return candidates.first
    }
}

struct CADInkHistory {
    var current = [CADMarkupItem]()
    private var prior = [[CADMarkupItem]]()
    private var later = [[CADMarkupItem]]()
    mutating func record(_ next: [CADMarkupItem]) {
        prior.append(current)
        if prior.count > 30 { prior.removeFirst() }
        later.removeAll()
        current = next
    }

    mutating func undo() -> [CADMarkupItem]? {
        guard let last = prior.popLast() else { return nil }
        later.append(current)
        current = last
        return last
    }

    mutating func redo() -> [CADMarkupItem]? {
        guard let next = later.popLast() else { return nil }
        prior.append(current)
        current = next
        return next
    }
    mutating func rebase(_ items: [CADMarkupItem], layouts: [CADLayoutSnapshot]) {
        let targets = CADInkLayouts(layouts)
        func adjusted(_ items: [CADMarkupItem]) -> [CADMarkupItem] {
            items.map { item in
                guard let layout = targets[item.layoutName] else { return item }
                let origin = SIMD2(layout.originX, layout.originY)
                var adjusted = item.origin?.simd == origin ? item : item.rebased(to: origin)
                adjusted.layoutName = layout.name
                return adjusted
            }
        }
        current = adjusted(items)
        prior = prior.map(adjusted)
        later = later.map(adjusted)
    }

    var canRedo: Bool { !later.isEmpty }
}

struct CADInkArchive: Codable, Sendable {
    let drawingID: UUID?
    let version: String?
    let items: [CADMarkupItem]
    var revisionID: UUID?

    func validated(for id: UUID?, version: String?, revisionID: UUID? = nil, layouts: [CADLayoutSnapshot]) throws -> [CADMarkupItem] {
        guard id != nil, drawingID == id, self.version == version, self.revisionID == revisionID,
              items.count <= 5000 else { throw CocoaError(.fileReadCorruptFile) }
        let targets = CADInkLayouts(layouts)
        return try items.map { item in
            guard let layout = targets[item.layoutName],
                  (1...512).contains(item.points.count), (0.5...32).contains(item.lineWidth),
                  (0...1).contains(item.opacity ?? 1), item.text.count <= 2000 else { throw CocoaError(.fileReadCorruptFile) }
            var value = item.rebased(to: SIMD2(layout.originX, layout.originY))
            guard value.points.allSatisfy({ abs($0.x) < 1e15 && abs($0.y) < 1e15 }) else { throw CocoaError(.fileReadCorruptFile) }
            value.layoutName = layout.name
            value.id = UUID()
            return value
        }
    }
}

extension AppCADDocumentView {
    var visibleInk: [CADMarkupItem] { markupSession.markups.filter { $0.hidden != true } }

    func styled(_ item: CADMarkupItem) -> CADMarkupItem {
        var value = item
        value.origin = CADMarkupPoint(activeLayoutOrigin)
        value.author = markupSession.ink.author
        value.group = markupSession.ink.group
        value.created = Date()
        value.opacity = markupSession.ink.opacity
        value.lineWidth = markupSession.ink.width
        return value
    }

    func rebaseInk() {
        guard let layouts = controllerRef?.loadedSnapshot?.layouts else { return }
        markupSession.history.rebase(markupSession.markups, layouts: layouts)
        markupSession.markups = markupSession.history.current
    }

    var archive: CADInkArchive {
        let drawing = projectDrawing
        return CADInkArchive(drawingID: drawing?.id, version: drawing?.version, items: markupSession.markups,
                             revisionID: drawing?.cadWorkspace?.revisionID)
    }

    func loadInk(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= 8_388_608 else { throw CocoaError(.fileReadTooLarge) }
        let data = try JSONDecoder().decode(CADInkArchive.self, from: Data(contentsOf: url))
        let drawing = projectDrawing
        let items = try data.validated(for: drawing?.id, version: drawing?.version,
                                       revisionID: drawing?.cadWorkspace?.revisionID,
                                       layouts: controllerRef?.loadedSnapshot?.layouts ?? [])
        markupSession.markups.append(contentsOf: items)
        persistMarkups()
    }

    var inkControls: some View {
        @Bindable var markup = markupSession
        return HStack {
            Button(AppLocalization.string("cad_manage_ink")) { markupSession.showInkList = true }
            Button {
                if let result = markupSession.history.redo() {
                    markupSession.markups = result
                    storeInk()
                }
            } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!markupSession.history.canRedo)
                .accessibilityLabel(AppLocalization.string("重做"))
            if markupSession.ink.eraser {
                Button(AppLocalization.string("cad_eraser")) { markupSession.ink.eraser = false }
            } else if markupSession.moveInk != nil {
                Button(AppLocalization.string("cad_drag_move")) { markupSession.moveInk = nil }
            } else {
                Button(AppLocalization.string("cad_marker")) {
                    markupSession.ink.eraser = false
                    markupSession.markupTool = .freehand
                    markupSession.ink.width = 14
                    markupSession.ink.opacity = 0.35
                    markupSession.markupColor = .yellow
                }
            }
            Menu {
                Toggle(AppLocalization.string("cad_eraser"), isOn: $markup.ink.eraser)
                Toggle(AppLocalization.string("cad_line"), isOn: $markup.ink.straight)
                Toggle("Apple Pencil", isOn: $markup.ink.pencil)
                Button(AppLocalization.string("cad_ink_import")) { markupSession.importInk = true }.disabled(projectDrawing == nil)
                Button(AppLocalization.string("cad_ink_export")) {
                    do {
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
                        try JSONEncoder().encode(archive).write(to: url, options: .atomic)
                        _ = BackupArchiveSecurity.applyDataProtection(to: url)
                        overlaySession.exportedSnapshotURL = url
                    } catch { overlaySession.saveWarning = true }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(AppLocalization.string("更多"))
        }.buttonStyle(.bordered).controlSize(.small).padding(6).background(.regularMaterial, in: Capsule())
            .onChange(of: markupSession.ink.eraser) { _, _ in markupSession.moveInk = nil }
            .onChange(of: markupSession.markupTool) { _, _ in
                markupSession.ink.eraser = false
                markupSession.moveInk = nil
            }
            .onChange(of: markupSession.ink.pencil) { _, enabled in
                controllerRef?.pencilOnly = enabled
                controllerRef?.updatePanTouchTypes()
            }
    }

    var inkManager: some View {
        @Bindable var markup = markupSession
        return NavigationStack {
            Form {
                CADGeometryReviewSection(workspace: projectDrawing?.cadWorkspace)
                TextField(AppLocalization.string("cad_author"), text: $markup.ink.author)
                TextField(AppLocalization.string("cad_group"), text: $markup.ink.group)
                LabeledContent(AppLocalization.string("cad_pen_width")) { Slider(value: $markup.ink.width, in: 1...18) }
                LabeledContent(AppLocalization.string("cad_opacity")) { Slider(value: $markup.ink.opacity, in: 0.1...1) }
                ForEach(Array(Set(markupSession.markups.compactMap(\.group))).sorted(), id: \.self) { group in
                    Section(group.isEmpty ? activeLayoutName : group) {
                        Button(AppLocalization.string("cad_group_toggle")) {
                            let hide = markupSession.markups.contains { $0.group == group && $0.hidden != true }
                            for i in markupSession.markups.indices where markupSession.markups[i].group == group {
                                markupSession.markups[i].hidden = hide
                            }
                            persistMarkups()
                        }
                    }
                }
                Section(activeLayoutName) {
                    ForEach(markupSession.markups.filter {
                        $0.layoutName.isEmpty || $0.layoutName.localizedCaseInsensitiveCompare(activeLayoutName) == .orderedSame
                    }) { item in
                        Menu {
                            Button(AppLocalization.string("cad_move")) {
                                markupSession.moveInk = item.id
                                markupSession.showInkList = false
                            }
                            Button(AppLocalization.string("复制")) {
                                var copy = item
                                copy.id = UUID()
                                let delta = 15 / max(1e-9, controllerRef?.viewportState.pointsPerWorldUnit ?? 1)
                                copy.points = item.points.map { CADMarkupPoint($0.simd + SIMD2(delta, delta)) }
                                markupSession.markups.append(copy)
                                persistMarkups()
                            }
                            Button(AppLocalization.string("删除"), role: .destructive) {
                                markupSession.markups.removeAll { $0.id == item.id }
                                persistMarkups()
                            }
                        } label: {
                            Text([item.tool.localizedTitle, item.group, item.author, item.created?.formatted(), item.text]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        }
                    }
                }
            }.navigationTitle(AppLocalization.string("cad_manage_ink"))
                .toolbar { Button(AppLocalization.string("关闭")) { markupSession.showInkList = false } }
        }
    }
}

extension CADMarkupItem {
    func hits(_ point: SIMD2<Double>, tolerance: Double) -> Bool {
        guard let a = points.first?.simd, let b = points.last?.simd else { return false }
        if tool == .text { return simd_distance(a, point) <= tolerance }
        if tool == .rectangle || tool == .cloud {
            let lo = simd_min(a, b) - SIMD2(repeating: tolerance)
            let hi = simd_max(a, b) + SIMD2(repeating: tolerance)
            return (lo.x...hi.x).contains(point.x) && (lo.y...hi.y).contains(point.y)
        }
        for (p, q) in zip(points, points.dropFirst()) {
            let d = q.simd - p.simd
            let t = min(1, max(0, simd_dot(point - p.simd, d) / max(1e-15, simd_length_squared(d))))
            if simd_distance(p.simd + d * t, point) <= tolerance { return true }
        }
        return false
    }
}

extension CADMarkupItem {
    var hasStrokeExtent: Bool {
        guard let first = points.first else { return false }
        if tool == .freehand {
            return points.dropFirst().contains { simd_distance(first.simd, $0.simd) > 1e-4 }
        }
        guard let last = points.last else { return false }
        return simd_distance(first.simd, last.simd) > 1e-4
    }
}

extension AppCADCanvasController {
    func updatePanTouchTypes() {
        let marking = uiState.interactionMode == .markup
        let pencilMarkup = marking && pencilOnly
        let navigation: [UITouch.TouchType] = pencilMarkup ? [.direct] : [.direct, .pencil]
        let types: [UITouch.TouchType] = pencilMarkup ? [.pencil] : [.direct, .pencil]
        navPanRecognizer?.minimumNumberOfTouches = marking && !pencilOnly ? 2 : 1
        navPanRecognizer?.allowedTouchTypes = navigation.map { NSNumber(value: $0.rawValue) }
        markupPanRecognizer?.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
        markupPanRecognizer?.isEnabled = marking
    }
}
