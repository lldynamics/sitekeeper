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
        guard !isRepairing else { return }
        isRepairing = true
        defer { isRepairing = false }
        guard let scan = await store.scanDataHealthNow(reason: .manual, includeSupplementalMetrics: false) else { return }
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
            detail: String(format: loc("%lld 项"), Int64(beforeCount)),
            source: "DataHealthView"
        )
        repairAttachmentReferenceIssues(scan.fileSnapshot)
        repairDocumentLinkReferenceIssues(scan.invalidLinks)
        repairMissingProjectReferenceIssues()

        guard await persistRepair(summary: loc("修复")) else { return }
        guard await store.scanDataHealthNow(reason: .manual) != nil else { return }
        let afterCount = referenceIssueCount
        let fixedCount = max(beforeCount - afterCount, 0)
        OperationAuditLog.record(
            action: .repair,
            outcome: .succeeded,
            summary: loc("修复"),
            detail: "\(String(format: loc("%lld 项"), Int64(fixedCount))) → \(String(format: loc("%lld 项"), Int64(afterCount)))",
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

    private func repairAttachmentReferenceIssues(_ files: DataHealthScanFileSnapshot) {
        let missingPhotos = Set(files.missingPhotoFileNames)
        let missingDocuments = Set(files.missingDocumentFileNames)
        let missingAttachments = Set(files.missingQuickNoteAttachmentFileNames)
        var repairedLogs = store.dailyLogs
        for index in repairedLogs.indices {
            if let fileName = repairedLogs[index].photoFileName,
               missingPhotos.contains(fileName) {
                repairedLogs[index].photoFileName = nil
            }
            repairedLogs[index].photos.removeAll { missingPhotos.contains($0.fileName) }
        }
        store.replaceDailyLogs(repairedLogs)
        if !missingPhotos.isEmpty {
            var projects = store.projects
            for p in projects.indices {
                for r in projects[p].acceptanceRecords.indices {
                    projects[p].acceptanceRecords[r].photoFileNames.removeAll { missingPhotos.contains($0) }
                }
            }
            store.replaceProjects(projects)
        }

        let missingDocumentIds = Set(
            store.projectDocuments
                .filter { missingDocuments.contains($0.fileName) }
                .map(\.id)
        )
        if !missingDocumentIds.isEmpty {
            _ = store.removeProjectDocuments(ids: missingDocumentIds)
        }

        var repairedQuickNotes = store.quickNotes
        for index in repairedQuickNotes.indices {
            repairedQuickNotes[index].attachments.removeAll {
                missingAttachments.contains($0.fileName)
            }
        }
        store.replaceQuickNotes(repairedQuickNotes)

        repairMethodAttachmentReferences(missingAttachments)

        var repairedTodos = store.siteTodos
        for index in repairedTodos.indices {
            if let fileName = repairedTodos[index].rectificationBeforePhotoFileName,
               missingPhotos.contains(fileName) {
                repairedTodos[index].rectificationBeforePhotoFileName = nil
            }
            if let fileName = repairedTodos[index].rectificationAfterPhotoFileName,
               missingPhotos.contains(fileName) {
                repairedTodos[index].rectificationAfterPhotoFileName = nil
            }
        }
        store.replaceSiteTodos(repairedTodos)
    }

    private func repairMethodAttachmentReferences(_ missingAttachments: Set<String>) {
        var repairedMethods = store.constructionMethods
        var didRepairMethods = false
        for index in repairedMethods.indices {
            let beforeAttachments = repairedMethods[index].attachments.count
            let beforeTutorials = repairedMethods[index].tutorialAttachments.count
            repairedMethods[index].attachments.removeAll {
                missingAttachments.contains($0.fileName)
            }
            repairedMethods[index].tutorialAttachments.removeAll {
                missingAttachments.contains($0.fileName)
            }
            if repairedMethods[index].attachments.count != beforeAttachments ||
                repairedMethods[index].tutorialAttachments.count != beforeTutorials {
                didRepairMethods = true
            }
        }
        if didRepairMethods {
            store.replaceConstructionMethods(repairedMethods)
        }
    }

    private func repairDocumentLinkReferenceIssues(_ invalid: DataHealthInvalidLinks) {
        var records = store.projectFinancialRecords
        for i in records.indices {
            let id = records[i].id
            records[i].linkedDocumentIds.removeAll { invalid.financial.contains(.init(id, $0)) }
        }
        store.replaceProjectFinancialRecords(records)

        var movements = store.projectWarehouseMovements
        for i in movements.indices {
            let id = movements[i].id
            movements[i].linkedDocumentIds.removeAll { invalid.warehouse.contains(.init(id, $0)) }
        }
        store.replaceProjectWarehouseMovements(movements)

        var documents = store.projectDocuments
        for i in documents.indices {
            if let id = documents[i].linkedFinancialRecordId, invalid.documents.contains(.init(documents[i].id, id)) {
                documents[i].linkedFinancialRecordId = nil
            }
        }
        store.replaceProjectDocuments(documents)
        repairAdditionalLinks(invalid.additional)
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
        guard !isRepairing, let confirmed = latestScan?.fileSnapshot else { return }
        isRepairing = true
        defer { isRepairing = false }
        let beforeCount = orphanFileIssueCount
        OperationAuditLog.record(
            action: .cleanup,
            outcome: .started,
            summary: loc("清理孤立原文件"),
            detail: String(format: loc("%lld 项"), Int64(beforeCount)),
            source: "DataHealthView"
        )
        do {
            try await quarantineOrphans(confirmed: confirmed)
        } catch {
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
        guard await store.scanDataHealthNow(reason: .manual) != nil else { return }
        reportOrphanCleanup(beforeCount: beforeCount)
    }

    private func reportOrphanCleanup(beforeCount: Int) {
        let afterCount = orphanFileIssueCount
        let cleanedCount = max(beforeCount - afterCount, 0)
        OperationAuditLog.record(
            action: .cleanup,
            outcome: .succeeded,
            summary: loc("清理"),
            detail: "\(String(format: loc("%lld 项"), Int64(cleanedCount))) → \(String(format: loc("%lld 项"), Int64(afterCount)))",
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

    func createDataHealthRepairTodo() async {
        guard !isRepairing, canCreateRepairTodo(projectID: nil) else { return }
        isRepairing = true
        defer { isRepairing = false }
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
        await saveRepairTodo(todo, success: loc("已生成健康整改待办"))
    }

    func exportHealthReport() {
        var lines = [
            locFormat("%@ 数据健康报告", AppBrand.displayName),
            locFormat("生成时间: %@", Formatters.displayNow()),
            locFormat("问题总数: %lld", Int64(totalIssues)),
            ""
        ]
        // Diagnostic exports contain counts only. Names, paths and free-form errors stay local.
        for section in issueSections {
            lines.append("[\(section.title)] \(section.items.count)")
            if section.items.isEmpty { lines.append(loc("未发现问题")) }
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
            (loc("health_missing_drawings"), missingDrawingFiles.count),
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

extension ProjectDocument {
    mutating func repairMissingSuccessor(validDocumentIDs: Set<UUID>) {
        guard let successor = replacedByDocumentId, !validDocumentIDs.contains(successor) else { return }
        replacedByDocumentId = nil
        if versionState == .superseded { versionState = .current }
    }
}
