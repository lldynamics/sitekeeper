import SwiftUI

extension DataHealthView {
    var missingPhotoFileIssues: [DataHealthIssue] {
        let missingPhotoSet = Set(missingPhotoFiles)
        var issues: [DataHealthIssue] = []
        for log in store.dailyLogs {
            if let fileName = log.photoFileName,
               missingPhotoSet.contains(fileName) {
                let route = DataHealthIssueRoute.dailyLog(projectId: log.projectId, logId: log.id)
                issues.append(
                    DataHealthIssue(
                        id: "missing-log-photo-\(log.id.uuidString)-legacy-\(fileName)",
                        title: loc("日志照片缺失"),
                        detail: issueDetail([projectName(log.projectId), log.date.storageText, fileName]),
                        systemImage: AppSymbol.missingPhoto,
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开日志"),
                        route: route,
                        actions: [
                            .navigate(title: loc("打开日志补照片"), route: route),
                            .repair(
                                title: loc("移除缺失引用"),
                                repair: .clearDailyLogLegacyPhoto(logId: log.id, fileName: fileName)
                            )
                        ]
                    )
                )
            }
            for photo in log.photos where missingPhotoSet.contains(photo.fileName) {
                let route = DataHealthIssueRoute.dailyLog(projectId: log.projectId, logId: log.id)
                issues.append(
                    DataHealthIssue(
                        id: "missing-log-photo-\(log.id.uuidString)-\(photo.id.uuidString)",
                        title: loc("日志照片缺失"),
                        detail: issueDetail([projectName(log.projectId), log.date.storageText, photo.tag.displayName, photo.fileName]),
                        systemImage: AppSymbol.missingPhoto,
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开日志"),
                        route: route,
                        actions: [
                            .navigate(title: loc("打开日志补照片"), route: route),
                            .repair(
                                title: loc("移除缺失引用"),
                                repair: .removeDailyLogPhoto(logId: log.id, photoId: photo.id)
                            )
                        ]
                    )
                )
            }
        }
        for project in store.projects {
            for record in project.acceptanceRecords {
                for name in Set(record.photoFileNames) where missingPhotoSet.contains(name) {
                    issues.append(DataHealthIssue(
                        id: "missing-acceptance-\(project.id)-\(record.id)-\(name)",
                        title: loc("health.acceptanceMissing"),
                        detail: issueDetail([project.name, record.title, name]),
                        systemImage: AppSymbol.missingPhoto,
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开记录"),
                        route: .project(projectId: project.id, mode: nil),
                        actions: [.repair(title: loc("移除缺失引用"), repair: .clearAcceptancePhoto(project.id, record.id, name))]
                    ))
                }
            }
        }
        for todo in store.siteTodos {
            if let fileName = todo.rectificationBeforePhotoFileName,
               missingPhotoSet.contains(fileName) {
                let route = DataHealthIssueRoute.siteTodo(projectId: todo.projectId, todoId: todo.id)
                issues.append(
                    DataHealthIssue(
                        id: "missing-todo-photo-\(todo.id.uuidString)-before-\(fileName)",
                        title: loc("待办整改前照片缺失"),
                        detail: issueDetail([projectName(todo.projectId), todo.title, loc("整改前"), fileName]),
                        systemImage: AppSymbol.missingPhoto,
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开待办"),
                        route: route,
                        actions: [
                            .navigate(title: loc("打开待办补照片"), route: route),
                            .repair(
                                title: loc("移除缺失引用"),
                                repair: .clearSiteTodoBeforePhoto(todoId: todo.id, fileName: fileName)
                            )
                        ]
                    )
                )
            }
            if let fileName = todo.rectificationAfterPhotoFileName,
               missingPhotoSet.contains(fileName) {
                let route = DataHealthIssueRoute.siteTodo(projectId: todo.projectId, todoId: todo.id)
                issues.append(
                    DataHealthIssue(
                        id: "missing-todo-photo-\(todo.id.uuidString)-after-\(fileName)",
                        title: loc("待办整改后照片缺失"),
                        detail: issueDetail([projectName(todo.projectId), todo.title, loc("整改后"), fileName]),
                        systemImage: AppSymbol.missingPhoto,
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开待办"),
                        route: route,
                        actions: [
                            .navigate(title: loc("打开待办补照片"), route: route),
                            .repair(
                                title: loc("移除缺失引用"),
                                repair: .clearSiteTodoAfterPhoto(todoId: todo.id, fileName: fileName)
                            )
                        ]
                    )
                )
            }
        }
        return issues.sorted { $0.detail.localizedStandardCompare($1.detail) == .orderedAscending }
    }

