import Foundation
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

@Suite(.serialized)
struct Workflow106ClosureTests {
    private let sampleDay = BusinessDateValue(legacyText: "2026-11-10")

    // MARK: - Acceptance Records & Illustrated PDF

    @Test func legacyProjectDecodesEmptyAcceptanceRecordsAndValidatesReferences() throws {
        let legacy = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"Legacy","location":"Site"}"#.utf8))
        #expect(legacy.acceptanceRecords.isEmpty)
        let encodedText = try #require(String(data: JSONEncoder().encode(legacy), encoding: .utf8))
        #expect(!encodedText.contains("acceptanceRecords"))

        let project = Project(name: "A", location: "Site")
        let ownDoc = ProjectDocument(projectId: project.id, title: "Archived", fileName: "a.pdf")
        let foreignDoc = ProjectDocument(projectId: UUID(), title: "Foreign", fileName: "f.pdf")
        var record = ProjectAcceptanceRecord(
            templateID: "mep",
            title: "水电隐蔽验收",
            location: "3F",
            inspector: "王监理",
            inspectedAt: sampleDay,
            conclusion: "一次通过",
            items: [ProjectAcceptanceChecklistItem(title: "打压测试", isPassed: true, note: "0.8MPa")],
            photoFileNames: ["photo-1.jpg"],
            archivedDocumentID: ownDoc.id
        )
        try record.validate(projectID: project.id, documents: [ownDoc, foreignDoc])

        let restored = try JSONDecoder().decode(ProjectAcceptanceRecord.self, from: JSONEncoder().encode(record))
        #expect(restored == record)

        record.photoFileNames = ["../evil.jpg"]
        #expect(throws: (any Error).self) { try record.validate(projectID: project.id, documents: [ownDoc]) }

