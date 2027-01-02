import Foundation
import PDFKit
import Testing
@testable import sitekeeper

@MainActor
struct DecimalReportTests {
    @Test func projectDetailWorkloadKeepsUnitsAndProjectsSeparate() {
        let project = Project(name: "人工明细", location: "")
        let finance = FinanceStore()
        finance.setLaborRecords([
            LaborRecord(date: .empty, workers: 2, hours: 3, workloadUnit: .hour, note: "", projectId: project.id),
            LaborRecord(date: .empty, workers: 2, hours: 1, workloadUnit: .workday, note: "", projectId: project.id),
            LaborRecord(date: .empty, workers: .empty, hours: 4, workloadUnit: .legacyUnspecified, note: "", projectId: project.id),
            LaborRecord(date: .empty, workers: 2, hours: 9, workloadUnit: .hour, note: "", projectId: UUID())
        ])
        let snapshot = ProjectDetailSnapshot(project: project, projectId: project.id, projectStore: ProjectStore(), financeStore: finance)
        let summary = snapshot.laborWorkload
        #expect(summary.hours == 6)
        #expect(summary.workdays == 2)
        #expect(summary.unconfirmedValue == 4)
        #expect(summary.unconfirmedCount == 1)
        #expect(summary.displayText.contains(AppLocalization.string("总工时")))
        #expect(summary.displayText.contains(AppLocalization.string("总工天")))
    }

    @Test func projectWorkloadSummaryFlagsIncompleteAndOverflowingUnitsIndependently() throws {
        let large = try #require(Decimal(string: String(repeating: "9", count: 38)))
        let rows = [
            LaborRecord(date: .empty, workers: 2, hours: .empty, workloadUnit: .hour, note: ""),
            LaborRecord(date: .empty, workers: 2, hours: QuantityValue(large), workloadUnit: .workday, note: ""),
            LaborRecord(date: .empty, workers: .empty, hours: QuantityValue(.nan), workloadUnit: .legacyUnspecified, note: "")
        ]
        let summary = ReportBuilder.laborWorkloadSummary(rows)
        #expect(!summary.hours.isValid)
        #expect(!summary.workdays.isValid)
        #expect(!summary.unconfirmedValue.isValid)
        #expect(summary.unconfirmedCount == 1)
        #expect(summary.displayText.components(separatedBy: AppLocalization.string("数量待核对")).count == 4)

        let valid = LaborRecord(date: .empty, workers: .empty, hours: 3, workloadUnit: .hour, note: "")
        let mixed = ReportBuilder.laborWorkloadSummary([valid, rows[1]])
        #expect(mixed.hours == 3)
        #expect(!mixed.workdays.isValid)
    }

    @Test func incompleteCostsDoNotBecomeNumericTotalsInExports() throws {
        let material = MaterialItem(name: "Unpriced", quantity: 2, unit: "m")
        let quote = QuoteItem(name: "Unpriced quote", unitPrice: .empty, quantity: 1, unit: "m",
                              notes: "", taxRate: 0, discountRate: 0)
        let labor = LaborRecord(date: .empty, workers: 2, hours: 3, workloadUnit: .legacyUnspecified,
                                unitRate: 90, note: "", advanceDeduction: 20)
        let snapshot = BackupSnapshot(materialItems: [material], quoteItems: [quote], laborRecords: [labor],
                                      projects: [], dailyLogs: [], historyRecords: [], templates: [])
        let options = ExportContentOptions()
        let marker = ReportBuilder.loc("金额待核对")
        #expect(ReportBuilder.materialExportAmount(MaterialItem(name: "Free", quantity: 2, unit: "m", unitPrice: 0)) == .zero)
        let materialRows = ReportBuilder.materialCSVRows(snapshot: snapshot, options: options)
        let laborRows = ReportBuilder.laborCSVRows(snapshot: snapshot, options: options)
        #expect(materialRows[2].contains("\"\",\"\(marker)\""))
        #expect(laborRows[2].contains("\"\",\"\(marker)\""))
        let html = String(decoding: ReportBuilder.makeHTMLReport(snapshot: snapshot, options: options), as: UTF8.self)
        #expect(html.components(separatedBy: marker).count >= 4)
        let entries = try SimpleZipArchiveReader.read(ReportBuilder.makeXLSXOrThrow(snapshot: snapshot, options: options))
        for index in 2...4 {
            let sheet = try #require(entries.first { $0.path == "xl/worksheets/sheet\(index).xml" })
            let xml = String(decoding: sheet.data, as: UTF8.self)
            #expect(xml.contains(marker))
            #expect(!xml.contains("<f>"))
        }
    }

    @Test func laborExportKeepsSignedNetAmountsAcrossRows() throws {
        let day = BusinessDateValue(legacyText: "2026-01-01")
        let advance = LaborRecord(date: day, workers: 1, hours: 1, unitRate: 100, note: "", advanceDeduction: 160)
        let balance = LaborRecord(date: day, workers: .empty, hours: 1, unitRate: 90, note: "")
        #expect(ReportBuilder.laborNetPayable(advance) == -60)
        #expect(ReportBuilder.laborNetPayable(balance) == 90)
        let file = try ReportBuilder.makeLaborXLSXOrThrow(records: [advance, balance], projects: [])
        let entries = try SimpleZipArchiveReader.read(file)
        let sheet = try #require(entries.first { $0.path == "xl/worksheets/sheet1.xml" })
        let xml = String(decoding: sheet.data, as: UTF8.self)
        #expect(xml.contains("<f>I2-IF(J2="))
        #expect(xml.contains("</f><v>-60</v>"))
        #expect(xml.contains("<f>SUM(K2:K3)</f><v>30</v>"))
    }

