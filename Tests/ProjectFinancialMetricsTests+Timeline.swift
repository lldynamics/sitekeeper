import Testing
import Foundation
import PDFKit
@testable import sitekeeper

extension ProjectFinancialMetricsTests {
    @Test func constructionMethodVersionAndPublishStatusCodable() throws {
        let method = ConstructionMethod(
            title: "墙面找平",
            trade: "泥工",
            versionName: "V2",
            publishStatus: .published,
            tutorialBody: "基层处理",
            procedureSteps: ["放线", "打点"],
            qualityChecklist: ["平整度检查"],
            safetyChecklist: ["高处作业佩戴安全带"]
        )

        let data = try JSONEncoder().encode(method)
        let decoded = try JSONDecoder().decode(ConstructionMethod.self, from: data)
        let encodedObject = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let legacy = try JSONDecoder().decode(
            ConstructionMethod.self,
            from: #"{"title":"旧工艺","trade":"水电","steps":"放线\n开槽"}"#.data(using: .utf8)!
        )

        #expect(encodedObject["steps"] == nil)
        #expect(encodedObject["qualityStandard"] == nil)
        #expect(encodedObject["safetyNotes"] == nil)
        #expect((encodedObject["procedureSteps"] as? [String]) == ["放线", "打点"])
        #expect((encodedObject["qualityChecklist"] as? [String]) == ["平整度检查"])
        #expect((encodedObject["safetyChecklist"] as? [String]) == ["高处作业佩戴安全带"])
        #expect(decoded.versionName == "V2")
        #expect(decoded.publishStatus == .published)
        #expect(decoded.procedureSteps == ["放线", "打点"])
        #expect(decoded.qualityChecklist == ["平整度检查"])
        #expect(decoded.safetyChecklist == ["高处作业佩戴安全带"])
        #expect(legacy.versionName == "V1")
        #expect(legacy.publishStatus == .draft)
        #expect(legacy.procedureSteps == ["放线", "开槽"])
    }

    @Test func projectTimelineSortsMixedItemsByDate() {
        let projectId = UUID()
        let log = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-08"),
            weather: "晴",
            content: "安装桥架",
            workers: NumericInputSupport.quantity("3"),
            projectId: projectId
        )
        let finance = ProjectFinancialRecord(
            projectId: projectId,
            date: BusinessDateValue(legacyText: "2026-05-09 10:30"),
            direction: .expense,
            category: .material,
            amount: NumericInputSupport.money("100")
        )
        let material = MaterialItem(
            name: "桥架",
            quantity: NumericInputSupport.quantity("10"),
            unit: "米",
            arrivalDate: BusinessDateValue(legacyText: "2026-05-07"),
            projectId: projectId
        )

        let items = ProjectTimelineBuilder.makeItems(
            logs: [log],
            progress: [],
            materials: [material],
            quotes: [],
            labor: [],
            financialRecords: [finance],
            documents: [],
            warehouseMovements: [],
            quickNotes: [],
            siteTodos: [],
            drawings: []
        )

        #expect(items.first?.type == "记账")
        #expect(items.map(\.type) == ["记账", "日志", "材料"])
    }
}

extension ProjectFinancialMetricsTests {
    @MainActor @Test func timelinePreviewMatchesFullOrderAndRefreshesAfterSameCountChanges() {
        let days: [BusinessDateValue] = [
            .empty, .unresolved("legacy"), .init(legacyText: "2026-10-10"),
            .instant(Date(timeIntervalSince1970: 1_786_000_000))
        ]
        var logs = (0..<110).map { index in
            DailyLog(date: days[index % days.count], weather: "", content: "row \(index)", workers: 1)
        }
        let notes = days.map { QuickNote(title: "随手记", createdAt: $0, updatedAt: $0) }
        func items(_ limit: Int?) -> [String] {
            ProjectTimelineBuilder.makeItems(
                logs: logs, progress: [], materials: [], quotes: [], labor: [], financialRecords: [],
                documents: [], warehouseMovements: [], quickNotes: notes, siteTodos: [], drawings: [], limit: limit
            ).map(\.id)
        }
        let all = items(nil)
        for limit in [0, 1, 4, 20, 200] {
            #expect(items(limit) == Array(all.prefix(limit)))
        }
        let cache = RecentTimelineCache()
        let project = ProjectStore()
        let finance = FinanceStore()
        project.setDailyLogs(logs)
        project.setQuickNotes(notes)
        let first = cache.value(projectStore: project, financeStore: finance, limit: 4)
        #expect(first.logs.count + first.quickNotes.count == 4)
        logs[0].date = .init(legacyText: "2031-01-01")
        project.setDailyLogs(logs)
        #expect(cache.value(projectStore: project, financeStore: finance, limit: 4).logs.first?.id == logs[0].id)
    }
}

