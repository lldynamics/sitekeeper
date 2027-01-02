import SwiftUI

/// Use the same Metal canvas as a real plan, with no project, document or export actions.
/// Preloaded snapshots bypass the CAD file cache and per-drawing view-state persistence.
struct OnboardingPlanView: View {
    @State private var controller: AppCADCanvasController?
    @State private var state = CADControllerUIState()
    @State private var drawing = OnboardingPlan.makeSnapshot()

    var body: some View {
        VStack(spacing: 0) {
            AppCADCanvasRepresentable(
                url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("onboarding-plan.dxf"),
                drawingIdentity: nil, xrefAliases: [:], isDarkBackground: true, lineWeightEnabled: true,
                initialFocusPin: nil, preloadedSnapshot: drawing,
                onControllerReady: { controller = $0 },
                onStateChange: { state = $0 },
                onViewportChange: { _, _ in }
            )
            .overlay {
                switch state.phase {
                case .loading:
                    ProgressView().tint(.white)
                case .ready:
                    EmptyView()
                default:
                    ContentUnavailableView(AppLocalization.string("无法显示示例图纸"), systemImage: "doc")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(AppLocalization.string("双指缩放，拖动查看房间和灯位。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack {
                    Text(AppLocalization.string("照明图层")).accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Toggle(AppLocalization.string("照明图层"), isOn: Binding(
                        get: { state.visibleLayerIndices.contains(1) },
                        set: { controller?.setLayerVisible(1, isVisible: $0) }
                    ))
                    .labelsHidden()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("sample-lights")
                    Button {
                        controller?.fitToView()
                    } label: {
                        Label(AppLocalization.string("全图"), systemImage: "arrow.up.left.and.arrow.down.right")
                            .frame(minHeight: 44)
                    }
                    .padding(.leading)
                    .accessibilityIdentifier("sample-fit")
                }
                .disabled(state.phase != .ready || controller == nil)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}

enum OnboardingPlan {
    static func makeSnapshot() -> CADDocumentSnapshot {
        let layers = [
            CADLayerInfo(id: 0, name: "A-WALL", colorDarkRGBA: 0xFFF3E9DA,
                         colorLightRGBA: 0xFF2E2216, defaultVisible: true),
            CADLayerInfo(id: 1, name: "E-LIGHT", colorDarkRGBA: 0xFF63CDFF,
                         colorLightRGBA: 0xFF13559E, defaultVisible: true)
        ]
        var lines = Data()
        // One CADLineInstanceGPU per segment. Coordinates are in the local plane.
        func line(_ x: Float, _ y: Float, _ u: Float, _ v: Float, _ layer: Int = 0) {
            let style = layers[layer]
            let words = [x.bitPattern, y.bitPattern, u.bitPattern, v.bitPattern,
                         style.colorDarkRGBA, style.colorLightRGBA, hypot(u - x, v - y).bitPattern,
                         UInt32(style.id), 0, 0] // Solid lines have zero dash offset and period.
            words.withUnsafeBytes { lines.append(contentsOf: $0) }
        }

        drawOfficeShell { line($0, $1, $2, $3) }
        for x: Float in [1.5, 3.75, 6, 9.8] {
            line(x, 2.5, x, 6, 1)
            for y: Float in [2.5, 6] {
                for i in 0..<24 {
                    let angle = Float(i) * .pi / 12
                    let next = Float(i + 1) * .pi / 12
                    line(x + 0.25 * cos(angle), y + 0.25 * sin(angle),
                         x + 0.25 * cos(next), y + 0.25 * sin(next), 1)
                }
                line(x - 0.18, y - 0.18, x + 0.18, y + 0.18, 1)
                line(x - 0.18, y + 0.18, x + 0.18, y - 0.18, 1)
            }
        }
        line(1.5, 6, 6, 6, 1)
        let labels = [AppLocalization.string("办公区"), AppLocalization.string("会议室")]
        let texts = labels.enumerated().map { id, name in
            CADTextItem(id: id, posX: id == 0 ? 2.55 : 8.65, posY: 4.1, height: 0.38,
                        rotationRad: 0, widthFactor: 1, text: name, colorDarkRGBA: 0xFFF3E9DA,
                        colorLightRGBA: 0xFF2E2216, layerIndex: 0, hAlign: 0, vAlign: 0)
        }
        let count = UInt32(lines.count / CADLineLayout.stride)
        let chunk = CADTileChunkMeta(minX: 0, minY: 0, maxX: 12, maxY: 8, lineOffset: 0,
                                    lineCountLOD0: count, lineCountLOD1: count, lineCountLOD2: count,
                                    triOffset: 0, triCount: 0)
        let layout = CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 12, maxY: 8, chunks: [chunk],
            lineData: lines, lineCount: Int(count), triData: Data(), triCount: 0, texts: texts
        )
        return CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [layout])
    }

    private static func drawOfficeShell(_ line: (Float, Float, Float, Float) -> Void) {
        // Office shell, conference partition, two door swings and the south windows.
        for inset: Float in [0, 0.16] {
            line(inset, inset, inset, 8 - inset)
            line(inset, 8 - inset, 12 - inset, 8 - inset)
            line(12 - inset, 8 - inset, 12 - inset, inset)
            line(inset, inset, 4, inset)
            line(5.2, inset, 12 - inset, inset)
        }
        for x: Float in [7.5, 7.64] {
            line(x, 0.16, x, 1.2)
            line(x, 2.4, x, 7.84)
        }
        for x: Float in [0.9, 5.6, 8.5] {
            line(x, 0, x, 0.16)
            line(x, 0.08, x + 1.55, 0.08)
            line(x + 1.55, 0, x + 1.55, 0.16)
        }
        for (x, y): (Float, Float) in [(4, 0.16), (7.64, 1.2)] {
            line(x, y, x, y + 1.2)
            for i in 0..<16 {
                let angle = Float(i) * .pi / 32
                let next = Float(i + 1) * .pi / 32
                line(x + 1.2 * cos(angle), y + 1.2 * sin(angle),
                     x + 1.2 * cos(next), y + 1.2 * sin(next))
            }
        }
    }
}
