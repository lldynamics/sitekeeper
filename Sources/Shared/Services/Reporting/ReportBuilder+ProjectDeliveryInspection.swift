import Foundation

extension ReportBuilder {
    struct ProjectPreDeliveryInspectionRow {
        let checkKey: String
        let checkDisplay: String
        let statusRaw: String
        let statusDisplay: String
        let severity: String
        let objectType: String
        let objectId: String
        let objectName: String
        let owner: String
        let dueDate: BusinessDateValue
        let fileName: String
        let detail: String
        let recommendedAction: String

        var fields: [String] {
            [
                checkKey,
                checkDisplay,
                statusRaw,
                statusDisplay,
                severity,
                objectType,
                objectId,
                objectName,
                owner,
                dueDate.storageText,
                fileName,
                detail,
                recommendedAction
            ]
        }
    }

    static func projectPreDeliveryInspectionRows(
        project: Project,
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        todos: [SiteTodo],
        logs: [DailyLog],
        quickNotes: [QuickNote],
        backupState: ProjectDeliveryPackageBackupState = .current()
    ) -> [ProjectPreDeliveryInspectionRow] {
        let missing = projectPackageSourceReferences(
            documents: documents, drawings: drawings, logs: logs, quickNotes: quickNotes, todos: todos,
            acceptanceRecords: project.acceptanceRecords
        ).filter { !$0.exists }
        let missingDrawingIDs = Set(missing.filter { $0.storage == .drawing }.map(\.sourceID))
        var rows = inspectDrawingOriginals(drawings, missingIDs: missingDrawingIDs, project: project)
        rows += inspectOpenTodos(todos, project: project)
        let missingReceipts = ProjectFinancialMetrics.missingReceiptRecords(
            financialRecords,
            documents: documents
        )
        if missingReceipts.isEmpty {
            rows.append(passedInspection(project, "missing_receipt", loc("缺票据"), detail: loc("需要留票的账目均已关联票据或资料。")))
        } else {
            rows += projectMissingReceiptInspectionRows(missingReceipts)
        }

        rows += missing.compactMap(missingAttachmentInspectionRow)

        rows.append(inspectBackup(backupState, project: project))
        rows += inspectCurrentVersions(drawings, project: project)
        return rows
    }

    private static func passedInspection(
        _ project: Project, _ key: String, _ display: String, detail: String
    ) -> ProjectPreDeliveryInspectionRow {
        ProjectPreDeliveryInspectionRow(
            checkKey: key,
            checkDisplay: display,
            statusRaw: "passed",
            statusDisplay: loc("通过"),
            severity: "ok",
            objectType: "project",
            objectId: project.id.uuidString,
            objectName: project.name,
            owner: "",
            dueDate: .empty,
            fileName: "",
            detail: detail,
            recommendedAction: ""
        )
    }

    private static func inspectDrawingOriginals(
        _ drawings: [ProjectDrawing], missingIDs: Set<UUID>, project: Project
    ) -> [ProjectPreDeliveryInspectionRow] {
        let missingDrawingOriginals = projectPackageSortedDrawings(drawings)
            .filter { missingIDs.contains($0.id) }
        if missingDrawingOriginals.isEmpty {
            return [passedInspection(
                project,
                "missing_drawing_original",
                loc("缺图纸原件"),
                detail: loc("图纸台账引用的本机原件均可找到。")
            )]
        } else {
            return missingDrawingOriginals.map { drawing in
                ProjectPreDeliveryInspectionRow(
                    checkKey: "missing_drawing_original",
                    checkDisplay: loc("缺图纸原件"),
                    statusRaw: "failed",
                    statusDisplay: loc("未通过"),
                    severity: "blocker",
                    objectType: "drawing",
                    objectId: drawing.id.uuidString,
                    objectName: drawingDisplayName(drawing),
                    owner: drawing.receiver,
                    dueDate: drawing.issuedAt,
                    fileName: drawing.fileName,
                    detail: locFormat("图纸原件不存在，文件状态 %@。", drawing.fileAvailabilityStatus.displayName),
                    recommendedAction: loc("恢复原件文件，或重新导入该图纸当前版后再导出交付包。")
                )
            }
        }
    }