    var missingDrawingFileIssues: [DataHealthIssue] {
        let missing = Set(missingDrawingFiles)
        return store.projectDrawings.filter { missing.contains($0.fileName) }.map { drawing in
            let route = DataHealthIssueRoute.drawing(projectId: drawing.projectId, drawingId: drawing.id)
            return DataHealthIssue(
                id: "missing-drawing-\(drawing.id.uuidString)",
                title: loc("health_missing_drawings"),
                detail: issueDetail([projectName(drawing.projectId), drawing.name, drawing.fileName]),
                systemImage: AppSymbol.missingDocument,
                color: .appRisk,
                severity: .critical,
                actionTitle: loc("health_open_drawing"),
                route: route,
                actions: [.navigate(title: loc("health_open_drawing"), route: route)]
            )
        }
    }

    var missingDocumentFileIssues: [DataHealthIssue] {
        let missingDocumentSet = Set(missingDocumentFiles)
        return store.projectDocuments
            .filter { missingDocumentSet.contains($0.fileName) }
            .sorted { $0.createdAt > $1.createdAt }
            .map { document in
                let route = DataHealthIssueRoute.document(projectId: document.projectId, documentId: document.id)
                return DataHealthIssue(
                    id: "missing-document-\(document.id.uuidString)",
                    title: loc("项目资料原文件缺失"),
                    detail: issueDetail([projectName(document.projectId), document.title, document.fileName]),
                    systemImage: AppSymbol.missingDocument,
                    color: .appRisk,
                    severity: .critical,
                    actionTitle: loc("打开资料"),
                    route: route,
                    actions: [
                        .navigate(title: loc("打开资料补原件"), route: route),
                        .repair(
                            title: loc("移除缺失记录"),
                            repair: .removeProjectDocument(documentId: document.id)
                        )
                    ]
                )
            }
    }

    var missingQuickNoteAttachmentIssues: [DataHealthIssue] {
        let missingAttachmentSet = Set(missingQuickNoteAttachmentFiles)
        var issues: [DataHealthIssue] = store.quickNotes.flatMap { note in
            note.attachments
                .filter { missingAttachmentSet.contains($0.fileName) }
                .map { attachment in
                    let route = DataHealthIssueRoute.quickNote(noteId: note.id)
                    return DataHealthIssue(
                        id: "missing-quicknote-attachment-\(note.id.uuidString)-\(attachment.id.uuidString)",
                        title: loc("随手记附件缺失"),
                        detail: issueDetail([note.title.isEmpty ? note.createdAt.storageText : note.title, attachment.displayName]),
                        systemImage: "paperclip.badge.ellipsis",
                        color: .appRisk,
                        severity: .critical,
                        actionTitle: loc("打开随手记"),
                        projectId: note.projectId,
                        route: route,
                        actions: [
                            .navigate(title: loc("打开随手记补附件"), route: route),
                            .repair(
                                title: loc("移除缺失引用"),
                                repair: .removeQuickNoteAttachment(noteId: note.id, attachmentId: attachment.id)
                            )
                        ]
                    )
                }
        }
        issues += store.constructionMethods.flatMap { method in
            let regular = method.attachments
                .filter { missingAttachmentSet.contains($0.fileName) }
                .map { ($0, false) }
            let tutorial = method.tutorialAttachments
                .filter { missingAttachmentSet.contains($0.fileName) }
                .map { ($0, true) }
            return (regular + tutorial).map { attachment, isTutorial in
                DataHealthIssue(
                    id: "missing-method-attachment-\(method.id.uuidString)-\(isTutorial ? "tutorial" : "attachment")-\(attachment.id.uuidString)",
                    title: loc("施工工艺附件缺失"),
                    detail: issueDetail([method.title, attachment.displayName]),
                    systemImage: "paperclip.badge.ellipsis",
                    color: .appRisk,
                    severity: .critical,
                    actionTitle: nil,
                    projectId: nil,
                    route: nil,
                    actions: [
                        .repair(
                            title: loc("移除缺失引用"),
                            repair: .removeConstructionMethodAttachment(
                                methodId: method.id,
                                attachmentId: attachment.id,
                                isTutorial: isTutorial
                            )
                        )
                    ]
                )
            }
        }
        return issues.sorted { lhs, rhs in
            lhs.detail.localizedStandardCompare(rhs.detail) == .orderedAscending
        }
    }

    var orphanPhotoFileIssues: [DataHealthIssue] {
        fileOnlyIssues(orphanPhotoFiles, title: loc("孤立照片文件"), systemImage: "photo.stack", color: .appWarning, severity: .medium, kind: .photo)
    }

    var orphanDrawingFileIssues: [DataHealthIssue] {
        fileOnlyIssues(orphanDrawingFiles, title: loc("孤立图纸文件"), systemImage: "doc.viewfinder", color: .appWarning, severity: .medium, kind: .drawing)
    }

