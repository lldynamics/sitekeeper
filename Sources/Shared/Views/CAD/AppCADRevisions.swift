import SwiftUI
import simd

struct CADAlignment: Sendable, Equatable {
    var a = 1.0
    var b = 0.0
    var translation = SIMD2<Double>.zero
    static let identity = Self()
    var scale: Double { hypot(a, b) }

    func apply(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2<Double>(a * p.x - b * p.y, b * p.x + a * p.y) + translation
    }

    static func matching(_ old: [SIMD2<Double>], to new: [SIMD2<Double>]) -> Self? {
        guard old.count == 2, new.count == 2 else { return nil }
        let p = old[1] - old[0], q = new[1] - new[0]
        let n = simd_length_squared(p)
        guard n > 1e-16 else { return nil }
        var t = Self(a: simd_dot(p, q) / n, b: (p.x*q.y - p.y*q.x) / n)
        guard (1e-6...1e6).contains(t.scale) else { return nil }
        t.translation = new[0] - t.apply(old[0])
        return t
    }
}

struct CADDiffOptions: Sendable, Equatable {
    var alignment: CADAlignment = .identity
    var layers: Set<String>?
    var ignoreNotes = false
    var region: CGRect?

    func mask(_ list: [CADLayerInfo]) -> Set<UInt16>? {
        guard ignoreNotes || layers != nil else { return nil }
        return Set(list.filter { layer in
            let name = layer.name.uppercased()
            return (layers?.contains(name) ?? true) && !(ignoreNotes &&
                ["图框", "标注", "TITLE", "BORDER", "DIM", "DATE"].contains { name.contains($0) })
        }.map(\.id))
    }

    func accepts(_ item: CADTextItem, _ p: SIMD2<Double>, _ mask: Set<UInt16>?) -> Bool {
        if let region, !region.contains(CGPoint(x: p.x, y: p.y)) { return false }
        if ignoreNotes, item.text.range(of: #"^\s*\d{4}[-./年]\d{1,2}[-./月]\d{1,2}日?\s*$"#, options: .regularExpression) != nil { return false }
        return mask?.contains(item.layerIndex) ?? true
    }
}

struct CADDelta: Identifiable, Sendable {
    var id: String { name + " · " + unit }
    let name: String
    let unit: String
    let old: Double
    let new: Double
    var description: String { id + String(format: "  %.3f → %.3f  (%+.3f)", old, new, new - old) }

    static func changes(old: CADTakeoffReport, new: CADTakeoffReport) -> [Self] {
        func group(_ r: CADTakeoffReport) -> [String: [String: Double]] {
            var result = [String: [String: Double]]()
            for row in r.layerSummaries {
                let key = row.layerName.uppercased()
                result[key, default: [:]]["m", default: 0] += row.totalLengthMeters
                result[key, default: [:]]["m²", default: 0] += row.totalAreaSquareMeters
            }
            for g in r.blockSummaries { result[g.id, default: [:]]["pcs"] = Double(g.count) }
            return result
        }
        let lhs = group(old), rhs = group(new)
        var rows = [Self]()
        for name in Set(lhs.keys).union(rhs.keys).sorted() {
            for unit in ["m", "m²", "pcs"] {
                let a = lhs[name]?[unit] ?? 0, b = rhs[name]?[unit] ?? 0
                if abs(b - a) >= 0.0005 { rows.append(Self(name: name, unit: unit, old: a, new: b)) }
            }
        }
        return rows
    }

