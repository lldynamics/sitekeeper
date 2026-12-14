import Foundation

extension DataHealthView {
    func handleHealthReportExportCompletion(_ result: Result<URL, Error>) {
        let outcome = ExportCompletionHandler.evaluate(result, source: "DataHealthView")
        operationNotice = ExportCompletionHandler.notice(for: outcome) {
            guard exportPayload != nil else { return }
            showExporter = true
        }
    }

    func repairReferenceIssues() async {
        do {
            try store.requireMaintenanceAllowed()
        } catch {
            AppHaptics.warning()
            operationNotice = .info(error.localizedDescription)
            return
        }
        let beforeCount = referenceIssueCount
        OperationAuditLog.record(
            action: .repair,
            outcome: .started,
            summary: loc("修复引用与关联（不删原件）"),
            detail: String(format: loc("%d 项"), beforeCount),
            source: "DataHealthView"
        )
        repairAttachmentReferenceIssues()
        repairDocumentLinkReferenceIssues()
        repairMissingProjectReferenceIssues()

        store.scheduleSave()
        guard await store.scanDataHealthNow(reason: .manual) != nil else { return }
        let afterCount = referenceIssueCount
        let fixedCount = max(beforeCount - afterCount, 0)
        OperationAuditLog.record(
            action: .repair,
            outcome: .succeeded,
            summary: loc("修复"),
            detail: "\(String(format: loc("%d 项"), fixedCount)) → \(String(format: loc("%d 项"), afterCount))",
            source: "DataHealthView"
        )
        AppHaptics.success()
        operationNotice = .info(
            String(
                format: loc("已修复 %lld 项，剩余 %lld 项"),
                Int64(fixedCount),
                Int64(afterCount)
            )
        )
    }

    private func repairAttachmentReferenceIssues() {
        var repairedLogs = store.dailyLogs
        for index in repairedLogs.indices {
            if let fileName = repairedLogs[index].photoFileName,
               !PhotoStorage.exists(fileName: fileName) {
                repairedLogs[index].photoFileName = nil
            }
            repairedLogs[index].photos.removeAll { !PhotoStorage.exists(fileName: $0.fileName) }
        }
        store.replaceDailyLogs(repairedLogs)

        let missingDocumentIds = Set(
            store.projectDocuments
                .filter { !ProjectDocumentStorage.exists(fileName: $0.fileName) }
                .map(\.id)
        )
        if !missingDocumentIds.isEmpty {
            _ = store.removeProjectDocuments(ids: missingDocumentIds)
        }

        var repairedQuickNotes = store.quickNotes
        for index in repairedQuickNotes.indices {
            repairedQuickNotes[index].attachments.removeAll {
                !QuickNoteAttachmentStorage.exists(fileName: $0.fileName)
            }
        }
        store.replaceQuickNotes(repairedQuickNotes)

        var repairedMethods = store.constructionMethods
        var didRepairMethods = false
        for index in repairedMethods.indices {
            let beforeAttachments = repairedMethods[index].attachments.count
            let beforeTutorials = repairedMethods[index].tutorialAttachments.count
            repairedMethods[index].attachments.removeAll {
                !QuickNoteAttachmentStorage.exists(fileName: $0.fileName)
            }
            repairedMethods[index].tutorialAttachments.removeAll {
                !QuickNoteAttachmentStorage.exists(fileName: $0.fileName)
            }
            if repairedMethods[index].attachments.count != beforeAttachments ||
                repairedMethods[index].tutorialAttachments.count != beforeTutorials {
                didRepairMethods = true
            }
        }
        if didRepairMethods {
            store.replaceConstructionMethods(repairedMethods)
        }

        var repairedTodos = store.siteTodos
        for index in repairedTodos.indices {
            if let fileName = repairedTodos[index].rectificationBeforePhotoFileName,
               !PhotoStorage.exists(fileName: fileName) {
                repairedTodos[index].rectificationBeforePhotoFileName = nil
            }
            if let fileName = repairedTodos[index].rectificationAfterPhotoFileName,
               !PhotoStorage.exists(fileName: fileName) {
                repairedTodos[index].rectificationAfterPhotoFileName = nil
            }
        }
        store.replaceSiteTodos(repairedTodos)
    }

