import Foundation
import Testing
import UIKit
import SwiftUI
import PDFKit
@testable import sitekeeper

extension FieldEntryTests {
    @Test func logReuseFillsOnlyEmptyFieldsAndNeverMovesEvidence() {
        let id = UUID()
        var draft = DailyLogComposerState(initialProjectId: id)
        let log = DailyLog(date: .today(), weather: "晴", content: "支模", workers: NumericInputSupport.quantity("5"),
                           photos: [LogPhoto(fileName: "fixture.jpg")], safety: "检查", confirmer: "甲", projectId: id)
        #expect(!draft.hasDraftContent)
        draft.content = "保留"
        draft.reuse(log)
        #expect(draft.content == "保留" && draft.workers == "5" && draft.confirmer == "甲")
        #expect(draft.weather.isEmpty && draft.safety.isEmpty && draft.photoDrafts.isEmpty)
        #expect(draft.hasDraftContent)
        var different = DailyLogComposerState(initialProjectId: UUID())
        different.reuse(log)
        #expect(!different.hasDraftContent)
        #expect(FieldDictation.appending(" 复核 ", to: "已记录", singleLine: false) == "已记录\n复核")
        #expect(FieldDictation.appending("二", to: "一", singleLine: true) == "一 二")
    }

    @Test func everyCalculatorCanBeFoundByItsSearchTerms() {
        let terms: [CalculatorDestination: String] = [
            .current: "安培", .voltageDrop: "电压损失", .conduitFill: "穿管",
            .trayFill: "槽盒", .breakerSelect: "空气开关", .concrete: "砼",
            .rebar: "钢材", .tile: "铺砖", .wallArea: "抹灰",
            .unitConverter: "转换", .materialUsage: "涂料", .slopeHeight: "放坡",
            .earthwork: "基坑", .steelSection: "角钢", .measurementCheck: "偏差",
            .linearCutting: "切割", .circuitPhaseRecord: "三相"
        ]
        #expect(Set(terms.keys) == Set(CalculatorDestination.allCases))
        for (tool, query) in terms {
            #expect(ToolSearch.calculators(query).contains { $0.destination == tool }, "Query: \(query)")
        }
    }

    @Test func toolboxFindsSpecificToolsInChineseAndPinyin() {
        for query in ["gonglv", "gōnglǜ", "gonglü", "gonglu"] {
            #expect(ToolSearch.calculators(query).contains { $0.destination == .current })
        }
        #expect(ToolSearch.calculators("toolbox.catalog").isEmpty)
        for (query, tool) in [("线槽填充", CalculatorDestination.trayFill), ("yajiang", .voltageDrop),
                              ("空开", .breakerSelect), ("di zhuan", .tile), ("D Z", .tile),
                              ("dizhuanpailiao", .tile), ("gjzl", .rebar), ("gangjin", .rebar), ("po du", .slopeHeight), ("钢筋重量", .rebar)] {
            #expect(ToolSearch.calculators(query).contains { $0.destination == tool }, "Query: \(query)")
        }
        let listed = ToolSearch.calculators("").map(\.destination)
        #expect(listed == CalculatorDestination.allCases)
        #expect(listed.count == 17)
        #expect(Set(listed).count == listed.count)
        #expect(ToolSearch.calculators("水印相机").isEmpty)
        #expect(ToolSearch.calculators("电缆压降", section: "土建").isEmpty)
        #expect(ToolSearch.recent("乙\n甲\n丙", adding: "甲") == "甲\n乙\n丙")
        #expect(ToolboxCatalog.practicalTools.filter { ToolSearch.matches($0, query: "shuiyin") }.map(\.id) == ["watermark"])
    }
}

extension FieldEntryTests {
    @Test func calibrationRecomputesOriginalGeometryNotTheReference() throws {
        var measurement = CADMeasurementState()
        measurement.scaleVerified = false
        measurement.unit = .meters
        measurement.insunits = 6
        measurement.mode = .area
        measurement.points = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)]
        let pending = CADGuidedCalibration(layout: 0, original: measurement, inspected: nil, destination: .tile)
        var reference = measurement
        reference.mode = .distance
        reference.points = [SIMD2(0, 0), SIMD2(1, 0)]
        #expect(pending.prefill(using: reference, layoutIndex: 0) == nil)
        let zero = reference.applyKnownLength("0")
        let invalid = reference.applyKnownLength("nan")
        let valid = reference.applyKnownLength("2,0")
        #expect(!zero && !invalid && valid)
        #expect(reference.calibrationFactor == 2)
        let restored = try #require(pending.restored(using: reference, layoutIndex: 0))
        #expect(restored.points == measurement.points && restored.mode == .area)
        #expect(pending.prefill(using: reference, layoutIndex: 0)?.areaSquareMeters == 48)
        #expect(pending.prefill(using: reference, layoutIndex: 1) == nil)
        #expect(pending.restored(using: nil, layoutIndex: 0) == measurement)
        let hit = CADSegmentHit(p0: .zero, p1: SIMD2(5, 0), layerIndex: 0, lengthWorld: 5, distanceWorld: 0)
        let line = CADGuidedCalibration(layout: 0, original: measurement, inspected: hit, destination: .rebar)
        #expect(line.prefill(using: reference, layoutIndex: 0)?.lengthMeters == 10)
    }
}

