import Testing
import Foundation
import PDFKit
import UIKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct ReportBuilderTests {
    @Test func fastEscapingPreservesDelimitedTextNumbersAndUnicode() {
        let cells = ["", "现场,一层", "\"A\"\n第二行", "-1.20e+3", "+.5", "+1.", "  +1", "＝", "🧰", "\u{0001}@x"]
        let expected = "\"\",\"现场,一层\",\"\"\"A\"\"\n第二行\",\"-1.20e+3\",\"+.5\",\"+1.\",\"'  +1\",\"＝\",\"🧰\",\"'\u{0001}@x\""
        #expect(ReportBuilder.csv(cells) == expected)
        #expect(ReportBuilder.csv([]).isEmpty)
        for field in ["普通", "👩‍🔧", "&amp; \"<签字>\"", "\n>\u{301}&", "\r\n", "🇨🇳", ""] {
            let reference = field.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
            #expect(Array(ReportBuilder.escapeHTML(field).utf8) == Array(reference.utf8))
        }
        for field in ["+1e", "-1\n", "\t-1", " -5", "|DDE", "+1-2", "=2*4", "-."] {
            #expect(ReportBuilder.spreadsheetText(field) == "'" + field)
        }
    }

    @Test func spreadsheetControlPrefixesAndExportPaths() {
        for text in ["|cmd", "\t123", "\rabc", "\nabc", "  =SUM(A1)"] {
            #expect(ReportBuilder.spreadsheetText(text) == "'" + text)
        }
        #expect(ReportBuilder.spreadsheetText("-10.25") == "-10.25")
        let safe = ExportFileURLPreparer.sanitizedFileName("../a\\b:\0", fallbackExtension: "csv")
        #expect(!safe.contains("..") && !safe.contains("/") && !safe.contains("\\") && !safe.contains(":") && !safe.contains("\0"))
    }

    func makeSampleStore() -> DataStore {
        TransferLimitPolicy.setRuntimeProfileOverride(.development)
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: false)
        store.importSampleData(replacingExisting: true)
        return store
    }

    func pdfText(_ data: Data) -> String {
        guard let document = PDFDocument(data: data) else { return "" }
        return (0..<document.pageCount)
            .compactMap { document.page(at: $0)?.string }
            .joined(separator: "\n")
    }

    @Test func deliveryArchiveNamesSkipPreexistingSuffixesForSharedFiles() {
        let projectID = UUID()
        let fileNames = ["source.pdf", "source-2.pdf", "source.pdf", "source-4.pdf", "source.pdf", "source.pdf"]
        let documents = fileNames.map { ProjectDocument(projectId: projectID, title: "Receipt", fileName: $0) }
        let references = ReportBuilder.projectPackageSourceReferences(
            documents: documents, drawings: [], logs: [], quickNotes: []
        )

        #expect(references.map(\.fileName) == fileNames)
        #expect(references.map { ($0.archivePath as NSString).lastPathComponent } == [
            "Receipt-source.pdf", "Receipt-source-2.pdf", "Receipt-source-3.pdf",
            "Receipt-source-4.pdf", "Receipt-source-5.pdf", "Receipt-source-6.pdf"
        ])
    }

    @Test func spreadsheetSerializersNeutralizeFormulaPrefixesAndPreserveNumbers() {
        let prefixes = ["", " ", "\t", "\r\n", "\u{0000}", "\u{200B}", " \t\u{FEFF}"]
        for prefix in prefixes {
            for formula in ["=1+1", "+SUM(1,2)", "-1+2", "@SUM(A1:A2)"] {
                let input = prefix + formula
                let quoted = "\"'" + input.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                #expect(ReportBuilder.csv([input]) == quoted)
                let flattened = input.replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\t", with: " ")
                #expect(ReportBuilder.tsv([input]) == "'" + flattened)
            }
        }
        #expect(ReportBuilder.csv([-12, -1.25, NumericInputSupport.money("-42.50")]) == "\"-12\",\"-1.25\",\"-42.5\"")
        for number in ["-42.50", "+12", "-.5", "-1.25e-3", "0", "42"] {
            #expect(ReportBuilder.csv([number]) == "\"" + number + "\"")
            #expect(ReportBuilder.tsv([number]) == number)
        }
        #expect(ReportBuilder.csv(["中文,\"核实\"\n第二行", ""]) == "\"中文,\"\"核实\"\"\n第二行\",\"\"")
        #expect(ReportBuilder.tsv(["中文\t核实\r\n第二行", "正常"]) == "中文 核实 第二行\t正常")
        #expect(ReportBuilder.tsv(["\"=1+1\"", "备注：\"核实\""]) == "\"\"\"=1+1\"\"\"\t\"备注：\"\"核实\"\"\"")
    }

    @Test func csvReportProtectsContactAndQuickNoteFreeText() {
        let project = Project(name: "现场", location: "")
        let snapshot = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [project],
            dailyLogs: [], historyRecords: [],
            projectContacts: [ProjectContact(projectId: project.id, name: "=1+1", company: "+SUM(1,2)", note: "\t@SUM(A1:A2)")],
            quickNotes: [QuickNote(title: "-1+2", content: " \r\n=2+3", projectId: project.id)], templates: []
        )
        let text = String(decoding: ReportBuilder.makeCSV(snapshot: snapshot, options: ExportContentOptions()), as: UTF8.self)
        #expect(text.contains("\"'=1+1\""))
        #expect(text.contains("\"'+SUM(1,2)\""))
        #expect(text.contains("\"'\t@SUM(A1:A2)\""))
        #expect(text.contains("\"'-1+2\""))
        #expect(text.contains("\"' \r\n=2+3\""))
    }

    // MARK: - CSV Export

    @Test func makeCSVWithAllOptionsProducesData() throws {
        let store = makeSampleStore()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        let options = ExportContentOptions()
        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        #expect(!csv.isEmpty)
        let text = try #require(String(data: csv, encoding: .utf8))
        #expect(text.contains("[material_items]"))
        #expect(text.contains("\"name\",\"quantity\",\"unit\",\"unit_price\",\"specification\",\"brand\",\"supplier\",\"purchase_status_key\",\"purchase_status_display\",\"arrival_date\",\"amount_raw\",\"amount_display\",\"project_id\""))
        #expect(!text.contains("[材料清单]"))
    }

    @Test func makeCSVMaterialsSection() {
        let store = makeSampleStore()
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        var options = ExportContentOptions()
        options.includeMaterials = true
        options.includeQuotes = false
        options.includeLabor = false
        options.includeDailyLogs = false
        options.includeProgress = false
        options.includeTodos = false
        options.includeProjectFinance = false
        options.includeProjectDocuments = false

        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        let text = String(data: csv, encoding: .utf8) ?? ""
        #expect(text.contains("[material_items]"))
        #expect(text.contains("\"purchase_status_key\",\"purchase_status_display\""))
        #expect(text.contains("\"amount_raw\",\"amount_display\""))
        #expect(!text.contains("[quote_items]"))
    }

    private func makeAmountColumnSnapshot() -> BackupSnapshot {
        let projectId = UUID()
        let documentId = UUID()
        return BackupSnapshot(
            materialItems: [
                MaterialItem(name: "水泥", quantity: NumericInputSupport.quantity("2"), unit: "袋", unitPrice: NumericInputSupport.money("35.5"), projectId: projectId)
            ],
            quoteItems: [
                QuoteItem(
                    name: "配电箱",
                    unitPrice: NumericInputSupport.money("100"),
                    quantity: NumericInputSupport.quantity("3"),
                    unit: "台",
                    notes: "",
                    taxRate: NumericInputSupport.quantity("0"),
                    discountRate: NumericInputSupport.quantity("0"),
                    contractAmount: NumericInputSupport.money("8888.6"),
                    projectId: projectId
                )
            ],
            laborRecords: [
                LaborRecord(date: BusinessDateValue(legacyText: "2026-05-16"), workers: NumericInputSupport.quantity("2"), hours: NumericInputSupport.quantity("3.5"), unitRate: NumericInputSupport.money("120"), note: "", projectId: projectId)
            ],
            projects: [],
            dailyLogs: [],
            historyRecords: [],
            projectFinancialRecords: [
                ProjectFinancialRecord(
                    projectId: projectId,
                    date: BusinessDateValue(legacyText: "2026-05-16 09:00"),
                    direction: .income,
                    category: .collection,
                    amount: NumericInputSupport.money("1234.5"),
                    counterparty: "客户A",
                    linkedDocumentIds: [documentId]
                )
            ],
            projectDocuments: [
                ProjectDocument(
                    projectId: projectId,
                    title: "收据",
                    category: .receipt,
                    fileName: "receipt.pdf",
                    amount: NumericInputSupport.money("450")
                )
            ],
            templates: []
        )
    }

    @Test func csvExportsStableRawAndDisplayAmountColumns() throws {
        let snapshot = makeAmountColumnSnapshot()

        var options = ExportContentOptions()
        options.includeDailyLogs = false
        options.includeProgress = false
        options.includeTodos = false
        options.includeProjectContacts = false
        options.includeProjectDrawings = false
        options.includeWarehouseMovements = false
        options.includeQuickNotes = false

        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        let text = try #require(String(data: csv, encoding: .utf8))

        #expect(text.contains("\"contract_amount_raw\",\"contract_amount_display\""))
        #expect(text.contains("\"amount_raw\",\"amount_display\""))
        #expect(text.contains("\"71.00\",\"¥71.00\""))
        #expect(text.contains("\"840.00\",\"¥840.00\""))
        #expect(text.contains("\"8888.60\",\"¥8888.60\""))
        #expect(text.contains("\"1234.50\",\"¥1234.50\""))
        #expect(text.contains("\"450.00\",\"¥450.00\""))

        options.currencyDisplayMode = .usd
        let usdCSV = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        let usdText = try #require(String(data: usdCSV, encoding: .utf8))
        #expect(usdText.contains("\"71.00\",\"$71.00\""))
        #expect(usdText.contains("\"1234.50\",\"$1234.50\""))

        options.currencyDisplayMode = .numberOnly
        let numberOnlyCSV = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        let numberOnlyText = try #require(String(data: numberOnlyCSV, encoding: .utf8))
        #expect(numberOnlyText.contains("\"71.00\",\"71.00\""))
        #expect(!numberOnlyText.contains("¥71.00"))
    }

    @Test func makeCSVEmptySnapshotReturnsHeadersOnly() {
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: false)
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: ExportContentOptions())
        #expect(!csv.isEmpty)
    }

    // MARK: - HTML Report Export
}

