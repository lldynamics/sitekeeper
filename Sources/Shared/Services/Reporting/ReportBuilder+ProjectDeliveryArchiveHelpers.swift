import Foundation

extension ReportBuilder {
    static func projectDeliveryChecklistText(
        project: Project,
        logs: [DailyLog],
        drawings: [ProjectDrawing],
        contacts: [ProjectContact],
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument],
        todos: [SiteTodo],
        quickNotes: [QuickNote]
    ) -> String {
        let zone = TimeZone.current
        let logExpectation = ProjectDeliveryLogCoverage.calculate(
            project: project, logs: logs, today: CalendarDay(date: Date(), timeZone: zone), timeZone: zone, sampleLimit: 20
        )
        let drawingsWithoutCurrent = projectPackageDrawingGroupsWithoutCurrentVersion(drawings)
        let currentDrawings = currentProjectPackageDrawings(drawings)
        let missingDrawingOriginalEntries = projectPackageMissingDrawingEntries(drawings)
        let openDrawingIssues = projectPackageOpenDrawingIssueRows(drawings: drawings, todos: todos)
        let missingReceipts = ProjectFinancialMetrics.missingReceiptRecords(
            financialRecords,
            documents: documents
        )
        let documentChecklist = DocumentArchiveChecklistSnapshot(
            documents: documents,
            requiredCategories: project.requiredDocumentCategories
        )
        let unsettledRecords = financialRecords.filter(\.isUnsettledFinancial)
        let unsettledAmount = unsettledRecords
            .reduce(MoneyValue.zero) { $0 + $1.amount }
        let deliveryHealth = projectDeliveryHealthReport(
            financialRecords: financialRecords,
            documents: documents,
            drawings: drawings,
            todos: todos,
            logs: logs,
            quickNotes: quickNotes, acceptanceRecords: project.acceptanceRecords
        )
        let advisoryWarningCount = [
            logExpectation.missingCount > 0,
            !openDrawingIssues.isEmpty,
            contacts.isEmpty,
            !unsettledRecords.isEmpty,
            documentChecklist.hasAttention
        ].filter { $0 }.count

        let sections = [
            projectDeliveryChecklistHeaderLines(project: project, logs: logs, deliveryHealth: deliveryHealth, advisoryWarningCount: advisoryWarningCount),
            projectDeliveryLogCoverageLines(logExpectation: logExpectation, logs: logs),
            projectDeliveryDrawingChecklistLines(drawings: drawings, currentDrawings: currentDrawings, drawingsWithoutCurrent: drawingsWithoutCurrent, missingDrawingOriginalEntries: missingDrawingOriginalEntries),
            projectDeliveryDocumentChecklistLines(financialRecords: financialRecords, missingReceipts: missingReceipts, documentChecklist: documentChecklist),
            projectDeliveryClosingChecklistLines(openDrawingIssues: openDrawingIssues, contacts: contacts, unsettledRecords: unsettledRecords, unsettledAmount: unsettledAmount)
        ]
        return sections.flatMap { $0 }.joined(separator: "\n")
    }

    private static func projectDeliveryChecklistHeaderLines(
        project: Project,
        logs: [DailyLog],
        deliveryHealth: ProjectDeliveryPackageHealthReport,
        advisoryWarningCount: Int
    ) -> [String] {
        var lines: [String] = [
            loc("交付前检查清单"),
            locFormat("项目: %@", project.name),
            locFormat("生成时间: %@", Formatters.displayNow()),
            locFormat("检查结论: %@", deliveryHealth.verdictDisplayName),
            locFormat("交付健康分: %lld/100", Int64(deliveryHealth.score)),
            locFormat("未通过项: %@", deliveryHealth.failedCheckDisplayText),
            advisoryWarningCount == 0 ? loc("建议检查: 无") : locFormat("建议检查: %lld 项", Int64(advisoryWarningCount)),
            "",
            loc("核心交付健康"),
            locFormat("   - 缺票据: %lld 笔", Int64(deliveryHealth.missingReceiptCount)),
            locFormat("   - 图纸: %lld 份", Int64(deliveryHealth.drawingCount)),
            locFormat("   - 当前版缺失: %lld 组", Int64(deliveryHealth.drawingGroupsWithoutCurrent.count)),
            locFormat("   - 未完成待办: %lld 项", Int64(deliveryHealth.openTodoCount)),
            locFormat("   - 备份状态: %@", deliveryHealth.backupState.detail),
            locFormat("   - 缺失原件: %lld 项", Int64(deliveryHealth.missingOriginalEntries.count)),
            "",
            loc("1. 施工日志"),
            locFormat("   - 已记录: %lld 条", Int64(logs.count))
        ]
        if !deliveryHealth.missingOriginalEntries.isEmpty {
            lines.append(locFormat("   - 缺失原件示例: %@", deliveryHealth.missingOriginalEntries.prefix(10).joined(separator: loc("、"))))
        }
        return lines
    }

    private static func projectDeliveryLogCoverageLines(
        logExpectation: ProjectDeliveryLogCoverage,
        logs: [DailyLog]
    ) -> [String] {
        var lines: [String] = []
        if logExpectation.expectedCount > 0 {
            lines.append(locFormat("   - 应覆盖施工日: %lld 天", Int64(logExpectation.expectedCount)))
            if logExpectation.missingCount == 0 {
                lines.append(loc("   - 结果: 已覆盖"))
            } else {
                lines.append(locFormat("   - 结果: 缺 %lld 天", Int64(logExpectation.missingCount)))
                lines.append(locFormat("   - 缺失日期: %@", logExpectation.samples.joined(separator: loc("、"))))
            }
        } else if logExpectation.isBeforeStart {
            lines.append(locFormat("   - 应覆盖施工日: %lld 天", Int64(0)))
            lines.append("   - " + loc("开工前"))
        } else if logs.isEmpty {
            lines.append(loc("   - 结果: 未设置开工日期，且未记录施工日志"))
        } else {
            lines.append(loc("   - 结果: 未设置完整工期，按现有日志交付"))
        }
        return lines
    }

    private static func projectDeliveryDrawingChecklistLines(
        drawings: [ProjectDrawing],
        currentDrawings: [ProjectDrawing],
        drawingsWithoutCurrent: [String],
        missingDrawingOriginalEntries: [String]
    ) -> [String] {
        var lines: [String] = [
            "",
            loc("2. 图纸当前版"),
            locFormat("   - 图纸数量: %lld 份", Int64(drawings.count)),
            locFormat("   - 当前版图纸: %lld 份", Int64(currentDrawings.count)),
            locFormat("   - 图纸原件: %lld 份", Int64(drawings.count)),
            locFormat("   - 缺失图纸原件: %lld 项", Int64(missingDrawingOriginalEntries.count))
        ]
        if drawings.isEmpty {
            lines.append(loc("   - 结果: 未上传图纸"))
        } else if drawingsWithoutCurrent.isEmpty {
            lines.append(loc("   - 结果: 所有图纸组均有当前版"))
        } else {
            lines.append(locFormat("   - 结果: %lld 组图纸未标记当前版", Int64(drawingsWithoutCurrent.count)))
            lines.append(locFormat("   - 图纸组: %@", drawingsWithoutCurrent.prefix(20).joined(separator: loc("、"))))
        }
        if !missingDrawingOriginalEntries.isEmpty {
            lines.append(locFormat("   - 缺失图纸: %@", missingDrawingOriginalEntries.prefix(20).joined(separator: loc("、"))))
        }
        return lines
    }

    private static func projectDeliveryDocumentChecklistLines(
        financialRecords: [ProjectFinancialRecord],
        missingReceipts: [ProjectFinancialRecord],
        documentChecklist: DocumentArchiveChecklistSnapshot
    ) -> [String] {
        var lines: [String] = [
            "",
            loc("3. 缺票检查"),
            locFormat("   - 需票据账目: %lld 笔", Int64(financialRecords.filter { $0.countsInBusinessMetrics && $0.requiresAttachment }.count)),
            missingReceipts.isEmpty ? loc("   - 结果: 全部已关联票据/资料") : locFormat("   - 结果: 还有 %lld 笔缺票", Int64(missingReceipts.count))
        ]

        lines += [
            "",
            loc("4. 施工资料清单"),
            locFormat("   - 覆盖: %lld/%lld 类", Int64(documentChecklist.coveredCount), Int64(documentChecklist.requiredCount)),
            locFormat("   - 缺项: %lld 类", Int64(documentChecklist.missingCount)),
            locFormat("   - 待处理: %lld 份", Int64(documentChecklist.actionCount)),
            locFormat("   - 退回修改: %lld 份", Int64(documentChecklist.returnedDocumentCount)),
            locFormat("   - 已归档: %lld 份", Int64(documentChecklist.archivedDocumentCount))
        ]
        lines += documentChecklist.items.map {
            "   - \($0.category.displayName): \($0.statusText) · \($0.detailText)"
        }
        return lines
    }

    private static func projectDeliveryClosingChecklistLines(
        openDrawingIssues: [ProjectDrawingOpenIssueRow],
        contacts: [ProjectContact],
        unsettledRecords: [ProjectFinancialRecord],
        unsettledAmount: MoneyValue
    ) -> [String] {
        var lines: [String] = [
            "",
            loc("5. 未关闭图纸问题"),
            locFormat("   - 未关闭问题: %lld 项", Int64(openDrawingIssues.count)),
            openDrawingIssues.isEmpty ? loc("   - 结果: 无未关闭图纸问题") : loc("   - 结果: 仍有图纸问题未关闭")
        ]
        lines += openDrawingIssues.prefix(20).map { issue in
            "   - \(drawingDisplayName(issue.drawing)) \(issue.drawing.version): \(issue.summary)"
        }

        lines += [
            "",
            loc("6. 联系人"),
            locFormat("   - 联系人数量: %lld 位", Int64(contacts.count)),
            contacts.isEmpty ? loc("   - 结果: 缺少项目联系人") : loc("   - 结果: 已维护联系人")
        ]

        lines += [
            "",
            loc("7. 未结清账目"),
            locFormat("   - 未结清笔数: %lld 笔", Int64(unsettledRecords.count)),
            locFormat("   - 未结清金额: %@", money(unsettledAmount)),
            unsettledRecords.isEmpty ? loc("   - 结果: 无未结清账目") : loc("   - 结果: 仍有未结清账目，建议交付前确认")
        ]

        lines += [
            "",
            loc("说明: 该清单由交付包导出时自动生成，供完工交付前核对使用。")
        ]
        return lines
    }

    static func projectDeliveryHealthReport(
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        todos: [SiteTodo],
        logs: [DailyLog],
        quickNotes: [QuickNote], acceptanceRecords: [ProjectAcceptanceRecord] = []
    ) -> ProjectDeliveryPackageHealthReport {
        ProjectDeliveryPackageHealthReport(
            missingReceiptCount: ProjectFinancialMetrics.missingReceiptRecords(
                financialRecords,
                documents: documents
            ).count,
            drawingCount: drawings.count,
            openTodoCount: todos.filter { !$0.isDone }.count,
            backupState: .current(),
            missingOriginalEntries: projectPackageMissingOriginalEntries(
                documents: documents,
                drawings: drawings,
                logs: logs,
                quickNotes: quickNotes,
                todos: todos, acceptanceRecords: acceptanceRecords
            ),
            drawingGroupsWithoutCurrent: projectPackageDrawingGroupsWithoutCurrentVersion(drawings)
        )
    }
}

