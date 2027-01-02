import Foundation
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct QuoteCalculationsTests {
    // 基础小计
    @Test func lineTotal() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("5"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("0"), projectId: nil)
        let result = ReportBuilder.quoteLineTotal(item)
        #expect(result == 500)
    }

    // 税额计算
    @Test func taxCalculation() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("1"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("13"), discountRate: NumericInputSupport.quantity("0"), projectId: nil)
        let subtotal = ReportBuilder.quoteLineTotal(item)
        let tax = ReportBuilder.quoteTaxValue(item)
        #expect(subtotal.decimal == 100)
        #expect(tax.decimal == 13)
    }

    // 折扣计算
    @Test func discountCalculation() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("200"), quantity: NumericInputSupport.quantity("2"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("10"), projectId: nil)
        let subtotal = ReportBuilder.quoteLineTotal(item)
        let discount = ReportBuilder.quoteDiscountValue(item)
        #expect(subtotal.decimal == 400)
        #expect(discount.decimal == 40)
    }

    @Test func discountIsClampedToPreventNegativeQuoteTotal() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("1"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("150"), projectId: nil)

        #expect(ReportBuilder.quoteDiscountValue(item).decimal == 100)
        #expect(ReportBuilder.quoteGrandTotal(item) == 0)
    }

    // 含税含折扣合计
    @Test func grandTotal() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("1000"), quantity: NumericInputSupport.quantity("1"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("13"), discountRate: NumericInputSupport.quantity("5"), projectId: nil)
        let grand = ReportBuilder.quoteGrandTotal(item)
        #expect(grand == 1080)
    }

    @Test func quotePdfProducesData() {
        let item = QuoteItem(name: "测试", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("2"), unit: "项", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("0"), projectId: nil)
        let data = ReportBuilder.makeQuotationPDF(title: "报价单", items: [item], projects: [])
        #expect(data.count > 100)
    }

    // 空值安全
    @Test func emptyValues() {
        let item = QuoteItem(name: "", unitPrice: NumericInputSupport.money(""), quantity: NumericInputSupport.quantity(""), unit: "", notes: "", taxRate: NumericInputSupport.quantity("abc"), discountRate: NumericInputSupport.quantity(""), projectId: nil)
        let price = item.unitPrice
        let qty = item.quantity
        #expect(price.decimal == 0)
        #expect(qty.decimal == 0)
    }

    @Test func decimalParserPreservesPrecisionToken() {
        let value = DataValueParser.decimalValue(from: "￥1,234.5678")
        #expect(NSDecimalNumber(decimal: value).stringValue == "1234.5678")
    }

    @Test func decimalParserKeepsGroupingAndDecimalSeparatorsDistinct() {
        let cases = [
            ("1,234", "1234"),
            ("12,345.67", "12345.67"),
            ("1,234,567.89", "1234567.89"),
            ("1,5", "1.5"),
            ("1.234,56", "1234.56")
        ]

        for (input, expected) in cases {
            let value = DataValueParser.decimalValue(from: input)
            #expect(NSDecimalNumber(decimal: value).stringValue == expected)
        }
    }

    @Test func nonNegativeNumberValidatorAcceptsGroupedNumbersOnlyWhenFullyNumeric() {
        #expect(InputValidator.nonNegativeNumber("1,234"))
        #expect(InputValidator.nonNegativeNumber("12,345.67"))
        #expect(InputValidator.nonNegativeNumber("1,5"))
        #expect(!InputValidator.nonNegativeNumber("-0.01"))
        #expect(!InputValidator.nonNegativeNumber("￥1,234"))
        #expect(!InputValidator.nonNegativeNumber("abc"))
    }
}

@Suite(.serialized, SharedSandbox())
@MainActor
struct QuotationPDFLayoutTests {
    nonisolated private static let languages: [AppLanguage] = [.english, .chinese, .traditionalChinese]

    private func document(_ language: AppLanguage, projectName: String = "Site",
                          rows: [(String, String)]) throws -> PDFDocument {
        let preferences = UserPreferencesStore.shared
        let key = UserPreferenceKeys.languageCode
        let previous = preferences.string(key)
        defer {
            if previous.isEmpty { preferences.removeObject(for: key) } else { preferences.set(previous, for: key) }
        }
        preferences.set(language.rawValue, for: key)
        let project = Project(name: projectName, location: "")
        let items = rows.map { name, notes in
            QuoteItem(name: name, unitPrice: 137, quantity: 3, unit: "m", notes: notes,
                      taxRate: 0, discountRate: 0, projectId: project.id)
        }
        let meta = QuotationDocumentMeta(companyName: "Example", companyPhone: "-", companyAddress: "-",
                                         customerName: "Client", projectAddress: "SiteAddr", validUntil: "-", signerName: "Signer")
        let data = ReportBuilder.makeQuotationPDF(title: "Quote", items: items, projects: [project], meta: meta, includeCredit: true)
        return try #require(PDFDocument(data: data))
    }