    private static func inspectOpenTodos(
        _ todos: [SiteTodo], project: Project
    ) -> [ProjectPreDeliveryInspectionRow] {
        let openTodos = todos
            .filter { !$0.isDone }
            .sorted { lhs, rhs in
                if lhs.dueDate == rhs.dueDate {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
                return lhs.dueDate < rhs.dueDate
            }
        if openTodos.isEmpty {
            return [passedInspection(project, "open_todo", loc("未结待办"), detail: loc("没有未完成现场待办。"))]
        } else {
            return openTodos.map { todo in
                ProjectPreDeliveryInspectionRow(
                    checkKey: "open_todo",
                    checkDisplay: loc("未结待办"),
                    statusRaw: "failed",
                    statusDisplay: loc("未通过"),
                    severity: todo.priority == .high ? "blocker" : "warning",
                    objectType: "todo",
                    objectId: todo.id.uuidString,
                    objectName: todo.title,
                    owner: todo.owner,
                    dueDate: todo.dueDate,
                    fileName: "",
                    detail: locFormat("%@待办，类型 %@。%@", todo.priority.displayName, todo.issueType.displayName, todo.visibleNote(masked: AppPrivacyMask.isEnabled)),
                    recommendedAction: loc("交付前关闭待办，或在交付说明中明确遗留责任和完成时间。")
                )
            }
        }
    }

    private static func inspectBackup(
        _ backupState: ProjectDeliveryPackageBackupState, project: Project
    ) -> ProjectPreDeliveryInspectionRow {
        if backupState.isFresh {
            return passedInspection(
                project,
                "backup_freshness",
                loc("未备份"),
                detail: backupState.detail
            )
        } else {
            return ProjectPreDeliveryInspectionRow(
                checkKey: "backup_freshness",
                checkDisplay: loc("未备份"),
                statusRaw: "failed",
                statusDisplay: loc("未通过"),
                severity: "warning",
                objectType: "project",
                objectId: project.id.uuidString,
                objectName: project.name,
                owner: "",
                dueDate: .empty,
                fileName: "",
                detail: backupState.detail,
                recommendedAction: loc("导出最终交付包前先完成一次本地或 iCloud 备份。")
            )
        }
    }

    private static func inspectCurrentVersions(
        _ drawings: [ProjectDrawing], project: Project
    ) -> [ProjectPreDeliveryInspectionRow] {
        let drawingGroupsWithoutCurrent = projectPackageDrawingGroupsWithoutCurrentVersion(drawings)
        if drawingGroupsWithoutCurrent.isEmpty {
            return [passedInspection(
                project,
                "missing_current_drawing_version",
                loc("当前版缺失"),
                detail: drawings.isEmpty ? loc("项目暂无图纸，已由缺图纸检查覆盖。") : loc("所有图纸组均已标记当前版。")
            )]
        } else {
            return drawingGroupsWithoutCurrent.map { groupName in
                ProjectPreDeliveryInspectionRow(
                    checkKey: "missing_current_drawing_version",
                    checkDisplay: loc("当前版缺失"),
                    statusRaw: "failed",
                    statusDisplay: loc("未通过"),
                    severity: "warning",
                    objectType: "drawing_group",
                    objectId: "",
                    objectName: groupName,
                    owner: "",
                    dueDate: .empty,
                    fileName: "",
                    detail: loc("该图纸组存在版本记录，但没有任何一版标记为当前版。"),
                    recommendedAction: loc("在图纸台账中确认最终版本，并标记为当前版。")
                )
            }
        }
    }

    private static func projectMissingReceiptInspectionRows(
        _ missingReceipts: [ProjectFinancialRecord]
    ) -> [ProjectPreDeliveryInspectionRow] {
        missingReceipts.map { record in
            let name = [
                Formatters.displayDateText(record.date),
                record.direction.displayName,
                record.category.displayName,
                money(record.amount),
                record.counterparty
            ].filter { !$0.isEmpty }.joined(separator: " ")
            return ProjectPreDeliveryInspectionRow(
                checkKey: "missing_receipt",
                checkDisplay: loc("缺票据"),
                statusRaw: "failed",
                statusDisplay: loc("未通过"),
                severity: "warning",
                objectType: "financial_record",
                objectId: record.id.uuidString,
                objectName: name,
                owner: record.counterparty,
                dueDate: record.dueDate,
                fileName: "",
                detail: locFormat("%@账目需要票据，但未关联票据/资料。", record.category.displayName),
                recommendedAction: loc("补拍或导入票据原件，并关联到该账目。")
            )
        }
    }

    private static func missingAttachmentInspectionRow(
        _ reference: ProjectPackageSourceReference
    ) -> ProjectPreDeliveryInspectionRow? {
        let key: String
        let type: String
        switch reference.storage {
        case .drawing: return nil // Already reported with drawing-specific recovery details.
        case .document:
            key = "missing_document_original"
            type = "project_document"
        case .photo where reference.issueDetails["todo_id"] != nil:
            key = "missing_rectification_original"
            type = "todo"
        case .photo where reference.issueDetails["acceptance_id"] != nil:
            key = "missing_acceptance_photo_original"
            type = "acceptance_record"
        case .photo:
            key = "missing_log_photo_original"
            type = "daily_log"
        case .quickNote:
            key = "missing_quick_note_original"
            type = "quick_note"
        }
        return ProjectPreDeliveryInspectionRow(
            checkKey: key,
            checkDisplay: loc("project.deliveryInspection.issue.missingFiles"),
            statusRaw: "failed",
            statusDisplay: loc("未通过"),
            severity: "blocker",
            objectType: type,
            objectId: reference.sourceID.uuidString,
            objectName: reference.missingDescription,
            owner: "",
            dueDate: .empty,
            fileName: reference.fileName,
            detail: reference.missingDescription,
            recommendedAction: loc("重新导入")
        )
    }
}
