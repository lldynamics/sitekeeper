import Foundation
import os
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

extension P0HardeningTests {
    @Test func xlsxExportProducesValidOOXMLWorkbookWithFormulasAndEscaping() throws {
        let project = Project(
            name: "测试<项目>&\"A\"",
            location: "上海市浦东新区",
            customerName: "华东建设 & Co.",
            contractAmount: NumericInputSupport.money("120000.50"),
            paidAmount: NumericInputSupport.money("45000.00")
        )
        let material = MaterialItem(
            name: "镀锌线管<DN20>",
            quantity: NumericInputSupport.quantity("100"),
            unit: "根",
            unitPrice: NumericInputSupport.money("18.50"),
            specification: "DN20",
            projectId: project.id
        )
        let labor = LaborRecord(
            date: BusinessDateValue(legacyText: "2026-12-26"),
            workers: NumericInputSupport.quantity("2"),
            hours: NumericInputSupport.quantity("5"),
            workloadUnit: .workday,
            unitRate: NumericInputSupport.money("320"),
            workType: "电工",
            teamName: "A班组",
            isSettled: false,
            note: "",
            projectId: project.id
        )
        var snapshot = RepositoryTestFixture.sample()
        snapshot.projects = [project]
        snapshot.materialItems = [material]
        snapshot.laborRecords = [labor]

        let xlsxData = ReportBuilder.makeXLSX(snapshot: snapshot, options: ExportContentOptions())
        #expect(!xlsxData.isEmpty)
        let entries = try SimpleZipArchiveReader.read(xlsxData, limits: .backup)
        let byPath: [String: Data] = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.data) })

        #expect(byPath["[Content_Types].xml"] != nil)
        #expect(byPath["_rels/.rels"] != nil)
        #expect(byPath["xl/workbook.xml"] != nil)
        #expect(byPath["xl/_rels/workbook.xml.rels"] != nil)
        #expect(byPath["xl/styles.xml"] != nil)

        let sheet1XML = String(decoding: try #require(byPath["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        #expect(sheet1XML.contains("ySplit=\"1\""))
        #expect(sheet1XML.contains("SUM(E2:E2)"))
        #expect(sheet1XML.contains("测试&lt;项目&gt;&amp;&quot;A&quot;"))

        let laborXLSX = ReportBuilder.makeLaborXLSX(records: [labor], projects: [project])
        let laborEntries = try SimpleZipArchiveReader.read(laborXLSX, limits: .backup)
        let laborSheet = String(decoding: try #require(laborEntries.first(where: { $0.path == "xl/worksheets/sheet1.xml" })?.data), as: UTF8.self)
        #expect(laborSheet.contains("SUM(I2:I2)"))
        #expect(laborSheet.contains("3200"))
    }

    @Test func laborSettlementPDFRendersMultiPageDocumentWithSignatureAndWarning() throws {
        var signature = HandwrittenSignatureData()
        #expect(signature.isEmpty)
        #expect(signature.renderImage() == nil)
        signature.strokes = [[CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.5, y: 0.7), CGPoint(x: 0.85, y: 0.3)]]
        let rendered = try #require(signature.renderImage())
        #expect(rendered.size.width > 0 && rendered.size.height > 0)

        let project = Project(name: "张江园区改造", location: "上海")
        var records: [LaborRecord] = (0..<42).map { idx in
            LaborRecord(
                date: BusinessDateValue(legacyText: "2026-12-26"),
                workers: NumericInputSupport.quantity("1"),
                hours: NumericInputSupport.quantity("1"),
                workloadUnit: .workday,
                unitRate: NumericInputSupport.money("350"),
                workType: "电工",
                teamName: "机安一班",
                isSettled: idx % 2 == 0,
                note: "第\(idx + 1)条",
                projectId: project.id
            )
        }
        records.append(LaborRecord(
            date: BusinessDateValue(legacyText: "2026-12-26"),
            workers: NumericInputSupport.quantity("1"),
            hours: NumericInputSupport.quantity("2"),
            workloadUnit: .legacyUnspecified,
            unitRate: NumericInputSupport.money("200"),
            workType: "杂工",
            teamName: "机安一班",
            isSettled: false,
            note: "",
            projectId: project.id
        ))

        let pdfData = LaborRecordExportBuilder.makeSettlementPDF(
            records: records,
            projects: [project],
            projectName: project.name,
            teamFilter: "机安一班",
            dateRangeText: "2026-12-01 ~ 2026-12-26",
            signerName: "王班长",
            signatureImage: rendered,
            signedAt: "2026-12-26 20:00"
        )
        let pdf = try #require(PDFDocument(data: pdfData))
        #expect(pdf.pageCount >= 2)
        let fullText = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(fullText.contains("张江园区改造"))
        #expect(fullText.contains("王班长"))
        #expect(fullText.contains("2026-12-01 ~ 2026-12-26"))
    }

    @Test func toolboxSearchDiscoversEarthworkAndSteelSectionCalculators() {
        #expect(ToolSearch.calculators("tufang").contains { $0.destination == .earthwork })
        #expect(ToolSearch.calculators("基坑").contains { $0.destination == .earthwork })
        #expect(ToolSearch.calculators("xinggang").contains { $0.destination == .steelSection })
        #expect(ToolSearch.calculators("H型钢").contains { $0.destination == .steelSection })
        #expect(ToolSearch.calculators("方管").contains { $0.destination == .steelSection })
    }
}
