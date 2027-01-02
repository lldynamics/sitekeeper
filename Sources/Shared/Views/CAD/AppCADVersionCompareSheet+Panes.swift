import simd
import SwiftUI

extension CADVersionCompareSheet {
    private func identity(for option: CADCompareVersionOption) -> CADPreviewIdentity? {
        drawingIdentity.map { CADPreviewIdentity(projectID: $0.projectID, drawingID: option.id) }
    }

    func drawing(_ url: URL, baseline: CADCompareVersionOption? = nil) -> ProjectDrawing? {
        guard let store else { return nil }
        let identity = baseline.flatMap { self.identity(for: $0) } ?? drawingIdentity
        return AppCADProjectContext.drawing(for: url, identity: identity, in: store)
    }

    var baselineAliases: [String: URL] {
        guard let store, let item = drawing(selectedOption.url, baseline: selectedOption) else { return [:] }
        return AppCADProjectContext.xrefAliases(for: item, in: store)
    }

    var currentLabel: String {
        guard let d = drawing(currentURL) else { return currentURL.lastPathComponent }
        return d.name + " · " + d.version
    }

    var versionPickerMenu: some View {
        let sameFamily = compareOptions.filter(\.isSameDrawingFamily)
        let others = compareOptions.filter { !$0.isSameDrawingFamily }
        return Menu {
            if !sameFamily.isEmpty {
                Section(AppLocalization.string("cad_compare_same_drawing_group")) {
                    ForEach(sameFamily) { option in optionMenuButton(option) }
                }
            }
            if !others.isEmpty {
                Section(AppLocalization.string("cad_compare_other_drawings_group")) {
                    ForEach(others) { option in optionMenuButton(option) }
                }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("切换对比版本"))
    }

    private func optionMenuButton(_ option: CADCompareVersionOption) -> some View {
        Button {
            options = .init()
            selectedOption = option
            if diffOptionID != option.id {
                diffResult = nil
                diffOptionID = nil
                diffFailed = false
                activeClusterIndex = 0
            }
        } label: {
            if option.id == selectedOption.id {
                Label(option.label, systemImage: "checkmark")
            } else {
                Text(option.label)
            }
        }
    }

    private var currentCanvasView: some View {
        AppCADDocumentView(
            url: currentURL,
            drawingIdentity: drawingIdentity,
            xrefAliases: xrefAliases,
            onControllerReadyCallback: { syncCoordinator.attachPrimary($0) },
            onReadyCallback: { syncCoordinator.alignIfReady() }
        )
    }

    private var baselineCanvasView: some View {
        AppCADDocumentView(
            url: selectedOption.url,
            drawingIdentity: identity(for: selectedOption),
            xrefAliases: baselineAliases,
            onControllerReadyCallback: { syncCoordinator.attachSecondary($0) },
            onReadyCallback: { syncCoordinator.alignIfReady() }
        )
        .id(selectedOption.id)
    }

    var splitContent: some View {
        GeometryReader { geo in
            let horizontal = geo.size.width >= 680 && geo.size.width > geo.size.height
            let primaryPane = VStack(alignment: .leading, spacing: 2) {
                Text(currentLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                currentCanvasView
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            let secondaryPane = VStack(alignment: .leading, spacing: 2) {
                Text(selectedOption.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                baselineCanvasView
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if horizontal {
                HStack(spacing: 0) {
                    primaryPane
                    Divider()
                    secondaryPane
                }
            } else {
                VStack(spacing: 0) {
                    primaryPane
                    Divider()
                    secondaryPane
                }
            }
        }
    }

    var curtainContent: some View {
        GeometryReader { geo in
            let dividerX = geo.size.width * curtainFraction
            ZStack(alignment: .leading) {
                currentCanvasView
                    .frame(width: geo.size.width, height: geo.size.height)
                baselineCanvasView
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(baselineOpacity)
                    .mask(alignment: .leading) {
                        Rectangle()
                            .frame(width: max(0, dividerX), height: geo.size.height)
                    }
                    .allowsHitTesting(false)

                VStack {
                    HStack {
                        Text(selectedOption.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.appPrimaryAction)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                        Spacer()
                        Text(currentLabel)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(10)
                    Spacer()
                }
                .allowsHitTesting(false)

                ZStack {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: 2)
                        .shadow(color: .black.opacity(0.35), radius: 2)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 30, height: 30)
                        .overlay {
                            Image(systemName: "arrow.left.and.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                        .shadow(color: .black.opacity(0.3), radius: 3)
                }
                .frame(width: 44, height: geo.size.height)
                .contentShape(Rectangle())
                .position(x: dividerX, y: geo.size.height * 0.5)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard geo.size.width > 1 else { return }
                            curtainFraction = min(max(value.location.x / geo.size.width, 0.0), 1.0)
                        }
                )
                .accessibilityLabel(AppLocalization.string("对比卷帘"))
                .accessibilityValue("\(Int((curtainFraction * 100).rounded()))%")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: curtainFraction = min(curtainFraction + 0.1, 1.0)
                    case .decrement: curtainFraction = max(curtainFraction - 0.1, 0.0)
                    @unknown default: break
                    }
                }
            }
        }
    }
}

extension CADVersionCompareSheet {
    func diffSummaryBar(_ result: CADGeometryDiffResult) -> some View {
        HStack(spacing: 8) {
            changeSummary(result)
            Spacer(minLength: 4)
            if !result.changeClusters.isEmpty {
                Button {
                    let prev = (activeClusterIndex - 1 + result.changeClusters.count) % result.changeClusters.count
                    focusCluster(at: prev)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel(AppLocalization.string("上一处变更"))
                Text("\(min(activeClusterIndex + 1, result.changeClusters.count))/\(result.changeClusters.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    let next = (activeClusterIndex + 1) % result.changeClusters.count
                    focusCluster(at: next)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel(AppLocalization.string("下一处变更"))
            }
            if !result.changeClusters.isEmpty || !result.textDiffs.isEmpty {
                Button(AppLocalization.string("cad_compare_changes_list")) {
                    showsChangesList = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    private func changeSummary(_ result: CADGeometryDiffResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(
                format: AppLocalization.string("cad_compare_diff_summary"),
                Int64(result.addedCount),
                Int64(result.removedCount),
                Int64(result.unchangedCount)
            ))
            .font(.caption.monospacedDigit().weight(.semibold))
            if !result.textDiffs.isEmpty || result.wasTruncated {
                HStack(spacing: 6) {
                    if !result.textDiffs.isEmpty {
                        Text(String(format: AppLocalization.string("cad_compare_text_diff_count"), Int64(result.textDiffs.count)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.appPrimaryAction)
                    }
                    if result.wasTruncated {
                        Text(AppLocalization.string("cad_compare_diff_truncated"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct CADCompareChangesListSheet: View {
    @Environment(\.dismiss) private var dismiss
    let diffResult: CADGeometryDiffResult
    let onSelectCluster: (Int) -> Void
    let onSelectTextDiff: (CADTextDiffItem) -> Void
    @State private var query = ""

    private var filteredTextDiffs: [CADTextDiffItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return diffResult.textDiffs }
        return diffResult.textDiffs.filter { $0.displaySummary.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !filteredTextDiffs.isEmpty {
                    Section(String(format: AppLocalization.string("cad_compare_text_diff_section"), Int64(filteredTextDiffs.count))) {
                        ForEach(filteredTextDiffs) { item in
                            Button {
                                onSelectTextDiff(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.displaySummary)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(item.kind.localizedTitle)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(item.kind == .removed ? Color.appRisk : Color.appSuccess)
                                }
                            }
                        }
                    }
                }
                if !diffResult.changeClusters.isEmpty {
                    Section(String(format: AppLocalization.string("cad_compare_hotspot_section"), Int64(diffResult.changeClusters.count))) {
                        ForEach(diffResult.changeClusters) { cluster in
                            Button {
                                onSelectCluster(cluster.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(String(format: AppLocalization.string("cad_compare_hotspot_title"), Int64(cluster.id + 1)))
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(String(
                                            format: AppLocalization.string("cad_compare_hotspot_detail"),
                                            Int64(cluster.addedSegments),
                                            Int64(cluster.removedSegments),
                                            Int64(cluster.textChangeCount)
                                        ))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "scope")
                                        .foregroundStyle(Color.appPrimaryAction)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(AppLocalization.string("cad_compare_changes_list"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: AppLocalization.string("搜索变更文字"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
    }
}

struct CADComparisonRequest: Equatable {
    let overlay: Bool
    let current: URL
    let baseline: URL
    let id: UUID
    let currentLayout: String?
    let baselineLayout: String?
    let options: CADDiffOptions
}

extension CADVersionCompareSheet {
    func cancelDiffSnapshot() {
        diffSnapshotTask?.cancel()
        diffSnapshotTask = nil
        if let diffSnapshotURL { CADHandoff.remove(diffSnapshotURL) }
        diffSnapshotURL = nil
    }

    func exportDiffSnapshot() async {
        guard let image = await diffControllerRef?.captureSnapshotImage(), !Task.isCancelled else { return }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cad-diff-\(UUID().uuidString.prefix(6)).png")
        let written = await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled, let png = image.pngData(), !Task.isCancelled else { return false }
            do {
                try png.write(to: tempURL, options: .atomic)
                _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
                return true
            } catch {
                StorageIssueLog.recordEvent(
                    "cad.diff_snapshot.export_failed",
                    category: .fileStorage,
                    details: ["file": tempURL.lastPathComponent],
                    error: error
                )
                return false
            }
        }.cancellationLinkedValue
        guard written, !Task.isCancelled else {
            CADHandoff.remove(tempURL)
            return
        }
        diffSnapshotURL = tempURL
    }
}