    var orphanDocumentFileIssues: [DataHealthIssue] {
        fileOnlyIssues(orphanDocumentFiles, title: loc("孤立票据文件"), systemImage: "doc.richtext", color: .appWarning, severity: .medium, kind: .projectDocument)
    }

    var orphanQuickNoteAttachmentIssues: [DataHealthIssue] {
        fileOnlyIssues(orphanQuickNoteAttachmentFiles, title: loc("孤立随手记附件"), systemImage: "paperclip", color: .appWarning, severity: .medium, kind: .quickNoteAttachment)
    }

    var orphanAttachmentMappingIssues: [DataHealthIssue] {
        let invalid = latestScan?.invalidLinks.financial ?? []
        return store.projectFinancialRecords.flatMap { record in
            Set(record.linkedDocumentIds).compactMap { docId in
                guard invalid.contains(.init(record.id, docId)) else { return nil }
                return DataHealthIssue(
                    id: "orphan-financial-attachment-\(record.id.uuidString)-\(docId.uuidString)",
                    title: loc("账目附件映射悬空"),
                    detail: issueDetail([projectName(record.projectId), Formatters.displayDateText(record.date), record.category.displayName, locFormat("缺失票据ID %@", shortId(docId))]),
                    systemImage: AppSymbol.missingDocument,
                    color: .appWarning,
                    severity: .high,
                    actionTitle: loc("打开账目"),
                    route: .financialRecord(projectId: record.projectId, recordId: record.id),
                    actions: [
                        .repair(
                            title: loc("修复该项"),
                            repair: .unlinkFinancialDocument(recordId: record.id, documentId: docId)
                        )
                    ]
                )
            }
        }
    }

    var orphanWarehouseAttachmentMappingIssues: [DataHealthIssue] {
        let invalid = latestScan?.invalidLinks.warehouse ?? []
        return store.projectWarehouseMovements.flatMap { movement in
            Set(movement.linkedDocumentIds).compactMap { docId in
                guard invalid.contains(.init(movement.id, docId)) else { return nil }
                let material = movement.materialName.isEmpty ? loc("未命名材料") : movement.materialName
                return DataHealthIssue(
                    id: "orphan-warehouse-attachment-\(movement.id.uuidString)-\(docId.uuidString)",
                    title: loc("仓库附件映射悬空"),
                    detail: issueDetail([projectName(movement.projectId), movement.date.storageText, material, locFormat("缺失附件ID %@", shortId(docId))]),
                    systemImage: "shippingbox.and.arrow.backward",
                    color: .appWarning,
                    severity: .high,
                    actionTitle: loc("打开仓库"),
                    route: .warehouseProject(projectId: movement.projectId),
                    actions: [
                        .repair(
                            title: loc("修复该项"),
                            repair: .unlinkWarehouseDocument(movementId: movement.id, documentId: docId)
                        )
                    ]
                )
            }
        }
    }

    var danglingDocumentLinkIssues: [DataHealthIssue] {
        let invalid = latestScan?.invalidLinks.documents ?? []
        return store.projectDocuments.compactMap { document in
            guard let linkedId = document.linkedFinancialRecordId,
                  invalid.contains(.init(document.id, linkedId)) else { return nil }
            return DataHealthIssue(
                id: "dangling-document-link-\(document.id.uuidString)",
                title: loc("资料关联账目缺失"),
                detail: issueDetail([projectName(document.projectId), document.title, locFormat("缺失账目ID %@", shortId(linkedId))]),
                systemImage: "link.badge.plus",
                color: .appWarning,
                severity: .high,
                actionTitle: loc("打开资料"),
                route: .document(projectId: document.projectId, documentId: document.id),
                actions: [
                    .repair(
                        title: loc("修复该项"),
                        repair: .clearDocumentLinkedFinancialRecord(documentId: document.id, recordId: linkedId)
                    )
                ]
            )
        }
    }

    private func fileOnlyIssues(
        _ fileNames: [String],
        title: String,
        systemImage: String,
        color: Color,
        severity: DataHealthIssueSeverity,
        kind: DataHealthOrphanFileKind
    ) -> [DataHealthIssue] {
        fileNames.map { fileName in
            DataHealthIssue(
                id: "\(title)-\(fileName)",
                title: title,
                detail: fileName,
                systemImage: systemImage,
                color: color,
                severity: severity,
                actionTitle: nil,
                route: nil,
                actions: [
                    .moveToTrash(
                        title: loc("移入回收站"),
                        file: DataHealthOrphanFile(kind: kind, fileName: fileName)
                    )
                ]
            )
        }
    }
}
