import Foundation
import Testing
@testable import sitekeeper

struct CanonicalEnumContractTests {
    private final class ContractBundle {}

    private func loadContract() throws -> [String: Any] {
        let file = try #require(
            Bundle(for: ContractBundle.self).url(forResource: "canonical-raw-values", withExtension: "json")
        )
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private struct EnumContract {
        let enums: [String: [String: Any]]

        func expectedValues(_ name: String) throws -> Set<String> {
            let entry = try #require(enums[name], "Missing enum contract: \(name)")
            let cases = try #require(entry["cases"] as? [String: String])
            return Set(cases.values)
        }

        func verifyValues(_ values: [String], contractName: String) throws {
            let expected = try expectedValues(contractName)
            #expect(Set(values) == expected, "Enum raw values drifted for \(contractName)")
        }

        func verify<E: CaseIterable & RawRepresentable>(_ type: E.Type, contractName: String) throws where E.RawValue == String {
            try verifyValues(E.allCases.map(\.rawValue), contractName: contractName)
        }
    }

    @Test func allCanonicalPersistedEnumsMatchSharedContract() throws {
        let root = try loadContract()
        let enums = try #require(root["enums"] as? [String: [String: Any]])
        let contract = EnumContract(enums: enums)

        try contract.verify(MaterialCategory.self, contractName: "MaterialCategory")
        try contract.verify(ProjectStatus.self, contractName: "ProjectStatus")
        try contract.verify(PaymentStatus.self, contractName: "PaymentStatus")
        try contract.verify(TodoPriority.self, contractName: "TodoPriority")
        try contract.verify(TodoIssueType.self, contractName: "TodoIssueType")
        try contract.verify(PhotoTag.self, contractName: "PhotoTag")
        try contract.verify(MaterialPurchaseStatus.self, contractName: "MaterialPurchaseStatus")
        try contract.verify(QuoteStatus.self, contractName: "QuoteStatus")
        try contract.verify(LaborWorkloadUnit.self, contractName: "LaborWorkloadUnit")
        try contract.verify(ProjectFinancialDirection.self, contractName: "ProjectFinancialDirection")
        try contract.verify(ProjectFinancialCategory.self, contractName: "ProjectFinancialCategory")
        try contract.verify(ProjectFinancialStatus.self, contractName: "ProjectFinancialStatus")
        try contract.verify(ProjectFinancialReminderStatus.self, contractName: "ProjectFinancialReminderStatus")
        try contract.verify(ProjectContactRole.self, contractName: "ProjectContactRole")
        try contract.verify(DrawingIssueStatus.self, contractName: "DrawingIssueStatus")
        try contract.verify(ProjectDrawingFileAvailabilityStatus.self, contractName: "ProjectDrawingFileAvailabilityStatus")
        try contract.verify(ProjectDocumentCategory.self, contractName: "ProjectDocumentCategory")
        try contract.verify(ProjectDocumentSubmissionStatus.self, contractName: "ProjectDocumentSubmissionStatus")
        try contract.verify(ProjectDocumentVersionState.self, contractName: "ProjectDocumentVersionState")
        try contract.verify(WarehouseMovementType.self, contractName: "WarehouseMovementType")
        try contract.verify(TemplateCategory.self, contractName: "TemplateCategory")
        try contract.verify(QuickNoteAttachmentKind.self, contractName: "QuickNoteAttachmentKind")
        try contract.verify(ProjectChangeOrder.Kind.self, contractName: "ProjectChangeOrderKind")
        try contract.verify(ProjectChangeOrder.ConfirmationState.self, contractName: "ProjectChangeOrderConfirmationState")
        try contract.verify(SiteTodoReview.Status.self, contractName: "SiteTodoReviewStatus")
        try contract.verifyValues([SiteTodoReview.Record.Outcome.passed, .returned].map(\.rawValue), contractName: "SiteTodoReviewOutcome")
        try contract.verify(ConstructionMethod.PublishStatus.self, contractName: "ConstructionMethodPublishStatus")
        try contract.verify(ConstructionMethod.TutorialTextSize.self, contractName: "ConstructionMethodTutorialTextSize")
        try contract.verifyValues([CloudBackupScope.complete, .partial].map(\.rawValue), contractName: "CloudBackupScope")
        try contract.verify(ProjectDocumentRecommendationStage.self, contractName: "ProjectDocumentRecommendationStage")
        try contract.verify(ProjectDocumentChecklistTemplatePreset.self, contractName: "ProjectDocumentChecklistTemplatePreset")
        try contract.verify(PDFBlueprintMeasurement.Kind.self, contractName: "PDFBlueprintMeasurementKind")
        try contract.verify(CADMarkupTool.self, contractName: "CADMarkupTool")
        try contract.verify(CADMarkupColor.self, contractName: "CADMarkupColor")
        try contract.verify(CADMeasurementMode.self, contractName: "CADMeasurementMode")
        try contract.verify(CADMeasurementUnit.self, contractName: "CADMeasurementUnit")

        #expect(enums.count == 36)
    }

    @Test func cadEntityCacheBytesMatchContract() throws {
        let root = try loadContract()
        let cache = try #require(root["cacheEnums"] as? [String: [String: Any]])
        let kinds = try #require(cache["CADEntityKind"]?["cases"] as? [String: Int])
        let values = (UInt8.min ... UInt8.max).compactMap(CADEntityKind.init(rawValue:))
        #expect(kinds.count == values.count)
        for kind in values {
            #expect(kinds[String(describing: kind)] == Int(kind.rawValue))
        }
    }
}
