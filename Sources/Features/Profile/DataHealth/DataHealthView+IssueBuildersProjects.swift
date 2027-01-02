import SwiftUI

extension DataHealthView {
    var autoFixableInvalidProjectRefIssues: [DataHealthIssue] {
        let projectIdSet = self.projectIdSet
        var issues = (latestScan?.invalidLinks.additional ?? []).map { link in
            invalidProjectIssue(
                id: "invalid-\(link.kind.rawValue)-\(link.project?.uuidString ?? "")-\(link.source)-\(link.target)-\(link.alias)",
                title: loc("health.invalidLink"),
                detail: issueDetail([linkTitle(link.kind), projectName(link.project), shortId(link.source), link.alias, "→", shortId(link.target)]),
                systemImage: "link.badge.plus",
                projectId: link.project ?? link.target,
                route: link.project.map { .project(projectId: $0, mode: nil) },
                repair: .clearInvalidLink(link)
            )
        }.sorted { $0.id < $1.id }
        issues += store.materialItems.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-material-project-\(item.id.uuidString)",
                title: loc("材料项目关联无效"),
                detail: issueDetail([item.name, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "shippingbox",
                projectId: id,
                route: .material(materialId: item.id),
                repair: .clearMaterialProject(itemId: item.id)
            )
        }
        issues += store.quoteItems.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-quote-project-\(item.id.uuidString)",
                title: loc("报价项目关联无效"),
                detail: issueDetail([item.name, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "doc.text",
                projectId: id,
                route: .quote(quoteId: item.id),
                repair: .clearQuoteProject(itemId: item.id)
            )
        }
        issues += store.laborRecords.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-labor-project-\(item.id.uuidString)",
                title: loc("人工项目关联无效"),
                detail: issueDetail([item.date.storageText, item.workType, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "person.2",
                projectId: id,
                route: .labor(laborId: item.id),
                repair: .clearLaborProject(recordId: item.id)
            )
        }
        issues += store.dailyLogs.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-log-project-\(item.id.uuidString)",
                title: loc("日志项目关联无效"),
                detail: issueDetail([item.date.storageText, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "book.pages",
                projectId: id,
                route: .dailyLog(projectId: nil, logId: item.id),
                repair: .clearDailyLogProject(logId: item.id)
            )
        }
        issues += store.siteTodos.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-todo-project-\(item.id.uuidString)",
                title: loc("待办项目关联无效"),
                detail: issueDetail([item.title, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "checklist",
                projectId: id,
                route: .siteTodo(projectId: nil, todoId: item.id),
                repair: .clearSiteTodoProject(todoId: item.id)
            )
        }
        issues += store.quickNotes.compactMap { item in
            guard let id = item.projectId, !projectIdSet.contains(id) else { return nil }
            return invalidProjectIssue(
                id: "invalid-quicknote-project-\(item.id.uuidString)",
                title: loc("随手记项目关联无效"),
                detail: issueDetail([item.title.isEmpty ? item.createdAt.storageText : item.title, locFormat("原项目ID %@", shortId(id))]),
                systemImage: "square.and.pencil",
                projectId: id,
                route: .quickNote(noteId: item.id),
                repair: .clearQuickNoteProject(noteId: item.id)
            )
        }
        return issues
    }

    private func linkTitle(_ kind: DataHealthInvalidLinks.Kind) -> String {
        switch kind {
        case .materialDraft: loc("材料单草稿")
        case .sharedContact: loc("联系人")
        case .changeOrder: loc("工程变更与增项")
        case .acceptance: loc("acceptance.records.sectionTitle")
        case .predecessor: loc("health.previousVersion")
        case .successor: loc("health.nextVersion")
        case .drawingDocument: loc("资料")
        case .drawingReference: loc("图纸")
        case .todoAnchor: loc("待办")
        }
    }

    var manualInvalidProjectRefIssues: [DataHealthIssue] {
        let projectIdSet = self.projectIdSet
        var issues: [DataHealthIssue] = []
        issues += store.progressTasks.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-progress-project-\(item.id.uuidString)",
                title: loc("进度项目关联无效"),
                detail: issueDetail([item.title, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: "calendar.badge.exclamationmark",
                projectId: item.projectId
            )
        }
        issues += store.projectDrawings.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-drawing-project-\(item.id.uuidString)",
                title: loc("图纸项目关联无效"),
                detail: issueDetail([item.name, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: "doc.viewfinder",
                projectId: item.projectId
            )
        }
        issues += store.projectContacts.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-contact-project-\(item.id.uuidString)",
                title: loc("联系人项目关联无效"),
                detail: issueDetail([item.name, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: "person.crop.rectangle.stack",
                projectId: item.projectId,
                route: .contact(contactId: item.id)
            )
        }
        issues += store.projectFinancialRecords.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-financial-project-\(item.id.uuidString)",
                title: loc("财务项目关联无效"),
                detail: issueDetail([Formatters.displayDateText(item.date), item.category.displayName, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: AppSymbol.receipt,
                projectId: item.projectId
            )
        }
        issues += store.projectDocuments.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-document-project-\(item.id.uuidString)",
                title: loc("资料项目关联无效"),
                detail: issueDetail([item.title, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: "doc.richtext",
                projectId: item.projectId
            )
        }
        issues += store.projectWarehouseMovements.compactMap { item in
            guard !projectIdSet.contains(item.projectId) else { return nil }
            return manualInvalidProjectIssue(
                id: "invalid-warehouse-project-\(item.id.uuidString)",
                title: loc("仓库项目关联无效"),
                detail: issueDetail([item.date.storageText, item.materialName, locFormat("原项目ID %@", shortId(item.projectId))]),
                systemImage: "shippingbox",
                projectId: item.projectId
            )
        }
        return issues
    }

    var storageIssueRows: [DataHealthIssue] {
        storageIssues.enumerated().map { offset, text in
            DataHealthIssue(
                id: "storage-issue-\(offset)-\(text.hashValue)",
                title: loc("存储错误记录"),
                detail: text,
                systemImage: "externaldrive.badge.exclamationmark",
                color: .appRisk,
                severity: .critical,
                actionTitle: nil,
                route: nil
            )
        }
    }

    private func invalidProjectIssue(
        id: String,
        title: String,
        detail: String,
        systemImage: String,
        projectId: UUID? = nil,
        route: DataHealthIssueRoute? = nil,
        repair: DataHealthIssueRepair
    ) -> DataHealthIssue {
        DataHealthIssue(
            id: id,
            title: title,
            detail: detail,
            systemImage: systemImage,
            color: .appWarning,
            severity: .high,
            actionTitle: loc("打开记录"),
            projectId: projectId,
            route: route,
            actions: [
                .repair(title: loc("修复该项"), repair: repair)
            ]
        )
    }

    private func manualInvalidProjectIssue(
        id: String,
        title: String,
        detail: String,
        systemImage: String,
        projectId: UUID? = nil,
        route: DataHealthIssueRoute? = nil
    ) -> DataHealthIssue {
        DataHealthIssue(
            id: id,
            title: title,
            detail: detail,
            systemImage: systemImage,
            color: .appWarning,
            severity: .high,
            actionTitle: route == nil ? loc("需手动处理") : loc("打开记录"),
            projectId: projectId,
            route: route
        )
    }
}
