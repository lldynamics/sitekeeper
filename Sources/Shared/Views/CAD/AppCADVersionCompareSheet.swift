import simd
import SwiftUI

struct CADVersionCompareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) var store: DataStore?
    let currentURL: URL
    let drawingIdentity: CADPreviewIdentity?
    let initialOption: CADCompareVersionOption
    let compareOptions: [CADCompareVersionOption]
    let xrefAliases: [String: URL]

    private enum CompareMode: Hashable { case split, curtain, overlay }
    @State private var mode: CompareMode = .split
    @State var curtainFraction: Double = 0.5
    @State var baselineOpacity: Double = 1.0
    @State var selectedOption: CADCompareVersionOption
    @State private var isSyncEnabled = true
    @State var syncCoordinator = CADCompareSyncCoordinator()
    @State var diffResult: CADGeometryDiffResult?
    @State private var diffRevision = 0
    @State var diffOptionID: UUID?
    @State private var diffLayoutName: String?
    @State private var baselineLayoutName: String?
    @State private var availableLayoutNames: [String] = []
    @State private var availableBaselineLayoutNames: [String] = []
    @State var diffFailed = false
    @State var diffControllerRef: AppCADCanvasController?
    @State var diffSnapshotURL: URL?
    @State var diffSnapshotTask: Task<Void, Never>?
    @State var activeClusterIndex = 0
    @State var showsChangesList = false
    @State var options = CADDiffOptions()
    @State private var quantities: [CADDelta]?
    @State private var showReview = false
    @State private var alignmentHint = false

    init(
        currentURL: URL,
        drawingIdentity: CADPreviewIdentity? = nil,
        initialOption: CADCompareVersionOption,
        compareOptions: [CADCompareVersionOption],
        xrefAliases: [String: URL] = [:]
    ) {
        self.currentURL = currentURL
        self.drawingIdentity = drawingIdentity
        self.initialOption = initialOption
        self.compareOptions = compareOptions
        self.xrefAliases = xrefAliases
        _selectedOption = State(initialValue: initialOption)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                compareControls
                comparisonTools
                Divider()
                if mode == .split {
                    splitContent
                } else if mode == .curtain {
                    curtainContent
                } else {
                    overlayContent
                }
            }
            .navigationTitle(AppLocalization.string("cad_compare_versions"))
            .navigationBarTitleDisplayMode(.inline)
            .allowsLandscapeOnPhone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
            .onDisappear { cancelDiffSnapshot() }
            .task(id: CADComparisonRequest(overlay: mode == .overlay, current: currentURL, baseline: selectedOption.url,
                id: selectedOption.id, currentLayout: diffLayoutName, baselineLayout: baselineLayoutName, options: options)) {
                cancelDiffSnapshot()
                if mode == .overlay {
                    await computeDiff(against: selectedOption, layoutName: diffLayoutName, baselineLayout: baselineLayoutName)
                }
            }
            .sheet(item: Binding(
                get: { diffSnapshotURL.map(AppCADSnapshotShareItem.init(url:)) },
                set: { item in
                    if item == nil, let old = diffSnapshotURL {
                        CADHandoff.remove(old)
                        diffSnapshotURL = nil
                    }
                }
            )) { item in
                NavigationStack { AppCADShareSnapshotSheetView(url: item.url) }
            }
            .alert(AppLocalization.string("cad_align_hint"), isPresented: $alignmentHint) { Button(AppLocalization.string("知道了")) {} }
            .sheet(isPresented: $showReview) {
                CADChangeReview(
                    projectID: drawing(currentURL)?.projectId,
                    heading: selectedOption.label + " → " + currentLabel + " · " + (diffResult?.layoutName ?? ""),
                    rows: quantities ?? [],
                    captureDiffSnapshot: { await diffControllerRef?.captureSnapshotImage() }
                )
            }
            .sheet(isPresented: $showsChangesList) {
                if let diffResult {
                    CADCompareChangesListSheet(
                        diffResult: diffResult,
                        onSelectCluster: { idx in
                            showsChangesList = false
                            focusCluster(at: idx)
                        },
                        onSelectTextDiff: { item in
                            showsChangesList = false
                            diffControllerRef?.flyTo(localRect: item.focusRect, animated: true)
                        }
                    )
                }
            }
        }
    }

    private var compareControls: some View {
        HStack(spacing: 8) {
            Picker("", selection: $mode) {
                Text(AppLocalization.string("cad_compare_mode_split")).tag(CompareMode.split)
                Text(AppLocalization.string("卷帘")).tag(CompareMode.curtain)
                Text(AppLocalization.string("cad_compare_mode_overlay")).tag(CompareMode.overlay)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 230)

            if compareOptions.count > 1 {
                versionPickerMenu
            }

            if mode == .overlay && availableLayoutNames.count > 1 {
                Menu {
                    ForEach(availableLayoutNames, id: \.self) { name in
                        Button {
                            options = .init()
                            diffLayoutName = name
                        } label: {
                            if (diffLayoutName ?? diffResult?.layoutName) == name {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.plaintext")
                        Text(diffLayoutName ?? diffResult?.layoutName ?? "Model").lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
            if mode == .overlay && availableBaselineLayoutNames.count > 1 {
                Menu {
                    Button {
                        baselineLayoutName = nil
                    } label: {
                        if baselineLayoutName == nil {
                            Label(AppLocalization.string("同名匹配"), systemImage: "checkmark")
                        } else {
                            Text(AppLocalization.string("同名匹配"))
                        }
                    }
                    ForEach(availableBaselineLayoutNames, id: \.self) { name in
                        Button {
                            baselineLayoutName = name
                        } label: {
                            if baselineLayoutName == name {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.left.arrow.right")
                        Text(baselineLayoutName ?? AppLocalization.string("旧版")).lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .accessibilityLabel(AppLocalization.string("旧版布局配对"))
            }

            Spacer(minLength: 0)

            if mode == .split || mode == .curtain {
                Button {
                    isSyncEnabled.toggle()
                    syncCoordinator.setSyncEnabled(isSyncEnabled)
                } label: {
                    Label(
                        AppLocalization.string(isSyncEnabled ? "cad_compare_sync_on" : "cad_compare_sync_off"),
                        systemImage: isSyncEnabled ? "link" : "link.badge.plus"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(isSyncEnabled ? Color.accentColor : .secondary)

                Button {
                    syncCoordinator.resetAlignmentAndFit()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel(AppLocalization.string("cad_preview_fit"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private extension CADVersionCompareSheet {
    @ViewBuilder
    var overlayContent: some View {
        if let diffResult {
            VStack(spacing: 0) {
                diffSummaryBar(diffResult)
                AppCADDocumentView(
                    url: currentURL,
                    preloadedSnapshot: diffResult.snapshot,
                    onControllerReadyCallback: { diffControllerRef = $0 }
                )
                .id("diff-\(diffRevision)")
            }
        } else if diffFailed {
            ContentUnavailableView(
                AppLocalization.string("cad_compare_diff_failed"),
                systemImage: "exclamationmark.triangle"
            )
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text(AppLocalization.string("cad_compare_diff_loading"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension CADVersionCompareSheet {
    func focusCluster(at index: Int) {
        guard let result = diffResult, result.changeClusters.indices.contains(index) else { return }
        activeClusterIndex = index
        diffControllerRef?.flyTo(localRect: result.changeClusters[index].focusRect, animated: true)
    }
}

private extension CADVersionCompareSheet {
    func computeDiff(against option: CADCompareVersionOption, layoutName: String?, baselineLayout: String?) async {
        diffResult = nil
        quantities = nil
        diffControllerRef = nil
        diffOptionID = nil
        diffFailed = false
        async let currentLoad = AppCADLoader.load(url: currentURL, xrefAliases: xrefAliases)
        async let baselineLoad = AppCADLoader.load(url: option.url, xrefAliases: baselineAliases)
        let (curOutcome, baseOutcome) = await (currentLoad, baselineLoad)
        guard !Task.isCancelled else { return }
        guard case .loaded(let curSnap) = curOutcome,
              case .loaded(let baseSnap) = baseOutcome
        else {
            diffFailed = true
            return
        }
        availableLayoutNames = curSnap.layouts.map(\.name)
        availableBaselineLayoutNames = baseSnap.layouts.map(\.name)
        let settings = options
        let old = drawing(option.url, baseline: option)?.cadWorkspace?.scales ?? [:]
        let current = drawing(currentURL)?.cadWorkspace?.scales ?? [:]
        let (result, deltas) = await Task.detached(priority: .userInitiated) { () -> (CADGeometryDiffResult?, [CADDelta]?) in
            let diff = CADGeometryDiffBuilder.build(
                current: curSnap,
                baseline: baseSnap,
                preferredLayoutName: layoutName,
                baselineLayoutName: baselineLayout,
                options: settings
            )
            guard let diff, !diff.wasTruncated,
                  let a = CADDelta.report(baseSnap, named: baselineLayout ?? diff.layoutName, options: settings, scales: old),
                  let b = CADDelta.report(curSnap, named: diff.layoutName, options: settings, scales: current)
            else { return (diff, nil) }
            return (diff, CADDelta.changes(old: a, new: b))
        }.cancellationLinkedValue
        guard !Task.isCancelled else { return }
        quantities = deltas
        if let computed = result {
            diffResult = computed
            diffRevision &+= 1
            diffOptionID = option.id
            activeClusterIndex = 0
        } else {
            diffFailed = true
        }
    }

    var comparisonTools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if mode == .split {
                    Button(AppLocalization.string("cad_align_pair")) { alignPair() }
                    Button(AppLocalization.string("cad_focus_layers")) {
                        guard let c = syncCoordinator.primary else { return }
                        let ids = c.visibleLayerIndices.subtracting(c.fadedLayerIndices)
                        options.layers = Set(c.uiState.layers.filter { ids.contains($0.id) }.map { $0.name.uppercased() })
                        diffLayoutName = c.activeLayout?.name
                    }.tint(options.layers == nil ? .secondary : .accentColor)
                    Button(AppLocalization.string("cad_focus_region")) {
                        guard let c = syncCoordinator.primary, let l = c.activeLayout else { return }
                        options.region = c.viewportState.visibleWorldBounds(viewSize: c.effectiveViewSize)
                            .offsetBy(dx: l.originX, dy: l.originY)
                        diffLayoutName = l.name
                    }.tint(options.region == nil ? .secondary : .accentColor)
                    Toggle(AppLocalization.string("cad_ignore_notes"), isOn: $options.ignoreNotes).toggleStyle(.button)
                    Button(AppLocalization.string("cad_reset_diff")) {
                        options = .init()
                        diffLayoutName = nil
                    }
                } else if mode == .curtain {
                    Text(AppLocalization.string("旧版透明"))
                        .foregroundStyle(.secondary)
                    Slider(value: $baselineOpacity, in: 0.15...1.0)
                        .frame(width: 110)
                        .accessibilityLabel(AppLocalization.string("旧版透明度"))
                    Text("\(Int((baselineOpacity * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                    Button(AppLocalization.string("半透叠放")) {
                        curtainFraction = 1.0
                        baselineOpacity = 0.5
                    }
                    Button(AppLocalization.string("复位卷帘")) {
                        curtainFraction = 0.5
                        baselineOpacity = 1.0
                    }
                } else if diffResult != nil {
                    Toggle(AppLocalization.string("cad_ignore_notes"), isOn: $options.ignoreNotes).toggleStyle(.button)
                    Button {
                        diffSnapshotTask?.cancel()
                        diffSnapshotTask = Task { await exportDiffSnapshot() }
                    } label: {
                        Label(AppLocalization.string("导出对比图"), systemImage: "camera.viewfinder")
                    }
                    if quantities != nil {
                        Button(AppLocalization.string("cad_deltas")) { showReview = true }
                    } else { Text(AppLocalization.string("cad_diff_partial")) }
                    Button(AppLocalization.string("cad_reset_diff")) {
                        options = .init()
                        diffLayoutName = nil
                        baselineLayoutName = nil
                    }
                }
                if options.alignment != .identity {
                    Text(String(format: "× %.5f", options.alignment.scale)).monospacedDigit()
                }
            }.font(.caption).buttonStyle(.bordered).controlSize(.small).padding(.horizontal)
        }
    }

    func alignPair() {
        func pair(_ controller: AppCADCanvasController?) -> [SIMD2<Double>] {
            guard let c = controller, let l = c.activeLayout, c.uiState.measurement.mode == .distance else { return [] }
            return c.uiState.measurement.points.map { $0 + SIMD2(l.originX, l.originY) }
        }
        guard let name = syncCoordinator.primary?.activeLayout?.name,
              name == syncCoordinator.secondary?.activeLayout?.name,
              let transform = CADAlignment.matching(pair(syncCoordinator.secondary), to: pair(syncCoordinator.primary))
        else {
            alignmentHint = true
            return
        }
        options.alignment = transform
        diffLayoutName = name
        mode = .overlay
    }
}
