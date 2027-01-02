import simd
import SwiftUI

/// Keep the drawing usable when larger text makes a row wider than the sheet.
struct CADAdaptiveToolRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8, content: content)
            ScrollView(.horizontal) {
                HStack(spacing: 8, content: content)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AppCADMeasurementPanel: View {
    let measurement: CADMeasurementState
    let hasReferenceMeasurementCallback: Bool
    var onOpenCalculator: ((CalculatorDestination) -> Void)?
    let onSelectMode: (CADMeasurementMode) -> Void
    var onToggleOrtho: (() -> Void)?
    var onToggleSnapFlag: ((CADSnapMask) -> Void)?
    let onToggleUnit: () -> Void
    let onCalibrate: () -> Void
    let onUndo: () -> Void
    let onClear: () -> Void
    let onCopyOrReference: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Color.appPrimaryAction)
                .frame(height: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Picker(AppLocalization.string("cad.measure.modePicker"), selection: modeBinding) {
                        ForEach(CADMeasurementMode.allCases, id: \.self) { mode in
                            Text(mode.localizedTitle).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .accessibilityLabel(AppLocalization.string("cad.measure.modePicker"))

                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppLocalization.string("关闭"))
                }

                CADAdaptiveToolRow {
                    Text(measurement.formattedPrimaryResult)
                        .font((measurement.segmentWorldLengths.isEmpty ? Font.subheadline : Font.title3).weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(measurement.segmentWorldLengths.isEmpty ? .primary : Color.appPrimaryAction)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    precisionControls
                    measurementActionControls
                }
            }
            .padding(.horizontal, AppSpacing.normal)
            .padding(.vertical, 8)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium + 2, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium + 2, style: .continuous)
                .stroke(Color.appEngineeringStroke.opacity(0.85), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .accessibilityIdentifier("cad-measurement-panel")
    }

    @ViewBuilder
    private var precisionControls: some View {
        if let onToggleOrtho {
            Button(action: onToggleOrtho) {
                Image(systemName: "angle")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(measurement.isOrthoEnabled ? Color.appOnPrimaryAction : .primary)
                    .frame(minWidth: 36, minHeight: 32)
                    .background(
                        measurement.isOrthoEnabled ? Color.appPrimaryAction : Color(.tertiarySystemFill),
                        in: RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLocalization.string("cad_measure_ortho"))
        }

        if let onToggleSnapFlag {
            Menu {
                ForEach([
                    (CADSnapMask.endpoint, CADSnapKind.endpoint),
                    (.intersection, .intersection),
                    (.midpoint, .midpoint),
                    (.center, .center),
                    (.perpendicular, .perpendicular),
                    (.polar, .polar),
                    (.nearest, .nearest)
                ], id: \.0.rawValue) { flag, kind in
                    Button {
                        onToggleSnapFlag(flag)
                    } label: {
                        if measurement.snapMask.contains(flag) {
                            Label(kind.localizedTitle, systemImage: "checkmark")
                        } else {
                            Text(kind.localizedTitle)
                        }
                    }
                }
            } label: {
                Image(systemName: "scope")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(measurement.snapMask == .all ? .primary : Color.appPrimaryAction)
                    .frame(minWidth: 36, minHeight: 32)
                    .background(
                        Color(.tertiarySystemFill),
                        in: RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(AppLocalization.string("捕捉设置"))
        }

        Button(action: onToggleUnit) {
            Text(measurement.unit.shortLabel)
                .font(.caption.weight(.bold).monospaced())
                .padding(.horizontal, 8)
                .frame(minWidth: 36, minHeight: 32)
                .background(
                    Color(.tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalization.string("切换单位"))
    }

    @ViewBuilder
    private var measurementActionControls: some View {
        let hasUsableResult = measurement.mode == .angle
            ? measurement.angleDegrees != nil
            : measurement.scaleVerified && (measurement.mode == .area ? measurement.polygonWorldArea > 0 : measurement.totalWorldLength > 0)
        if !measurement.segmentWorldLengths.isEmpty {
            if measurement.mode != .angle {
                Button(AppLocalization.string("cad_measure_calibrate"), action: onCalibrate)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(AppLocalization.string("撤销"))
            Button(action: onClear) {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(AppLocalization.string("清空"))
            if hasUsableResult {
                Button {
                    onCopyOrReference(measurement.formattedPrimaryResult)
                } label: {
                    Text(
                        hasReferenceMeasurementCallback
                            ? AppLocalization.string("cad_measure_use_result")
                            : AppLocalization.string("复制")
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.appPrimaryAction)
                .controlSize(.small)
            }
            if let onOpenCalculator, !recommendedCalculators.isEmpty,
               measurement.mode == .area ? measurement.polygonWorldArea > 0 : measurement.totalWorldLength > 0 {
                Menu {
                    ForEach(recommendedCalculators, id: \.self) { destination in
                        Button {
                            onOpenCalculator(destination)
                        } label: {
                            Label(AppLocalization.string(destination.title), systemImage: destination.icon)
                        }
                    }
                } label: {
                    if measurement.scaleVerified { Image(systemName: "plus.forwardslash.minus") } else { Label(AppLocalization.string("校准后带入计算器"), systemImage: "ruler") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(AppLocalization.string(measurement.scaleVerified ? "cad_measure_send_to_calc" : "校准后带入计算器"))
                .accessibilityIdentifier("cad-measure-send")
            }
        } else if measurement.points.isEmpty {
            Text(AppLocalization.string("cad_measure_loupe_hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modeBinding: Binding<CADMeasurementMode> {
        Binding(
            get: { measurement.mode },
            set: { onSelectMode($0) }
        )
    }

    private var recommendedCalculators: [CalculatorDestination] {
        switch measurement.mode {
        case .area:
            return [.tile, .wallArea, .materialUsage, .concrete]
        case .distance, .polyline:
            return [.voltageDrop, .rebar, .linearCutting, .wallArea, .unitConverter]
        case .angle:
            return []
        }
    }
}

struct AppCADDiagnosticsBanner: View {
    let diagnostics: CADDocumentDiagnostics
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.appWarning)
                .frame(width: 3.5)
                .accessibilityHidden(true)

            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.appWarning)
                Text(summaryText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                CADOverlayDismissButton(identifier: "cad-diagnostics-close", context: summaryText, action: onDismiss)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                .stroke(Color.appWarning.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cad-diagnostics-banner")
    }

    private var summaryText: String {
        if diagnostics.missingXrefCount > 0 && diagnostics.unsupportedEntityCount > 0 {
            return String(
                format: AppLocalization.string("cad_diag_xref_and_custom"),
                Int64(diagnostics.missingXrefCount),
                Int64(diagnostics.unsupportedEntityCount)
            )
        }
        if diagnostics.missingXrefCount > 0 {
            return String(
                format: AppLocalization.string("cad_diag_missing_xref"),
                Int64(diagnostics.missingXrefCount)
            )
        }
        return String(
            format: AppLocalization.string("cad_diag_custom_entities"),
            Int64(diagnostics.unsupportedEntityCount)
        )
    }
}

struct AppCADSnapshotShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

struct AppCADShareSnapshotSheetView: View {
    var dxfSummary: String? = nil

    init(url: URL, dxfSummary: String? = nil) {
        self.url = url
        self.dxfSummary = dxfSummary
    }
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        let ext = url.pathExtension.lowercased()
        Group {
            if ext == "pdf" {
                AppPDFDocumentView(url: url)
            } else {
                VStack(spacing: 16) {
                    if ext == "dxf" {
                        Label(url.lastPathComponent, systemImage: "doc")
                        if let dxfSummary { Text(dxfSummary).foregroundStyle(.secondary) }
                    } else if ["json", "zip"].contains(ext) {
                        Label(url.lastPathComponent, systemImage: "doc")
                    } else if let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ShareLink(item: url) {
                        Label(AppLocalization.string("分享/打开"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.appProminent())
                }
                .padding()
            }
        }
        .navigationTitle(
            ext == "pdf"
                ? AppLocalization.string("cad_export_issue_pdf")
                : AppLocalization.string(["zip", "json", "dxf"].contains(ext) ? "分享/打开" : "cad_export_snapshot")
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(AppLocalization.string("关闭")) { dismiss() }
                    .accessibilityIdentifier("app-pdf-preview-close")
            }
            if ext == "pdf" {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: url) {
                        Label(AppLocalization.string("分享/打开"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("app-pdf-preview-share")
                }
            }
        }
    }
}

@MainActor
final class CADCompareSyncCoordinator {
    weak var primary: AppCADCanvasController?
    weak var secondary: AppCADCanvasController?
    var isSyncEnabled = true
    private var secondaryOffsetWCS: SIMD2<Double> = .zero
    private var hasPerformedInitialAlign = false

    func attachPrimary(_ controller: AppCADCanvasController) {
        primary = controller
        controller.compareSyncHandler = { [weak self] viewport, source, isInteractive in
            self?.sync(from: source, viewport: viewport, isInteractive: isInteractive)
        }
        alignIfReady()
    }

    func attachSecondary(_ controller: AppCADCanvasController) {
        if secondary !== controller {
            hasPerformedInitialAlign = false
            secondaryOffsetWCS = .zero
        }
        secondary = controller
        controller.compareSyncHandler = { [weak self] viewport, source, isInteractive in
            self?.sync(from: source, viewport: viewport, isInteractive: isInteractive)
        }
        alignIfReady()
    }

    func alignIfReady() {
        guard isSyncEnabled, !hasPerformedInitialAlign, let primary, let secondary,
              primary.activeLayout != nil, secondary.activeLayout != nil else { return }
        hasPerformedInitialAlign = true
        secondaryOffsetWCS = .zero
        sync(from: primary, viewport: primary.viewportState, isInteractive: false)
    }

    func setSyncEnabled(_ enabled: Bool) {
        if enabled && !isSyncEnabled, let p = primary, let s = secondary,
           let pLayout = p.activeLayout, let sLayout = s.activeLayout {
            secondaryOffsetWCS = (s.viewportState.center + SIMD2(sLayout.originX, sLayout.originY))
                - (p.viewportState.center + SIMD2(pLayout.originX, pLayout.originY))
            hasPerformedInitialAlign = true
        }
        isSyncEnabled = enabled
    }

    func resetAlignmentAndFit() {
        secondaryOffsetWCS = .zero
        hasPerformedInitialAlign = true
        guard let primary else { return }
        primary.fitToView(animated: true)
        if !isSyncEnabled { secondary?.fitToView(animated: true) }
    }

    func sync(from source: AppCADCanvasController, viewport: CADViewportState, isInteractive: Bool) {
        guard isSyncEnabled, let target = (source === primary ? secondary : primary),
              let srcLayout = source.activeLayout, let dstLayout = target.activeLayout else { return }
        let srcWCS = viewport.center + SIMD2<Double>(srcLayout.originX, srcLayout.originY)
        let dstWCS = source === primary ? (srcWCS + secondaryOffsetWCS) : (srcWCS - secondaryOffsetWCS)
        let dstLocal = dstWCS - SIMD2<Double>(dstLayout.originX, dstLayout.originY)
        target.applySyncedViewport(
            CADViewportState(center: dstLocal, pointsPerWorldUnit: viewport.pointsPerWorldUnit,
                             rotationRadians: viewport.rotationRadians, isFitted: viewport.isFitted),
            isInteractive: isInteractive
        )
    }
}
