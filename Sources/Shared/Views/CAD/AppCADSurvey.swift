import CryptoKit
import SwiftUI
import simd

struct CADSurvey: Identifiable, Codable, Sendable {
    var id = UUID()
    var title: String
    let layout: String
    let mode: String
    let points: [CADMarkupPoint]
    let units: Int16
    let factor: Double
    let length: Double
    let area: Double
    let height: Double
    let openings: Double
    let floorHoles: Double
    let doorWidth: Double
    let loss: Double
    let subtract: Bool
    var floorMaterialKey: String {
        // Two adjacent rooms can share both a name and the first vertex.
        let vertices = points.map { "\($0.x.bitPattern),\($0.y.bitPattern)" }.joined(separator: "|")
        let key = "\(layout.utf8.count):\(layout):\(title.utf8.count):\(title):\(vertices)"
        return "floor:" + Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    var floor: Double { max(0, area - floorHoles) }
    var walls: Double { max(0, length * height - openings) }
    var baseboard: Double { max(0, length - doorWidth) }
    var purchase: Double { floor * (1 + loss / 100) }
    var sign: Double { subtract ? -1 : 1 }
    var summary: String {
        if mode != "area" { return String(format: "%.3f m", length) }
        return String(format: AppLocalization.string("cad_room_formula"), area, floorHoles, floor, length, height,
                      openings, walls, baseboard, loss, purchase)
    }

    static func make(_ m: CADMeasurementState, name: String, layout: String, origin: SIMD2<Double>,
                     height: Double, openings: Double, holes: Double, doors: Double, loss: Double, subtract: Bool) -> Self? {
        let area = m.polygonDisplayAreaSquareMeters
        let length = m.totalMeters
        guard m.scaleVerified, m.mode != .angle, length > 0, !name.isEmpty,
              [area, length, height, openings, holes, doors, loss].allSatisfy({ $0.isFinite && $0 >= 0 }),
              loss <= 100, m.mode != .area || (area > holes && doors <= length && height > 0 && openings <= height * length)
        else { return nil }
        return Self(title: name, layout: layout, mode: m.mode.rawValue, points: m.points.map { CADMarkupPoint($0 + origin) },
                    units: m.insunits, factor: m.calibrationFactor, length: length, area: area, height: height,
                    openings: openings, floorHoles: holes, doorWidth: doors, loss: loss, subtract: subtract)
    }
}

extension AppCADCanvasController {
    func showSurvey(_ entry: CADSurvey) {
        guard let idx = loadedSnapshot?.layouts.firstIndex(where: { $0.name == entry.layout }),
              let mode = CADMeasurementMode(rawValue: entry.mode) else { return }
        selectLayout(at: idx)
        guard let layout = activeLayout else { return }
        setMeasurementMode(mode)
        uiState.measurement.points = entry.points.map { $0.simd - SIMD2(layout.originX, layout.originY) }
        if let p = uiState.measurement.points.first { recenterViewport(to: p) }
        publishUIState()
    }
}

extension AppCADDocumentView {
    var surveyControls: some View {
        CADSurveyControlsBar(
            pickRoom: uiState.measurement.pickRoom,
            noRoom: uiState.measurement.noRoom,
            canPinResult: canMeasure
                && uiState.measurement.points.count >= ([.distance, .polyline].contains(uiState.measurement.mode) ? 2 : 3)
                && uiState.measurement.points.last != nil,
            hasPoints: !uiState.measurement.points.isEmpty,
            onPickRoom: {
                controllerRef?.setMeasurementMode(.area)
                controllerRef?.uiState.measurement.pickRoom = true
                controllerRef?.publishUIState()
            },
            onOpenSurvey: { overlaySession.surveyOpen = true },
            onPinResult: {
                guard let last = uiState.measurement.points.last else { return }
                markupSession.markups.append(styled(CADMarkupItem(
                    layoutName: activeLayoutName, tool: .text, color: markupSession.markupColor,
                    points: [CADMarkupPoint(last)], text: uiState.measurement.formattedPrimaryResult
                )))
                markupSession.showMarkups = true
                persistMarkups()
            },
            onCycleSnap: { controllerRef?.cycleSnap() }
        )
    }
}

private struct CADSurveyControlsBar: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isExpanded: Bool?
    let pickRoom: Bool
    let noRoom: Bool
    let canPinResult: Bool
    let hasPoints: Bool
    let onPickRoom: () -> Void
    let onOpenSurvey: () -> Void
    let onPinResult: () -> Void
    let onCycleSnap: () -> Void

