import SwiftUI

struct AppCADControlBar: View {
    let uiState: CADControllerUIState
    @Binding var isDarkBackground: Bool
    @Binding var lineWeightEnabled: Bool
    @Binding var showsSearchBar: Bool
    @Binding var showsMinimap: Bool
    let isMeasureActive: Bool
    let onSelectLayout: (Int) -> Void
    let onShowLayers: () -> Void
    let onToggleMeasure: () -> Void
    let onFitView: () -> Void
    let onExportSnapshot: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if uiState.layoutNames.count > 1 {
                layoutMenu
            }
            Spacer(minLength: 4)
            toolbarButtons
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var layoutMenu: some View {
        Menu {
            ForEach(layoutChoices) { choice in
                Button {
                    onSelectLayout(choice.id)
                } label: {
                    if choice.id == uiState.currentLayoutIndex {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(choice.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.plaintext")
                Text(activeLayoutName)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .accessibilityIdentifier("cad-preview-layout-menu")
    }

    @ViewBuilder
    private var toolbarButtons: some View {
        Button(action: onShowLayers) {
            Image(systemName: "square.3.layers.3d")
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(AppLocalization.string("cad_preview_layers"))
        .accessibilityIdentifier("cad-preview-layers")

        Button(action: onToggleMeasure) {
            Image(systemName: isMeasureActive ? "ruler.fill" : "ruler")
                .foregroundStyle(isMeasureActive ? Color.accentColor : .primary)
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(AppLocalization.string("cad_measure_tool"))
        .accessibilityIdentifier("cad-preview-measure")

        Button {
            showsSearchBar.toggle()
        } label: {
            Image(systemName: "magnifyingglass")
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(AppLocalization.string("cad_preview_search"))
        .accessibilityIdentifier("cad-preview-search")

        Button(action: onFitView) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(AppLocalization.string("cad_preview_fit"))
        .accessibilityIdentifier("cad-preview-fit")

        Menu {
            Button {
                isDarkBackground.toggle()
            } label: {
                Label(
                    AppLocalization.string("cad_preview_toggle_background"),
                    systemImage: isDarkBackground ? "sun.max.fill" : "moon.fill"
                )
            }
            Button {
                lineWeightEnabled.toggle()
            } label: {
                if lineWeightEnabled {
                    Label(AppLocalization.string("cad_option_lineweight"), systemImage: "checkmark")
                } else {
                    Text(AppLocalization.string("cad_option_lineweight"))
                }
            }
            Button {
                showsMinimap.toggle()
            } label: {
                if showsMinimap {
                    Label(AppLocalization.string("cad_option_minimap"), systemImage: "checkmark")
                } else {
                    Text(AppLocalization.string("cad_option_minimap"))
                }
            }
            Divider()
            Button(action: onExportSnapshot) {
                Label(AppLocalization.string("cad_export_snapshot"), systemImage: "camera.viewfinder")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(minWidth: 34, minHeight: 34)
        }
        .accessibilityLabel(AppLocalization.string("cad_more_options"))
        .accessibilityIdentifier("cad-preview-more")
    }

    private var activeLayoutName: String {
        guard uiState.layoutNames.indices.contains(uiState.currentLayoutIndex) else {
            return "Model"
        }
        return uiState.layoutNames[uiState.currentLayoutIndex]
    }

    private var layoutChoices: [CADLayoutChoice] {
        uiState.layoutNames.enumerated().map { CADLayoutChoice(id: $0.offset, name: $0.element) }
    }
}

private struct CADLayoutChoice: Identifiable {
    let id: Int
    let name: String
}

struct AppCADSearchBar: View {
    @Binding var query: String
    let matchCount: Int
    let selectedIndex: Int
    let onSubmit: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(AppLocalization.string("cad_preview_search_placeholder"), text: $query)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.search)
                .onSubmit(onSubmit)
                .accessibilityIdentifier("cad-preview-search-input")

            Text("\(matchCount == 0 ? 0 : selectedIndex + 1)/\(matchCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("cad-preview-search-count")

            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
                    .frame(minWidth: 32, minHeight: 32)
            }
            .disabled(matchCount <= 1)

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .frame(minWidth: 32, minHeight: 32)
            }
            .disabled(matchCount <= 1)

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 32, minHeight: 32)
            }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct AppCADLayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let layers: [CADLayerInfo]
    let visibleLayerIndices: Set<UInt16>
    let isDarkBackground: Bool
    let onToggleLayer: (UInt16, Bool) -> Void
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
                    HStack {
                        Button(AppLocalization.string("cad_preview_layers_show_all")) { onSetAll(true) }
                            .buttonStyle(.bordered)
                        Spacer()
                        Button(AppLocalization.string("cad_preview_layers_hide_all")) { onSetAll(false) }
                            .buttonStyle(.bordered)
                    }
                }
                Section {
                    ForEach(filteredLayers) { layer in
                        Toggle(isOn: layerBinding(for: layer.id)) {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(layer.displayColor(isDarkBackground: isDarkBackground))
                                    .frame(width: 12, height: 12)
                                Text(layer.name).lineLimit(1)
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
}

struct AppCADFallbackCard: View {
    let url: URL
    let previewData: Data?
    let formatInfo: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 12) {
                if let previewData, let image = ImageDownsampleService.downsampledImage(previewData, maxPixelSize: 1_200) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: "doc.viewfinder")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
                Text(formatInfo).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(message).font(.subheadline).multilineTextAlignment(.center)
                if FileManager.default.fileExists(atPath: url.path) {
                    ShareLink(item: url) {
                        Label(AppLocalization.string("用外部专业看图软件打开"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.appProminent())
                }
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Spacer()
        }
    }
}

struct AppCADEncryptedCard: View {
    let url: URL
    let previewData: Data?
    let formatInfo: String
    let invalidAttempt: Bool
    @Binding var passwordInput: String
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "lock.doc")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(AppLocalization.string("cad_preview_encrypted_title")).font(.headline)
                Text(
                    invalidAttempt
                        ? AppLocalization.string("cad_preview_invalid_password")
                        : AppLocalization.string("cad_preview_encrypted_message")
                )
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                if FileManager.default.fileExists(atPath: url.path) {
                    ShareLink(item: url) {
                        Label(AppLocalization.string("用外部专业看图软件打开"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.appProminent())
                }
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Spacer()
        }
    }
}