    @Test func deductionConfirmationShowsBothAmountsAsDeductions() {
        let order = ProjectChangeOrder(title: "Deduction", proposedAmount: 35, confirmedAmount: 30,
                                       confirmationState: .confirmed, confirmedBy: "Owner", confirmedAt: .now(),
                                       kind: .deduction)
        let text = ReportBuilder.changeOrderConfirmationText(project: Project(name: "A", location: ""),
                                                             order: order, documents: [])
        #expect(text.hasPrefix("\(ReportBuilder.loc("增项确认单"))（\(order.kind.displayName)）"))
        #expect(text.contains("\(ReportBuilder.loc("申报金额")): -\(ReportBuilder.money(35))"))
        #expect(text.contains("\(ReportBuilder.loc("确认金额")): -\(ReportBuilder.money(30))"))
    }

    @Test func projectPackagePaginatesOversizeRowsWithoutLosingTheirTails() throws {
        let project = Project(name: "Pages", location: "")
        let note = String(repeating: "砼", count: 2000)
        let quote = QuoteItem(name: "Cable", unitPrice: 2, quantity: 1, unit: "m", notes: note + "\nQEND",
                              taxRate: 0, discountRate: 0, projectId: project.id)
        let log = DailyLog(date: BusinessDateValue(legacyText: "2026-01-01"), weather: "", content: note + "\nLEND",
                           workers: 1, projectId: project.id)
        let record = ProjectFinancialRecord(projectId: project.id, amount: 1, note: note + "\nFEND")
        let receipt = ProjectDocument(projectId: project.id, title: note + "\nDEND", fileName: "receipt.pdf")
        let data = ReportBuilder.makeProjectPackagePDF(project: project, materials: [], quotes: [quote], labor: [],
                                                       logs: [log], tasks: [], todos: [], financialRecords: [record],
                                                       documents: [receipt])
        let document = try #require(PDFDocument(data: data))
        #expect((14...60).contains(document.pageCount))
        let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined()
        #expect(text.filter { $0 == "砼" }.count == 8000)
        for marker in ["QEND", "LEND", "FEND", "DEND"] {
            #expect(text.contains(marker))
        }
    }

    @Test func emptyAmountsDoNotBecomeZeroInDisplayExports() {
        #expect(ReportBuilder.amountDisplay(.empty) == "")
        #expect(ReportBuilder.amountDisplay(value: .empty, currencyDisplayMode: .cny) == "")
        #expect(!ReportBuilder.amountDisplay(.zero).isEmpty)
    }

    @Test func malformedAmountsAreNotExportedAsTheirNumericPrefix() {
        let record = ProjectFinancialRecord(projectId: UUID(), amount: NumericInputSupport.money("12oops"))
        let snapshot = BackupSnapshot(materialItems: [], quoteItems: [], laborRecords: [], projects: [],
            dailyLogs: [], historyRecords: [], projectFinancialRecords: [record], templates: [])
        let rows = ReportBuilder.projectFinanceCSVRows(snapshot: snapshot, options: ExportContentOptions())
        #expect(rows.count == 4)
        #expect(!rows[2].contains("12.00"))
        #expect(ReportBuilder.amountDisplay(value: record.amount, currencyDisplayMode: .cny) == "12oops")
    }

    @Test func exportsPreserveLargeAmountsAndTheOneCentBalance() throws {
        let project = Project(name: "Decimal report", location: "", contractAmount: NumericInputSupport.money("9007199254740993.01"), paidAmount: NumericInputSupport.money("9007199254740993.00"))
        let records = [
            ProjectFinancialRecord(projectId: project.id, direction: .income, category: .other, amount: NumericInputSupport.money("9007199254740993.01")),
            ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: NumericInputSupport.money("9007199254740993.00"))
        ]
        let snapshot = BackupSnapshot(materialItems: [], quoteItems: [], laborRecords: [], projects: [project],
            dailyLogs: [], historyRecords: [], projectFinancialRecords: records, templates: [])
        let csv = String(decoding: ReportBuilder.makeCSV(snapshot: snapshot, options: ExportContentOptions()), as: UTF8.self)
        let html = String(decoding: ReportBuilder.makeHTMLReport(snapshot: snapshot, options: ExportContentOptions()), as: UTF8.self)
        #expect(csv.contains("9007199254740993.01"))
        #expect(html.contains("9007199254740993.01"))
        let data = ReportBuilder.makeProjectArchiveReportPDF(project: project, materials: [], quotes: [], labor: [], logs: [], tasks: [], todos: [], financialRecords: records)
        let document = try #require(PDFDocument(data: data))
        let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("9007199254740993.01"))
        #expect(text.contains("0.01"))
    }
}
