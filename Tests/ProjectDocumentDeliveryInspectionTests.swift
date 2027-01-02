import Foundation
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct ProjectDocumentDeliveryInspectionTests {
    @Test func inspectionCSVProtectsProjectAndDocumentFormulaText() {
        let project = Project(name: " \t=1+1", location: "")
        let document = ProjectDocument(
            projectId: project.id, title: "@SUM(A1:A2)", category: .contract,
            fileName: "", submissionStatus: .returned, responsiblePerson: "+SUM(1,2)"
        )
        let inspection = ProjectDocumentDeliveryInspection(
            project: project, documents: [document], drawings: [], logs: [], quickNotes: []
        )
        let payload = ProjectDocumentDeliveryInspectionExport.makePayload(for: [inspection], format: .csv)
        let csv = String(decoding: payload.data, as: UTF8.self)
        #expect(Array(payload.data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        #expect(csv.contains("\"' \t=1+1\""))
        #expect(csv.contains("\"'@SUM(A1:A2)\""))
        #expect(!csv.contains("\" \t=1+1\""))
    }

    private func makeInspectionWithIncompleteDocuments() -> ProjectDocumentDeliveryInspection {
        let projectId = UUID()
        let project = Project(
            id: projectId,
            name: "交付项目",
            location: "",
            requiredDocumentCategories: [.constructionTechnical, .completionAcceptance]
        )
        let returnedDocument = ProjectDocument(
            projectId: projectId,
            title: "施工方案",
            category: .constructionTechnical,
            fileName: "missing-\(UUID().uuidString).pdf",
            submissionStatus: .returned,
            createdAt: BusinessDateValue(legacyText: "2026-05-17 10:00")
        )
        let unarchivedDocument = ProjectDocument(
            projectId: projectId,
            title: "材料报验",
            category: .constructionMaterial,
            fileName: "",
            submissionStatus: .submitted,
            responsiblePerson: "王工",
            formedAt: BusinessDateValue(legacyText: "2026-05-01"),
            createdAt: BusinessDateValue(legacyText: "2026-05-17 09:00")
        )

        return ProjectDocumentDeliveryInspection(
            project: project,
            documents: [returnedDocument, unarchivedDocument],
            drawings: [],
            logs: [],
            quickNotes: []
        )
    }

    @Test func projectDeliveryInspectionReportsChecklistAndLedgerIssues() {
        let inspection = makeInspectionWithIncompleteDocuments()

        #expect(inspection.missingCategories == [.completionAcceptance])
        #expect(inspection.missingFiles.contains("资料 施工方案"))
        #expect(inspection.returnedDocuments.map(\.title) == ["施工方案"])
        #expect(inspection.unarchivedDocuments.map(\.title) == ["施工方案", "材料报验"])
        #expect(inspection.missingResponsibleDocuments.map(\.title) == ["施工方案"])
        #expect(inspection.missingFormedDateDocuments.map(\.title) == ["施工方案"])
        #expect(inspection.issues.map(\.kind) == [
            .missingCategories,
            .missingFiles,
            .returnedDocuments,
            .unarchivedDocuments,
            .missingResponsiblePerson,
            .missingFormedDate
        ])
        #expect(ProjectDocumentDeliveryInspectionIssueKind.missingFormedDate.preferredHealthFilter == .incompleteDocumentLedger)
        #expect(ProjectDocumentDeliveryInspectionIssueKind.returnedDocuments.preferredCategory == .documents)

        let csv = String(decoding: ProjectDocumentDeliveryInspectionExport.csvData(for: [inspection]), as: UTF8.self)
        #expect(csv.contains("缺类别"))
        #expect(csv.contains("文件丢失"))
        #expect(csv.contains("退回修改"))
        #expect(csv.contains("未归档"))
        #expect(csv.contains("缺责任人"))
        #expect(csv.contains("缺形成日期"))
        #expect(ProjectDocumentDeliveryInspectionExport.pdfData(for: [inspection]).starts(with: Data("%PDF".utf8)))

        let todoTitles = inspection.remediationTodoDrafts.map(\.title)
        #expect(todoTitles.contains("补齐交付缺失文件：资料 施工方案"))
        #expect(todoTitles.contains("处理退回资料：施工方案"))
        #expect(todoTitles.contains("归档项目资料：材料报验"))
        #expect(todoTitles.contains("补录资料责任人：施工方案"))
        #expect(todoTitles.contains("补录资料形成日期：施工方案"))
    }

    @Test func completedTodoRectificationOriginalsBlockDeliveryWhenMissing() {
        let project = Project(name: "Rectification missing", location: "")
        let todo = SiteTodo(
            title: "Closed repair",
            rectificationBeforePhotoFileName: "missing-before-\(UUID().uuidString).jpg",
            rectificationAfterPhotoFileName: "missing-after-\(UUID().uuidString).jpg", isDone: true
        )
        let inspection = ProjectDocumentDeliveryInspection(
            project: project, documents: [], drawings: [], logs: [], quickNotes: [], todos: [todo]
        )
        #expect(inspection.missingFiles == ["照片 Closed repair 整改前", "照片 Closed repair 整改后"])
        #expect(inspection.issues.contains { $0.kind == .missingFiles && $0.count == 2 })
        let health = ReportBuilder.projectDeliveryHealthReport(
            financialRecords: [], documents: [], drawings: [], todos: [todo], logs: [], quickNotes: []
        )
        #expect(health.missingOriginalEntries == inspection.missingFiles)
        let decision = ProjectDetailExportWorkflow.packageRequestDecision(
            documents: [], drawings: [], logs: [], quickNotes: [], todos: [todo]
        )
        guard case .reject(let message) = decision else {
            Issue.record("Missing rectification originals must reject export")
            return
        }
        #expect(message.contains("Closed repair"))
    }

    @Test func projectDeliveryHealthSummarizesDeliverabilityBlockers() throws {
        let referenceDate = try #require(Formatters.dateTime.date(from: "2026-05-16 12:00"))
        let backupState = ProjectDeliveryBackupState(
            latestBackupDate: nil,
            reminderDays: 7,
            referenceDate: referenceDate
        )

        let health = ProjectDeliveryHealth(
            missingReceiptCount: 2,
            drawingCount: 0,
            openTodoCount: 3,
            backupState: backupState,
            missingOriginalCount: 1,
            drawingWithoutCurrentCount: 1
        )

        #expect(health.score == 0)
        #expect(!health.isDeliverable)
        #expect(health.failedIssues == ProjectDeliveryHealth.Issue.allCases)
        #expect(health.summary.contains("缺票据"))
        #expect(health.summary.contains("未备份"))
    }

    @Test func projectDeliveryHealthPassesWhenCoreDeliveryChecksPass() throws {
        let referenceDate = try #require(Formatters.dateTime.date(from: "2026-05-16 12:00"))
        let latestBackup = try #require(Formatters.dateTime.date(from: "2026-05-15 09:00"))
        let backupState = ProjectDeliveryBackupState(
            latestBackupDate: latestBackup,
            reminderDays: 7,
            referenceDate: referenceDate
        )

        let health = ProjectDeliveryHealth(
            missingReceiptCount: 0,
            drawingCount: 2,
            openTodoCount: 0,
            backupState: backupState,
            missingOriginalCount: 0,
            drawingWithoutCurrentCount: 0
        )

        #expect(health.score == 100)
        #expect(health.isDeliverable)
        #expect(health.failedIssues.isEmpty)
    }

    @Test func siteTodoDecodesLegacyDrawingIssueFieldsAsEmpty() throws {
        let data = Data("""
        {
          "title": "旧待办",
          "owner": "李工",
          "dueDate": "2026-05-20",
          "priority": "高",
          "issueType": "质量"
        }
        """.utf8)

        let todo = try JSONDecoder().decode(SiteTodo.self, from: data)

        #expect(todo.drawingIssueLocation.isEmpty)
        #expect(todo.drawingIssueLayerOrPage.isEmpty)
        #expect(todo.drawingIssueMeasurement.isEmpty)
        #expect(todo.drawingIssueCloseEvidence.isEmpty)
    }
}

