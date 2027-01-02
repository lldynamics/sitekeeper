import Foundation
import Testing
@testable import sitekeeper

struct ProjectFinancialMetricsTests {
    @Test func initializerNormalizesDirectionAndCategory() {
        let record = ProjectFinancialRecord(
            projectId: UUID(),
            direction: .income,
            category: .material
        )

        #expect(record.normalizedDirection == .income)
        #expect(record.normalizedCategory == .collection)
        #expect(record.normalizedStatus == .active)
    }

    @Test func businessMetricsIgnoreDraftAndArchivedRecords() {
        let projectId = UUID()
        let records = [
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("100"),
                status: .active
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("200"),
                status: .draft
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .expense,
                category: .material,
                amount: NumericInputSupport.money("300"),
                status: .archived
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .expense,
                category: .material,
                amount: NumericInputSupport.money("50"),
                status: .active
            )
        ]

        #expect(ProjectFinancialMetrics.income(records) == 100)
        #expect(ProjectFinancialMetrics.expense(records) == 50)
        #expect(ProjectFinancialMetrics.collectionAmount(records) == 100)
    }

    @Test func missingReceiptMetricsIgnoreDraftAndArchivedRecords() {
        let projectId = UUID()
        let active = ProjectFinancialRecord(
            projectId: projectId,
            category: .material,
            status: .active
        )
        let draft = ProjectFinancialRecord(
            projectId: projectId,
            category: .material,
            status: .draft
        )
        let archived = ProjectFinancialRecord(
            projectId: projectId,
            category: .labor,
            status: .archived
        )

        let missing = ProjectFinancialMetrics.missingReceiptRecords(
            [active, draft, archived],
            hasLinkedDocument: { _ in false }
        )

        #expect(missing.map(\.id) == [active.id])
    }

    @Test @MainActor func projectActivityMissingReceiptCountUsesFormalRecordsOnly() {
        let projectId = UUID()
        let store = ProjectStore()
        store.setProjectFinancialRecords([
            ProjectFinancialRecord(projectId: projectId, category: .material, status: .active),
            ProjectFinancialRecord(projectId: projectId, category: .material, status: .draft),
            ProjectFinancialRecord(projectId: projectId, category: .labor, status: .archived)
        ])

        #expect(store.projectActivitySummary(for: projectId).unattachedReceiptCount == 1)
    }

    @Test @MainActor func replacingReceiptIDsRefreshesProjectActivityAndChecksBothLinkDirections() {
        let project = Project(name: "Receipts", location: "")
        let document = ProjectDocument(projectId: project.id, title: "Receipt", fileName: "receipt.pdf")
        var record = ProjectFinancialRecord(projectId: project.id, category: .material, linkedDocumentIds: [document.id])
        let foreign = ProjectDocument(
            projectId: UUID(), title: "Different project", fileName: "foreign.pdf", linkedFinancialRecordId: record.id
        )
        let store = ProjectStore()
        store.setProjects([project])
        store.setProjectDocuments([document, foreign])
        store.setProjectFinancialRecords([record])
        #expect(store.projectActivitySummary(for: project.id).unattachedReceiptCount == 0)

        record.linkedDocumentIds = [foreign.id]
        store.setProjectFinancialRecords([record])
        #expect(store.projectActivitySummary(for: project.id).unattachedReceiptCount == 1)
        #expect(ProjectFinancialMetrics.missingReceiptRecords([record], documents: [document, foreign]).map(\.id) == [record.id])
        #expect(ProjectDetailFinanceDocumentActions.linkedDocuments(for: record, documents: [document, foreign]).isEmpty)

        var reverse = document
        reverse.linkedFinancialRecordId = record.id
        store.setProjectDocuments([reverse, foreign])
        #expect(store.projectActivitySummary(for: project.id).unattachedReceiptCount == 0)
        #expect(ProjectFinancialMetrics.missingReceiptRecords([record], documents: [reverse, foreign]).isEmpty)
        #expect(ProjectDetailFinanceDocumentActions.linkedDocuments(for: record, documents: [reverse, foreign]).map(\.id) == [reverse.id])

        record.linkedDocumentIds = [document.id]
        store.setProjectFinancialRecords([record])
        store.setProjectDocuments([document])
        var replacement = document
        replacement.id = UUID()
        store.setProjectDocuments([replacement])
        #expect(store.projectActivitySummary(for: project.id).unattachedReceiptCount == 1)
    }

    @Test func zeroValuedDetailsDoNotFallBackToStaleManualCosts() {
        let project = Project(
            name: "零价明细",
            location: "",
            materialCost: NumericInputSupport.money("1000"),
            laborCost: NumericInputSupport.money("500")
        )

        #expect(ProjectDetailMetrics.currentMaterialCost(
            project: project,
            materialCostAuto: 0,
            hasMaterialDetails: true
        ) == 0)
        #expect(ProjectDetailMetrics.currentLaborCost(
            project: project,
            laborCostAuto: 0,
            hasLaborDetails: true
        ) == 0)
        #expect(ProjectDetailMetrics.currentMaterialCost(
            project: project,
            materialCostAuto: 0,
            hasMaterialDetails: false
        ) == 1000)
        #expect(ProjectDetailMetrics.currentLaborCost(
            project: project,
            laborCostAuto: 0,
            hasLaborDetails: false
        ) == 500)
    }

    @Test func missingReceiptFilterExcludesDraftAndArchivedRecords() {
        let projectId = UUID()
        let active = ProjectFinancialRecord(projectId: projectId, category: .material, status: .active)
        let draft = ProjectFinancialRecord(projectId: projectId, category: .material, status: .draft)
        let archived = ProjectFinancialRecord(projectId: projectId, category: .material, status: .archived)

        #expect(BookAttachmentFilter.unattached.matches(active) { _ in false })
        #expect(!BookAttachmentFilter.unattached.matches(active) { _ in true })
        #expect(!BookAttachmentFilter.unattached.matches(draft) { _ in false })
        #expect(!BookAttachmentFilter.unattached.matches(archived) { _ in false })
    }

    @Test func financialSummaryAndPaidFallbackUseOneSharedRule() {
        let projectId = UUID()
        let project = Project(
            id: projectId,
            name: "统一财务规则",
            location: "",
            status: .active,
            contractAmount: NumericInputSupport.money("1000"),
            paidAmount: NumericInputSupport.money("600")
        )
        let records = [
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("200"),
                status: .active
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .receipt,
                amount: NumericInputSupport.money("300"),
                status: .draft
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .expense,
                category: .material,
                amount: NumericInputSupport.money("50"),
                status: .active
            )
        ]

        let summary = ProjectFinancialMetrics.summary(records)
        #expect(summary.income == 200)
        #expect(summary.expense == 50)
        #expect(summary.collectionAmount == 200)
        #expect(summary.balance == 150)
        #expect(ProjectFinancialMetrics.paidAmount(project: project, records: records) == 200)
        #expect(ProjectFinancialMetrics.unpaidAmount(project: project, records: records) == 800)
        #expect(ProjectFinancialMetrics.paidAmount(project: project, records: []) == 600)
    }

    @Test @MainActor func projectActivitySummaryExcludesDraftAndArchivedCollections() {
        let projectId = UUID()
        let store = ProjectStore()
        store.setProjectFinancialRecords([
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("125"),
                status: .active
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("400"),
                status: .draft
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("500"),
                status: .archived
            )
        ])

        #expect(store.projectActivitySummary(for: projectId).collectedIncomeAmount == 125)
    }

    @Test func metricsParserUsesNormalizedNonNegativeAmounts() {
        let projectId = UUID()
        let records = [
            ProjectFinancialRecord(
                projectId: projectId,
                date: BusinessDateValue(legacyText: "2026-05-08 10:30"),
                direction: .income,
                category: .collection,
                amount: NumericInputSupport.money("1200.5")
            ),
            ProjectFinancialRecord(
                projectId: projectId,
                date: BusinessDateValue(legacyText: "2026-05-09"),
                direction: .expense,
                category: .material,
                amount: NumericInputSupport.money("300.25")
            )
        ]

        #expect(ProjectFinancialMetrics.income(records) == MoneyValue(Decimal(string: "1200.5")!))
        #expect(ProjectFinancialMetrics.expense(records) == MoneyValue(Decimal(string: "300.25")!))
        #expect(ProjectFinancialMetrics.latestCollection(records: records, projectName: { _ in nil })?.date.storageText == "2026-05-08 10:30")
    }
}
