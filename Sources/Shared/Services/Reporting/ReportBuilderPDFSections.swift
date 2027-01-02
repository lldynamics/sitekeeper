import Foundation

enum ReportBuilderPDFSections {
    static func appendSections(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        appendCostSections(snapshot: snapshot, options: options, lines: &lines)
        appendActivitySections(snapshot: snapshot, options: options, lines: &lines)
        appendFinanceSections(snapshot: snapshot, options: options, lines: &lines)
        appendProjectRegister(snapshot: snapshot, options: options, lines: &lines)
        appendSupportingSections(snapshot: snapshot, options: options, lines: &lines)
    }

    private static func appendCostSections(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        let currencyDisplayMode = options.currencyDisplayMode
        if options.includeMaterials {
            lines.append(AppLocalization.string("材料清单"))
            lines += snapshot.materialItems.map {
                String(format: AppLocalization.string("report_pdf_material_line_format"),
                       $0.name, String(describing: $0.quantity), $0.unit,
                       ReportBuilder.money($0.unitPrice, currencyDisplayMode: currencyDisplayMode),
                       ReportBuilder.costDisplay(ReportBuilder.materialExportAmount($0), currencyDisplayMode: currencyDisplayMode))
            }
            lines.append("")
        }
        if options.includeQuotes {
            func quoteValue(_ amount: MoneyValue?) -> String {
                amount.map { ReportBuilder.money($0, currencyDisplayMode: currencyDisplayMode) }
                    ?? AppLocalization.string("金额待核对")
            }
            let total = QuotationReferenceSummary(items: snapshot.quoteItems).amounts?.total
            lines.append(String(format: AppLocalization.string("report_pdf_section_total_format"),
                                AppLocalization.string("报价明细"), quoteValue(total)))
            lines += snapshot.quoteItems.map {
                "- \($0.name)  \($0.quantity)\($0.unit)  \(quoteValue(ProjectBusinessQuoteMetrics.strictAmount($0)))"
            }
            lines.append("")
        }
        if options.includeLabor {
            lines.append(AppLocalization.string("人工记录"))
            lines += snapshot.laborRecords.map {
                String(format: AppLocalization.string("report_pdf_labor_line_format"),
                       String(describing: $0.date), String(describing: $0.workers), String(describing: $0.hours), $0.workloadUnit.displayName,
                       ReportBuilder.money($0.unitRate, currencyDisplayMode: currencyDisplayMode), $0.workloadUnit.displayName,
                       ReportBuilder.costDisplay(ReportBuilder.laborExportAmount($0), currencyDisplayMode: currencyDisplayMode), $0.note)
            }
            lines.append("")
        }
    }

    private static func appendActivitySections(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        if options.includeDailyLogs {
            lines.append(AppLocalization.string("施工日志"))
            lines += snapshot.dailyLogs.map { "- \($0.date) \($0.weather) \($0.workers)  \($0.content)" }
            lines.append("")
        }
        if options.includeTodos && !snapshot.siteTodos.isEmpty {
            lines.append(AppLocalization.string("现场待办"))
            lines += snapshot.siteTodos.map {
                "- \($0.dueDate) [\($0.priority.displayName)] [\($0.issueType.displayName)] \($0.isDone ? AppLocalization.string("完成") : $0.isOverdue ? AppLocalization.string("延期") : AppLocalization.string("待办"))  \($0.title) \($0.owner)"
            }
            lines.append("")
        }
        if options.includeProgress {
            lines.append(AppLocalization.string("进度任务"))
            lines += snapshot.progressTasks.map {
                "- \($0.title)  \($0.completionPercent)%  \($0.startDate)-\($0.dueDate)"
            }
        }
    }