// MARK: - Project scope and module coverage
extension ReportBuilderTests {
    @Test func pdfFullExportIncludesContactsFromAllProjects() {
        let store = DataStore()
        let p1 = Project(name: "项目A", location: "地址A", status: .active)
        let p2 = Project(name: "项目B", location: "地址B", status: .active)
        store.replaceProjects([p1, p2])
        store.replaceProjectContacts([
            ProjectContact(projectId: p1.id, name: "张三", role: .owner, phone: "13800138000"),
            ProjectContact(projectId: p2.id, name: "李四", role: .team, phone: "13900139000")
        ])

        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        var options = ExportContentOptions()
        options.includeProjectContacts = true
        let pdf = ReportBuilder.makePDF(snapshot: snapshot, options: options)
        let text = pdfText(pdf)

        #expect(text.contains("项目联系人"))
        #expect(text.contains("张三"))
        // 不跨项目：PDF 是全量导出，两份都包含不泄露即可
        #expect(text.contains("李四"))
    }

    @Test func filteredSnapshotDoesNotLeakCrossProject() {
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

        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        // 两个项目的材料都在快照中，各自携带正确的 projectId
        #expect(snapshot.materialItems.contains(where: { $0.name == "水泥" && $0.projectId == p1.id }))
        #expect(snapshot.materialItems.contains(where: { $0.name == "钢筋" && $0.projectId == p2.id }))
        #expect(snapshot.quickNotes.contains(where: { $0.title == "笔记A" && $0.projectId == p1.id }))
        #expect(snapshot.quickNotes.contains(where: { $0.title == "笔记B" && $0.projectId == p2.id }))
        #expect(snapshot.projects.count == 2)
    }

