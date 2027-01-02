import Foundation
import PDFKit
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct StatementWeeklyScopeTests {
    private let alpha = UUID()
    private let beta = UUID()

    private func expense(_ projectID: UUID, _ day: String, _ amount: String) -> ProjectFinancialRecord {
        ProjectFinancialRecord(
            projectId: projectID, date: BusinessDateValue(legacyText: day),
            direction: .expense, category: .material, amount: NumericInputSupport.money(amount),
            counterparty: "Supplier", status: .active
        )
    }

    private func statement(
        _ records: [ProjectFinancialRecord], filterID: UUID? = nil, day: CalendarDay? = nil
    ) -> CounterpartyStatementReport {
        CounterpartyStatementReport.build(
            counterpartyName: "Supplier", kindDisplayName: AppLocalization.string("供应商"),
            records: records, projectsByID: [alpha: "SiteAlpha", beta: "SiteBeta"],
            projectFilterID: filterID, startDay: day, endDay: day, hasLinkedDocument: { _ in false }
        )
    }

    @Test func singleProjectStatementLabelsBothExportsWithoutPickerSelection() throws {
        let entry = expense(alpha, "2026-06-15", "2500")
        var draft = expense(beta, "2026-06-15", "1500")
        draft.status = .draft
        let report = statement([entry, draft])
        #expect(report.projectScopeLabel == "SiteAlpha")
        #expect(report.records.map(\.id) == [entry.id])
        #expect(report.totalExpense == NumericInputSupport.money("2500"))

        let pdf = ReportBuilder.makeCounterpartyStatementPDF(report)
        let text = try #require(PDFDocument(data: pdf)?.string)
        let compact = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let field = AppLocalization.string("项目").components(separatedBy: .whitespacesAndNewlines).joined()
        #expect(compact.contains("\(field):SiteAlpha"))
        #expect(!text.contains("SiteBeta"))

        let xlsx = try ReportBuilder.makeCounterpartyStatementXLSXOrThrow(report)
        let entries = try SimpleZipArchiveReader.read(xlsx, limits: .backup)
        for sheet in ["sheet1", "sheet2"] {
            let entry = try #require(entries.first { $0.path == "xl/worksheets/\(sheet).xml" })
            let xml = String(decoding: entry.data, as: UTF8.self)
            #expect(xml.contains("SiteAlpha"))
            #expect(!xml.contains("SiteBeta"))
            #expect(xml.contains(sheet == "sheet1" ? "<v>-2500</v>" : "<v>2500</v>"))
        }
    }

    @Test func statementScopePrecedesDateFilterAndRespectsExplicitProject() throws {
        let entries = [expense(alpha, "2026-06-15", "2500"), expense(beta, "2026-06-16", "1500")]
        let day = try #require(CalendarDay("2026-06-15"))
        let filtered = statement(entries, day: day)
        #expect(filtered.projectScopeLabel == AppLocalization.string("全部项目"))
        #expect(filtered.records.map(\.projectId) == [alpha])
        let selected = statement(entries, filterID: beta)
        #expect(selected.projectScopeLabel == "SiteBeta")
        #expect(selected.records.map(\.projectId) == [beta])
        #expect(selected.totalExpense == NumericInputSupport.money("1500"))
        let empty = statement(entries, filterID: beta, day: day)
        #expect(empty.projectScopeLabel == "SiteBeta")
        #expect(empty.records.isEmpty)
    }

    @Test func weeklyPDFIncludesExactlySevenCivilDaysThroughEndOfCutoffDay() throws {
        let project = Project(name: "SiteAlpha", location: "")
        let end = try #require(CalendarDay("2024-03-06"))
        let calendar = Calendar(identifier: .gregorian)
        let midnight = try #require(end.date(in: calendar.timeZone))
        let late = try #require(calendar.date(bySettingHour: 23, minute: 59, second: 59, of: midnight))
        func log(_ date: BusinessDateValue, _ content: String) -> DailyLog {
            DailyLog(date: date, weather: "", content: content, workers: .zero, projectId: project.id)
        }
        let logs = [
            log(BusinessDateValue(legacyText: "2024-02-28"), "TooEarly"),
            log(BusinessDateValue(legacyText: "2024-02-29"), "LeapStart"),
            log(.day(end), "OnCutoff"),
            log(.instant(late), "LateNight"),
            log(BusinessDateValue(legacyText: "2024-03-07"), "FutureDay"),
            log(.empty, "NoDate"),
            log(BusinessDateValue(legacyText: "invalid"), "InvalidDate")
        ]
        let pdf = ReportBuilder.makeProgressWeeklyReportPDF(
            project: project, tasks: [], logs: logs, todos: [], asOf: end
        )
        let text = try #require(PDFDocument(data: pdf)?.string)
        for token in ["LeapStart", "OnCutoff", "LateNight"] {
            #expect(text.contains(token))
        }
        for token in ["TooEarly", "FutureDay", "NoDate", "InvalidDate"] {
            #expect(!text.contains(token))
        }
    }
}