    private func repairDocumentLinkReferenceIssues() {
        let validDocumentIds = Set(store.projectDocuments.map(\.id))
        var financialRecords = store.projectFinancialRecords
        for index in financialRecords.indices {
            financialRecords[index].linkedDocumentIds.removeAll { !validDocumentIds.contains($0) }
        }
        store.replaceProjectFinancialRecords(financialRecords)

        var warehouseMovements = store.projectWarehouseMovements
        for index in warehouseMovements.indices {
            warehouseMovements[index].linkedDocumentIds.removeAll { !validDocumentIds.contains($0) }
        }
        store.replaceProjectWarehouseMovements(warehouseMovements)

        let validRecordIds = Set(store.projectFinancialRecords.map(\.id))
        var projectDocumentsForLinks = store.projectDocuments
        for index in projectDocumentsForLinks.indices {
            if let linkedId = projectDocumentsForLinks[index].linkedFinancialRecordId,
               !validRecordIds.contains(linkedId) {
                projectDocumentsForLinks[index].linkedFinancialRecordId = nil
            }
            if let replacesId = projectDocumentsForLinks[index].replacesDocumentId,
               !validDocumentIds.contains(replacesId) {
                projectDocumentsForLinks[index].replacesDocumentId = nil
            }
            if let replacedById = projectDocumentsForLinks[index].replacedByDocumentId,
               !validDocumentIds.contains(replacedById) {
                projectDocumentsForLinks[index].replacedByDocumentId = nil
            }
        }
        store.replaceProjectDocuments(projectDocumentsForLinks)

        var drawingsForLinks = store.projectDrawings
        var didChangeDrawings = false
        for index in drawingsForLinks.indices where drawingsForLinks[index].linkedDocumentIDs.contains(where: { !validDocumentIds.contains($0) }) {
            drawingsForLinks[index].linkedDocumentIDs.removeAll { !validDocumentIds.contains($0) }
            didChangeDrawings = true
        }
        if didChangeDrawings {
            store.replaceProjectDrawings(drawingsForLinks)
        }

        var projectsForLinks = store.projects
        var didChangeProjects = false
        for pIndex in projectsForLinks.indices {
            for oIndex in projectsForLinks[pIndex].changeOrders.indices
                where projectsForLinks[pIndex].changeOrders[oIndex].documentIDs.contains(where: { !validDocumentIds.contains($0) }) {
                projectsForLinks[pIndex].changeOrders[oIndex].documentIDs.removeAll { !validDocumentIds.contains($0) }
                didChangeProjects = true
            }
        }
        if didChangeProjects {
            store.replaceProjects(projectsForLinks)
        }
    }

    private func repairMissingProjectReferenceIssues() {
        let validProjectIds = Set(store.projects.map(\.id))
        var materialItems = store.materialItems
        for index in materialItems.indices where invalidOptionalProjectId(materialItems[index].projectId, validProjectIds: validProjectIds) {
            materialItems[index].projectId = nil
        }
        store.replaceMaterialItems(materialItems)

        var quoteItems = store.quoteItems
        for index in quoteItems.indices where invalidOptionalProjectId(quoteItems[index].projectId, validProjectIds: validProjectIds) {
            quoteItems[index].projectId = nil
        }
        store.replaceQuoteItems(quoteItems)

        var laborRecords = store.laborRecords
        for index in laborRecords.indices where invalidOptionalProjectId(laborRecords[index].projectId, validProjectIds: validProjectIds) {
            laborRecords[index].projectId = nil
        }
        store.replaceLaborRecords(laborRecords)

        var logs = store.dailyLogs
        for index in logs.indices where invalidOptionalProjectId(logs[index].projectId, validProjectIds: validProjectIds) {
            logs[index].projectId = nil
        }
        store.replaceDailyLogs(logs)

        var todos = store.siteTodos
        for index in todos.indices where invalidOptionalProjectId(todos[index].projectId, validProjectIds: validProjectIds) {
            todos[index].projectId = nil
        }
        store.replaceSiteTodos(todos)
        var quickNotes = store.quickNotes
        for index in quickNotes.indices where invalidOptionalProjectId(quickNotes[index].projectId, validProjectIds: validProjectIds) {
            quickNotes[index].projectId = nil
        }
        store.replaceQuickNotes(quickNotes)
    }

