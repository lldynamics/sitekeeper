import SwiftUI

struct AppCADEntityInspectorCard: View {
    let hit: CADSegmentHit
    let layer: CADLayerInfo?
    let unit: CADMeasurementUnit
    let insunits: Int16
    let calibrationFactor: Double
    let isDarkBackground: Bool
    let isIsolated: Bool
    let onHideLayer: () -> Void
    let onIsolateLayer: () -> Void
    let onRestoreAllLayers: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(layer?.displayColor(isDarkBackground: isDarkBackground) ?? .accentColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(layer?.name ?? "0")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                let len = unit.convert(
                    worldLength: hit.lengthWorld,
                    insunits: insunits,
                    calibrationFactor: calibrationFactor
                )
                Text(String(format: AppLocalization.string("cad_inspector_length"), CADMeasurementState.formatLength(len, unit: unit)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if isIsolated {
                Button(AppLocalization.string("cad_inspector_show_all"), action: onRestoreAllLayers)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button(AppLocalization.string("cad_inspector_isolate"), action: onIsolateLayer)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Button(AppLocalization.string("cad_inspector_hide"), action: onHideLayer)
                .buttonStyle(.bordered)
                .controlSize(.small)

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("cad-entity-inspector")
    }
}
