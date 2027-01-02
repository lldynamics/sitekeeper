import SwiftUI

struct ProjectTimelineItem: Identifiable {
    let id: String
    let date: BusinessDateValue
    let type: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    /// 点击时间线条目时应进入的项目详情模块。
    let targetMode: ProjectDetailMode

    init(
        id: String,
        date: BusinessDateValue,
        type: String,
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        targetMode: ProjectDetailMode = .timeline
    ) {
        self.id = id
        self.date = date
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.targetMode = targetMode
    }
}

/// Keep domain values only. Localized and privacy-sensitive labels are built at display time.
struct TimelineRecords {
    var logs: [DailyLog] = []
    var progress: [ProgressTask] = []
    var materials: [MaterialItem] = []
    var quotes: [QuoteItem] = []
    var labor: [LaborRecord] = []
    var financialRecords: [ProjectFinancialRecord] = []
    var documents: [ProjectDocument] = []
    var warehouseMovements: [ProjectWarehouseMovement] = []
    var quickNotes: [QuickNote] = []
    var siteTodos: [SiteTodo] = []
    var drawings: [ProjectDrawing] = []

    private struct Entry {
        let instant: Date
        let date: BusinessDateValue
        let id: String
        let append: (inout TimelineRecords) -> Void

        func precedes(_ other: Entry) -> Bool {
            if instant != other.instant { return instant > other.instant }
            if date != other.date { return date > other.date }
            return id > other.id
        }
    }
    /// The preview must use the exact tie breakers of the full timeline, including
    /// legacy dates, mixed instants/civil days and the type prefix in the ID.
    func recent(_ limit: Int, timeZone: TimeZone = .current) -> Self {
        guard limit > 0 else { return Self() }
        var best: [Entry] = []
        var days: [CalendarDay: Date] = [:]
        func add<T: Identifiable>(_ key: WritableKeyPath<Self, [T]>, _ prefix: String,
                                  date: (T) -> BusinessDateValue) where T.ID == UUID {
            let rows = self[keyPath: key]
            for index in rows.indices {
                let value = date(rows[index])
                let instant: Date
                if !value.includesTime, let day = value.calendarDay(in: timeZone) {
                    if let cached = days[day] {
                        instant = cached
                    } else {
                        instant = day.date(in: timeZone) ?? .distantPast
                        if days.count < 512 { days[day] = instant }
                    }
                } else {
                    instant = value.date(in: timeZone) ?? .distantPast
                }
                if best.count == limit, let last = best.last, instant < last.instant { continue }
                let entry = Entry(instant: instant, date: value, id: prefix + "-" + rows[index].id.uuidString) {
                    $0[keyPath: key].append(rows[index])
                }
                if best.count == limit, let last = best.last, !entry.precedes(last) { continue }
                let position = best.firstIndex(where: entry.precedes) ?? best.count
                best.insert(entry, at: position)
                if best.count > limit { best.removeLast() }
            }
        }
        add(\.logs, "log") { $0.date }
        add(\.progress, "progress") { $0.dueDate.isEmpty ? $0.startDate : $0.dueDate }
        add(\.materials, "material") { $0.arrivalDate }
        add(\.quotes, "quote") { $0.customerConfirmedDate }
        add(\.labor, "labor") { $0.date }
        add(\.financialRecords, "finance") { $0.date }
        add(\.documents, "document") { $0.createdAt }
        add(\.warehouseMovements, "warehouse") { $0.date }
        add(\.quickNotes, "note") { $0.createdAt }
        add(\.siteTodos, "todo") { $0.completedAt ?? $0.dueDate }
        add(\.drawings, "drawing") { $0.importedAt }
        var result = Self()
        for entry in best { entry.append(&result) }
        return result
    }
}