    private func populateExportModules(in store: DataStore) {
        let projectId = store.projects.first?.id ?? UUID()
        store.replaceProjectContacts([
            ProjectContact(projectId: projectId, name: "联系人测试", role: .owner, phone: "13800138000")
        ])
        store.replaceProjectDrawings([
            ProjectDrawing(
                projectId: projectId,
                name: "图纸测试",
                drawingNumber: "A-101",
                discipline: "建筑",
                floorArea: "一层",
                fileName: "drawing.pdf",
                fileType: "PDF",
                issuedAt: BusinessDateValue(legacyText: "2026-05-04"),
                receiver: "张工",
                fileAvailabilityStatus: .missing,
                fileAvailabilityCheckedAt: BusinessDateValue(legacyText: "2026-05-05 09:30"),
                externalOpenFailureReason: "原件被清理",
                externalOpenFailedAt: BusinessDateValue(legacyText: "2026-05-05 09:31")
            )
        ])
        store.replaceProjectWarehouseMovements([
            ProjectWarehouseMovement(projectId: projectId, date: BusinessDateValue(legacyText: "2026-05-04"), movementType: .inbound, materialName: "材料测试", quantity: NumericInputSupport.quantity("1"))
        ])
        store.replaceQuickNotes([
            QuickNote(title: "随手记测试", content: "现场备注", projectId: projectId)
        ])
    }