extension ProjectFinancialMetricsTests {
    @MainActor @Test func missingRatesKeepProfitAndAggregateUnknownInEveryFormat() throws {
        let a = Project(name: "A", location: "", contractAmount: 100000, paidAmount: 0, materialCost: 20000, laborCost: 50)
        let b = Project(name: "B", location: "", contractAmount: 300, paidAmount: 0, materialCost: 0, laborCost: 0)
        let labor = LaborRecord(date: .today(), workers: 2, hours: 5, workloadUnit: .workday, note: "", projectId: a.id)
        let summary = ProjectProfitabilityAnalytics.build(
            projects: [a, b], materials: [], laborRecords: [labor], financialRecords: []
        )
        let row = try #require(summary.rows.first { $0.id == a.id })
        #expect(row.risk == .needsReview)
        #expect(row.laborCost == nil && row.referenceCost == nil)
        #expect(row.grossProfit == nil && row.profitMargin == nil)
        #expect(summary.rows.first?.id == b.id)
        #expect(summary.rows.first?.grossProfit == 300)
        #expect(summary.totalContract == 100300 && summary.totalMaterialCost == 20000)
        #expect(summary.totalGrossProfit == nil && summary.overallProfitMargin == nil)
        let workbook = try ProjectProfitabilityAnalytics.makeXLSXOrThrow(summary: summary)
        let files = try SimpleZipArchiveReader.read(workbook, limits: .backup)
        let xml = String(decoding: try #require(files.first { $0.path == "xl/worksheets/sheet1.xml" }?.data), as: UTF8.self)
        #expect(xml.contains("SUM(C2:C3)"))
        #expect(!xml.contains("SUM(J2:J3)"))
        #expect(!xml.contains("C3-I3"))
        #expect(xml.contains(AppLocalization.string("cost_basis_unknown")))
        let document = try #require(PDFDocument(data: ProjectProfitabilityAnalytics.makePDF(summary: summary)))
        #expect(document.string?.contains(AppLocalization.string("cost_basis_unknown")) == true)
    }

    @Test func profitabilitySeparatesEstimatesAndSettledLedgerFlows() throws {
        let project = Project(name: "A", location: "", contractAmount: 1000, paidAmount: 900, materialCost: 100, laborCost: 0)
        let records = [
            ProjectFinancialRecord(projectId: project.id, direction: .income, category: .collection, amount: 500),
            ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: 170),
            ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: 50, dueDate: .today(), reminderStatus: .pending),
            ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: 600, status: .draft),
            ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: 30, status: .archived)
        ]
        let summary = ProjectProfitabilityAnalytics.build(
            projects: [project], materials: [], laborRecords: [], financialRecords: records
        )
        let row = try #require(summary.rows.first)
        #expect(row.formalExpense == 220)
        #expect(row.referenceCost == 100)
        #expect(summary.totalGrossProfit == 900)
        #expect(summary.totalNetCashflow == 330)
        #expect(row.netCashflow == 330)
    }

    @Test func missingContractOrOverflowNeverProducesHealthyProfit() {
        let project = Project(name: "Unknown", location: "", materialCost: 0, laborCost: 0)
        let huge = NumericInputSupport.money("99999999999999999999999999999999999999")
        let a = Project(name: "A", location: "", contractAmount: huge, paidAmount: 0, materialCost: 0, laborCost: 0)
        let b = Project(name: "B", location: "", contractAmount: huge, paidAmount: 0, materialCost: 0, laborCost: 0)
        let overflow = ProjectProfitabilityAnalytics.build(
            projects: [a, b], materials: [], laborRecords: [], financialRecords: []
        )
        #expect(overflow.totalContract == nil && overflow.totalGrossProfit == nil)
        let unknown = ProjectProfitabilityAnalytics.build(
            projects: [project], materials: [], laborRecords: [], financialRecords: [], filter: .atRisk
        )
        #expect(unknown.rows.first?.risk == .needsReview)
        #expect(unknown.totalContract == nil && unknown.totalGrossProfit == nil)
    }
}