enum ProjectTimelineBuilder {
    static func makeItems(
        logs: [DailyLog],
        progress: [ProgressTask],
        materials: [MaterialItem],
        quotes: [QuoteItem],
        labor: [LaborRecord],
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument],
        warehouseMovements: [ProjectWarehouseMovement],
        quickNotes: [QuickNote],
        siteTodos: [SiteTodo],
        drawings: [ProjectDrawing],
        limit: Int? = nil
    ) -> [ProjectTimelineItem] {
        let records = TimelineRecords(
            logs: logs, progress: progress, materials: materials, quotes: quotes, labor: labor,
            financialRecords: financialRecords, documents: documents, warehouseMovements: warehouseMovements,
            quickNotes: quickNotes, siteTodos: siteTodos, drawings: drawings
        )
        let input = limit.map { records.recent($0) } ?? records
        var items: [ProjectTimelineItem] = []

        items += workTimelineItems(logs: input.logs, progress: input.progress, siteTodos: input.siteTodos)
        items += financeTimelineItems(materials: input.materials, quotes: input.quotes, labor: input.labor)
        items += assetsTimelineItems(drawings: input.drawings, documents: input.documents)
        items += notesTimelineItems(input.quickNotes)
        items += ledgerTimelineItems(financialRecords: input.financialRecords, warehouseMovements: input.warehouseMovements)

        return items.map { (item: $0, instant: timelineDate($0.date)) }.sorted { lhs, rhs in
            if lhs.instant != rhs.instant { return lhs.instant > rhs.instant }
            if lhs.item.date != rhs.item.date { return lhs.item.date > rhs.item.date }
            return lhs.item.id > rhs.item.id
        }.map(\.item)
    }

    private static func workTimelineItems(logs: [DailyLog], progress: [ProgressTask], siteTodos: [SiteTodo]) -> [ProjectTimelineItem] {
        var items = logs.map {
            let methodSummary = linkedMethodSummary(count: $0.linkedConstructionMethodIDs.count)
            return ProjectTimelineItem(
                id: "log-\($0.id.uuidString)",
                date: $0.date,
                type: AppLocalization.string("日志"),
                title: $0.content.isEmpty ? AppLocalization.string("施工日志") : $0.content,
                subtitle: [
                    $0.weather,
                    $0.workers.isEmpty ? "" : "\($0.workers) \(AppLocalization.string("人"))",
                    $0.photoAttachments.isEmpty ? "" : "\($0.photoAttachments.count) \(AppLocalization.string("张照片"))",
                    methodSummary
                ].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: "book.pages.fill",
                tint: .appSuccess,
                targetMode: .records
            )
        }

        items += progress.map {
            ProjectTimelineItem(
                id: "progress-\($0.id.uuidString)",
                date: $0.dueDate.isEmpty ? $0.startDate : $0.dueDate,
                type: AppLocalization.string("进度"),
                title: $0.title,
                subtitle: "\($0.completionPercent)% · \($0.startDate)-\($0.dueDate)",
                systemImage: "checklist.checked",
                tint: .appPrimaryAction,
                targetMode: .records
            )
        }

        items += siteTodos.map {
            let methodSummary = linkedMethodSummary(count: $0.linkedConstructionMethodIDs.count)
            return ProjectTimelineItem(
                id: "todo-\($0.id.uuidString)",
                date: $0.completedAt ?? $0.dueDate,
                type: AppLocalization.string("待办"),
                title: $0.title,
                subtitle: [
                    $0.owner,
                    $0.priority.displayName,
                    $0.isDone ? AppLocalization.string("已完成") : AppLocalization.string("未完成"),
                    methodSummary
                ].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: $0.isDone ? "checkmark.circle.fill" : "checklist",
                tint: $0.isDone ? .appSuccess : .appPrimaryAction,
                targetMode: .records
            )
        }

        return items
    }

    private static func financeTimelineItems(materials: [MaterialItem], quotes: [QuoteItem], labor: [LaborRecord]) -> [ProjectTimelineItem] {
        var items = materials.map {
            ProjectTimelineItem(
                id: "material-\($0.id.uuidString)",
                date: $0.arrivalDate,
                type: AppLocalization.string("材料"),
                title: $0.name,
                subtitle: [$0.specification, "\($0.quantity)\($0.unit)", $0.purchaseStatus.displayName].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: "shippingbox.fill",
                tint: .appPrimaryAction,
                targetMode: .finance
            )
        }

        items += quotes.map {
            ProjectTimelineItem(
                id: "quote-\($0.id.uuidString)",
                date: $0.customerConfirmedDate,
                type: AppLocalization.string("预结算"),
                title: $0.name,
                subtitle: "\($0.status.displayName) · \(AppPrivacyMask.money(ReportBuilder.quoteGrandTotal($0)))",
                systemImage: "doc.text.fill",
                tint: .appPrimaryAction,
                targetMode: .finance
            )
        }

        items += labor.map {
            ProjectTimelineItem(
                id: "labor-\($0.id.uuidString)",
                date: $0.date,
                type: AppLocalization.string("人工"),
                title: $0.workType.isEmpty ? AppLocalization.string("人工记录") : $0.workType,
                subtitle: "\($0.workers) \(AppLocalization.string("人")) · \($0.hours) \($0.workloadUnit.displayName) · \(AppPrivacyMask.money(ReportBuilder.laborLineTotal($0)))",
                systemImage: "person.2.fill",
                tint: .appSuccess,
                targetMode: .finance
            )
        }

        return items
    }

    private static func assetsTimelineItems(drawings: [ProjectDrawing], documents: [ProjectDocument]) -> [ProjectTimelineItem] {
        drawings.map {
            ProjectTimelineItem(
                id: "drawing-\($0.id.uuidString)",
                date: $0.importedAt,
                type: AppLocalization.string("图纸"),
                title: $0.name,
                subtitle: [$0.version, $0.fileType.uppercased(), $0.isCurrentVersion ? AppLocalization.string("当前版本") : AppLocalization.string("历史版本")].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: "doc.richtext",
                tint: .appDoc,
                targetMode: .assets
            )
        } + documents.map {
            let methodSummary = linkedMethodSummary(count: $0.linkedConstructionMethodIDs.count)
            return ProjectTimelineItem(
                id: "document-\($0.id.uuidString)",
                date: $0.createdAt,
                type: AppLocalization.string("资料"),
                title: $0.title,
                subtitle: [
                    "\($0.category.displayName) · \($0.pageCount) \(AppLocalization.string("页"))",
                    methodSummary
                ].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: "doc.viewfinder.fill",
                tint: .appDoc,
                targetMode: .assets
            )
        }
    }

    private static func notesTimelineItems(_ quickNotes: [QuickNote]) -> [ProjectTimelineItem] {
        quickNotes.map {
            ProjectTimelineItem(
                id: "note-\($0.id.uuidString)",
                date: $0.createdAt,
                type: AppLocalization.string("随手记"),
                title: $0.title.isEmpty ? AppLocalization.string("随手记") : $0.title,
                subtitle: $0.content,
                systemImage: "square.and.pencil",
                tint: .appPrimaryAction,
                targetMode: .records
            )
        }
    }

    private static func ledgerTimelineItems(financialRecords: [ProjectFinancialRecord], warehouseMovements: [ProjectWarehouseMovement]) -> [ProjectTimelineItem] {
        var items = financialRecords.map {
            ProjectTimelineItem(
                id: "finance-\($0.id.uuidString)",
                date: $0.date,
                type: AppLocalization.string("记账"),
                title: "\($0.normalizedDirection.displayName) \(AppPrivacyMask.money($0.amount))",
                subtitle: [$0.normalizedCategory.displayName, $0.normalizedStatus.displayName, $0.counterparty].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: AppSymbol.receiptFilled,
                tint: $0.normalizedDirection == .income ? .appSuccess : .appRisk,
                targetMode: .finance
            )
        }

        items += warehouseMovements.map {
            ProjectTimelineItem(
                id: "warehouse-\($0.id.uuidString)",
                date: $0.date,
                type: AppLocalization.string("仓库"),
                title: "\($0.normalizedMovementType.displayName) \($0.materialName)",
                subtitle: "\($0.quantity)\($0.unit) · \($0.counterparty)",
                systemImage: "shippingbox.and.arrow.backward.fill",
                tint: .appPrimaryAction,
                targetMode: .finance
            )
        }

        return items
    }

    private static func timelineDate(_ text: BusinessDateValue) -> Date {
        Formatters.parseDateOrDateTime(text) ?? .distantPast
    }

    private static func linkedMethodSummary(count: Int) -> String {
        guard count > 0 else { return "" }
        return String(
            format: AppLocalization.string("关联工艺 %lld 条"),
            Int64(count)
        )
    }
}
