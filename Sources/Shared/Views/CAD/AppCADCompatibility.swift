import SwiftUI

enum CADFontChoice {
    static let standard = "PingFangSC-Regular"

    @MainActor static var available: [String] {
        [standard, "PingFangSC-Semibold", "STSongti-SC-Regular", "SongtiSC-Regular", "STHeitiSC-Light", "Menlo-Regular"]
            .filter { UIFont(name: $0, size: 16) != nil }
    }
}

struct CADCompatibility {
    var fonts = [String]()
    var resolved = [String]()
    var missing = [String]()
    var proxies = 0

    init(_ text: String) {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2 else { continue }
            let value = String(parts[1])
            switch parts[0] {
            case "F": fonts.append(value)
            case "R": resolved.append(value)
            case "M": missing.append(value)
            case "P": proxies = Int(value) ?? 0
            default: continue
            }
        }
    }
}

extension AppCADDocumentView {
    func setFallbackFont(_ name: String) {
        guard let renderer = controllerRef?.renderer, renderer.fallbackFont != name, CADFontChoice.available.contains(name) else { return }
        renderer.fallbackFont = name
        controllerRef?.applyActiveLayout(resetViewport: false)
    }

    var compatibilitySheet: some View {
        CADCompatibilityPanel(info: CADCompatibility(uiState.diagnostics.compatibility),
                              unsupported: uiState.diagnostics.unsupportedEntityCount,
                              font: controllerRef?.renderer?.fallbackFont ?? CADFontChoice.standard,
                              links: projectDrawing?.cadWorkspace?.references ?? [:], versions: compareVersions) { font, links in
            setFallbackFont(font)
            changeWorkspace {
                $0.fallbackFont = font
                $0.references = links
            }
        }
    }
}

private struct CADCompatibilityPanel: View {
    let info: CADCompatibility
    let unsupported: Int
    @State var font: String
    @State var links: [String: UUID]
    let versions: [CADCompareVersionOption]
    let save: (String, [String: UUID]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(AppLocalization.string("cad_substitute"), selection: $font) {
                        ForEach(CADFontChoice.available, id: \.self) { name in Text(name).tag(name) }
                    }
                    Text(AppLocalization.string("cad_font_sample")).font(.custom(font, size: 16, relativeTo: .body))
                    ForEach(info.fonts, id: \.self) { Text($0).font(.caption) }
                } footer: { Text(AppLocalization.string("cad_font_hint")) }
                Section {
                    LabeledContent(AppLocalization.string("cad_proxy_count"), value: String(info.proxies))
                    LabeledContent(AppLocalization.string("cad_unresolved_count"), value: String(unsupported))
                } footer: { Text(AppLocalization.string("cad_proxy_hint")) }
                Section {
                    ForEach(Set(info.missing + info.resolved + Array(links.keys)).sorted(), id: \.self) { leaf in
                        Picker(selection: Binding<UUID?>(get: { links[leaf] }, set: { links[leaf] = $0 })) {
                            Text(AppLocalization.string("cad_ref_auto")).tag(UUID?.none)
                            ForEach(versions) { version in Text(version.label).tag(Optional(version.id)) }
                            if let lost = links[leaf], !versions.contains(where: { $0.id == lost }) {
                                Text(AppLocalization.string("cad_ref_missing")).tag(Optional(lost))
                            }
                        } label: {
                            Label(leaf, systemImage: info.resolved.contains(leaf) ? "checkmark.circle" : "exclamationmark.triangle")
                        }
                    }
                } header: { Text(AppLocalization.string("cad_ref")) }
                  footer: { Text(AppLocalization.string("cad_ref_hint")) }
            }
            .navigationTitle(AppLocalization.string("cad_compatibility"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppLocalization.string("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) {
                        save(font, links)
                        dismiss()
                    }
                }
            }
        }
    }
}