struct ProjectDeliveryLogCoverage {
    let expectedCount: Int
    let missingCount: Int
    let samples: [String]
    let isBeforeStart: Bool

    static func calculate(
        project: Project, logs: [DailyLog], today: CalendarDay, timeZone: TimeZone, sampleLimit: Int = 5
    ) -> Self {
        guard let start = project.startDate.calendarDay(in: timeZone) else {
            return Self(expectedCount: 0, missingCount: logs.isEmpty ? 1 : 0, samples: [], isBeforeStart: false)
        }
        let end = min(project.expectedEndDate.calendarDay(in: timeZone) ?? today, today)
        guard start <= end, let first = start.date(in: .gmt), let last = end.date(in: .gmt) else {
            return Self(expectedCount: 0, missingCount: 0, samples: [], isBeforeStart: start > today)
        }
        // Business days are already normalized. Use a fixed zone to avoid DST gaps.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let count = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        let logged = Set(logs.compactMap { $0.date.calendarDay(in: timeZone) }.filter { start <= $0 && $0 <= end })
        let missing = max(0, count - logged.count)
        var samples: [String] = []
        var cursor = first
        while samples.count < min(sampleLimit, missing), cursor <= last {
            let day = CalendarDay(date: cursor, timeZone: .gmt)
            if !logged.contains(day) { samples.append(day.storageText) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return Self(expectedCount: count, missingCount: missing, samples: samples, isBeforeStart: false)
    }
}

/// One entry per archive destination. Shared source files intentionally remain separate
/// entries when they belong to different records or rectification stages.
struct ProjectPackageSourceReference {
    enum Storage {
        case document, drawing, photo, quickNote
    }

    let storage: Storage
    let sourceID: UUID
    let fileName: String
    let archivePath: String
    let missingDescription: String
    let checkProgress: String
    let writeProgress: String
    let issueDetails: [String: String]

    func validatedFileURL() throws -> URL {
        guard !fileName.isEmpty else { return AttachmentStoragePath.unavailableURL }
        switch storage {
        case .document: return try ProjectDocumentStorage.validatedFileURL(for: fileName)
        case .drawing: return try DrawingStorage.validatedFileURL(for: fileName)
        case .photo: return try PhotoStorage.validatedFileURL(for: fileName)
        case .quickNote: return try QuickNoteAttachmentStorage.validatedFileURL(for: fileName)
        }
    }

    var exists: Bool {
        guard let url = try? validatedFileURL() else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    var fileBytes: Int {
        guard let url = try? validatedFileURL() else { return 0 }
        return QuickNoteAttachmentStorage.fileSize(at: url)
    }
}

extension ReportBuilder {
    static func projectPackageSourceReferences(
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        logs: [DailyLog],
        quickNotes: [QuickNote],
        todos: [SiteTodo] = [], acceptanceRecords: [ProjectAcceptanceRecord] = []
    ) -> [ProjectPackageSourceReference] {
        var usedPaths = Set<String>()
        var nextSuffix: [String: Int] = [:]
        func uniqueArchivePath(_ proposed: String) -> String {
            if usedPaths.insert(proposed).inserted {
                return proposed
            }
            let ns = proposed as NSString
            let ext = ns.pathExtension
            let stem = ext.isEmpty ? proposed : ns.deletingPathExtension
            var counter = nextSuffix[proposed, default: 2]
            while true {
                let candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
                if usedPaths.insert(candidate).inserted {
                    nextSuffix[proposed] = counter + 1
                    return candidate
                }
                counter += 1
            }
        }

        var references = documents.map { document in
            ProjectPackageSourceReference(
                storage: .document, sourceID: document.id, fileName: document.fileName,
                archivePath: uniqueArchivePath("\(ProjectPackageSchema.documentDirectory)/\(safeZipName(document.title))-\(document.fileName)"),
                missingDescription: locFormat("资料 %@", document.title),
                checkProgress: locFormat("检查票据 %@", document.title),
                writeProgress: locFormat("打包票据 %@", document.title),
                issueDetails: ["asset_type": "project_document", "file_name": document.fileName, "item_title": document.title]
            )
        }
        references += drawings.map { drawing in
            ProjectPackageSourceReference(
                storage: .drawing, sourceID: drawing.id, fileName: drawing.fileName,
                archivePath: uniqueArchivePath("\(ProjectPackageSchema.drawingDirectory)/\(safeZipName(drawing.name))-\(drawing.fileName)"),
                missingDescription: locFormat("图纸 %@", drawing.name),
                checkProgress: locFormat("检查图纸 %@", drawing.name),
                writeProgress: locFormat("打包图纸 %@", drawing.name),
                issueDetails: ["asset_type": "project_drawing", "file_name": drawing.fileName, "item_title": drawing.name]
            )
        }
        appendPhotoReferences(logs: logs, todos: todos, to: &references, uniqueArchivePath: uniqueArchivePath)
        appendAcceptancePhotos(acceptanceRecords, to: &references, uniqueArchivePath: uniqueArchivePath)
        appendNoteReferences(quickNotes, to: &references, uniqueArchivePath: uniqueArchivePath)
        return references
    }

    private static func appendPhotoReferences(
        logs: [DailyLog], todos: [SiteTodo], to references: inout [ProjectPackageSourceReference],
        uniqueArchivePath: (String) -> String
    ) {
        for log in logs {
            let safeDate = safeZipName(log.date.storageText, fallback: "date")
            references += log.photoAttachments.map { photo in
                ProjectPackageSourceReference(
                    storage: .photo, sourceID: log.id, fileName: photo.fileName,
                    archivePath: uniqueArchivePath("\(ProjectPackageSchema.photoDirectory)/\(safeDate)-\(safeZipName(photo.tag.displayName))-\(photo.fileName)"),
                    missingDescription: locFormat("照片 %@ %@", log.date.storageText, photo.tag.displayName),
                    checkProgress: locFormat("检查照片 %@ %@", log.date.storageText, photo.tag.displayName),
                    writeProgress: locFormat("打包照片 %@ %@", log.date.storageText, photo.tag.displayName),
                    issueDetails: ["asset_type": "daily_log_photo", "file_name": photo.fileName, "log_date": log.date.storageText, "photo_tag": photo.tag.displayName]
                )
            }
        }
        for todo in todos {
            let stages: [(String?, String, PhotoTag)] = [
                (todo.rectificationBeforePhotoFileName, "before", .rectificationBefore),
                (todo.rectificationAfterPhotoFileName, "after", .rectificationAfter)
            ]
            for (name, stage, tag) in stages {
                guard let name, !name.isEmpty else { continue }
                references.append(ProjectPackageSourceReference(
                    storage: .photo, sourceID: todo.id, fileName: name,
                    archivePath: uniqueArchivePath("\(ProjectPackageSchema.photoDirectory)/todos/\(todo.id.uuidString)/\(stage)-\(name)"),
                    missingDescription: locFormat("照片 %@ %@", todo.title, tag.displayName),
                    checkProgress: locFormat("检查照片 %@ %@", todo.title, tag.displayName),
                    writeProgress: locFormat("打包照片 %@ %@", todo.title, tag.displayName),
                    issueDetails: ["asset_type": "todo_rectification_photo", "file_name": name, "todo_id": todo.id.uuidString, "photo_stage": stage]
                ))
            }
        }
    }

    private static func appendNoteReferences(
        _ quickNotes: [QuickNote], to references: inout [ProjectPackageSourceReference],
        uniqueArchivePath: (String) -> String
    ) {
        for note in quickNotes {
            let title = safeZipName(note.title, fallback: "quick_note")
            let created = safeZipName(Formatters.displayDateText(note.createdAt))
            let displayTitle = note.title.isEmpty ? Formatters.displayDateText(note.createdAt) : note.title
            references += note.attachments.map { attachment in
                ProjectPackageSourceReference(
                    storage: .quickNote, sourceID: note.id, fileName: attachment.fileName,
                    archivePath: uniqueArchivePath("\(ProjectPackageSchema.quickNoteDirectory)/\(attachment.attachmentKind.rawValue)/\(created)-\(title)-\(attachment.fileName)"),
                    missingDescription: locFormat("随手记附件 %@", note.title.isEmpty ? note.createdAt.storageText : note.title),
                    checkProgress: locFormat("检查随手记附件 %@", displayTitle),
                    writeProgress: locFormat("打包随手记附件 %@", displayTitle),
                    issueDetails: ["asset_type": "quick_note_attachment", "file_name": attachment.fileName, "item_title": note.title]
                )
            }
        }
    }
}