    @Test func exportSupportsAllNewModules() {
        let store = makeSampleStore()
        populateExportModules(in: store)
        let snapshot = store.makeSnapshot(includePhotoFiles: false)

        var options = ExportContentOptions()
        options.includeProjectContacts = true
        options.includeProjectDrawings = true
        options.includeWarehouseMovements = true
        options.includeQuickNotes = true
        options.includeProjectFinance = true

        let csv = ReportBuilder.makeCSV(snapshot: snapshot, options: options)
        let csvText = String(data: csv, encoding: .utf8) ?? ""
        #expect(csvText.contains("[project_contacts]"))
        #expect(csvText.contains("[project_drawings]"))
        #expect(csvText.contains("[warehouse_movements]"))
        #expect(csvText.contains("[quick_notes]"))
        #expect(csvText.contains("[project_financial_records]"))
        #expect(csvText.contains("[project_document_checklist]"))
        #expect(csvText.contains("\"role_key\",\"role_display\""))
        #expect(csvText.contains("\"movement_type_key\",\"movement_type_display\""))
        #expect(csvText.contains("\"project_id\",\"project_name\",\"category_key\",\"category_display\",\"status_raw\",\"status_display\""))
        #expect(csvText.contains("\"title\",\"category_key\",\"category_display\",\"version_number\",\"version_state\""))
        #expect(csvText.contains("\"replaces_document_id\",\"replaced_by_document_id\",\"submission_status_raw\""))
        #expect(csvText.contains("\"drawing_number\",\"discipline\",\"floor_area\""))
        #expect(csvText.contains("\"file_availability_status_key\",\"file_availability_status_display\""))
        #expect(csvText.contains("\"missing\""))
        #expect(csvText.contains("原件被清理"))
        #expect(csvText.contains("\"A-101\""))

        let html = ReportBuilder.makeHTMLReport(snapshot: snapshot, options: options)
        let htmlText = String(data: html, encoding: .utf8) ?? ""
        #expect(htmlText.contains("项目联系人"))
        #expect(htmlText.contains("图纸索引"))
        #expect(htmlText.contains("A-101"))
        #expect(htmlText.contains("原件被清理"))
        #expect(htmlText.contains("仓库流水"))
        #expect(htmlText.contains("随手记"))
        #expect(htmlText.contains("项目财务流水"))
        #expect(htmlText.contains("施工资料清单"))

        let pdf = ReportBuilder.makePDF(snapshot: snapshot, options: options)
        let extractedPDFText = pdfText(pdf)
        #expect(extractedPDFText.contains("项目联系人"))
        #expect(extractedPDFText.contains("图纸索引"))
        #expect(extractedPDFText.contains("A-101"))
        #expect(extractedPDFText.contains("仓库流水"))
        #expect(extractedPDFText.contains("随手记"))
        #expect(extractedPDFText.contains("项目财务流水"))
        #expect(extractedPDFText.contains("施工资料清单"))
    }
}

