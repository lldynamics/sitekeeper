import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

extension DataStore {
    private static let lastWidgetSemanticKey = "sitekeeper.widget.lastSemanticPayload"

    func publishWidgetData() {
        guard loadState == .ready else { return }
        guard let defaults = UserDefaults(suiteName: WidgetSharedDefaults.suiteName) else { return }
        let widgetData = makeWidgetExportData()
        let semanticSnapshot = WidgetExportData(
            projects: widgetData.projects,
            activeProjectCount: widgetData.activeProjectCount,
            pendingTodos: widgetData.pendingTodos,
            materialStockCount: widgetData.materialStockCount,
            lowStockCount: widgetData.lowStockCount,
            missingReceiptCount: widgetData.missingReceiptCount,
            priceSpikeCount: widgetData.priceSpikeCount,
            backupOverdueCount: widgetData.backupOverdueCount,
            backupLastSuccessAt: widgetData.backupLastSuccessAt,
            backupReminderDays: widgetData.backupReminderDays,
            lastUpdatedAt: 0
        )
        let data: Data
        let semanticData: Data?
        do {
            data = try JSONEncoder().encode(widgetData)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            semanticData = try? encoder.encode(semanticSnapshot)
        } catch {
            Self.recordIssue(
                "datastore.widget_payload_encode_failed",
                details: ["target": WidgetSharedDefaults.dataKey],
                error: error
            )
            return
        }
        let previousSemanticData = defaults.data(forKey: Self.lastWidgetSemanticKey)
        defaults.set(data, forKey: WidgetSharedDefaults.dataKey)
        defaults.set(widgetData.lastUpdatedAt, forKey: WidgetSharedDefaults.updatedAtKey)
        if semanticData == nil || semanticData != previousSemanticData {
            if let semanticData {
                defaults.set(semanticData, forKey: Self.lastWidgetSemanticKey)
            }
            reloadWidgetTimelines()
        }
    }

    private func makeWidgetExportData() -> WidgetExportData {
        let activeProjects = projects.filter {
            $0.status == .active || $0.status == .paused
        }
        let activeProjectIDs = Set(activeProjects.map(\.id))
        let movementsByProject = Dictionary(
            grouping: projectWarehouseMovements.filter { activeProjectIDs.contains($0.projectId) },
            by: \.projectId
        )
        let stockLines = activeProjects.flatMap {
            WarehouseStockCalculator.stockLines(for: $0.id, movements: movementsByProject[$0.id] ?? [])
        }
        let activeFinancialRecords = projectFinancialRecords.filter {
            activeProjectIDs.contains($0.projectId) && $0.normalizedStatus == .active
        }
        let documentProjectIDs = Dictionary(
            projectDocuments.map { ($0.id, $0.projectId) },
            uniquingKeysWith: { first, _ in first }
        )
        let financialLinksByProject = Dictionary(
            grouping: projectDocuments.compactMap { document -> (UUID, UUID)? in
                guard let linkedID = document.linkedFinancialRecordId else { return nil }
                return (document.projectId, linkedID)
            },
            by: \.0
        ).mapValues { Set($0.map(\.1)) }
        let missingReceiptCount = activeFinancialRecords.filter { record in
            guard record.requiresAttachment else { return false }
            let linkedByRecord = record.linkedDocumentIds.contains { documentProjectIDs[$0] == record.projectId }
            let linkedByDocument = financialLinksByProject[record.projectId]?.contains(record.id) ?? false
            return !(linkedByRecord || linkedByDocument)
        }.count
        let priceSpikeCount = activeProjects.reduce(0) { count, project in
            count + financeStore.materialPriceSpikeCount(for: project.id)
        }
        let preferenceStore = UserPreferencesStore.shared
        let reminderDays = preferenceStore.backupReminderDays
        let latestBackupDate = preferenceStore.latestSuccessfulBackupDate
        let backupOverdueCount = widgetBackupOverdueCount(latestBackupDate: latestBackupDate, reminderDays: reminderDays)
        return WidgetDataBuilder.build(
            projects: activeProjects.map {
                WidgetBuilderProjectInput(
                    id: $0.id,
                    name: $0.name,
                    status: $0.status.rawValue,
                    isActive: true
                )
            },
            todos: siteTodos
                .filter { $0.projectId.map(activeProjectIDs.contains) ?? true }
                .map { WidgetBuilderTodoInput(projectId: $0.projectId, isDone: $0.isDone, dueDate: $0.dueDate.storageText) },
            tasks: progressTasks.map { WidgetBuilderTaskInput(projectId: $0.projectId, completion: $0.clampedCompletion) },
            stockLines: stockLines.map { WidgetBuilderStockInput(quantity: $0.quantity.decimal) },
            missingReceiptCount: missingReceiptCount,
            priceSpikeCount: priceSpikeCount,
            backupOverdueCount: backupOverdueCount,
            backupLastSuccessAt: latestBackupDate?.timeIntervalSince1970 ?? 0,
            backupReminderDays: reminderDays
        )
    }

    private func widgetBackupOverdueCount(latestBackupDate: Date?, reminderDays: Int) -> Int {
        guard reminderDays > 0 else { return 0 }
        guard let latestBackupDate else { return 1 }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: latestBackupDate)
        let today = calendar.startOfDay(for: Date())
        let days = max(calendar.dateComponents([.day], from: start, to: today).day ?? 0, 0)
        return days >= reminderDays ? 1 : 0
    }

    private func reloadWidgetTimelines() {
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedDefaults.widgetKind)
#endif
    }
}
