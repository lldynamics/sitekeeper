import Testing
import Foundation
import PDFKit
import UIKit
@testable import sitekeeper

// MARK: - Human-readable formats
extension ReportBuilderTests {
    @Test func makeHTMLReportProducesData() throws {
        let store = makeSampleStore()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        let html = ReportBuilder.makeHTMLReport(snapshot: snapshot, options: ExportContentOptions())
        #expect(!html.isEmpty)
        let text = try #require(String(data: html, encoding: .utf8))
        #expect(text.contains("<table"))
    }

    // MARK: - PDF Export

    @Test func humanReadableExportsShowLocalTimesInsteadOfStoredUTCTimestamps() {
        let projectID = UUID()
        let stored = "2026-10-21 23:30:00Z"
        let local = Formatters.displayDateText(stored)
        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectID, name: "时间项目", location: "", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            projectFinancialRecords: [ProjectFinancialRecord(projectId: projectID, date: BusinessDateValue(legacyText: stored), amount: NumericInputSupport.money("10"))],
            quickNotes: [QuickNote(title: "时间笔记", content: "内容", projectId: projectID, createdAt: BusinessDateValue(legacyText: stored), updatedAt: BusinessDateValue(legacyText: stored))],
            templates: []
        )
        let pdf = pdfText(ReportBuilder.makePDF(snapshot: snapshot, options: ExportContentOptions()))
        let html = String(decoding: ReportBuilder.makeHTMLReport(snapshot: snapshot, options: ExportContentOptions()), as: UTF8.self)
        #expect(local != stored)
        for text in [pdf, html] {
            #expect(text.contains(local))
            #expect(!text.contains(stored))
        }
    }

    @Test func makePDFProducesData() {
        let store = makeSampleStore()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        let pdf = ReportBuilder.makePDF(snapshot: snapshot, options: ExportContentOptions())
        #expect(!pdf.isEmpty)
    }

    @Test func reportBuilderExportsOperationAuditOnlyWhenEnabled() throws {
        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [],
            dailyLogs: [],
            historyRecords: [],
            templates: []
        )
        let auditEntry = OperationAuditEntry(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID(),
            timestamp: Date(timeIntervalSince1970: 1_766_000_000).timeIntervalSince1970,
            action: .import,
            outcome: .failed,
            summary: "导入失败",
            detail: "stage=staging_files",
            source: "BackupView"
        )

        var disabledOptions = ExportContentOptions()
        disabledOptions.operationAuditEntries = [auditEntry]
        let disabledCSV = String(data: ReportBuilder.makeCSV(snapshot: snapshot, options: disabledOptions), encoding: .utf8) ?? ""
        #expect(!disabledCSV.contains("[operation_audit_log]"))

        var options = ExportContentOptions()
        options.includeOperationAuditLogs = true
        options.operationAuditEntries = [auditEntry]

        let csv = String(data: ReportBuilder.makeCSV(snapshot: snapshot, options: options), encoding: .utf8) ?? ""
        #expect(csv.contains("[operation_audit_log]"))
        #expect(csv.contains("\"timestamp\",\"action_key\",\"action_display\",\"outcome_key\",\"outcome_display\",\"summary\",\"detail\",\"source\",\"id\""))
        #expect(csv.contains("stage=staging_files"))

        let html = String(data: ReportBuilder.makeHTMLReport(snapshot: snapshot, options: options), encoding: .utf8) ?? ""
        #expect(html.contains("操作审计日志"))
        #expect(html.contains("BackupView"))

        let pdf = ReportBuilder.makePDF(snapshot: snapshot, options: options)
        let extractedPDFText = pdfText(pdf)
        #expect(extractedPDFText.contains("操作审计日志"))
        #expect(extractedPDFText.contains("stage=staging_files"))
    }

    @Test func focusKeepsEveryShortcutAndPromotesSelectedJob() {
        let defaults = DashboardFocus.standard.order
        #expect(defaults == [.log, .todo, .photo, .book, .note, .scan])
        for focus in DashboardFocus.allCases {
            let order = focus.order
            #expect(Set(defaults).isSubset(of: Set(order)))
            #expect(order.count == Set(order).count)
        }
        #expect(DashboardFocus.finance.order.first == .book)
        #expect(DashboardFocus.quoting.order.first == .quote)
        #expect(DashboardFocus.labor.order.first == .labor)
        #expect(DashboardFocus.tools.order.first == .calculators)
    }

    @Test func fieldReportsKeepEnglishWordsWholeAndPaginateLongRecords() {
        let note = "Finish meeting room wiring tomorrow and verify the lights against the plan."
        let longNote = String(repeating: note + " ", count: 12)
        let chunks = ReportBuilder.paginatedFieldLines([longNote])
        #expect(ReportBuilder.paginatedFieldLines([note + "\n"]) == [note, ""])
        #expect(chunks.joined() == longNote)
        #expect(chunks.allSatisfy { $0.count <= 160 && $0.hasSuffix(" ") })
        let continuous = String(repeating: "施工现场", count: 210)
        let parts = ReportBuilder.paginatedFieldLines([continuous])
        #expect(parts.joined() == continuous)
        #expect(parts.allSatisfy { $0.count <= 160 })
    }

    @Test func samplePaymentIsIsolatedAndReversible() {
        let sample = OnboardingProject()
        #expect(sample.statement.currentOutstanding == 48000)
        #expect(sample.statementWithPayment().currentOutstanding == 38000)
        #expect(sample.statementWithPayment().periodReceived == 10000)
        #expect(sample.statement.currentCumulativePaid == 72000)
        #expect(sample.records.count == 2)
        #expect(pdfText(sample.quotePDF()).contains(ReportBuilder.loc("sample.team")))
    }

    @Test func monthlyLedgerSeparatesMonthsProjectsUnknownAmountsAndCustomerOutput() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 28800))
        let day = BusinessDateValue(legacyText: "2024-02-29")
        let feb = try #require(day.date(in: zone))
        let project = Project(name: "Synthetic", location: "")
        let id = project.id
        let entries: [ProjectFinancialRecord] = [
            .init(projectId: id, date: .init(legacyText: "2024-01-31T16:00:00Z"), direction: .income,
                  category: .collection, amount: 3000),
            .init(projectId: id, date: day, category: .labor, amount: 500),
            .init(projectId: id, date: day, category: .material, amount: 1200),
            .init(projectId: id, date: .empty, amount: 1),
            .init(projectId: id, date: .init(legacyText: "2024-03-01"), amount: 999),
            .init(projectId: UUID(), date: day, amount: 123),
            .init(projectId: id, date: day, amount: 56, status: .draft),
            .init(projectId: id, date: day, amount: 78, status: .archived)
        ]
        let ledger = ProjectLedgerMonth(projectID: id, month: feb, records: entries, timeZone: zone)
        #expect(ledger.period.start.storageText == "2024-02-01")
        #expect(ledger.period.end.storageText == "2024-02-29")
        #expect(ledger.recordCount == 3 && ledger.undatedCount == 1)
        #expect(ledger.totals?.balance == 1300 && ledger.labor == 500 && ledger.materials == 1200)
        let hidden = ReportBuilder.monthlyLedgerLines(ledger, projectName: "A", masked: true)
        #expect(hidden.filter { $0.contains(AppPrivacyMask.placeholder) }.count == 6)
        let internalText = pdfText(ReportBuilder.monthlyLedgerPDF(ledger, projectName: "A"))
        // PDFKit inserts layout spaces after full-width punctuation during extraction.
        func compact(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        let expected = ReportBuilder.monthlyLedgerLines(ledger, projectName: "A", masked: false)
        #expect(compact(internalText) == compact(expected.joined()) + "1/1")
        #expect(compact(internalText).contains(compact(ReportBuilder.loc("month.internal"))))
        let customer = ProjectCustomerStatement(project: project, period: ledger.period, records: entries)
        let customerText = compact(pdfText(ReportBuilder.makeCustomerStatementPDF(customer)))
        #expect(!customerText.contains(compact(ReportBuilder.loc("month.internal"))))
        for cost: MoneyValue in [500, 1200, 1700, 1300] {
            let value = compact(ReportBuilder.fieldReportMoney(cost))
            #expect(compact(internalText).contains(value))
            #expect(!customerText.contains(value))
        }
        let incomplete = entries + [ProjectFinancialRecord(projectId: id, date: day, amount: .empty)]
        #expect(ProjectLedgerMonth(projectID: id, month: feb, records: incomplete, timeZone: zone).totals == nil)
    }

    @Test func quoteFooterRequiresExplicitOptIn() throws {
        let meta = QuotationDocumentMeta(companyName: "Synthetic", companyPhone: "—", companyAddress: "—",
                                         customerName: "A", projectAddress: "—", validUntil: "—", signerName: "B")
        let plain = ReportBuilder.makeQuotationPDF(title: "Quote", items: [], projects: [], meta: meta)
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 48)).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 48))
        }
        let optedIn = ReportBuilder.makeQuotationPDF(title: "Quote", items: [], projects: [],
                                                       meta: meta, includeCredit: true, logo: logo)
        let label = ReportBuilder.loc("quote.credit")
        #expect(!pdfText(plain).contains(label))
        let disabled = try #require(PDFDocument(data: plain)?.page(at: 0))
        #expect(disabled.annotations.allSatisfy { $0.url == nil })
        #expect(pdfText(optedIn).contains(label))
        let page = try #require(PDFDocument(data: optedIn)?.page(at: 0))
        #expect(page.annotations.contains { $0.url?.absoluteString == "https://apps.apple.com/app/id6766023111" })
    }

    // MARK: - Quotation PDF

    @Test func makeQuotationPDFProducesData() {
        let item = QuoteItem(name: "电缆", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("2"), unit: "米", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("0"), projectId: nil)
        let pdf = ReportBuilder.makeQuotationPDF(title: "报价单", items: [item], projects: [])
        #expect(pdf.count > 100)
    }

    @Test func quotationPDFMarksIncompleteAmountsForReview() {
        let item = QuoteItem(name: "Missing price", unitPrice: .empty, quantity: 2, unit: "m", notes: "",
                             taxRate: 0, discountRate: 0)
        let text = pdfText(ReportBuilder.makeQuotationPDF(title: "Quote", items: [item], projects: []))
        #expect(text.contains(ReportBuilder.loc("cost_basis_unknown")))
    }

    @Test func projectPDFsKeepQuoteVersionsAndCostSourcesSeparate() {
        let project = Project(name: "Scope", location: "", contractAmount: 1000, materialCost: 100, laborCost: 200,
                              businessQuoteVersion: "V1")
        let current = QuoteItem(name: "Current", unitPrice: 10, quantity: 2, unit: "项", notes: "", taxRate: 0, discountRate: 0,
                                versionName: "V1", status: .confirmed, projectId: project.id)
        let previous = QuoteItem(name: "Previous", unitPrice: 30, quantity: 2, unit: "项", notes: "", taxRate: 0, discountRate: 0,
                                 versionName: "V2", status: .confirmed, projectId: project.id)
        let records = [ProjectFinancialRecord(projectId: project.id, direction: .expense, amount: 12),
                       ProjectFinancialRecord(projectId: UUID(), direction: .income, category: .collection, amount: 999)]
        let reports = [
            ReportBuilder.makeProjectArchiveReportPDF(project: project, materials: [], quotes: [current, previous], labor: [],
                                                      logs: [], tasks: [], todos: [], financialRecords: records),
            ReportBuilder.makeProjectPackagePDF(project: project, materials: [], quotes: [current, previous], labor: [],
                                                logs: [], tasks: [], todos: [], financialRecords: records)
        ]
        let quoteLine = ReportBuilder.locFormat("report_scope_quote_format", "V1", ReportBuilder.money(20), ReportBuilder.money(80))
            .filter { !$0.isWhitespace }
        let costLine = ReportBuilder.locFormat("report_scope_cost_format", ReportBuilder.money(100), ReportBuilder.money(200))
            .filter { !$0.isWhitespace }
        for report in reports {
            let text = pdfText(report).filter { !$0.isWhitespace }
            #expect(text.contains(quoteLine))
            #expect(text.contains(costLine))
            #expect(text.contains(ReportBuilder.money(700).filter { !$0.isWhitespace }))
        }
    }

    @Test func businessPDFPagesRenderVisibleContent() throws {
        let project = Project(name: "Rendering fixture", location: "", contractAmount: 1000,
                              materialCost: 100, laborCost: 200, businessQuoteVersion: "V1")
        let quotes = (0..<45).map { index in
            QuoteItem(name: "Rendering item \(index)", unitPrice: 10, quantity: 2, unit: "m", notes: "",
                      taxRate: 0, discountRate: 0, versionName: "V1", status: .confirmed, projectId: project.id)
        }
        let reports = [
            ReportBuilder.makeQuotationPDF(title: "Rendering quote", items: quotes, projects: [project]),
            ReportBuilder.makeProjectArchiveReportPDF(project: project, materials: [], quotes: quotes, labor: [],
                                                      logs: [], tasks: [], todos: []),
            ReportBuilder.makeProjectPackagePDF(project: project, materials: [], quotes: quotes, labor: [],
                                                logs: [], tasks: [], todos: [])
        ]
        for (index, data) in reports.enumerated() {
            let document = try #require(PDFDocument(data: data))
            #expect(document.pageCount > 0)
            if index == 0 { #expect(document.pageCount > 1) }
            for pageIndex in 0..<document.pageCount {
                let page = try #require(document.page(at: pageIndex))
                let image = try #require(page.thumbnail(of: CGSize(width: 300, height: 420), for: .mediaBox).cgImage)
                #expect(darkPixelCount(in: image) > 20, "Report \(index), page \(pageIndex) should render visible content")
            }
        }
    }

    @Test func projectPackageTablesFitInsidePageMargins() throws {
        let project = Project(name: "Margins", location: "", businessQuoteVersion: "V1")
        let quotes = (0..<48).map { index in
            QuoteItem(name: "Cable \(index)", unitPrice: 10, quantity: 2, unit: "m", notes: "Installed",
                      taxRate: 0, discountRate: 0, versionName: "V1", status: .confirmed, projectId: project.id)
        }
        let records = [ProjectFinancialRecord(projectId: project.id, direction: .income,
                                              category: .collection, amount: 1200, counterparty: "Customer",
                                              invoiceNumber: "RC-001", note: "Payment")]
        let data = ReportBuilder.makeProjectPackagePDF(project: project, materials: [], quotes: quotes, labor: [],
                                                       logs: [], tasks: [], todos: [], financialRecords: records)
        let document = try #require(PDFDocument(data: data))
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
        let quotePages = pages.filter { $0.string?.contains("Cable ") == true }
        let financePages = pages.filter { $0.string?.contains("RC-001") == true }
        #expect(quotePages.count >= 2)
        #expect(financePages.count == 1)
        for (section, matching) in [("quotation", quotePages), ("finance", financePages)] {
            for page in matching {
                let image = try #require(page.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox).cgImage)
                let marginPixels = max(1, Int(CGFloat(image.width) * 32 / 595))
                #expect(darkPixelCount(in: image) > 20)
                #expect(darkPixelCount(in: image, rightMargin: marginPixels) == 0,
                        "The \(section) page must leave a clear right margin for printing.")
            }
        }
    }

    private func darkPixelCount(in image: CGImage, rightMargin: Int? = nil) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let values = buffer.bindMemory(to: UInt8.self)
            return stride(from: 0, to: values.count, by: 4).reduce(into: 0) { count, offset in
                if let rightMargin, (offset / 4) % width < max(0, width - rightMargin) { return }
                if values[offset] < 225 && values[offset + 1] < 225 && values[offset + 2] < 225 { count += 1 }
            }
        }
    }

    // MARK: - Daily Logs In Full PDF

    @Test func makeFullPDFWithDailyLogsProducesData() {
        let store = makeSampleStore()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        var options = ExportContentOptions()
        options.includeDailyLogs = true

        let pdf = ReportBuilder.makePDF(snapshot: snapshot, options: options)
        #expect(!pdf.isEmpty)
    }

    // MARK: - Quote calculations

    @Test func quoteLineTotalEmptyValues() {
        let item = QuoteItem(name: "", unitPrice: NumericInputSupport.money(""), quantity: NumericInputSupport.quantity(""), unit: "", notes: "", taxRate: NumericInputSupport.quantity(""), discountRate: NumericInputSupport.quantity(""), projectId: nil)
        #expect(ReportBuilder.quoteLineTotal(item) == 0)
    }

    @Test func quoteGrandTotalWithTaxAndDiscount() {
        let item = QuoteItem(name: "配电箱", unitPrice: NumericInputSupport.money("500"), quantity: NumericInputSupport.quantity("3"), unit: "台", notes: "", taxRate: NumericInputSupport.quantity("13"), discountRate: NumericInputSupport.quantity("5"), projectId: nil)
        let grand = ReportBuilder.quoteGrandTotal(item)
        #expect(grand == 1620)
    }

    @Test func csvEscaping() {
        let result = ReportBuilder.csv(["hello", "contains,comma", "normal"])
        #expect(result.contains("\"contains,comma\""))
    }

    // MARK: - 不串项目测试

    @Test func csvIncludesProjectIdsForTraceability() {
        let store = DataStore()
        let p1 = Project(name: "项目A", location: "地址A", status: .active)
        let p2 = Project(name: "项目B", location: "地址B", status: .active)
        store.replaceProjects([p1, p2])
        store.replaceMaterialItems([
            MaterialItem(name: "水泥", quantity: NumericInputSupport.quantity("10"), unit: "吨", unitPrice: NumericInputSupport.money("300"), projectId: p1.id),
            MaterialItem(name: "钢筋", quantity: NumericInputSupport.quantity("5"), unit: "吨", unitPrice: NumericInputSupport.money("4000"), projectId: p2.id)
        ])
        store.replaceQuickNotes([
            QuickNote(title: "笔记A", content: "项目A备注", projectId: p1.id),
            QuickNote(title: "笔记B", content: "项目B备注", projectId: p2.id)
        ])
        store.replaceProjectContacts([
            ProjectContact(projectId: p1.id, name: "张三", role: .owner, phone: "13800138000"),
            ProjectContact(projectId: p2.id, name: "李四", role: .team, phone: "13900139000")
        ])
        store.replaceProjectFinancialRecords([
            ProjectFinancialRecord(
                projectId: p1.id,
                date: .empty,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("1000"),
                counterparty: "客户A"
            ),
            ProjectFinancialRecord(
                projectId: p2.id,
                date: .empty,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("2000"),
                counterparty: "客户B"
            )
        ])

        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: ExportContentOptions())
        let text = String(data: csv, encoding: .utf8) ?? ""

        #expect(text.contains("水泥"))
        #expect(text.contains("钢筋"))
        #expect(text.contains("笔记A"))
        #expect(text.contains("笔记B"))
        #expect(text.contains("张三"))
        #expect(text.contains("李四"))
        #expect(text.contains("project_id"))
        #expect(!text.contains("项目ID"))
        #expect(text.contains(p1.id.uuidString))
        #expect(text.contains(p2.id.uuidString))
    }
}