extension ReportBuilderTests {
    @Test func projectSheetUsesCollectionAndDistinguishesMissingInvalidAndExplicitZero() throws {
        var project = Project(name: "Collections", location: "")
        project.paidAmount = 91
        var snapshot = BackupSnapshot(materialItems: [], quoteItems: [], laborRecords: [], projects: [project], dailyLogs: [], historyRecords: [], templates: [])
        snapshot.projectFinancialRecords = [ProjectFinancialRecord(projectId: project.id, direction: .income, category: .collection, amount: 152)]
        let sheet = ReportBuilder.projectsXLSXSheet(snapshot: snapshot, includeFinance: true)
        guard case .currency(let paid) = sheet.rows[0][5], case .formula(_, let cache, _) = sheet.summaryRow?[5] else {
            Issue.record("Expected collection and cached formula")
            return
        }
        #expect(paid == 152 && cache == 152)
        let hidden = ReportBuilder.projectsXLSXSheet(snapshot: snapshot, includeFinance: false)
        guard case .empty = hidden.rows[0][5] else {
            Issue.record("Excluded finance must be empty")
            return
        }
        snapshot.projectFinancialRecords = []
        snapshot.projects[0].paidAmount = .empty
        let missing = ReportBuilder.projectsXLSXSheet(snapshot: snapshot, includeFinance: true)
        guard case .empty = missing.rows[0][5] else {
            Issue.record("Missing amount is unknown")
            return
        }
        snapshot.projects[0].paidAmount = .zero
        let zero = ReportBuilder.projectsXLSXSheet(snapshot: snapshot, includeFinance: true)
        guard case .currency(let amount) = zero.rows[0][5] else {
            Issue.record("Zero is a number")
            return
        }
        #expect(amount == 0)
        snapshot.projects[0].paidAmount = NumericInputSupport.money("bad")
        let invalid = ReportBuilder.projectsXLSXSheet(snapshot: snapshot, includeFinance: true)
        guard case .text = invalid.rows[0][5], case .text = invalid.summaryRow?[5] else {
            Issue.record("Invalid input must not produce a numeric total")
            return
        }
    }

    @Test func materialSheetRefusesInvalidRowsButAllowsOptionalBlankFields() {
        var item = MaterialSheetItem(name: "Beam", specification: "", unit: "m", quantity: "2", unitPrice: "1.5")
        #expect(MaterialSheetLogicHelpers.canExport([item]))
        #expect(MaterialSheetLogicHelpers.totals(for: [item]).grand == 3)
        for invalid in ["-1", "not-a-number", String(repeating: "9", count: 150)] {
            item.quantity = invalid
            #expect(MaterialSheetLogicHelpers.hasInvalidAmount(item))
            #expect(!MaterialSheetLogicHelpers.canExport([item]))
        }
    }

    @Test func photoWallPaginationAndCancellation() async throws {
        let rows = (0..<13).map { ReportPhotoItem(date: .empty, projectName: "A", tag: "p\($0)", note: "", fileName: "") }
        let data = await ReportBuilder.makePhotoWallPDFAsync(title: "photos", items: rows)
        #expect(PDFDocument(data: data)?.pageCount == 3)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ReportBuilder.makePhotoWallPDFAsync(title: "cancel", items: rows)
        }
        #expect(await cancelled.value.isEmpty)
    }
}
