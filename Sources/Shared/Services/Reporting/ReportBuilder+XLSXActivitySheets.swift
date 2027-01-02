import Foundation

extension ReportBuilder {
    static func dailyLogsXLSXSheet(_ logs: [DailyLog], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("日期"), width: 14),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("天气"), width: 12),
            .init(AppLocalization.string("人数"), width: 10),
            .init(AppLocalization.string("内容"), width: 38),
            .init(AppLocalization.string("安全"), width: 24),
            .init(AppLocalization.string("明日计划"), width: 24)
        ]
        let rows: [[XLSXCell]] = logs.map { log in
            [
                .text(log.date.storageText),
                .text(log.projectId.flatMap { projectNames[$0] } ?? ""),
                .text(log.weather),
                log.workers.isValid ? .number(log.workers.decimal) : .empty,
                .text(log.content),
                .text(log.safety),
                .text(log.tomorrowPlan)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("施工日志"), columns: columns, rows: rows)
    }

    static func todosXLSXSheet(_ todos: [SiteTodo], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("标题"), width: 28),
            .init(AppLocalization.string("优先级"), width: 10),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("截止日期"), width: 14),
            .init(AppLocalization.string("负责人"), width: 14),
            .init(AppLocalization.string("备注"), width: 26)
        ]
        let rows: [[XLSXCell]] = todos.map { todo in
            [
                .text(todo.projectId.flatMap { projectNames[$0] } ?? ""),
                .text(todo.title),
                .text(todo.priority.displayName),
                .text(todo.isDone ? AppLocalization.string("已完成") : AppLocalization.string("未完成")),
                .text(todo.dueDate.storageText),
                .text(todo.owner),
                .text(todo.visibleNote(masked: AppPrivacyMask.isEnabled))
            ]
        }
        return XLSXSheet(name: AppLocalization.string("现场待办"), columns: columns, rows: rows)
    }

    static func progressXLSXSheet(_ tasks: [ProgressTask], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("名称"), width: 24),
            .init(AppLocalization.string("开始日期"), width: 14),
            .init(AppLocalization.string("截止日期"), width: 14),
            .init(AppLocalization.string("进度"), width: 12),
            .init(AppLocalization.string("备注"), width: 26)
        ]
        let rows: [[XLSXCell]] = tasks.map { task in
            [
                .text(projectNames[task.projectId] ?? ""),
                .text(task.title),
                .text(task.startDate.storageText),
                .text(task.dueDate.storageText),
                .number(Decimal((task.clampedCompletion * 100).rounded())),
                .text(task.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("施工进度"), columns: columns, rows: rows)
    }

    static func documentsXLSXSheet(_ docs: [ProjectDocument], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("标题"), width: 24),
            .init(AppLocalization.string("分类"), width: 14),
            .init(AppLocalization.string("归档编号"), width: 16),
            .init(AppLocalization.string("文件名"), width: 22),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        let rows: [[XLSXCell]] = docs.map { doc in
            [
                .text(projectNames[doc.projectId] ?? ""),
                .text(doc.title),
                .text(doc.category.displayName),
                .text(doc.archiveNumber),
                .text(doc.fileName),
                .text(doc.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("项目资料"), columns: columns, rows: rows)
    }

    static func drawingsXLSXSheet(_ drawings: [ProjectDrawing], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("名称"), width: 24),
            .init(AppLocalization.string("图号"), width: 16),
            .init(AppLocalization.string("版本"), width: 10),
            .init(AppLocalization.string("文件名"), width: 22),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        let rows: [[XLSXCell]] = drawings.map { d in
            [
                .text(projectNames[d.projectId] ?? ""),
                .text(d.name),
                .text(d.drawingNumber),
                .text(d.version),
                .text(d.fileName),
                .text(d.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("图纸台账"), columns: columns, rows: rows)
    }

    static func contactsXLSXSheet(_ contacts: [ProjectContact], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("姓名"), width: 16),
            .init(AppLocalization.string("角色"), width: 12),
            .init(AppLocalization.string("单位"), width: 20),
            .init(AppLocalization.string("电话"), width: 16),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        let rows: [[XLSXCell]] = contacts.map { c in
            [
                .text(projectNames[c.projectId] ?? ""),
                .text(c.name),
                .text(c.role.displayName),
                .text(c.company),
                .text(c.phone),
                .text(c.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("联系人"), columns: columns, rows: rows)
    }

    static func quickNotesXLSXSheet(_ notes: [QuickNote], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("日期"), width: 16),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("标题"), width: 22),
            .init(AppLocalization.string("内容"), width: 42)
        ]
        let rows: [[XLSXCell]] = notes.map { note in
            [
                .text(note.createdAt.storageText),
                .text(note.projectId.flatMap { projectNames[$0] } ?? ""),
                .text(note.title),
                .text(note.content)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("随手记"), columns: columns, rows: rows)
    }
}