    private var showsExtraTools: Bool {
        if pickRoom || noRoom { return true }
        return isExpanded ?? (horizontalSizeClass == .regular)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if pickRoom || noRoom {
                Text(AppLocalization.string(pickRoom ? "cad_pick_room" : "cad_no_room"))
                    .font(.caption)
            }
            CADAdaptiveToolRow {
                Button(AppLocalization.string("cad_survey"), action: onOpenSurvey)
                if showsExtraTools {
                    Button(AppLocalization.string("cad_room"), action: onPickRoom)
                    if canPinResult {
                        Button(action: onPinResult) { Image(systemName: "pin") }
                            .accessibilityLabel(AppLocalization.string("cad_label_result"))
                    }
                    if hasPoints {
                        Button(AppLocalization.string("cad_next_snap"), action: onCycleSnap)
                    }
                }
                Button {
                    isExpanded = !showsExtraTools
                } label: {
                    Image(systemName: showsExtraTools ? "chevron.left" : "ellipsis")
                }
                .accessibilityLabel(AppLocalization.string(showsExtraTools ? "收起" : "更多"))
                .accessibilityIdentifier("cad-survey-toggle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct CADSurveySheet: View {
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID?
    let drawingTitle: String
    let layout: String
    let origin: SIMD2<Double>
    let measurement: CADMeasurementState
    let canSave: Bool
    @State var records: [CADSurvey]
    let reviewWorkspace: CADWorkspace?
    let onUpdate: ([CADSurvey]) -> Void
    let onFocus: (CADSurvey) -> Void
    @State private var name = ""
    @State private var height = "2.8"
    @State private var openings = "0"
    @State private var holes = "0"
    @State private var doors = "0"
    @State private var loss = "0"
    @State private var subtract = false
    @State private var exportURL: URL?

    private var candidate: CADSurvey? {
        func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? -1 }
        return CADSurvey.make(measurement, name: name.isEmpty ? layout : name, layout: layout, origin: origin,
            height: number(height), openings: number(openings), holes: number(holes), doors: number(doors),
            loss: number(loss), subtract: subtract)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(drawingTitle) {
                    Text(measurement.formattedPrimaryResult)
                    TextField(AppLocalization.string("名称"), text: $name)
                    if measurement.mode == .area {
                        Group {
                            field("cad_room_height", $height)
                            field("cad_room_openings", $openings)
                            field("cad_room_holes", $holes)
                            field("cad_room_doors", $doors)
                            field("cad_room_loss", $loss)
                        }.keyboardType(.decimalPad)
                    }
                    if let candidate {
                        Text(candidate.summary).font(.callout.monospacedDigit())
                        if let drawingID, !subtract, measurement.mode == .area {
                            CADProcurementLink(drawingID: drawingID, layout: layout + " · " + candidate.title, inputs: [
                                CADRequirement(id: candidate.floorMaterialKey, title: AppLocalization.string("cad_floor"),
                                    amount: NumericInputSupport.quantity(String(format: "%.6f", candidate.purchase)), unit: "m²")
                            ])
                        }
                        if canSave {
                            Toggle(AppLocalization.string("cad_subtract"), isOn: $subtract)
                            Button(AppLocalization.string("保存")) {
                                records.append(candidate)
                                onUpdate(records)
                                clearExport()
                                name = ""
                            }
                        }
                    } else {
                        Text(AppLocalization.string("cad_survey_check")).foregroundStyle(.orange)
                    }
                }
                CADGeometryReviewSection(workspace: reviewWorkspace)
                Section(AppLocalization.string("cad_survey")) {
                    Text(String(format: AppLocalization.string("cad_net_totals"),
                        records.filter { $0.mode == "area" }.reduce(0) { $0 + $1.sign * $1.floor },
                        records.filter { $0.mode != "area" }.reduce(0) { $0 + $1.sign * $1.length }))
                    ForEach(records) { r in
                        Button {
                            dismiss()
                            onFocus(r)
                        } label: {
                            VStack(alignment: .leading) {
                                Text((r.subtract ? "− " : "+ ") + r.title + " · " + r.layout)
                                Text(r.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.onDelete { offsets in
                        guard canSave else { return }
                        records.remove(atOffsets: offsets)
                        onUpdate(records)
                        clearExport()
                    }
                    if let exportURL {
                        ShareLink(item: exportURL)
                    } else if !records.isEmpty {
                        Button(AppLocalization.string("cad_takeoff_export_csv")) { export() }
                    }
                }
            }
            .navigationTitle(AppLocalization.string("cad_survey"))
            .toolbar { Button(AppLocalization.string("关闭")) { dismiss() } }
            .onDisappear { clearExport() }
        }
    }

    private func clearExport() {
        if let exportURL {
            _ = try? FileOps.removeIfExists(at: exportURL, context: .init(event: "cad.survey.cleanup", category: .fileStorage, source: "CADSurveySheet"))
        }
        exportURL = nil
    }

    private func field(_ key: String, _ text: Binding<String>) -> some View {
        LabeledContent(AppLocalization.string(key)) {
            TextField("0", text: text).multilineTextAlignment(.trailing)
        }
    }

    private func export() {
        let rows = records.map { r in
            [drawingTitle, r.layout, r.title, r.mode, String(r.factor), r.subtract ? "−" : "+",
             String(r.length), String(r.area), String(r.floor), String(r.mode == "area" ? r.walls : 0),
             String(r.mode == "area" ? r.baseboard : 0), String(r.purchase), r.summary]
                .map(CADTakeoffBuilder.escapeCSVCell).joined(separator: ",")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        let content = "\u{feff}Drawing,Layout,Name,Mode,Scale,Sign,Length_m,Area_m2,Floor_m2,Wall_m2,Baseboard_m,Purchase_m2,Calculation\r\n" + rows.joined(separator: "\r\n")
        if (try? Data(content.utf8).write(to: url, options: .atomic)) != nil {
            _ = BackupArchiveSecurity.applyDataProtection(to: url)
            exportURL = url
        }
    }
}