    @Test(arguments: languages)
    func wrapsBothColumnsBeforeDrawingNextRow(_ language: AppLanguage) throws {
        let phrase = language == .english ? "Conduit installation " : (language == .chinese ? "电缆敷设施工" : "電纜敷設施工")
        let name = "StartA " + String(repeating: phrase, count: 5) + " EndA"
        let notes = "StartB\r\n" + String(repeating: "W", count: 84) + "\nEndB"
        let pdf = try document(language, rows: [(name, notes), ("NextRow", ""), ("LastRow", "")])
        #expect(pdf.pageCount == 1)
        let page = try #require(pdf.page(at: 0))
        func position(_ marker: String) throws -> CGRect {
            let match = try #require(pdf.findString(marker, withOptions: []).first)
            return match.bounds(for: page)
        }
        let next = try position("NextRow")
        for (first, last) in [("StartA", "EndA"), ("StartB", "EndB")] {
            let start = try position(first)
            let end = try position(last)
            #expect(start.minY > end.maxY)
            #expect(end.minY > next.maxY)
        }
        #expect(page.string?.filter { $0 == "W" }.count == 84)
        let last = try position("LastRow")
        #expect(abs(next.midY - last.midY - 24) < 1)
    }

    @Test(arguments: languages)
    func continuesOversizedRowWithoutRepeatingAmounts(_ language: AppLanguage) throws {
        let lines = (0..<124).map { String(format: "Row%03d", $0) }
        let pdf = try document(language, rows: [("LongItem", lines.joined(separator: "\n"))])
        try #require(pdf.pageCount >= 3)
        let header = language == .english ? "Quantity" : (language == .chinese ? "数量" : "數量")
        let headers = pdf.findString(header, withOptions: [])
        let pages = try (0..<pdf.pageCount).map { index in try #require(pdf.page(at: index)) }
        for page in pages {
            let title = try #require(headers.first { $0.pages.contains(page) })
            let entries = pdf.findString("Row", withOptions: []).filter { $0.pages.contains(page) }
            let centers = entries.map { $0.bounds(for: page).midY }.sorted()
            for (lower, upper) in zip(centers, centers.dropFirst()) {
                #expect((11...16).contains(upper - lower))
            }
            #expect(!entries.isEmpty)
            for entry in entries {
                let rect = entry.bounds(for: page)
                #expect(rect.minY >= 36 && rect.maxY < title.bounds(for: page).minY)
            }
        }
        let text = pages.compactMap(\.string).joined()
        #expect(text.matches(of: #/Row[0-9]{3}/#).map { String($0.output) } == lines)
        #expect(pdf.findString("137.00", withOptions: []).count == 1)
        let last = try #require(pages.last)
        let tail = try #require(pdf.findString("Row123", withOptions: []).first)
        let signature = try #require(pdf.findString("Signer", withOptions: []).first)
        let footer = try #require(last.annotations.first { $0.url != nil })
        #expect(tail.pages.contains(last) && signature.pages.contains(last))
        #expect(tail.bounds(for: last).minY > signature.bounds(for: last).maxY)
        #expect(signature.bounds(for: last).minY > footer.bounds.maxY)
        let credits = pdf.findString("App Store", withOptions: [])
        #expect(credits.count == pages.count)
        for page in pages {
            let credit = try #require(credits.first { $0.pages.contains(page) })
            let rect = credit.bounds(for: page)
            let links = page.annotations.filter { $0.url == AppStoreLinks.appStoreURL }
            #expect(links.count == 1)
            let link = try #require(links.first)
            #expect(link.bounds.intersects(rect))
            #expect(page.annotation(at: CGPoint(x: rect.midX, y: rect.midY))?.url == AppStoreLinks.appStoreURL)
            #expect(page.annotation(at: CGPoint(x: rect.midX, y: page.bounds(for: .mediaBox).maxY - rect.midY)) == nil)
        }
    }

    @Test(arguments: languages)
    func movesAnIntactRowWithItsSummary(_ language: AppLanguage) throws {
        var rows = Array(repeating: ("Short", ""), count: 19)
        rows.append(("FinalItem", "FirstPart\nSecondPart\nThirdPart\nFourthPart\nLastPart"))
        let pdf = try document(language, rows: rows)
        try #require(pdf.pageCount == 2)
        let page = try #require(pdf.page(at: 1))
        for marker in ["FinalItem", "FirstPart", "LastPart", "Signer"] {
            let matches = pdf.findString(marker, withOptions: [])
            #expect(matches.count == 1 && matches.first?.pages.contains(page) == true)
        }
        #expect(pdf.findString("Short", withOptions: []).count == 19)
        let total = ReportBuilder.money(8220).filter { !$0.isWhitespace }
        let summary = try #require(page.string).filter { !$0.isWhitespace }
        #expect(summary.components(separatedBy: total).count == 3)
    }

    @Test(arguments: languages)
    func paginatesLongProjectNameBeforeTable(_ language: AppLanguage) throws {
        let name = String(repeating: "Building wing 12 ", count: 420) + "SiteEnd"
        let pdf = try document(language, projectName: name, rows: [("FirstItem", "")])
        #expect(pdf.pageCount > 1)
        let end = try #require(pdf.findString("SiteEnd", withOptions: []).first)
        let item = try #require(pdf.findString("FirstItem", withOptions: []).first)
        let page = try #require(end.pages.first)
        #expect(end.bounds(for: page).minY > 36)
        let itemPage = try #require(item.pages.first)
        #expect(pdf.index(for: itemPage) >= pdf.index(for: page))
        if itemPage == page { #expect(item.bounds(for: page).maxY < end.bounds(for: page).minY) }
    }

    @Test(arguments: languages)
    func settlementRepeatsWrappedHeadingsAboveEveryPageOfRows(_ language: AppLanguage) throws {
        let preferences = UserPreferencesStore.shared
        let key = UserPreferenceKeys.languageCode
        let previous = preferences.string(key)
        defer {
            if previous.isEmpty { preferences.removeObject(for: key) } else { preferences.set(previous, for: key) }
        }
        preferences.set(language.rawValue, for: key)
        let labor = LaborRecord(date: .empty, workers: 1, hours: 1, workloadUnit: .hour, unitRate: 12, workType: "BatchX", note: "")
        let data = LaborRecordExportBuilder.makeSettlementPDF(
            records: Array(repeating: labor, count: 42), projects: [], dateRangeText: "Period"
        )
        let pdf = try #require(PDFDocument(data: data))
        let firstWord = language == .english ? "Advance" : (language == .chinese ? "预支" : "預支")
        let starts = pdf.findString(firstWord, withOptions: [])
        let ends = pdf.findString(language == .english ? "Deduction" : "款", withOptions: [])
        let rows = pdf.findString("BatchX", withOptions: [])
        #expect(rows.count == 42)
        var bodyPages = 0
        for index in 0..<pdf.pageCount {
            let page = try #require(pdf.page(at: index))
            guard let firstRow = rows.filter({ $0.pages.contains(page) }).map({ $0.bounds(for: page).maxY }).max() else { continue }
            bodyPages += 1
            let start = try #require(starts.first { $0.pages.contains(page) })
            let end = try #require(ends.first { $0.pages.contains(page) && $0.bounds(for: page).minY > firstRow })
            #expect(start.bounds(for: page).midY > end.bounds(for: page).midY + 7)
        }
        #expect(bodyPages > 1)
    }

    @Test func oversizedHeadingFlowsOnceAndLeavesRoomForRows() throws {
        let page = CGRect(x: 0, y: 0, width: 250, height: 240)
        let content = page.insetBy(dx: 20, dy: 20)
        let heading = String(repeating: "FullHeading\n", count: 76) + "HeadingEnd"
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var layout = ReportBuilder.QuotationPDFLayout(context: context, content: content, y: content.minY, drawFooter: {})
            layout.drawTable(Array(repeating: ["BodyEntry"], count: 14), columns: [(heading, content.width)], summary: [])
        }
        let pdf = try #require(PDFDocument(data: data))
        #expect((4...20).contains(pdf.pageCount))
        #expect(pdf.findString("FullHeading", withOptions: []).count == 76)
        #expect(pdf.findString("HeadingEnd", withOptions: []).count == 1)
        let rows = pdf.findString("BodyEntry", withOptions: [])
        #expect(rows.count == 14)
        for row in rows {
            let bodyPage = try #require(row.pages.first)
            #expect(bodyPage.string?.contains("#1") == true)
            #expect(row.bounds(for: bodyPage).minY >= 20)
        }
    }
}
