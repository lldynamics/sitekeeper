import Foundation

extension ReportBuilder {
    static func makeXLSX(snapshot: BackupSnapshot, options: ExportContentOptions) -> Data {
        do { return try makeXLSXOrThrow(snapshot: snapshot, options: options) } catch {
            StorageIssueLog.recordEvent("xlsx.write_failed", category: .fileStorage, error: error)
            return Data()
        }
    }

    static func makeXLSXOrThrow(snapshot: BackupSnapshot, options: ExportContentOptions) throws -> Data {
        let projectNames = Dictionary(
            snapshot.projects.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        var sheets: [XLSXSheet] = []
        func include(_ enabled: Bool, _ sheet: @autoclosure () -> XLSXSheet) {
            if enabled { sheets.append(sheet()) }
        }
        include(options.exportsProjectOverview, projectsXLSXSheet(snapshot: snapshot, includeFinance: options.includeProjectFinance))
        include(options.includeMaterials, materialsXLSXSheet(snapshot.materialItems, projectNames: projectNames))
        include(options.includeQuotes, quotesXLSXSheet(snapshot.quoteItems, projectNames: projectNames))
        include(options.includeLabor, laborXLSXSheet(snapshot.laborRecords, projectNames: projectNames))
        include(options.includeProjectFinance, financialXLSXSheet(snapshot.projectFinancialRecords, projectNames: projectNames))
        include(options.includeWarehouseMovements, warehouseXLSXSheet(snapshot.projectWarehouseMovements, projectNames: projectNames))
        include(options.includeDailyLogs, dailyLogsXLSXSheet(snapshot.dailyLogs, projectNames: projectNames))
        include(options.includeTodos, todosXLSXSheet(snapshot.siteTodos, projectNames: projectNames))
        include(options.includeProgress, progressXLSXSheet(snapshot.progressTasks, projectNames: projectNames))
        include(options.includeProjectDocuments, documentsXLSXSheet(snapshot.projectDocuments, projectNames: projectNames))
        include(options.includeProjectDrawings, drawingsXLSXSheet(snapshot.projectDrawings, projectNames: projectNames))
        include(options.includeProjectContacts, contactsXLSXSheet(snapshot.projectContacts, projectNames: projectNames))
        include(options.includeQuickNotes, quickNotesXLSXSheet(snapshot.quickNotes, projectNames: projectNames))
        include(options.includeOperationAuditLogs, auditSheet(options.operationAuditEntries))
        return try XLSXWorkbookWriter.write(sheets: sheets)
    }

    private static func auditSheet(_ entries: [OperationAuditEntry]) -> XLSXSheet {
        let columns = [
            XLSXColumn(AppLocalization.string("时间"), width: 24),
            XLSXColumn(AppLocalization.string("操作")), XLSXColumn(AppLocalization.string("结果")),
            XLSXColumn(AppLocalization.string("摘要"), width: 32), XLSXColumn(AppLocalization.string("详情"), width: 48),
            XLSXColumn(AppLocalization.string("来源"), width: 24), XLSXColumn("ID", width: 38)
        ]
        let rows: [[XLSXCell]] = entries.map { entry in
            [
                .text(Formatters.dateTime.string(from: Date(timeIntervalSince1970: entry.timestamp))),
                .text(operationAuditActionDisplayName(entry.action)), .text(operationAuditOutcomeDisplayName(entry.outcome)),
                .text(entry.summary), .text(entry.detail), .text(entry.source), .text(entry.id.uuidString)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("操作审计日志"), columns: columns, rows: rows)
    }

    static func makeLaborXLSX(records: [LaborRecord], projects: [Project]) -> Data {
        do { return try makeLaborXLSXOrThrow(records: records, projects: projects) } catch {
            StorageIssueLog.recordEvent("xlsx.write_failed", category: .fileStorage, error: error)
            return Data()
        }
    }

    static func makeLaborXLSXOrThrow(records: [LaborRecord], projects: [Project]) throws -> Data {
        let projectNames = Dictionary(
            projects.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        let sheet = laborXLSXSheet(records, projectNames: projectNames)
        return try XLSXWorkbookWriter.write(sheets: [sheet])
    }

    private static func projectAmountCell(
        _ amount: MoneyValue, total: inout Decimal, invalidTotal: inout Bool
    ) -> XLSXCell {
        if amount.isEmpty { return .empty }
        guard let value = amount.optionalDecimal else {
            invalidTotal = true
            return .text(AppLocalization.string("金额待核对"))
        }
        total = DecimalMath.add(total, value)
        if total.isNaN { invalidTotal = true }
        return .currency(value)
    }

    static func projectsXLSXSheet(snapshot: BackupSnapshot, includeFinance: Bool) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("项目"), width: 24),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("客户"), width: 18),
            .init(AppLocalization.string("项目地址"), width: 24),
            .init(AppLocalization.string("合同金额"), width: 16),
            .init(AppLocalization.string("已收款"), width: 16),
            .init(AppLocalization.string("开工日期"), width: 14)
        ]
        var totalContract = Decimal.zero
        var totalPaid = Decimal.zero
        let records = Dictionary(grouping: snapshot.projectFinancialRecords, by: \.projectId)
        let invalid = XLSXCell.text(AppLocalization.string("金额待核对"))
        var invalidContract = false, invalidPaid = false
        let rows: [[XLSXCell]] = snapshot.projects.map { project in
            var paid = MoneyValue.empty
            if includeFinance {
                let related = records[project.id] ?? []
                let effective = ProjectFinancialMetrics.paidAmount(project: project, records: related)
                if !project.paidAmount.isEmpty || !effective.isValid || effective.isPositive {
                    paid = effective
                }
            }
            return [
                .text(project.name),
                .text(project.status.displayName),
                .text(project.customerName),
                .text(project.location),
                projectAmountCell(project.contractAmount, total: &totalContract, invalidTotal: &invalidContract),
                projectAmountCell(paid, total: &totalPaid, invalidTotal: &invalidPaid),
                .text(project.startDate.storageText)
            ]
        }
        let lastRow = rows.count + 1
        let summary: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(AppLocalization.string("合计")), .empty, .empty, .empty,
            invalidContract ? invalid : .formula("SUM(E2:E\(lastRow))", cached: totalContract, isCurrency: true),
            !includeFinance ? .empty : invalidPaid ? invalid : .formula("SUM(F2:F\(lastRow))", cached: totalPaid, isCurrency: true),
            .empty
        ]
        return XLSXSheet(name: AppLocalization.string("项目"), columns: columns, rows: rows, summaryRow: summary)
    }

    private static func materialsXLSXSheet(_ items: [MaterialItem], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("名称"), width: 22),
            .init(AppLocalization.string("规格"), width: 16),
            .init(AppLocalization.string("品牌"), width: 14),
            .init(AppLocalization.string("供应商"), width: 18),
            .init(AppLocalization.string("数量"), width: 12),
            .init(AppLocalization.string("单位"), width: 10),
            .init(AppLocalization.string("单价"), width: 14),
            .init(AppLocalization.string("合计"), width: 16),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("项目"), width: 20)
        ]
        var grandTotal = Decimal.zero
        var invalidTotal = false
        let rows: [[XLSXCell]] = items.enumerated().map { idx, item in
            let rowNum = idx + 2
            let lineTotal = materialExportAmount(item)
            if lineTotal.isValid {
                grandTotal = DecimalMath.add(grandTotal, lineTotal.decimal)
                if grandTotal.isNaN { invalidTotal = true }
            } else {
                invalidTotal = true
            }
            let totalCell: XLSXCell = lineTotal.isValid
                ? .formula("E\(rowNum)*G\(rowNum)", cached: lineTotal.decimal, isCurrency: true)
                : .text(AppLocalization.string("金额待核对"))
            return [
                .text(item.name),
                .text(item.specification),
                .text(item.brand),
                .text(item.supplier),
                item.quantity.isValid ? .number(item.quantity.decimal) : .empty,
                .text(item.unit),
                (!item.unitPrice.isEmpty && item.unitPrice.isValid) ? .currency(item.unitPrice.decimal) : .empty,
                totalCell,
                .text(item.purchaseStatus.displayName),
                .text(item.projectId.flatMap { projectNames[$0] } ?? "")
            ]
        }
        let lastRow = rows.count + 1
        let summary: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(AppLocalization.string("合计")), .empty, .empty, .empty, .empty, .empty, .empty,
            invalidTotal ? .text(AppLocalization.string("金额待核对")) : .formula("SUM(H2:H\(lastRow))", cached: grandTotal, isCurrency: true),
            .empty, .empty
        ]
        return XLSXSheet(name: AppLocalization.string("材料清单"), columns: columns, rows: rows, summaryRow: summary)
    }

    private static func quotesXLSXSheet(_ items: [QuoteItem], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("名称"), width: 22),
            .init(AppLocalization.string("数量"), width: 12),
            .init(AppLocalization.string("单位"), width: 10),
            .init(AppLocalization.string("单价"), width: 14),
            .init(AppLocalization.string("税率"), width: 10),
            .init(AppLocalization.string("折扣"), width: 10),
            .init(AppLocalization.string("合计"), width: 16),
            .init(AppLocalization.string("版本"), width: 14),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        var grandTotal = Decimal.zero
        var invalidTotal = false
        let rows: [[XLSXCell]] = items.enumerated().map { idx, item in
            let rowNum = idx + 2
            let total = ProjectBusinessQuoteMetrics.strictAmount(item) ?? MoneyValue(.nan)
            if total.isValid {
                grandTotal = DecimalMath.add(grandTotal, total.decimal)
                if grandTotal.isNaN { invalidTotal = true }
            } else {
                invalidTotal = true
            }
            let formula = "B\(rowNum)*D\(rowNum)*(1+E\(rowNum)/100-F\(rowNum)/100)"
            return [
                .text(item.name),
                item.quantity.isValid ? .number(item.quantity.decimal) : .empty,
                .text(item.unit),
                item.unitPrice.isValid ? .currency(item.unitPrice.decimal) : .empty,
                item.taxRate.isValid ? .number(item.taxRate.decimal) : .empty,
                item.discountRate.isValid ? .number(item.discountRate.decimal) : .empty,
                total.isValid ? .formula(formula, cached: total.decimal, isCurrency: true) : .text(AppLocalization.string("金额待核对")),
                .text(item.versionName),
                .text(item.status.displayName),
                .text(item.projectId.flatMap { projectNames[$0] } ?? ""),
                .text(item.notes)
            ]
        }
        let lastRow = rows.count + 1
        let summary: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(AppLocalization.string("合计")), .empty, .empty, .empty, .empty, .empty,
            invalidTotal ? .text(AppLocalization.string("金额待核对")) : .formula("SUM(G2:G\(lastRow))", cached: grandTotal, isCurrency: true),
            .empty, .empty, .empty, .empty
        ]
        return XLSXSheet(name: AppLocalization.string("报价单"), columns: columns, rows: rows, summaryRow: summary)
    }

    private static func laborXLSXSheet(_ records: [LaborRecord], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("日期"), width: 14),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("班组"), width: 16),
            .init(AppLocalization.string("工种"), width: 14),
            .init(AppLocalization.string("人数"), width: 10),
            .init(AppLocalization.string("数量"), width: 10),
            .init(AppLocalization.string("单位"), width: 12),
            .init(AppLocalization.string("工价"), width: 14),
            .init(AppLocalization.string("合计"), width: 16),
            .init(AppLocalization.string("labor.advance.column"), width: 14),
            .init(AppLocalization.string("labor.netPayable.column"), width: 16),
            .init(AppLocalization.string("已结算"), width: 10),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        var totals = LaborXLSXTotals()
        let rows: [[XLSXCell]] = records.enumerated().map { idx, record in
            laborXLSXRow(record, rowNum: idx + 2, projectNames: projectNames, totals: &totals)
        }
        let lastRow = rows.count + 1
        let summary: [XLSXCell]? = rows.isEmpty ? nil : [
            .text(AppLocalization.string("合计")), .empty, .empty, .empty, .empty, .empty, .empty, .empty,
            totals.invalidTotal ? .text(AppLocalization.string("金额待核对")) : .formula("SUM(I2:I\(lastRow))", cached: totals.grandTotal, isCurrency: true),
            totals.invalidDeduction ? .text(AppLocalization.string("金额待核对")) : .formula("SUM(J2:J\(lastRow))", cached: totals.grandDeduction, isCurrency: true),
            totals.invalidNet ? .text(AppLocalization.string("金额待核对")) : .formula("SUM(K2:K\(lastRow))", cached: totals.grandNet, isCurrency: true),
            .empty, .empty
        ]
        return XLSXSheet(name: AppLocalization.string("人工记录"), columns: columns, rows: rows, summaryRow: summary)
    }

    private struct LaborXLSXTotals {
        var grandTotal = Decimal.zero
        var grandDeduction = Decimal.zero
        var grandNet = Decimal.zero
        var invalidTotal = false
        var invalidDeduction = false
        var invalidNet = false
    }

    private static func laborXLSXRow(
        _ record: LaborRecord,
        rowNum: Int,
        projectNames: [UUID: String],
        totals: inout LaborXLSXTotals
    ) -> [XLSXCell] {
        let total = laborExportAmount(record)
        let deduction = laborAdvanceDeduction(record)
        let net = laborNetPayable(record)
        let unchecked = XLSXCell.text(AppLocalization.string("金额待核对"))
        if total.isValid {
            totals.grandTotal = DecimalMath.add(totals.grandTotal, total.decimal)
            if totals.grandTotal.isNaN { totals.invalidTotal = true }
        } else {
            totals.invalidTotal = true
        }
        if record.workloadUnit != .legacyUnspecified, deduction.isValid, !deduction.isNegative {
            totals.grandDeduction = DecimalMath.add(totals.grandDeduction, deduction.decimal)
            if totals.grandDeduction.isNaN { totals.invalidDeduction = true }
        } else {
            totals.invalidDeduction = true
        }
        if net.isValid { totals.grandNet = DecimalMath.add(totals.grandNet, net.decimal) }
        if !net.isValid || totals.invalidTotal || totals.invalidDeduction || totals.grandNet.isNaN {
            totals.invalidNet = true
        }
        let totalCell: XLSXCell = total.isValid
            ? .formula("IF(E\(rowNum)=\"\",1,E\(rowNum))*F\(rowNum)*H\(rowNum)", cached: total.decimal, isCurrency: true)
            : unchecked
        let deductionCell: XLSXCell = (!record.advanceDeduction.isEmpty && record.advanceDeduction.isValid)
            ? .currency(record.advanceDeduction.decimal) : .empty
        let netCell: XLSXCell = total.isValid && net.isValid
            ? .formula("I\(rowNum)-IF(J\(rowNum)=\"\",0,J\(rowNum))", cached: net.decimal, isCurrency: true)
            : unchecked
        return [
            .text(record.date.storageText), .text(record.projectId.flatMap { projectNames[$0] } ?? ""),
            .text(record.teamName), .text(record.workType),
            record.workers.isEmpty || !record.workers.isValid ? .empty : .number(record.workers.decimal),
            record.hours.isValid ? .number(record.hours.decimal) : .empty,
            .text(record.workloadUnit.displayName),
            (!record.unitRate.isEmpty && record.unitRate.isValid) ? .currency(record.unitRate.decimal) : .empty,
            totalCell, deductionCell, netCell,
            .text(record.isSettled ? AppLocalization.string("是") : AppLocalization.string("否")),
            .text(record.note)
        ]
    }

    private static func financialXLSXSheet(_ records: [ProjectFinancialRecord], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("日期"), width: 14),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("方向"), width: 10),
            .init(AppLocalization.string("分类"), width: 14),
            .init(AppLocalization.string("状态"), width: 12),
            .init(AppLocalization.string("金额"), width: 16),
            .init(AppLocalization.string("往来单位"), width: 20),
            .init(AppLocalization.string("票号"), width: 20),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        let rows: [[XLSXCell]] = records.map { record in
            [
                .text(record.date.storageText),
                .text(projectNames[record.projectId] ?? ""),
                .text(record.direction.displayName),
                .text(record.category.displayName),
                .text(record.normalizedStatus.displayName),
                record.amount.isValid ? .currency(record.amount.decimal) : .empty,
                .text(record.counterparty),
                .text(record.invoiceNumber),
                .text(record.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("财务记录"), columns: columns, rows: rows)
    }

    private static func warehouseXLSXSheet(_ movements: [ProjectWarehouseMovement], projectNames: [UUID: String]) -> XLSXSheet {
        let columns: [XLSXColumn] = [
            .init(AppLocalization.string("日期"), width: 14),
            .init(AppLocalization.string("项目"), width: 20),
            .init(AppLocalization.string("材料"), width: 20),
            .init(AppLocalization.string("规格"), width: 14),
            .init(AppLocalization.string("类型"), width: 10),
            .init(AppLocalization.string("数量"), width: 12),
            .init(AppLocalization.string("单位"), width: 10),
            .init(AppLocalization.string("备注"), width: 24)
        ]
        let rows: [[XLSXCell]] = movements.map { m in
            [
                .text(m.date.storageText),
                .text(projectNames[m.projectId] ?? ""),
                .text(m.materialName),
                .text(m.specification),
                .text(m.movementType.displayName),
                m.quantity.isValid ? .number(m.quantity.decimal) : .empty,
                .text(m.unit),
                .text(m.note)
            ]
        }
        return XLSXSheet(name: AppLocalization.string("仓库流水"), columns: columns, rows: rows)
    }
}
