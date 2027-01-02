import SwiftUI

enum CADTrade: String, CaseIterable {
    case architecture, utilities, ceiling, structure, finish, clean

    var localizationKey: String {
        switch self {
        case .architecture: "cad_trade_architecture"
        case .utilities: "cad_trade_utilities"
        case .ceiling: "cad_trade_ceiling"
        case .structure: "cad_trade_structure"
        case .finish: "cad_trade_finish"
        case .clean: "cad_trade_clean"
        }
    }

    var tokens: [String] {
        switch self {
        case .architecture: ["WALL", "DOOR", "WINDOW", "AXIS", "DIM", "墙", "门", "窗", "轴", "尺寸"]
        case .utilities: ["ELEC", "PIPE", "WIRE", "PLUMB", "电", "给水", "排水", "插座", "管道"]
        case .ceiling: ["CEILING", "LIGHT", "ELEV", "吊顶", "灯", "标高"]
        case .structure: ["BEAM", "COLUMN", "SLAB", "REBAR", "梁", "柱", "板", "钢筋"]
        case .finish: ["FLOOR", "FURN", "WALL", "地面", "家具", "墙", "装饰"]
        case .clean: ["HATCH", "DIM", "AUX", "填充", "辅助", "标注"]
        }
    }

    func matches(_ layers: [CADLayerInfo]) -> Set<UInt16> {
        Set(layers.filter { layer in
            let name = layer.name.uppercased()
            return tokens.contains(where: { name.contains($0) }) != (self == .clean)
        }.map(\.id))
    }
}

struct CADBookmark: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    let title: String
    let layout: String
    let x: Double
    let y: Double
    let scale: Double
    let angle: Double
    let visible: [String]
    let faded: [String]
}

extension AppCADCanvasController {
    func saveBookmark(_ title: String) {
        guard let layout = activeLayout else { return }
        let point = viewportState.center + SIMD2(layout.originX, layout.originY)
        let layers = uiState.layers
        bookmarks.append(CADBookmark(title: title, layout: layout.name, x: point.x, y: point.y,
            scale: viewportState.pointsPerWorldUnit, angle: viewportState.rotationRadians,
            visible: layers.filter { visibleLayerIndices.contains($0.id) }.map(\.name),
            faded: layers.filter { fadedLayerIndices.contains($0.id) }.map(\.name)))
        persistViewState()
        publishUIState()
    }

    func restoreBookmark(_ b: CADBookmark) {
        guard let index = loadedSnapshot?.layouts.firstIndex(where: { $0.name == b.layout }) else { return }
        selectLayout(at: index)
        guard let layout = activeLayout else { return }
        let visible = Set(b.visible), faded = Set(b.faded)
        applyLayerPreset(visible: Set(uiState.layers.filter { visible.contains($0.name) }.map(\.id)),
                         faded: Set(uiState.layers.filter { faded.contains($0.name) }.map(\.id)))
        moveViewport(to: CADViewportState(center: SIMD2(b.x - layout.originX, b.y - layout.originY),
            pointsPerWorldUnit: clampScale(b.scale, for: layout), rotationRadians: b.angle, isFitted: false), animated: true)
    }
}