    static func report(_ snapshot: CADDocumentSnapshot, named name: String, options: CADDiffOptions,
                       scales: [String: Double]) -> CADTakeoffReport? {
        guard !snapshot.diagnostics.hasWarnings, options.region == nil,
              let layout = snapshot.layouts.first(where: { $0.isModelSpace && $0.name.caseInsensitiveCompare(name) == .orderedSame })
        else { return nil }
        let units = snapshot.diagnostics.insunits
        let factor = scales[layout.name]
        if let factor, !(1e-9...1e9).contains(factor) { return nil }
        guard factor != nil || (1...10).contains(units) || [13, 14, 21].contains(units) else { return nil }
        return CADTakeoffBuilder.build(layout: layout, layers: snapshot.layers,
            visibleLayers: options.mask(snapshot.layers) ?? Set(snapshot.layers.filter(\.defaultVisible).map(\.id)),
            insunits: units, calibrationFactor: factor ?? 1)
    }
}

struct CADChangeReview: View {
    @Environment(DataStore.self) var store: DataStore?
    @Environment(\.dismiss) private var dismiss
    let projectID: UUID?
    let heading: String
    let rows: [CADDelta]
    var captureDiffSnapshot: (@MainActor () async -> UIImage?)?
    @State private var selected = Set<String>()
    @State private var attachDiffSnapshot = true
    @State private var busy = false
    @State private var message = ""
    @State private var saved = false

    private var allSelected: Bool {
        !rows.isEmpty && selected.count == rows.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section(heading) {
                    Text(AppLocalization.string("cad_delta_hint")).font(.caption)
                    if rows.count > 1 {
                        Button(AppLocalization.string(allSelected ? "cad_sign_clear_selection" : "全选")) {
                            selected = allSelected ? [] : Set(rows.map(\.id))
                        }
                        .font(.caption.weight(.semibold))
                    }
                    if rows.isEmpty { Text(AppLocalization.string("cad_no_delta")) }
                    ForEach(rows) { row in
                        Button {
                            if !selected.insert(row.id).inserted { selected.remove(row.id) }
                        } label: {
                            Label(row.description, systemImage: selected.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                .font(.callout.monospacedDigit())
                        }
                    }
                }
                ShareLink(item: ([heading] + rows.map(\.description)).joined(separator: "\n"))
                if let store, let projectID {
                    if captureDiffSnapshot != nil {
                        Toggle(AppLocalization.string("cad_sign_attach_diff_snapshot"), isOn: $attachDiffSnapshot)
                            .disabled(busy || saved)
                    }
                    Button(AppLocalization.string("cad_sign_draft")) {
                        Task { await saveChangeOrderDraft(store: store, projectID: projectID) }
                    }.disabled(selected.isEmpty || busy || saved)
                }
                if !message.isEmpty { Text(message) }
            }
            .navigationTitle(AppLocalization.string("cad_deltas"))
            .toolbar { Button(AppLocalization.string("关闭")) { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    @MainActor
    private func saveChangeOrderDraft(store: DataStore, projectID: UUID) async {
        let detail = rows.filter { selected.contains($0.id) }.map(\.description).joined(separator: "\n")
        busy = true
        defer { busy = false }
        var createdDoc: ProjectDocument?
        do {
            var documentIDs: [UUID] = []
            if attachDiffSnapshot, let capture = captureDiffSnapshot, let image = await capture(),
               let pngData = image.pngData() {
                let fileName = try ProjectDocumentStorage.saveDataOrThrow(
                    data: pngData,
                    projectId: projectID,
                    fileExtension: "png"
                )
                let doc = ProjectDocument(
                    projectId: projectID,
                    title: heading,
                    category: .constructionRecord,
                    fileName: fileName,
                    fileType: "png",
                    note: detail
                )
                store.appendProjectDocument(doc)
                createdDoc = doc
                documentIDs = [doc.id]
            }
            try await store.saveProjectChangeOrder(
                ProjectChangeOrder(title: heading, detail: detail, documentIDs: documentIDs),
                projectID: projectID,
                expected: nil
            )
            message = AppLocalization.string("cad_sign_saved")
            saved = true
        } catch {
            if let doc = createdDoc {
                let cleanup = DataStoreDeferredFileCleanup.projectDocumentFiles(
                    [doc.fileName],
                    summary: "CAD diff attachment rollback"
                )
                store.removeProjectDocuments(ids: [doc.id], deferredFileCleanup: cleanup)
                cleanup?.perform()
            }
            message = error.localizedDescription
        }
    }
}