extension ProjectDocumentDeliveryInspectionTests {
    @Test func generatedFieldDocumentsRollBackLinksAndFilesOnFailure() async throws {
        enum Failure: Error { case injected }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        var project = Project(name: "Field tests", location: "")
        let record = ProjectAcceptanceRecord(title: "Acceptance", items: [.init(title: "Item")])
        let order = ProjectChangeOrder(title: "Change")
        project.acceptanceRecords = [record]
        project.changeOrders = [order]
        store.appendProject(project)
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).pdfData {
            $0.beginPage()
        }
        let sources: [DataStore.PDFArchiveSource] = [.acceptance(record), .changeOrder(order)]
        for source in sources {
            var attemptedURL: URL?
            do {
                try await store.archiveGeneratedPDFDocument(
                    pdfData: pdf, projectID: project.id, source: source, title: "Archive", category: .processAcceptance
                ) {
                    let document = try #require(store.projectDocuments.first)
                    let snapshot = try #require(store.projects.first)
                    let url = ProjectDocumentStorage.fileURL(for: document.fileName)
                    attemptedURL = url
                    #expect(FileManager.default.fileExists(atPath: url.path))
                    switch source {
                    case .acceptance: #expect(snapshot.acceptanceRecords.first?.archivedDocumentID == document.id)
                    case .changeOrder: #expect(snapshot.changeOrders.first?.documentIDs == [document.id])
                    }
                    throw Failure.injected
                }
                Issue.record("Unexpected successful archive")
            } catch Failure.injected {}
            let url = try #require(attemptedURL)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(store.projectDocuments.isEmpty)
            #expect(store.projects.first?.acceptanceRecords == [record])
            #expect(store.projects.first?.changeOrders == [order])
            #expect(!store.savingPaymentProjects.contains(project.id))
        }
    }

    @Test func fieldDocumentArchiveRejectsStaleSourcesBeforeLinking() {
        var project = Project(name: "Field tests", location: "")
        let document = ProjectDocument(projectId: project.id, title: "Archive", fileName: "draft.pdf")
        let order = ProjectChangeOrder(title: "Change")
        let record = ProjectAcceptanceRecord(title: "Acceptance", items: [.init(title: "Item")])
        project.changeOrders = [order]
        project.acceptanceRecords = [record]
        project.changeOrders[0].detail = "Newer"
        project.acceptanceRecords[0].conclusion = "Newer"
        let sources: [DataStore.PDFArchiveSource] = [.acceptance(record), .changeOrder(order)]
        for source in sources {
            #expect(throws: (any Error).self) { try source.link(document, to: &project, documents: []) }
        }
        #expect(project.changeOrders[0].documentIDs.isEmpty)
        #expect(project.acceptanceRecords[0].archivedDocumentID == nil)
    }
}