extension AppCADDocumentView {
    var fieldActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            actionButtons
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var actionButtons: some View {
        @Bindable var overlay = overlaySession
        return HStack(spacing: 14) {
            if onPickIssueLocation != nil {
                Button { controllerRef?.setInteractionMode(.pinIssue) } label: {
                    Label(AppLocalization.string("打点整改"), systemImage: "mappin.and.ellipse")
                }
                .accessibilityIdentifier("cad-task-pin")
            }
            if controllerRef?.activeLayout?.entities.isEmpty == false || !uiState.blockSummaries.isEmpty {
                Button { overlaySession.showsTakeoffSheet = true } label: {
                    Label(AppLocalization.string("cad_quantity"), systemImage: "sum")
                }
                .accessibilityIdentifier("cad-task-takeoff")
            }
            if !uiState.blockSummaries.isEmpty {
                Button { overlaySession.showsBlockCountSheet = true } label: {
                    Label(AppLocalization.string("图块计数"), systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("cad-task-count")
            }
            if !compareVersions.isEmpty {
                Button { overlaySession.selectedCompareVersion = compareVersions.first } label: {
                    Label(AppLocalization.string("cad_compare_versions"), systemImage: "square.on.square.dashed")
                }
                .accessibilityIdentifier("cad-task-compare")
            }
            if !issuePins.isEmpty {
                Button(action: exportIssuePinsPDFToShareSheet) {
                    Label(AppLocalization.string("cad_export_issue_pdf"), systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("cad-task-issue-pdf")
            }
            if projectDrawing != nil || !issuePins.isEmpty {
                Button { overlaySession.showFieldSheet = true } label: {
                    Label(AppLocalization.string("cad_field_list"), systemImage: "list.clipboard")
                }
            }
            Button(action: exportSnapshotToShareSheet) {
                Label(AppLocalization.string("cad_export_snapshot"), systemImage: "camera.viewfinder")
            }
            Menu {
                Button("A4 · " + AppLocalization.string("自适应")) { exportVectorPDF(paper: .a4, scale: .fit) }
                Button("A3 · " + AppLocalization.string("自适应")) { exportVectorPDF(paper: .a3, scale: .fit) }
                Button("A1 · " + AppLocalization.string("自适应")) { exportVectorPDF(paper: .a1, scale: .fit) }
                Divider()
                Button("A3 · 1:100") { exportVectorPDF(paper: .a3, scale: .s100) }
                Button("A1 · 1:50") { exportVectorPDF(paper: .a1, scale: .s50) }
                if !visibleInk.isEmpty && preloadedSnapshot == nil {
                    Divider()
                    Button(AppLocalization.string("导出带批注 DXF")) { exportDXFWithMarkups() }
                }
            } label: {
                Label(AppLocalization.string("矢量 PDF 出图"), systemImage: "doc.viewfinder")
            }
            .accessibilityIdentifier("cad-task-vector-pdf")
            if preloadedSnapshot == nil { bookmarkActions }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(CADFieldButtonStyle())
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .frame(minHeight: 50)
        .alert(AppLocalization.string("cad_add_bookmark"), isPresented: $overlay.namingBookmark) {
            TextField(AppLocalization.string("名称"), text: $overlay.bookmarkName)
            Button(AppLocalization.string("保存")) {
                controllerRef?.saveBookmark(overlaySession.bookmarkName)
                overlaySession.bookmarkName = ""
            }.disabled(overlaySession.bookmarkName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(AppLocalization.string("取消"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private var bookmarkActions: some View {
        Menu {
            Button(AppLocalization.string("cad_compatibility")) { overlaySession.showCompatibility = true }
            Button(AppLocalization.string("cad_add_bookmark")) { overlaySession.namingBookmark = true }
            ForEach(controllerRef?.bookmarks ?? []) { b in
                Menu(b.title) {
                    Button(AppLocalization.string("cad_restore")) { controllerRef?.restoreBookmark(b) }
                    Button(AppLocalization.string("删除"), role: .destructive) {
                        controllerRef?.bookmarks.removeAll { $0.id == b.id }
                        controllerRef?.persistViewState()
                        controllerRef?.publishUIState()
                    }
                }
            }
        } label: { Label(AppLocalization.string("cad_bookmarks"), systemImage: "bookmark") }
        if !uiState.diagnostics.compatibility.isEmpty && uiState.diagnostics.compatibility != "P\t0" {
            Button { overlaySession.showCompatibility = true } label: {
                Label(AppLocalization.string("cad_compatibility"), systemImage: "character.book.closed")
            }
        }
    }
}

private struct CADFieldButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.appPrimaryAction)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