    func clearMediaThumbnailCaches() {
        do {
            try store.requireMaintenanceAllowed()
        } catch {
            AppHaptics.warning()
            operationNotice = .info(error.localizedDescription)
            return
        }
        PhotoStorage.clearThumbnailCache()
        QuickNoteAttachmentStorage.clearThumbnailCache()
        store.runDataHealthScanNow(reason: .manual)
        AppHaptics.success()
        operationNotice = .info(loc("已清理缩略图缓存"))
    }

    func cleanupOrphanFiles() async {
        do {
            try store.requireMaintenanceAllowed()
        } catch {
            AppHaptics.warning()
            operationNotice = .info(error.localizedDescription)
            return
        }
        let liveSnapshot = DataHealthScanner.scan(
            input: DataHealthScanInput(store: store),
            reason: .manual,
            includeSupplementalMetrics: false
        ).fileSnapshot
        let beforeCount = liveSnapshot.orphanPhotoFileNames.count
            + liveSnapshot.orphanDrawingFileNames.count
            + liveSnapshot.orphanDocumentFileNames.count
            + liveSnapshot.orphanQuickNoteAttachmentFileNames.count
        OperationAuditLog.record(
            action: .cleanup,
            outcome: .started,
            summary: loc("清理孤立原文件"),
            detail: String(format: loc("%d 项"), beforeCount),
            source: "DataHealthView"
        )
        do {
            try DataStoreDeferredFileCleanup.deletePhotoFilesOrThrow(
                liveSnapshot.orphanPhotoFileNames,
                summary: "dataHealth.orphanPhotos"
            )
            try DataStoreDeferredFileCleanup.deleteDrawingFilesOrThrow(
                liveSnapshot.orphanDrawingFileNames,
                summary: "dataHealth.orphanDrawings"
            )
            try DataStoreDeferredFileCleanup.deleteProjectDocumentFilesOrThrow(
                liveSnapshot.orphanDocumentFileNames,
                summary: "dataHealth.orphanProjectDocuments"
            )
            try DataStoreDeferredFileCleanup.deleteQuickNoteAttachmentFilesOrThrow(
                liveSnapshot.orphanQuickNoteAttachmentFileNames,
                summary: "dataHealth.orphanQuickNoteAttachments"
            )
        } catch {
            store.scheduleSave()
            _ = await store.scanDataHealthNow(reason: .manual)
            OperationAuditLog.record(
                action: .cleanup,
                outcome: .failed,
                summary: loc("清理"),
                detail: error.localizedDescription,
                source: "DataHealthView"
            )
            AppHaptics.error()
            operationNotice = .info(error.localizedDescription)
            return
        }
        store.scheduleSave()
        guard await store.scanDataHealthNow(reason: .manual) != nil else { return }
        let afterCount = orphanFileIssueCount
        let cleanedCount = max(beforeCount - afterCount, 0)
        OperationAuditLog.record(
            action: .cleanup,
            outcome: .succeeded,
            summary: loc("清理"),
            detail: "\(String(format: loc("%d 项"), cleanedCount)) → \(String(format: loc("%d 项"), afterCount))",
            source: "DataHealthView"
        )
        AppHaptics.success()
        operationNotice = .info(
            String(
                format: loc("已清理 %lld 个孤立原文件，剩余 %lld 个"),
                Int64(cleanedCount),
                Int64(afterCount)
            )
        )
    }

    func createDataHealthRepairTodo() {
        let issueCount = totalIssues
        guard issueCount > 0 else {
            AppHaptics.warning()
            operationNotice = .info(loc("没有可生成待办的数据健康异常"))
            return
        }

        let marker = "[data-health:repair]"
        let hasDuplicate = store.siteTodos.contains { todo in
            !todo.isDone && todo.note.contains(marker)
        }
        guard !hasDuplicate else {
            AppHaptics.warning()
            operationNotice = .info(loc("数据健康整改待办已存在"))
            return
        }

        let todo = SiteTodo(
            title: loc("处理数据健康异常"),
            dueDate: .day(CalendarDay(date: Date())),
            priority: .high,
            issueType: .general,
            note: dataHealthRepairTodoNote(issueCount: issueCount, marker: marker),
            projectId: nil
        )
        store.insertSiteTodoAtTop(todo)
        store.scheduleSave()
        AppHaptics.success()
        operationNotice = .info(loc("已生成健康整改待办"))
    }