        record.photoFileNames = ["photo-1.jpg"]
        record.archivedDocumentID = foreignDoc.id
        #expect(throws: (any Error).self) { try record.validate(projectID: project.id, documents: [ownDoc, foreignDoc]) }
    }

    @MainActor @Test func acceptanceServiceRollsBackOnPersistFailureAndDetectsStaleEdit() async throws {
        enum Failure: Error { case injected }
        let store = InMemoryBusinessWorkflowStore()
        let project = Project(name: "A", location: "Site")
        store.projects = [project]

        let record = ProjectAcceptanceRecord(
            title: "防水闭水试验",
            items: [ProjectAcceptanceChecklistItem(title: "闭水48小时", isPassed: true)]
        )
        do {
            try await ProjectAcceptanceService.save(record, projectID: project.id, expected: nil, store: store) {
                throw Failure.injected
            }
            Issue.record("Expected injected failure")
        } catch Failure.injected {}
        #expect(store.projects[0].acceptanceRecords.isEmpty)

        try await ProjectAcceptanceService.save(record, projectID: project.id, expected: nil, store: store)
        #expect(store.projects[0].acceptanceRecords == [record])

        var updated = record
        updated.conclusion = "复验通过"
        try await ProjectAcceptanceService.save(updated, projectID: project.id, expected: record, store: store)

        var stale = record
        stale.conclusion = "陈旧表单"
        await #expect(throws: (any Error).self) {
            try await ProjectAcceptanceService.save(stale, projectID: project.id, expected: record, store: store)
        }
        #expect(store.projects[0].acceptanceRecords.first?.conclusion == "复验通过")

        try await ProjectAcceptanceService.delete(id: updated.id, projectID: project.id, expected: updated, store: store)
        #expect(store.projects[0].acceptanceRecords.isEmpty)
    }

    @Test func acceptancePDFRendersChecklistAndPhotoAppendixPage() throws {
        let project = Project(name: "滨江公馆", location: "2栋")
        let record = ProjectAcceptanceRecord(
            templateID: "waterproof",
            title: "防水工程验收",
            location: "主卫",
            inspector: "李工",
            inspectedAt: sampleDay,
            conclusion: "楼下无渗漏",
            items: [
                ProjectAcceptanceChecklistItem(title: "涂刷均匀", isPassed: true, note: "两遍十字"),
                ProjectAcceptanceChecklistItem(title: "地漏排水顺畅", isPassed: false, note: "待复查")
            ],
            photoFileNames: ["p1.jpg", "missing.jpg"]
        )
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30))
        let img = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let attachments = [
            AcceptancePhotoAttachment(fileName: "p1.jpg", dateText: "2026-11-10", tagText: "隐蔽工程", note: "闭水现场"),
            AcceptancePhotoAttachment(fileName: "missing.jpg", dateText: "2026-11-10", tagText: "隐蔽工程", note: "缺失样本")
        ]
        let pdfData = ReportBuilder.makeAcceptancePDF(
            project: project,
            record: record,
            photos: attachments,
            imagesByFileName: ["p1.jpg": img],
            generatedAt: "2026-11-10 12:00"
        )
        let doc = try #require(PDFDocument(data: pdfData))
        #expect(doc.pageCount == 2)
        let fullText = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
        #expect(fullText.contains("防水工程验收"))
        #expect(fullText.contains("主卫"))
        #expect(fullText.contains("涂刷均匀"))
        #expect(fullText.contains("闭水现场"))
        #expect(fullText.contains(AppLocalization.string("照片文件缺失")))
    }

    // MARK: - Change Order Deduction & Formal Voucher PDF

    @Test func changeOrderKindDefaultsToAdditionAndComputesNetReferenceTotal() throws {
        let legacyJSON = Data(#"{"title":"Extra cable","proposedAmount":"500"}"#.utf8)
        let legacy = try JSONDecoder().decode(ProjectChangeOrder.self, from: legacyJSON)
        #expect(legacy.kind == .addition)
        let legacyEncoded = try #require(String(data: JSONEncoder().encode(legacy), encoding: .utf8))
        #expect(!legacyEncoded.contains(#""kind""#))

        let deduction = ProjectChangeOrder(
            title: "取消背景墙灯带",
            proposedAmount: NumericInputSupport.money("1200"),
            confirmedAmount: NumericInputSupport.money("1000"),
            confirmationState: .confirmed,
            confirmedBy: "项目经理",
            confirmedAt: sampleDay,
            kind: .deduction
        )
        let restored = try JSONDecoder().decode(ProjectChangeOrder.self, from: JSONEncoder().encode(deduction))
        #expect(restored.kind == .deduction)

        let addition = ProjectChangeOrder(
            title: "新增配电回路",
            proposedAmount: NumericInputSupport.money("3500"),
            confirmedAmount: NumericInputSupport.money("3000"),
            confirmationState: .confirmed,
            confirmedBy: "项目经理",
            confirmedAt: sampleDay,
            kind: .addition
        )
        let pendingDed = ProjectChangeOrder(
            title: "待定减项",
            proposedAmount: NumericInputSupport.money("400"),
            confirmationState: .pendingConfirmation,
            kind: .deduction
        )
        let summary = ProjectChangeOrder.netReferenceTotal(
            contract: NumericInputSupport.money("10000"),
            orders: [addition, deduction, pendingDed]
        )
        #expect(summary.confirmedAdditions == NumericInputSupport.money("3000"))
        #expect(summary.confirmedDeductions == NumericInputSupport.money("1000"))
        #expect(summary.pendingDeductions == NumericInputSupport.money("400"))
        #expect(summary.netConfirmedDelta == Decimal(2000))
        #expect(summary.estimatedContract == Decimal(12000))
    }

    @Test func changeOrderVoucherPDFHidesForeignDocumentsAndShowsKind() throws {
        let project = Project(name: "星河湾", location: "A区")
        let own = ProjectDocument(projectId: project.id, title: "现场签字底稿", fileName: "own.pdf")
        let foreign = ProjectDocument(projectId: UUID(), title: "绝密他项合同", fileName: "secret.pdf")
        let order = ProjectChangeOrder(
            title: "核减墙砖工程量",
            detail: "业主改为乳胶漆",
            proposedAmount: NumericInputSupport.money("2000"),
            confirmedAmount: NumericInputSupport.money("1800"),
            requester: "业主张先生",
            confirmationState: .confirmed,
            confirmedBy: "陈工",
            confirmedAt: sampleDay,
            documentIDs: [own.id, foreign.id],
            kind: .deduction
        )
        let pdfData = ReportBuilder.makeChangeOrderPDF(
            project: project,
            order: order,
            documents: [own, foreign],
            generatedAt: "2026-11-10 15:00"
        )
        let text = try #require(PDFDocument(data: pdfData)?.string)
        #expect(text.contains("核减墙砖工程量"))
        #expect(text.contains(ProjectChangeOrder.Kind.deduction.displayName))
        #expect(text.contains("现场签字底稿"))
        #expect(!text.contains("绝密他项合同"))
        let normalizedText = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let expectedWarning = AppLocalization.string("关联资料已失效，请核对原项目资料。")
            .components(separatedBy: .whitespacesAndNewlines).joined()
        #expect(normalizedText.contains(expectedWarning))
    }
}

