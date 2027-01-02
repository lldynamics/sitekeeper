import SwiftUI

struct AppCADEntityInspectorCard: View {
    let hit: CADSegmentHit
    let layer: CADLayerInfo?
    let unit: CADMeasurementUnit
    let insunits: Int16
    let calibrationFactor: Double
    let scaleVerified: Bool
    let isDarkBackground: Bool
    let isIsolated: Bool
    let hasFadedLayers: Bool
    var onOpenCalculator: ((CalculatorDestination) -> Void)?
    var onHighlightSameBlock: ((String) -> Void)?
    let onHideLayer: () -> Void
    let onIsolateLayer: () -> Void
    let onFadeOtherLayers: () -> Void
    let onRestoreAllLayers: () -> Void
    let onDismiss: () -> Void

    private var entity: CADEntityMeta? { hit.entity }

    private var quantities: CADEntityQuantities {
        CADEntityQuantities(hit: hit, unit: unit, insunits: insunits, calibrationFactor: calibrationFactor)
    }

    private var titleLine: String {
        let layerName = layer?.name ?? "0"
        if let entity {
            if !entity.blockName.isEmpty {
                return "\(entity.kind.localizedTitle) · \(entity.blockName)"
            }
            return "\(entity.kind.localizedTitle) · \(layerName)"
        }
        return layerName
    }

    private var recommendedCalculators: [CalculatorDestination] {
        if (entity?.areaWorld ?? 0) > 1e-9 {
            return [.tile, .wallArea, .materialUsage, .concrete]
        }
        return [.voltageDrop, .rebar, .linearCutting, .wallArea, .unitConverter]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(layer?.displayColor(isDarkBackground: isDarkBackground) ?? .accentColor)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleLine)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(scaleVerified ? quantities.metricsSummary : AppLocalization.string("请先校准比例再使用图元尺寸。"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                CADOverlayDismissButton(identifier: "cad-entity-inspector-close", context: titleLine, action: onDismiss)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let blockName = entity?.blockName, !blockName.isEmpty, let onHighlightSameBlock {
                        Button(AppLocalization.string("cad_inspector_count_block")) {
                            onHighlightSameBlock(blockName)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    if let onOpenCalculator {
                        Menu {
                            ForEach(recommendedCalculators, id: \.self) { destination in
                                Button {
                                    onOpenCalculator(destination)
                                } label: {
                                    Label(AppLocalization.string(destination.title), systemImage: destination.icon)
                                }
                            }
                        } label: {
                            Label(AppLocalization.string(scaleVerified ? "cad_inspector_send_calc" : "校准后带入计算器"), systemImage: "plus.forwardslash.minus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    if isIsolated || hasFadedLayers {
                        Button(AppLocalization.string("cad_inspector_show_all"), action: onRestoreAllLayers)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else {
                        Button(AppLocalization.string("cad_inspector_fade_others"), action: onFadeOtherLayers)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Button(AppLocalization.string("cad_inspector_isolate"), action: onIsolateLayer)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                    Button(AppLocalization.string("cad_inspector_hide"), action: onHideLayer)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cad-entity-inspector")
    }
}

struct CADEntityQuantities {
    let hit: CADSegmentHit
    let unit: CADMeasurementUnit
    let insunits: Int16
    let calibrationFactor: Double
    private var entity: CADEntityMeta? { hit.entity }

    private var primaryLengthWorld: Double {
        if let entity, entity.totalLengthWorld > 1e-6 {
            return entity.totalLengthWorld
        }
        return hit.lengthWorld
    }

    private var primaryDisplayLength: Double {
        unit.convert(worldLength: primaryLengthWorld, insunits: insunits, calibrationFactor: calibrationFactor)
    }

    private var primaryLengthMeters: Double {
        CADMeasurementUnit.meters.convert(worldLength: primaryLengthWorld, insunits: insunits, calibrationFactor: calibrationFactor)
    }

    private var areaSquareMeters: Double {
        entity?.areaSquareMeters(insunits: insunits, calibrationFactor: calibrationFactor) ?? 0
    }

    private var radiusDisplay: Double {
        guard let r = entity?.radiusWorld, r > 1e-6 else { return 0 }
        return unit.convert(worldLength: r, insunits: insunits, calibrationFactor: calibrationFactor)
    }

    var metricsSummary: String {
        var parts: [String] = []
        if let entity, entity.totalLengthWorld > 1e-6, abs(entity.totalLengthWorld - hit.lengthWorld) > 1e-3 {
            let totalFmt = CADMeasurementState.formatLength(primaryDisplayLength, unit: unit)
            parts.append(String(format: AppLocalization.string("cad_inspector_total_length"), totalFmt))
        } else {
            let lenFmt = CADMeasurementState.formatLength(primaryDisplayLength, unit: unit)
            parts.append(String(format: AppLocalization.string("cad_inspector_length"), lenFmt))
        }
        if radiusDisplay > 0 {
            let rFmt = CADMeasurementState.formatLength(radiusDisplay, unit: unit)
            let dFmt = CADMeasurementState.formatLength(radiusDisplay * 2.0, unit: unit)
            parts.append(String(format: AppLocalization.string("cad_inspector_radius_diameter"), rFmt, dFmt))
        }
        if areaSquareMeters > 1e-4 {
            parts.append(String(format: AppLocalization.string("cad_inspector_area"), areaSquareMeters))
        }
        return parts.joined(separator: " · ")
    }

    func makePrefill() -> CADCalculatorPrefill {
        let bbox = entity?.boundsRect
        let metersPerWorld = CADMeasurementUnit.meters.convert(
            worldLength: 1.0,
            insunits: insunits,
            calibrationFactor: calibrationFactor
        )
        let boxW = bbox.map { Double($0.width) * metersPerWorld }
        let boxH = bbox.map { Double($0.height) * metersPerWorld }
        let rectPair: (Double?, Double?) = {
            guard areaSquareMeters > 1e-4, let bw = boxW, let bh = boxH, bw > 0, bh > 0 else {
                return (primaryLengthMeters, nil)
            }
            if abs(bw * bh - areaSquareMeters) <= areaSquareMeters * 0.08 {
                return (max(bw, bh), min(bw, bh))
            }
            return (nil, nil)
        }()
        return CADCalculatorPrefill(
            lengthMeters: rectPair.0,
            widthMeters: rectPair.1,
            areaSquareMeters: areaSquareMeters > 1e-4 ? areaSquareMeters : nil,
            perimeterMeters: primaryLengthMeters,
            displayValue: areaSquareMeters > 1e-4 ? areaSquareMeters : primaryDisplayLength,
            unit: unit,
            sourceSummary: metricsSummary
        )
    }
}
