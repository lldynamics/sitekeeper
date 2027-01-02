import SwiftUI

struct AppCADLayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let layers: [CADLayerInfo]
    let visibleLayerIndices: Set<UInt16>
    var fadedLayerIndices: Set<UInt16> = []
    let isDarkBackground: Bool
    let onToggleLayer: (UInt16, Bool) -> Void
    var onFadeOthersFocusing: ((UInt16) -> Void)?
    var onToggleLayerFade: ((UInt16, Bool) -> Void)?
    var onClearFaded: (() -> Void)?
    var onApplyPreset: ((Set<UInt16>, Set<UInt16>) -> Void)?
    let onSetAll: (Bool) -> Void
    @State private var filterText = ""

    private var filteredLayers: [CADLayerInfo] {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return layers }
        return layers.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Button(AppLocalization.string("cad_preview_layers_show_all")) { onSetAll(true) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button(AppLocalization.string("cad_preview_layers_hide_all")) { onSetAll(false) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        if !fadedLayerIndices.isEmpty, let onClearFaded {
                            Button(AppLocalization.string("cad_layer_clear_fade"), action: onClearFaded)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                    if let onApplyPreset {
                        Menu(AppLocalization.string("cad_trade")) {
                            ForEach(CADTrade.allCases, id: \.self) { trade in
                                let ids = trade.matches(layers)
                                Button(AppLocalization.string(trade.localizationKey)) {
                                    onApplyPreset(ids, [])
                                }.disabled(ids.isEmpty)
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button(AppLocalization.string("cad_layer_preset_hide_hatch")) {
                                    applyHideHatchPreset()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button(AppLocalization.string("cad_layer_preset_fade_non_selected")) {
                                    applyFadeUnselectedPreset()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                if layers.contains(where: { $0.name.contains("|") }) {
                                    Button(AppLocalization.string("cad_layer_preset_fade_xref")) {
                                        applyFadeXrefPreset()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                }
                Section {
                    ForEach(filteredLayers) { layer in
                        let isFaded = fadedLayerIndices.contains(layer.id)
                        HStack(spacing: 8) {
                            Toggle(isOn: layerBinding(for: layer.id)) {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(layer.displayColor(isDarkBackground: isDarkBackground))
                                        .opacity(isFaded ? 0.35 : 1.0)
                                        .frame(width: 12, height: 12)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(layer.name)
                                            .lineLimit(1)
                                            .foregroundStyle(isFaded ? .secondary : .primary)
                                        if isFaded {
                                            Text(AppLocalization.string("cad_layer_faded_badge"))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            if let onFadeOthersFocusing {
                                Button {
                                    onFadeOthersFocusing(layer.id)
                                } label: {
                                    Image(systemName: "sun.min")
                                        .foregroundStyle(Color.appPrimaryAction)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(AppLocalization.string("cad_inspector_fade_others"))
                            }
                            if let onToggleLayerFade {
                                Button {
                                    onToggleLayerFade(layer.id, !isFaded)
                                } label: {
                                    Image(systemName: isFaded ? "circle.lefthalf.filled" : "circle")
                                        .foregroundStyle(isFaded ? Color.appWarning : .secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(AppLocalization.string("cad_layer_toggle_fade"))
                            }
                        }
                    }
                }
            }
            .searchable(text: $filterText, prompt: AppLocalization.string("cad_preview_layers_search"))
            .navigationTitle(AppLocalization.string("cad_preview_layers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
    }

    private func layerBinding(for layerID: UInt16) -> Binding<Bool> {
        Binding(
            get: { visibleLayerIndices.contains(layerID) },
            set: { onToggleLayer(layerID, $0) }
        )
    }

    private func applyHideHatchPreset() {
        let hatchIDs = Set(layers.filter {
            let up = $0.name.uppercased()
            return up.contains("HATCH") || up.contains("FILL") || $0.name.contains("填充")
        }.map(\.id))
        onApplyPreset?(visibleLayerIndices.subtracting(hatchIDs), fadedLayerIndices.subtracting(hatchIDs))
    }

    private func applyFadeUnselectedPreset() {
        let allIDs = Set(layers.map(\.id))
        let focused = visibleLayerIndices.subtracting(fadedLayerIndices)
        guard !focused.isEmpty, focused.count < allIDs.count else { return }
        onApplyPreset?(allIDs, allIDs.subtracting(focused))
    }

    private func applyFadeXrefPreset() {
        let xrefIDs = Set(layers.filter { $0.name.contains("|") }.map(\.id))
        guard !xrefIDs.isEmpty else { return }
        onApplyPreset?(visibleLayerIndices.union(xrefIDs), fadedLayerIndices.union(xrefIDs))
    }
}
