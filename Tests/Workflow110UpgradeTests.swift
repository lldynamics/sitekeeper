import Foundation
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

struct Workflow110UpgradeTests {
    @Test func quoteItemSectionNameIsBackwardCompatibleAndOmitsWhenEmpty() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "水电改造",
          "unitPrice": "120",
          "quantity": "10",
          "unit": "米",
          "notes": "",
          "taxRate": "0",
          "discountRate": "0",
          "versionName": "V1",
          "status": "草稿"
        }
        """
        let decoded = try JSONDecoder().decode(QuoteItem.self, from: Data(legacyJSON.utf8))
        #expect(decoded.sectionName.isEmpty)

        let encodedEmpty = try JSONEncoder().encode(decoded)
        let emptyDict = try #require(JSONSerialization.jsonObject(with: encodedEmpty) as? [String: Any])
        #expect(emptyDict["sectionName"] == nil)

        var withSection = decoded
        withSection.sectionName = "水电工程"
        let encodedSection = try JSONEncoder().encode(withSection)
        let roundTripped = try JSONDecoder().decode(QuoteItem.self, from: encodedSection)
        #expect(roundTripped.sectionName == "水电工程")
    }

    @Test func quotationPDFRendersSectionsSubtotalsTermsAndBankDetails() throws {
        let project = Project(name: "锦绣花园精装", location: "上海")
        let items = [
            QuoteItem(
                name: "强电布管", unitPrice: NumericInputSupport.money("60"),
                quantity: NumericInputSupport.quantity("10"), unit: "米",
                notes: "", taxRate: .zero, discountRate: .zero,
                projectId: project.id, sectionName: "水电工程"
            ),
            QuoteItem(
                name: "地砖铺贴", unitPrice: NumericInputSupport.money("100"),
                quantity: NumericInputSupport.quantity("20"), unit: "㎡",
                notes: "", taxRate: .zero, discountRate: .zero,
                projectId: project.id, sectionName: "泥瓦工程"
            )
        ]
        let meta = QuotationDocumentMeta(
            companyName: "明远装饰工程有限公司", companyPhone: "13800138000",
            companyAddress: "上海市静安区", customerName: "陈先生",
            projectAddress: "锦绣花园 8 号楼", validUntil: "2026-12-31",
            signerName: "王经理",
            termsText: "开工预付 30 percent，竣工验收合格付清尾款。",
            bankAccountInfo: "招商银行上海分行 6225880011223344"
        )
        let pdfData = ReportBuilder.makeQuotationPDF(title: "报价单", items: items, projects: [project], meta: meta)
        let doc = try #require(PDFDocument(data: pdfData))
        let rawText = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
        let normalized = rawText.components(separatedBy: .whitespacesAndNewlines).joined()

        #expect(normalized.contains("【水电工程】"))
        #expect(normalized.contains("【泥瓦工程】"))
        #expect(normalized.contains("600.00"))
        #expect(normalized.contains("2,000.00"))
        #expect(normalized.contains("6225880011223344"))
        #expect(normalized.contains("开工预付"))
    }

    @Test func quotationSpreadsheetImporterParsesCSVAndSkipsInvalidRows() {
        let csv = "\u{FEFF}分部,名称,单位,数量,单价,税率,折扣,备注\n"
            + "水电工程,\"强电布管,含暗盒\",米,100,65.5,3,5,国标材料\n"
            + "泥瓦工程,墙砖铺贴,㎡,bad_qty,90,0,0,\n"
            + "木作工程,,项,2,300,0,0,缺名称\n"
            + "油漆工程,乳胶漆两遍,㎡,80,¥42,0,0,立邦\n"

        let preview = QuotationSpreadsheetImporter.parse(csv)
        #expect(preview.detectedHeader)
        #expect(preview.validRows.count == 2)
        #expect(preview.skippedRows.count == 2)
        #expect(preview.validRows[0].sectionName == "水电工程")
        #expect(preview.validRows[0].name == "强电布管,含暗盒")
        #expect(preview.validRows[0].unitPrice == NumericInputSupport.money("65.5"))
        #expect(preview.validRows[1].unitPrice == NumericInputSupport.money("42"))

        let projectID = UUID()
        let quoteItems = QuotationSpreadsheetImporter.makeQuoteItems(
            from: preview.validRows, projectId: projectID, versionName: "V2", status: .sent
        )
        #expect(quoteItems.count == 2)
        #expect(quoteItems[0].projectId == projectID)
        #expect(quoteItems[0].sectionName == "水电工程")
        #expect(quoteItems[0].versionName == "V2")
    }

    @Test func quotationMarginEstimateComputesProfitAndRate() throws {
        let project = Project(name: "成本试算项目", location: "杭州")
        let materials = [
            MaterialItem(
                name: "电线", quantity: NumericInputSupport.quantity("10"), unit: "卷",
                unitPrice: NumericInputSupport.money("200"), projectId: project.id
            )
        ]
        let day = try #require(CalendarDay(year: 2026, month: 5, day: 1))
        let labor = [
            LaborRecord(
                date: .day(day), workers: NumericInputSupport.quantity("2"),
                hours: NumericInputSupport.quantity("5"), workloadUnit: .workday,
                unitRate: NumericInputSupport.money("300"), note: "", projectId: project.id
            )
        ]
        let costBasis = ProjectCostBasisMetrics.summary(project: project, materials: materials, labor: labor, records: [])
        let estimate = QuotationMarginEstimate(quoteTotal: NumericInputSupport.money("10000"), costBasis: costBasis)
        #expect(estimate.materialCost == NumericInputSupport.money("2000"))
        #expect(estimate.laborCost == NumericInputSupport.money("3000"))
        #expect(estimate.estimatedTotalCost == NumericInputSupport.money("5000"))
        #expect(estimate.estimatedGrossProfit == NumericInputSupport.money("5000"))
        #expect(estimate.estimatedMarginPercent == Decimal(50))
    }
}

extension Workflow110UpgradeTests {
    @Test func projectHandoffSlicesSingleProjectAndBlocksOverwriteImport() throws {
        let fixture = makeHandoffFixture()
        let sliced = try #require(
            ProjectHandoffPackageService.makeProjectSnapshot(projectID: fixture.projectA.id, from: fixture.full)
        )
        #expect(sliced.projects.map(\.id) == [fixture.projectA.id])
        #expect(sliced.materialItems.count == 1)
        #expect(sliced.siteTodos.map(\.id) == [fixture.todoA.id])
        #expect(sliced.projectContacts.count == 1)
        #expect(sliced.projectContacts[0].projectId == fixture.projectA.id)
        #expect(sliced.projectContacts[0].relatedProjectIds.isEmpty)
        #expect(sliced.constructionMethods.map(\.id) == [fixture.usedMethod.id])
        #expect(sliced.templates.isEmpty)
        #expect(sliced.projectDrawings[0].pdfWorkspace?.issuePins.map(\.todoID) == [fixture.todoA.id])

        let archive = try BackupArchiveService.makeArchive(
            from: sliced, progress: nil, shouldCancel: nil,
            temporaryFilePrefix: "test-handoff", cloudBackupScope: .partial
        )
        defer { ExportFileURLPreparer.cleanup(fileURL: archive.fileURL) }

        let preview = try BackupArchiveService.previewBackup(from: archive.fileURL)
        #expect(!preview.allowsReplacement)

        let summaryNew = try #require(
            ProjectHandoffPackageService.inspectHandoffSummary(preview: preview, localProjects: [fixture.projectB])
        )
        #expect(summaryNew.projectID == fixture.projectA.id)
        #expect(!summaryNew.existsLocally)

        let summaryExisting = try #require(
            ProjectHandoffPackageService.inspectHandoffSummary(preview: preview, localProjects: [fixture.projectA])
        )
        #expect(summaryExisting.existsLocally)
    }

    @Test func pdfBlueprintScaleMathAndAnnotatedPDFExport() throws {
        let scale = makeBlueprintTestScale()
        let length = try #require(scale.polylineLengthMeters([
            PDFNormalizedPoint(x: 0.1, y: 0.1), PDFNormalizedPoint(x: 0.35, y: 0.1)
        ]))
        #expect(abs(length - 5.0) < 0.0001)

        let rectPoints = [
            PDFNormalizedPoint(x: 0.1, y: 0.2), PDFNormalizedPoint(x: 0.3, y: 0.2),
            PDFNormalizedPoint(x: 0.3, y: 0.4), PDFNormalizedPoint(x: 0.1, y: 0.4)
        ]
        let area = try #require(scale.polygonAreaSquareMeters(rectPoints))
        #expect(abs(area - 8.0) < 0.0001)

        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("blueprint-src-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        let baseData = makeBlankPDF(size: CGSize(width: 1000, height: 500))
        try baseData.write(to: sourceURL, options: .atomic)

        let workspace = makeBlueprintWorkspace(scale: scale, rectPoints: rectPoints)
        let exportedData = try #require(PDFBlueprintRenderer.exportAnnotatedPDF(sourceURL: sourceURL, workspace: workspace))
        let exportedDoc = try #require(PDFDocument(data: exportedData))
        #expect(exportedDoc.pageCount == 1)
        let text = exportedDoc.page(at: 0)?.string ?? ""
        #expect(text.contains("5.00 m"))
        #expect(text.contains("8.00 m²"))
        #expect(text.contains("管井漏水"))
        #expect(try Data(contentsOf: sourceURL) == baseData)
    }

    @Test func pdfWorkspaceValidationAndCloudStripping() throws {
        let projectID = UUID()
        let dupID = UUID()
        var drawing = ProjectDrawing(projectId: projectID, name: "水电图", fileName: "", fileType: "pdf")
        drawing.pdfWorkspace = PDFBlueprintWorkspace(measurements: [
            PDFBlueprintMeasurement(id: dupID, pageIndex: 0, kind: .distance, points: []),
            PDFBlueprintMeasurement(id: dupID, pageIndex: 0, kind: .area, points: [])
        ])
        let badSnapshot = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [],
            projects: [Project(id: projectID, name: "P1", location: "上海")], dailyLogs: [],
            historyRecords: [], projectDrawings: [drawing], templates: []
        )
        #expect(throws: BackupSnapshotIdentifierError.self) { try badSnapshot.validateRecordIdentifiers() }

        drawing.pdfWorkspace = PDFBlueprintWorkspace(
            measurements: [PDFBlueprintMeasurement(pageIndex: 0, kind: .distance, points: [])]
        )
        let goodSnapshot = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [],
            projects: [Project(id: projectID, name: "P1", location: "上海")], dailyLogs: [],
            historyRecords: [], projectDrawings: [drawing], templates: []
        )
        let noAttach = goodSnapshot.applyingCloudBackupContentOptions(
            CloudBackupContentOptions(
                includeBusinessRecords: true, includeProjectRecords: true,
                includeProjectFilesAndNotes: true, includeKnowledgeBase: false, includeAttachments: false
            )
        )
        #expect(noAttach.projectDrawings[0].pdfWorkspace == nil)
    }

    @Test @MainActor func batchReceiptQueueDuplicateDetectionAndAtomicPosting() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-batch-ocr-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DataStore(storageDirectory: tempDir)
        await store.awaitInitialLoad()
        let project = Project(name: "测试批量票据项目", location: "南京")
        store.appendProject(project)
        let day = try #require(CalendarDay(year: 2026, month: 6, day: 10))
        store.appendProjectFinancialRecord(ProjectFinancialRecord(
            projectId: project.id, date: .day(day), direction: .expense, category: .invoice,
            amount: NumericInputSupport.money("880"), counterparty: "金盾建材", invoiceNumber: "INV2026061001"
        ))

        let coordinator = try makePopulatedBatchQueue(in: tempDir)
        defer { coordinator.cleanupStagingFiles() }

        #expect(coordinator.items[0].status == .ready)
        #expect(coordinator.items[0].category == .invoice)
        #expect(!coordinator.duplicateWarnings(for: coordinator.items[0], projectID: project.id, existingRecords: store.projectFinancialRecords).isEmpty)
        #expect(coordinator.duplicateWarnings(for: coordinator.items[1], projectID: project.id, existingRecords: store.projectFinancialRecords).isEmpty)

        coordinator.items[0].isSelectedForPosting = false
        let postedCount = try await coordinator.postSelectedItems(projectID: project.id, store: store)
        #expect(postedCount == 1)
        #expect(coordinator.items[1].status == .saved)

        let postedRecord = try #require(store.projectFinancialRecords.first { $0.invoiceNumber == "INV2026061102" })
        #expect(postedRecord.amount == NumericInputSupport.money("1250.5"))
        let archivedDoc = try #require(store.projectDocuments.first { $0.id == postedRecord.linkedDocumentIds.first })
        #expect(archivedDoc.linkedFinancialRecordId == postedRecord.id)
        #expect(archivedDoc.category == .invoice)
        DataStoreDeferredFileCleanup.projectDocumentFiles([archivedDoc.fileName], summary: "test.cleanup")?.perform()
    }
}

private extension Workflow110UpgradeTests {
    struct HandoffFixture {
        let projectA: Project
        let projectB: Project
        let usedMethod: ConstructionMethod
        let todoA: SiteTodo
        let full: BackupSnapshot
    }

    func makeHandoffFixture() -> HandoffFixture {
        let projectA = Project(name: "A号楼总包", location: "上海")
        let projectB = Project(name: "B号楼改造", location: "苏州")
        let usedMethod = ConstructionMethod(title: "防水闭水试验", trade: "泥瓦")
        let unusedMethod = ConstructionMethod(title: "幕墙龙骨安装", trade: "幕墙")
        let todoA = SiteTodo(title: "整改卫生间坡度", linkedConstructionMethodIDs: [usedMethod.id], projectId: projectA.id)
        let todoB = SiteTodo(title: "B楼整改", projectId: projectB.id)
        let sharedContact = ProjectContact(
            projectId: projectB.id, relatedProjectIds: [projectA.id], name: "张监理", role: .supervisor
        )
        var drawingA = ProjectDrawing(projectId: projectA.id, name: "一层平面", fileName: "", fileType: "pdf")
        drawingA.pdfWorkspace = PDFBlueprintWorkspace(issuePins: [
            PDFBlueprintIssuePin(pageIndex: 0, point: PDFNormalizedPoint(x: 0.3, y: 0.4), todoID: todoA.id, title: "有效挂点"),
            PDFBlueprintIssuePin(pageIndex: 0, point: PDFNormalizedPoint(x: 0.6, y: 0.7), todoID: todoB.id, title: "跨项目孤立挂点")
        ])
        let full = BackupSnapshot(
            materialItems: [
                MaterialItem(name: "A水泥", quantity: NumericInputSupport.quantity("10"), unit: "袋", projectId: projectA.id),
                MaterialItem(name: "B砂石", quantity: NumericInputSupport.quantity("5"), unit: "吨", projectId: projectB.id)
            ],
            quoteItems: [QuoteItem(
                name: "A报价", unitPrice: NumericInputSupport.money("100"),
                quantity: NumericInputSupport.quantity("1"), unit: "项",
                notes: "", taxRate: .zero, discountRate: .zero, projectId: projectA.id
            )],
            laborRecords: [], projects: [projectA, projectB], dailyLogs: [], historyRecords: [],
            siteTodos: [todoA, todoB], projectDrawings: [drawingA], projectContacts: [sharedContact],
            templates: [ProjectTemplate(name: "全局模板", category: .quotation, content: "x")],
            constructionMethods: [usedMethod, unusedMethod]
        )
        return HandoffFixture(projectA: projectA, projectB: projectB, usedMethod: usedMethod, todoA: todoA, full: full)
    }

    func makeBlueprintTestScale() -> PDFBlueprintPageScale {
        PDFBlueprintPageScale(
            pageIndex: 0,
            pointA: PDFNormalizedPoint(x: 0.1, y: 0.5),
            pointB: PDFNormalizedPoint(x: 0.2, y: 0.5),
            realWorldMeters: 2.0,
            pageWidthPoints: 1000,
            pageHeightPoints: 500
        )
    }

    func makeBlueprintWorkspace(
        scale: PDFBlueprintPageScale,
        rectPoints: [PDFNormalizedPoint]
    ) -> PDFBlueprintWorkspace {
        PDFBlueprintWorkspace(
            pageScales: [scale],
            measurements: [
                PDFBlueprintMeasurement(
                    pageIndex: 0, kind: .distance,
                    points: [PDFNormalizedPoint(x: 0.1, y: 0.1), PDFNormalizedPoint(x: 0.35, y: 0.1)], label: "走廊"
                ),
                PDFBlueprintMeasurement(pageIndex: 0, kind: .area, points: rectPoints)
            ],
            strokes: [PDFBlueprintStroke(
                pageIndex: 0, colorHex: "#E53935",
                points: [PDFNormalizedPoint(x: 0.5, y: 0.2), PDFNormalizedPoint(x: 0.7, y: 0.3)]
            )],
            issuePins: [PDFBlueprintIssuePin(
                pageIndex: 0, point: PDFNormalizedPoint(x: 0.6, y: 0.5), todoID: UUID(), title: "管井漏水"
            )]
        )
    }

    func makeBlankPDF(size: CGSize) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { ctx in
            ctx.beginPage()
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    @MainActor
    func makePopulatedBatchQueue(in tempDir: URL) throws -> BatchReceiptOCRQueueCoordinator {
        let coordinator = BatchReceiptOCRQueueCoordinator()
        let samplePDF = makeBlankPDF(size: CGSize(width: 200, height: 200))
        let file1 = tempDir.appendingPathComponent("r1.pdf")
        let file2 = tempDir.appendingPathComponent("r2.pdf")
        try samplePDF.write(to: file1)
        try samplePDF.write(to: file2)

        var item1 = BatchReceiptQueueItem(stagedFileURL: file1, fileExtension: "pdf", displayLabel: "票据1")
        item1.applyOCRResult(ReceiptOCRResult(
            amount: "880", amountCandidates: [], date: "2026-06-10",
            counterparty: "金盾建材", invoiceNumber: "INV2026061001", recognizedText: ""
        ))
        var item2 = BatchReceiptQueueItem(stagedFileURL: file2, fileExtension: "pdf", displayLabel: "票据2")
        item2.applyOCRResult(ReceiptOCRResult(
            amount: "1250.5", amountCandidates: [], date: "2026-06-11",
            counterparty: "宏达五金", invoiceNumber: "INV2026061102", recognizedText: ""
        ))
        coordinator.items = [item1, item2]
        return coordinator
    }
}
