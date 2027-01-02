import Foundation
import Testing
import UIKit
@testable import sitekeeper

@MainActor
struct ProjectPreDeliveryInspectionExportTests {
    @Test func inspectionAndDeliveryHealthReportTheSameMissingOriginals() {
        let project = Project(name: "Missing originals", location: "")
        let token = UUID().uuidString
        let document = ProjectDocument(projectId: project.id, title: "Document", fileName: "\(token).pdf")
        let log = DailyLog(date: .empty, weather: "", content: "", workers: .empty,
                           photos: [LogPhoto(fileName: "\(token).jpg")], projectId: project.id)
        let note = QuickNote(title: "Note", attachments: [QuickNoteAttachment(kind: .file, fileName: "\(token).bin")])
        let rows = ReportBuilder.projectPreDeliveryInspectionRows(
            project: project, financialRecords: [], documents: [document], drawings: [], todos: [], logs: [log], quickNotes: [note]
        ).filter { $0.severity == "blocker" }
        let health = ReportBuilder.projectDeliveryHealthReport(
            financialRecords: [], documents: [document], drawings: [], todos: [], logs: [log], quickNotes: [note]
        )
        #expect(rows.map(\.detail) == health.missingOriginalEntries)
        #expect(rows.map(\.objectId) == [document.id.uuidString, log.id.uuidString, note.id.uuidString])
        #expect(rows.map(\.fileName) == ["\(token).pdf", "\(token).jpg", "\(token).bin"])
        #expect(rows.allSatisfy { $0.statusRaw == "failed" })
    }

    @Test func standaloneInspectionTSVProtectsUntrustedObjectAndOwnerFields() {
        let project = Project(name: "=1+1", location: "")
        let todo = SiteTodo(
            title: "\t@SUM(A1:A2)", owner: "+SUM(1,2)", dueDate: .empty,
            priority: .high, issueType: .quality, projectId: project.id
        )
        let payload = ProjectDetailExportWorkflow.makePreDeliveryInspectionPayload(
            project: project, financialRecords: [], documents: [], drawings: [], todos: [todo],
            logs: [], quickNotes: [],
            backupState: ReportBuilder.ProjectDeliveryPackageBackupState(
                latestBackupDate: nil, reminderDays: 7, referenceDate: Date()
            )
        )
        let text = String(decoding: payload.data, as: UTF8.self)
        #expect(text.contains("\t' @SUM(A1:A2)\t'+SUM(1,2)\t"))
        #expect(text.contains("\t'=1+1\t"))
    }

