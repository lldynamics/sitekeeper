import Foundation
import Testing
@testable import sitekeeper

struct XLSXWorkbookWriterTests {
    @Test func spreadsheetNumbersStayPlainAndLocaleIndependent() throws {
        let number = try #require(Decimal(string: "1234567890.1234567", locale: Locale(identifier: "en_US_POSIX")))
        let halfUp = try #require(Decimal(string: "0.0000025", locale: Locale(identifier: "en_US_POSIX")))
        let sheet = XLSXSheet(
            name: "'Amount/Summary'",
            columns: [XLSXColumn("Total")],
            rows: [[.number(number)], [.currency(-12.5)], [.number(halfUp)]]
        )
        let data = try XLSXWorkbookWriter.write(sheets: [sheet])
        let entries = try SimpleZipArchiveReader.read(data)
        let workbook = try #require(entries.first { $0.path == "xl/workbook.xml" })
        let workbookText = String(decoding: workbook.data, as: UTF8.self)
        #expect(workbookText.contains("name=\"Amount Summary\""))
        let xml = try #require(entries.first { $0.path == "xl/worksheets/sheet1.xml" })
        let result = String(decoding: xml.data, as: UTF8.self)
        #expect(result.contains("<v>1234567890.123457</v>"))
        #expect(result.contains("<v>-12.5</v>"))
        // Plain half-away-from-zero rounding (2.5e-6 -> 3e-6), not banker's rounding (2e-6).
        #expect(result.contains("<v>0.000003</v>"))
    }

    @Test func longExportNamesRemainSingleUtf8LeavesWithExtension() {
        let name = ExportFileURLPreparer.sanitizedFileName(
            "../" + String(repeating: "📋工程", count: 120) + ".pdf",
            fallbackExtension: "pdf"
        )
        #expect(name.utf8.count <= 220 && name.hasSuffix(".pdf"))
        #expect(!name.contains("/") && !name.contains(".."))
    }

    @Test func laborXLSXSkipsInvalidWorkersAndMarksUncheckedTotals() throws {
        let project = Project(name: "Test", location: "")
        let badWorkers = LaborRecord(
            date: BusinessDateValue(legacyText: "2026-10-01"),
            workers: QuantityValue(storage: DecimalFieldStorage(text: "abc")),
            hours: NumericInputSupport.quantity("8"),
            workloadUnit: .hour,
            unitRate: NumericInputSupport.money("100"),
            note: "",
            projectId: project.id
        )
        let data = try ReportBuilder.makeLaborXLSXOrThrow(records: [badWorkers], projects: [project])
        let entries = try SimpleZipArchiveReader.read(data)
        let xml = try #require(entries.first { $0.path == "xl/worksheets/sheet1.xml" })
        let text = String(decoding: xml.data, as: UTF8.self)
        #expect(!text.contains("<f>IF(E2="))
        #expect(text.contains(AppLocalization.string("金额待核对")))
    }

    @Test func cadCBridgeStructLayoutsMatchSwiftAndMetalAssumptions() {
        #expect(AppCADLoader.verifyCBridgeABICompatibility())
    }
}