extension FieldEntryTests {
    @Test func parameterMemoryKeepsOnlyValidSettingsAndResetsOneCalculator() throws {
        let suite = "parameter-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserPreferencesStore(defaults: defaults)
        var voltage = "220", drop = "220", unit = LinearCuttingUnit.millimeters
        let rule = CalculatorNumericFieldRule(kind: .quantity, requirement: .requiredPositive, min: 12, max: 100_000)
        let parameter = CalculatorParameter.number(.currentVoltage, Binding(
            get: { voltage }, set: { voltage = $0 }
        ), "220", rule)
        let other = CalculatorParameter.number(.dropVoltage, Binding(get: { drop }, set: { drop = $0 }), "220", rule)
        let cutting = CalculatorParameter.unit(.cuttingUnit, Binding(get: { unit }, set: { unit = $0 }), .millimeters)

        voltage = "380"
        parameter.remember(in: store)
        drop = "400"
        other.remember(in: store)
        for invalid in ["", "0", "1", "-120", "nan", "100001"] {
            voltage = invalid
            parameter.remember(in: store)
            parameter.restore(from: store)
            #expect(voltage == "380", "Rejected preference: \(invalid)")
        }
        voltage = "380.012345"
        parameter.remember(in: store)
        voltage = ""
        parameter.restore(from: store)
        #expect(voltage == "380.012345")
        unit = .meters
        cutting.remember(in: store)
        unit = .millimeters
        cutting.restore(from: store)
        #expect(unit == .meters)
        parameter.reset(in: store)
        #expect(voltage == "220" && !store.contains(parameter.key.storageKey))
        drop = ""
        other.restore(from: store)
        #expect(drop == "400")
        store.set("invalid", for: cutting.key.storageKey)
        cutting.restore(from: store)
        #expect(unit == .millimeters)
        #expect(Set(CalculatorParameter.Key.allCases.map(\.storageKey)).count == CalculatorParameter.Key.allCases.count)
    }
}

extension FieldEntryTests {
    @Test func switchingUnitsPreservesUncommittedRatesThroughDraftRecovery() throws {
        var line = QuickLaborLine(workType: "电工", workers: "1", duration: "1", unitRate: "327")
        line.switchRate(from: .workday, to: .hour, saved: "44")
        #expect(line.unitRate == "44")
        line.unitRate = "47"
        line.switchRate(from: .hour, to: .workday, saved: "300")
        #expect(line.unitRate == "327")
        var restored = try JSONDecoder().decode(QuickLaborLine.self, from: JSONEncoder().encode(line))
        restored.switchRate(from: .workday, to: .hour, saved: nil)
        #expect(restored.unitRate == "47")
    }

    @Test func onboardingUsesAStandaloneProjectAndRealReportAndDrawing() throws {
        let sample = OnboardingProject()
        #expect(sample.id != OnboardingProject().id)
        #expect(sample.report.projectID == sample.id && sample.report.logs.count == 1)
        #expect(sample.report.currentOpenTodos.filter(\.isOverdue).count == 1)
        #expect(sample.missingReceipts.count == 1 && sample.missingReceipts.first?.projectId == sample.id)
        #expect(sample.statement.currentOutstanding == NumericInputSupport.money("48000"))
        let pdf = try #require(PDFDocument(data: sample.makePDF()))
        #expect(pdf.pageCount > 0)
        #expect(pdf.string?.contains(sample.project.name) == true)
        let plan = OnboardingPlan.makeSnapshot()
        #expect(plan.layers.count == 2)
        let layout = try #require(plan.layouts.first)
        #expect(layout.lineCount > 100 && layout.lineData.count == layout.lineCount * CADLineLayout.stride)
        let layers = try layout.lineData.withUnsafeBytes { bytes in
            try #require(bytes.count == layout.lineCount * CADLineLayout.stride)
            return stride(from: 0, to: bytes.count, by: CADLineLayout.stride).map { offset in
                bytes.loadUnaligned(fromByteOffset: offset + 28, as: UInt16.self)
            }
        }
        #expect(Set(layers) == [0, 1])
        #expect(layers.filter { $0 == 1 }.count >= 8 * 24)
        #expect(layout.texts.count == 2 && layout.chunks.first?.lineCountLOD0 == UInt32(layout.lineCount))
    }
}