extension Workflow106ClosureTests {
    // MARK: - Counterparty Statement Export

    @Test func counterpartyStatementAggregatesFormalRecordsAndBuildsPDFAndXLSX() throws {
        let p1 = UUID()
        let p2 = UUID()
        let projectsByID = [p1: "一号楼", p2: "二号楼"]
        let records = [
            ProjectFinancialRecord(
                projectId: p1, date: BusinessDateValue(legacyText: "2026-11-01"),
                direction: .expense, category: .material, amount: NumericInputSupport.money("2500"),
                counterparty: "联塑建材", invoiceNumber: "INV-01", status: .active,
                dueDate: BusinessDateValue(legacyText: "2026-11-20"), reminderStatus: .pending
            ),
            ProjectFinancialRecord(
                projectId: p2, date: BusinessDateValue(legacyText: "2026-11-05"),
                direction: .expense, category: .material, amount: NumericInputSupport.money("1500"),
                counterparty: "联塑建材", status: .active
            ),
            ProjectFinancialRecord(
                projectId: p1, date: BusinessDateValue(legacyText: "2026-11-06"),
                direction: .expense, category: .material, amount: NumericInputSupport.money("9999"),
                counterparty: "联塑建材", status: .draft
            )
        ]

        let report = CounterpartyStatementReport.build(
            counterpartyName: "联塑建材",
            kindDisplayName: AppLocalization.string("供应商"),
            records: records,
            projectsByID: projectsByID,
            projectFilterID: nil,
            startDay: CalendarDay("2026-11-01"),
            endDay: CalendarDay("2026-11-30"),
            hasLinkedDocument: { !$0.linkedDocumentIds.isEmpty }
        )
        #expect(report.records.count == 2)
        #expect(report.totalExpense == NumericInputSupport.money("4000"))
        #expect(report.unsettledPayable == NumericInputSupport.money("2500"))
        #expect(report.projectSubtotals.count == 2)

        let pdfData = ReportBuilder.makeCounterpartyStatementPDF(report, generatedAt: "2026-11-10 16:00")
        let pdfText = try #require(PDFDocument(data: pdfData)?.string)
        #expect(pdfText.contains("联塑建材"))
        #expect(pdfText.contains("一号楼"))
        #expect(pdfText.contains("二号楼"))

        let xlsxData = try ReportBuilder.makeCounterpartyStatementXLSXOrThrow(report)
        #expect(xlsxData.count > 200)
        #expect(xlsxData.prefix(2) == Data([0x50, 0x4B]))
    }

    // MARK: - Labor Advance Deduction & Settlement-to-Finance

    @Test func laborAdvanceDeductionComputesExactNetAndBuildsPlanSafely() throws {
        let legacy = try JSONDecoder().decode(LaborRecord.self, from: Data(
            #"{"date":"2026-11-01","workers":"1","hours":"1","workloadUnit":"workday","unitRate":"400","note":""}"#.utf8
        ))
        #expect(legacy.advanceDeduction.isEmpty)
        #expect(legacy.linkedFinancialRecordID == nil)
        #expect(ReportBuilder.laborNetPayable(legacy) == NumericInputSupport.money("400"))

        let projectID = UUID()
        let r1 = LaborRecord(
            date: sampleDay, workers: NumericInputSupport.quantity("2"),
            hours: NumericInputSupport.quantity("1.5"), workloadUnit: .workday,
            unitRate: NumericInputSupport.money("300"), teamName: "水电班", note: "",
            projectId: projectID, advanceDeduction: NumericInputSupport.money("200")
        )
        #expect(ReportBuilder.laborLineTotal(r1) == NumericInputSupport.money("900"))
        #expect(ReportBuilder.laborNetPayable(r1) == NumericInputSupport.money("700"))

        let rOver = LaborRecord(
            date: sampleDay, workers: NumericInputSupport.quantity("1"),
            hours: NumericInputSupport.quantity("1"), workloadUnit: .workday,
            unitRate: NumericInputSupport.money("300"), teamName: "水电班", note: "",
            projectId: projectID, advanceDeduction: NumericInputSupport.money("500")
        )
        let overPlan = LaborSettlementWorkflowService.buildPlan(
            projectID: projectID,
            selectedIDs: [rOver.id],
            allRecords: [rOver],
            existingFinancialRecordIDs: []
        )
        #expect(overPlan.isOverDeducted)
        #expect(!overPlan.canPostFinanceRecord)

        let validPlan = LaborSettlementWorkflowService.buildPlan(
            projectID: projectID,
            selectedIDs: [r1.id],
            allRecords: [r1],
            existingFinancialRecordIDs: []
        )
        #expect(validPlan.canPostFinanceRecord)
        #expect(validPlan.grossTotal == NumericInputSupport.money("900"))
        #expect(validPlan.deductionTotal == NumericInputSupport.money("200"))
        #expect(validPlan.netPayableMoney == NumericInputSupport.money("700"))
    }

