import SwiftUI

struct AppCADMeasurementPanel: View {
    let measurement: CADMeasurementState
    let hasReferenceMeasurementCallback: Bool
    let onSelectMode: (CADMeasurementMode) -> Void
    let onToggleUnit: () -> Void
    let onCalibrate: () -> Void
    let onUndo: () -> Void
    let onClear: () -> Void
    let onCopyOrReference: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("", selection: modeBinding) {
                    ForEach(CADMeasurementMode.allCases, id: \.self) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Button(action: onToggleUnit) {
                    Text(measurement.unit.shortLabel)
                        .font(.caption.weight(.bold).monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Text(measurement.formattedPrimaryResult)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !measurement.segmentWorldLengths.isEmpty {
                    Button(AppLocalization.string("cad_measure_calibrate"), action: onCalibrate)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    Button(action: onUndo) {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button(action: onClear) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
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
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("cad-measurement-panel")
    }

    private var modeBinding: Binding<CADMeasurementMode> {
        Binding(
            get: { measurement.mode },
            set: { onSelectMode($0) }
        )
    }
}

struct AppCADDiagnosticsBanner: View {
    let diagnostics: CADDocumentDiagnostics
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(summaryText)
                .font(.caption2)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        VStack(spacing: 16) {
            if let image = UIImage(contentsOfFile: url.path) {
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
        .navigationTitle(AppLocalization.string("cad_export_snapshot"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(AppLocalization.string("关闭")) { dismiss() }
            }
        }
    }
}