    private static func appendFinanceSections(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        let currencyDisplayMode = options.currencyDisplayMode
        if options.includeProjectFinance {
            lines.append("")
            lines.append(AppLocalization.string("项目财务流水"))
            lines += snapshot.projectFinancialRecords.sorted(by: { $0.date > $1.date }).map {
                let reminder = $0.hasDueReminder
                    ? String(format: AppLocalization.string("report_pdf_due_reminder_format"), String(describing: $0.dueDate), $0.normalizedReminderStatus.displayName)
                    : ""
                return String(format: AppLocalization.string("report_pdf_financial_line_format"),
                              Formatters.displayDateText($0.date), $0.direction.displayName, $0.category.displayName, $0.normalizedStatus.displayName,
                              reminder, ReportBuilder.money($0.amount, currencyDisplayMode: currencyDisplayMode), $0.counterparty, Int64($0.linkedDocumentIds.count))
            }
        }
        if options.includeProjectDocuments {
            let checklistRows = ReportBuilder.projectDocumentChecklistExportRows(snapshot: snapshot)
            let missingCount = checklistRows.filter { $0.item.isMissing }.count
            let actionCount = checklistRows.reduce(0) { $0 + $1.item.actionCount }
            let archivedDocumentCount = checklistRows.reduce(0) { $0 + $1.item.archivedCount }
            lines.append("")
            lines.append(AppLocalization.string("施工资料清单"))
            lines.append(String(format: AppLocalization.string("模板项 %lld 类 · 缺项 %lld · 待处理 %lld · 已归档 %lld"), Int64(checklistRows.count), Int64(missingCount), Int64(actionCount), Int64(archivedDocumentCount)))
            lines += checklistRows.map {
                let projectName = $0.projectName.isEmpty ? "" : "\($0.projectName)  "
                return "- [\($0.item.statusText)] \(projectName)\($0.item.category.displayName)  \($0.item.detailText)"
            }
            lines.append("")
            lines.append(AppLocalization.string("项目票据与资料"))
            lines += snapshot.projectDocuments.sorted(by: { $0.createdAt > $1.createdAt }).map {
                let register = [$0.versionDisplayText, $0.submissionStatus.displayName, $0.responsiblePerson, Formatters.displayDateText($0.formedAt), $0.archiveNumber, $0.workSection]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                return String(format: AppLocalization.string("report_pdf_document_line_format"),
                              Formatters.displayDateText($0.createdAt), $0.category.displayName, $0.title, Int64($0.pageCount),
                              ReportBuilder.money($0.amount, currencyDisplayMode: currencyDisplayMode), register)
            }
        }
    }

    private static func appendProjectRegister(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        if options.includeProjectContacts && !snapshot.projectContacts.isEmpty {
            lines.append("")
            lines.append(AppLocalization.string("项目联系人"))
            lines += snapshot.projectContacts.map { "- \($0.name) [\($0.roleDisplayName)] \($0.phone) \($0.company)" }
        }
        if options.includeProjectDrawings && !snapshot.projectDrawings.isEmpty {
            lines.append("")
            lines.append(AppLocalization.string("图纸索引"))
            lines += snapshot.projectDrawings.map { drawing in
                let linkParts = [
                    drawing.linkedTodoIDs.isEmpty ? "" : String(format: AppLocalization.string("待办 %lld"), Int64(drawing.linkedTodoIDs.count)),
                    drawing.linkedLogIDs.isEmpty ? "" : String(format: AppLocalization.string("日志 %lld"), Int64(drawing.linkedLogIDs.count)),
                    drawing.linkedDocumentIDs.isEmpty ? "" : String(format: AppLocalization.string("资料 %lld"), Int64(drawing.linkedDocumentIDs.count))
                ]
                .filter { !$0.isEmpty }
                let register = [
                    drawing.drawingNumber.isEmpty ? "" : String(format: AppLocalization.string("图号: %@"), drawing.drawingNumber),
                    drawing.discipline,
                    drawing.floorArea,
                    drawing.isCurrentVersion ? AppLocalization.string("当前版") : AppLocalization.string("历史版"),
                    drawing.issuedAt.isEmpty ? "" : String(format: AppLocalization.string("出图: %@"), drawing.issuedAt.storageText),
                    drawing.receiver.isEmpty ? "" : String(format: AppLocalization.string("接收: %@"), drawing.receiver),
                    drawing.fileAvailabilityStatus.displayName,
                    drawing.externalOpenFailureReason.isEmpty ? "" : String(format: AppLocalization.string("外部打开失败：%@"), drawing.externalOpenFailureReason),
                    linkParts.isEmpty ? "" : String(format: AppLocalization.string("关联: %@"), linkParts.joined(separator: " · "))
                ]
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: " · ")
                return "- \(drawing.name) \(drawing.fileType) v\(drawing.version) [\(drawing.issueStatus.displayName)]  \(register)"
            }
        }
    }

    private static func appendSupportingSections(
        snapshot: BackupSnapshot,
        options: ExportContentOptions,
        lines: inout [String]
    ) {
        if options.includeWarehouseMovements && !snapshot.projectWarehouseMovements.isEmpty {
            lines.append("")
            lines.append(AppLocalization.string("仓库流水"))
            lines += snapshot.projectWarehouseMovements.map {
                "- \($0.date) [\($0.normalizedMovementType.displayName)] \($0.materialName) × \($0.quantity)\($0.unit)  \($0.counterparty)"
            }
        }
        if options.includeQuickNotes && !snapshot.quickNotes.isEmpty {
            lines.append("")
            lines.append(AppLocalization.string("随手记"))
            lines += snapshot.quickNotes.map {
                String(format: AppLocalization.string("report_pdf_quick_note_line_format"),
                       $0.title, Formatters.displayDateText($0.updatedAt), Int64($0.attachments.count))
            }
        }
        if options.includeOperationAuditLogs && !options.operationAuditEntries.isEmpty {
            lines.append("")
            lines.append(AppLocalization.string("操作审计日志"))
            lines += options.operationAuditEntries.map(ReportBuilder.operationAuditPDFLine)
        }
    }
}