    @Test func preDeliveryInspectionListsBothMissingRectificationStagesForCompletedTodo() throws {
        let project = Project(name: "Missing rectification", location: "")
        let todo = SiteTodo(
            title: "Completed repair",
            rectificationBeforePhotoFileName: "missing-before-\(UUID().uuidString).jpg",
            rectificationAfterPhotoFileName: "missing-after-\(UUID().uuidString).jpg", isDone: true
        )
        let rows = ReportBuilder.projectPreDeliveryInspectionRows(
            project: project, financialRecords: [], documents: [], drawings: [], todos: [todo], logs: [], quickNotes: []
        ).filter { $0.checkKey == "missing_rectification_original" }
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.objectId == todo.id.uuidString && $0.severity == "blocker" && $0.statusRaw == "failed" })
        #expect(rows.map(\.fileName) == [try #require(todo.rectificationBeforePhotoFileName), try #require(todo.rectificationAfterPhotoFileName)])
    }

    private func makeInspectionIssues(for project: Project) -> (
        ProjectDrawing, SiteTodo, ProjectFinancialRecord, ReportBuilder.ProjectDeliveryPackageBackupState
    ) {
        let missingDrawing = ProjectDrawing(
            projectId: project.id,
            name: "一层平面",
            fileName: "missing-current-\(UUID().uuidString).pdf",
            fileType: "pdf",
            version: "V1",
            isCurrentVersion: false
        )
        let todo = SiteTodo(
            title: "整改收口",
            owner: "李工",
            dueDate: BusinessDateValue(legacyText: "2026-05-20"),
            priority: .high,
            issueType: .quality,
            projectId: project.id
        )
        let financialRecord = ProjectFinancialRecord(
            projectId: project.id,
            date: BusinessDateValue(legacyText: "2026-05-19"),
            direction: .expense,
            category: .material,
            amount: NumericInputSupport.money("1200"),
            counterparty: "材料商"
        )
        let backupState = ReportBuilder.ProjectDeliveryPackageBackupState(
            latestBackupDate: nil,
            reminderDays: 7,
            referenceDate: Date()
        )
        return (missingDrawing, todo, financialRecord, backupState)
    }

    @Test func preDeliveryInspectionTSVListsActionableIssues() throws {
        let project = Project(name: "交付体检", location: "工地", status: .active)
        let (missingDrawing, todo, financialRecord, backupState) = makeInspectionIssues(for: project)

        let text = ReportBuilder.projectPreDeliveryInspectionTSVText(
            project: project,
            financialRecords: [financialRecord],
            documents: [],
            drawings: [missingDrawing],
            todos: [todo],
            logs: [],
            quickNotes: [],
            backupState: backupState
        )

        #expect(text.contains("missing_drawing_original\t缺图纸原件\tfailed\t未通过\tblocker\tdrawing"))
        #expect(text.contains("open_todo\t未结待办\tfailed\t未通过\tblocker\ttodo"))
        #expect(text.contains("missing_receipt\t缺票据\tfailed\t未通过\twarning\tfinancial_record"))
        #expect(text.contains("backup_freshness\t未备份\tfailed\t未通过\twarning\tproject"))
        #expect(text.contains("missing_current_drawing_version\t当前版缺失\tfailed\t未通过\twarning\tdrawing_group"))
        #expect(text.contains("在图纸台账中确认最终版本"))
    }

    @Test func preDeliveryInspectionStandaloneExportUsesReadableChecklistColumns() throws {
        let project = Project(name: "交付体检/甲方核对", location: "工地", status: .active)
        let (missingDrawing, todo, financialRecord, backupState) = makeInspectionIssues(for: project)

        let payload = ProjectDetailExportWorkflow.makePreDeliveryInspectionPayload(
            project: project,
            financialRecords: [financialRecord],
            documents: [],
            drawings: [missingDrawing],
            todos: [todo],
            logs: [],
            quickNotes: [],
            backupState: backupState
        )
        let text = String(decoding: payload.data, as: UTF8.self)
        let expectedHeader = ReportBuilder.tsv([
            String(localized: "project.preDeliveryInspection.export.column.check"),
            String(localized: "project.preDeliveryInspection.export.column.status"),
            String(localized: "project.preDeliveryInspection.export.column.severity"),
            String(localized: "project.preDeliveryInspection.export.column.objectType"),
            String(localized: "project.preDeliveryInspection.export.column.object"),
            String(localized: "project.preDeliveryInspection.export.column.owner"),
            String(localized: "project.preDeliveryInspection.export.column.dueDate"),
            String(localized: "project.preDeliveryInspection.export.column.fileName"),
            String(localized: "project.preDeliveryInspection.export.column.detail"),
            String(localized: "project.preDeliveryInspection.export.column.action")
        ])

        #expect(payload.defaultFilename.contains("交付体检_甲方核对"))
        #expect(payload.defaultFilename.hasSuffix(".tsv"))
        #expect(text.contains(expectedHeader))
        verifyLocalizedIssueRows(in: text)
    }

    private func verifyLocalizedIssueRows(in text: String) {
        #expect(text.contains(ReportBuilder.tsv([
            String(localized: "缺图纸原件"),
            String(localized: "未通过"),
            String(localized: "project.preDeliveryInspection.export.severity.blocker"),
            String(localized: "project.preDeliveryInspection.export.object.drawing"),
            "一层平面"
        ])))
        #expect(text.contains(ReportBuilder.tsv([
            String(localized: "未结待办"),
            String(localized: "未通过"),
            String(localized: "project.preDeliveryInspection.export.severity.blocker"),
            String(localized: "project.preDeliveryInspection.export.object.todo"),
            "整改收口",
            "李工",
            "2026-05-20"
        ])))
        #expect(text.contains(ReportBuilder.tsv([
            String(localized: "缺票据"),
            String(localized: "未通过"),
            String(localized: "project.preDeliveryInspection.export.severity.warning"),
            String(localized: "project.preDeliveryInspection.export.object.financialRecord")
        ])))
        #expect(text.contains(ReportBuilder.tsv([
            String(localized: "未备份"),
            String(localized: "未通过"),
            String(localized: "project.preDeliveryInspection.export.severity.warning"),
            String(localized: "project.preDeliveryInspection.export.object.project"),
            "交付体检/甲方核对"
        ])))
        #expect(text.contains(ReportBuilder.tsv([
            String(localized: "当前版缺失"),
            String(localized: "未通过"),
            String(localized: "project.preDeliveryInspection.export.severity.warning"),
            String(localized: "project.preDeliveryInspection.export.object.drawingGroup"),
            "一层平面"
        ])))
    }
}
