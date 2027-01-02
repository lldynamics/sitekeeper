import SwiftUI

struct AppCADControlBar: View {
    let uiState: CADControllerUIState
    @Binding var isDarkBackground: Bool
    @Binding var lineWeightEnabled: Bool
    @Binding var showsSearchBar: Bool
    @Binding var showsMinimap: Bool
    let isMeasureActive: Bool
    var isMarkupActive: Bool = false
    let onSelectLayout: (Int) -> Void
    let onShowLayers: () -> Void
    let onToggleMeasure: () -> Void
    var onToggleMarkup: (() -> Void)?
    let onFitView: () -> Void
    var markupCount: Int = 0
    var showMarkups: Bool = true
    var onToggleShowMarkups: (() -> Void)?
    private var hasLayerFilter: Bool {
        !uiState.layers.isEmpty && (uiState.visibleLayerIndices.count < uiState.layers.count || !uiState.fadedLayerIndices.isEmpty)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                if uiState.layoutNames.count > 1 {
                    layoutMenu
                    Spacer(minLength: 4)
                } else if hasLayerFilter {
                    layerStatusBadge
                }
                toolbarButtons
            }
            VStack(alignment: .leading, spacing: 2) {
                if uiState.layoutNames.count > 1 { layoutMenu }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) { toolbarButtons }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium + 2, style: .continuous)
                .stroke(Color.appEngineeringStroke.opacity(0.85), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private var layerStatusBadge: some View {
        Button(action: onShowLayers) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.caption2)
                Text("\(uiState.visibleLayerIndices.count)/\(uiState.layers.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(Color.appPrimaryAction)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.appPrimarySurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalization.string("cad_preview_layers"))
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
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("cad_preview_layers"))
        .accessibilityIdentifier("cad-preview-layers")

        Button(action: onToggleMeasure) {
            Image(systemName: isMeasureActive ? "ruler.fill" : "ruler")
                .font(.body.weight(.semibold))
                .foregroundStyle(isMeasureActive ? Color.appOnPrimaryAction : .primary)
                .frame(minWidth: 44, minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                        .fill(isMeasureActive ? Color.appPrimaryAction : Color.clear)
                        .padding(4)
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("cad_measure_tool"))
        .accessibilityIdentifier("cad-preview-measure")

        if let onToggleMarkup {
            Button(action: onToggleMarkup) {
                Image(systemName: isMarkupActive ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isMarkupActive ? Color.appOnRisk : .primary)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                            .fill(isMarkupActive ? Color.appRisk : Color.clear)
                            .padding(4)
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLocalization.string("cad_markup_tool"))
            .accessibilityIdentifier("cad-preview-markup")
        }

        Button {
            showsSearchBar.toggle()
        } label: {
            Image(systemName: "magnifyingglass")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("cad_preview_search"))
        .accessibilityIdentifier("cad-preview-search")

        Button(action: onFitView) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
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
            if markupCount > 0, let onToggleShowMarkups {
                Button(action: onToggleShowMarkups) {
                    if showMarkups {
                        Label(
                            String(format: AppLocalization.string("cad_markup_toggle_visibility"), Int64(markupCount)),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(String(format: AppLocalization.string("cad_markup_toggle_visibility"), Int64(markupCount)))
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("视图设置"))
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

struct CADOverlayDismissButton: View {
    let identifier: String
    let context: String
    var title = AppLocalization.string("关闭")
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: context))
        .accessibilityIdentifier(identifier)
    }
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
        HStack(spacing: 2) {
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
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(matchCount <= 1)
            .accessibilityLabel(AppLocalization.string("pdf_preview_previous_match"))
            .accessibilityIdentifier("cad-preview-search-previous")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(matchCount <= 1)
            .accessibilityLabel(AppLocalization.string("pdf_preview_next_match"))
            .accessibilityIdentifier("cad-preview-search-next")

            CADOverlayDismissButton(
                identifier: "cad-preview-search-close",
                context: AppLocalization.string("cad_preview_search"),
                action: onClose
            )
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke.opacity(0.85), lineWidth: 1)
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
                    Image(systemName: "lock.doc")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
                if !formatInfo.isEmpty {
                    Text(formatInfo).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(AppLocalization.string("cad_preview_encrypted_title")).font(.headline)
                Text(AppLocalization.string("当前内置引擎暂不支持本地解密密码保护的 DWG 图纸，请使用外部专业看图软件打开。"))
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