    func exportHealthReport() {
        let sections: [(String, [String])] = [
            (loc("缺失照片文件"), missingPhotoFileIssues.map(\.exportText)),
            (loc("缺失票据文件"), missingDocumentFileIssues.map(\.exportText)),
            (loc("缺失随手记附件"), missingQuickNoteAttachmentIssues.map(\.exportText)),
            (loc("孤立照片文件"), orphanPhotoFileIssues.map(\.exportText)),
            (loc("孤立图纸文件"), orphanDrawingFileIssues.map(\.exportText)),
            (loc("孤立票据文件"), orphanDocumentFileIssues.map(\.exportText)),
            (loc("孤立随手记附件"), orphanQuickNoteAttachmentIssues.map(\.exportText)),
            (loc("孤立附件映射"), orphanAttachmentMappingIssues.map(\.exportText)),
            (loc("仓库悬空附件映射"), orphanWarehouseAttachmentMappingIssues.map(\.exportText)),
            (loc("资料悬空关联"), danglingDocumentLinkIssues.map(\.exportText)),
            (loc("无效项目关联（可自动修复）"), autoFixableInvalidProjectRefIssues.map(\.exportText)),
            (loc("无效项目关联（需手动处理）"), manualInvalidProjectRefIssues.map(\.exportText)),
            (loc("存储错误记录"), storageIssueRows.map(\.exportText))
        ]
        var lines = [
            locFormat("%@ 数据健康报告", AppBrand.displayName),
            locFormat("生成时间: %@", Formatters.displayNow()),
            locFormat("问题总数: %d", totalIssues),
            ""
        ]
        for (title, items) in sections {
            lines.append("[\(title)] \(items.count)")
            if items.isEmpty {
                lines.append(loc("未发现问题"))
            } else {
                lines.append(contentsOf: items)
            }
            lines.append("")
        }
        exportPayload = ExportPayload(
            data: Data(lines.joined(separator: "\n").utf8),
            contentType: .plainText,
            defaultFilename: loc("数据健康报告.txt")
        )
        showExporter = true
    }

    private func invalidOptionalProjectId(_ id: UUID?, validProjectIds: Set<UUID>) -> Bool {
        guard let id else { return false }
        return !validProjectIds.contains(id)
    }

    private func dataHealthRepairTodoNote(issueCount: Int, marker: String) -> String {
        var lines = [
            String(
                format: loc("数据健康检查发现 %lld 个异常，请处理缺失文件、无效关联或孤立原文件。"),
                Int64(issueCount)
            )
        ]
        let breakdown: [(String, Int)] = [
            (loc("缺失照片"), missingPhotoFiles.count),
            (loc("缺失票据文件"), missingDocumentFiles.count),
            (loc("缺失随手记附件"), missingQuickNoteAttachmentFiles.count),
            (loc("孤立照片文件"), orphanPhotoFiles.count),
            (loc("孤立图纸文件"), orphanDrawingFiles.count),
            (loc("孤立票据文件"), orphanDocumentFiles.count),
            (loc("孤立随手记附件"), orphanQuickNoteAttachmentFiles.count),
            (loc("孤立附件映射"), orphanAttachmentMappings.count),
            (loc("仓库悬空附件映射"), orphanWarehouseAttachmentMappings.count),
            (loc("资料悬空关联"), danglingDocumentLinks.count),
            (loc("无效项目关联"), invalidProjectRefs.count),
            (loc("存储错误记录"), storageIssues.count)
        ]
        for (title, count) in breakdown where count > 0 {
            lines.append("\(title): \(count)")
        }
        lines.append(marker)
        return lines.joined(separator: "\n")
    }
}