    @MainActor @Test func settleLaborWithFinancePostsExpensePreventsDuplicateAndClearsLinkOnDelete() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-106-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        let project = Project(name: "测试工地", location: "南区")
        store.appendProject(project)

        let labor = LaborRecord(
            date: sampleDay, workers: NumericInputSupport.quantity("2"),
            hours: NumericInputSupport.quantity("2"), workloadUnit: .workday,
            unitRate: NumericInputSupport.money("400"), workType: "电工", teamName: "老王班组",
            isSettled: false, note: "", projectId: project.id,
            advanceDeduction: NumericInputSupport.money("300")
        )
        store.appendLaborRecord(labor)

        let plan = LaborSettlementWorkflowService.buildPlan(
            projectID: project.id,
            selectedIDs: [labor.id],
            allRecords: store.laborRecords,
            existingFinancialRecordIDs: []
        )
        let created = try await store.settleLaborRecordsWithFinance(
            plan: plan,
            counterparty: "老王班组",
            date: sampleDay,
            note: "11月工资结算",
            createFinancialExpense: true
        )
        let expense = try #require(created)
        #expect(expense.direction == .expense)
        #expect(expense.category == .labor)
        #expect(expense.amount == NumericInputSupport.money("1300"))
        #expect(expense.origin?.laborRecordIDs == [labor.id])

        let updatedLabor = try #require(store.laborRecords.first { $0.id == labor.id })
        #expect(updatedLabor.isSettled)
        #expect(updatedLabor.linkedFinancialRecordID == expense.id)

        // Second attempt must reject duplicate financial posting.
        await #expect(throws: (any Error).self) {
            try await store.settleLaborRecordsWithFinance(
                plan: plan,
                counterparty: "老王班组",
                date: sampleDay,
                note: "重复测试",
                createFinancialExpense: true
            )
        }

        // Deleting the financial record unlinks the labor record cleanly.
        store.removeProjectFinancialRecords(ids: [expense.id])
        let unlinkedLabor = try #require(store.laborRecords.first { $0.id == labor.id })
        #expect(unlinkedLabor.linkedFinancialRecordID == nil)
    }

    @Test func cloudBackupOptionsStripAcceptancePhotosAndUnlinkedLaborFinanceReferences() {
        let project = Project(
            name: "云备份测试",
            location: "",
            acceptanceRecords: [
                ProjectAcceptanceRecord(
                    title: "水电验收",
                    items: [ProjectAcceptanceChecklistItem(title: "打压", isPassed: true)],
                    photoFileNames: ["p1.jpg"],
                    archivedDocumentID: UUID()
                )
            ]
        )
        let finID = UUID()
        let labor = LaborRecord(
            date: sampleDay, workers: NumericInputSupport.quantity("1"),
            hours: NumericInputSupport.quantity("1"), workloadUnit: .workday,
            unitRate: NumericInputSupport.money("300"), note: "",
            projectId: project.id, linkedFinancialRecordID: finID
        )
        let fin = ProjectFinancialRecord(
            id: finID, projectId: project.id, date: sampleDay,
            direction: .expense, category: .labor, amount: NumericInputSupport.money("300"),
            origin: BusinessRecordOrigin(laborRecordIDs: [labor.id])
        )
        let snapshot = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [labor], projects: [project],
            dailyLogs: [], historyRecords: [], projectFinancialRecords: [fin], templates: []
        )

        var noAttachments = CloudBackupContentOptions.all
        noAttachments.includeAttachments = false
        let strippedAttachments = snapshot.applyingCloudBackupContentOptions(noAttachments)
        #expect(strippedAttachments.projects[0].acceptanceRecords[0].photoFileNames.isEmpty)
        #expect(strippedAttachments.projects[0].acceptanceRecords[0].archivedDocumentID == nil)

        var noBusiness = CloudBackupContentOptions.all
        noBusiness.includeBusinessRecords = false
        let strippedBusiness = snapshot.applyingCloudBackupContentOptions(noBusiness)
        #expect(strippedBusiness.projectFinancialRecords[0].origin?.laborRecordIDs == nil)
    }
}
