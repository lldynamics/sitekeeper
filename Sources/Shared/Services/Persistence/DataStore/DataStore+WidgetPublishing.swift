import Foundation
import SitekeeperModel
#if canImport(WidgetKit)
import WidgetKit
#endif

extension DataStore {
    private static let lastWidgetSemanticKey = "sitekeeper.widget.lastSemanticPayload"

    func publishWidgetData() {
        widgetPublishTask?.cancel()
        widgetPublishTask = nil
        widgetPublishGeneration &+= 1
        guard let defaults = UserDefaults(suiteName: WidgetSharedDefaults.suiteName) else { return }
        if clearWidgetForPrivacyIfNeeded(defaults: defaults) { return }
        guard loadState == .ready else { return }
        let widgetData = widgetSnapshot().build()
        guard let encoded = Self.encodeWidgetPayloads(widgetData) else {
            Self.recordIssue(
                "datastore.widget_payload_encode_failed",
                details: ["target": WidgetSharedDefaults.dataKey]
            )
            return
        }
        commitEncodedWidgetData(encoded, lastUpdatedAt: widgetData.lastUpdatedAt, defaults: defaults)
    }

    /// Debounced background-encoded widget publish used on frequent autosaves so main-thread
    /// edits do not repeatedly re-encode and flush App Group UserDefaults every 500ms.
    func scheduleWidgetDataPublish(delay: Duration = .milliseconds(800)) {
        let locked = UserPreferencesStore.shared.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false)
        if locked || !UserPreferencesStore.shared.string(UserPreferenceKeys.clientSession).isEmpty {
            publishWidgetData()
            return
        }
        guard loadState == .ready else { return }
        widgetPublishGeneration &+= 1
        let targetGeneration = widgetPublishGeneration
        widgetPublishTask?.cancel()
        widgetPublishTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.widgetPublishGeneration == targetGeneration else { return }
            guard let defaults = UserDefaults(suiteName: WidgetSharedDefaults.suiteName) else { return }
            if self.clearWidgetForPrivacyIfNeeded(defaults: defaults) { return }
            guard self.loadState == .ready else { return }
            let snapshot = self.widgetSnapshot()
            let work = Task.detached(priority: .utility) {
                let data = snapshot.build()
                return (data.lastUpdatedAt, Self.encodeWidgetPayloads(data))
            }
            let (updatedAt, encoded) = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, self.widgetPublishGeneration == targetGeneration else { return }
            if self.clearWidgetForPrivacyIfNeeded(defaults: defaults) { return }
            guard let encoded else {
                Self.recordIssue(
                    "datastore.widget_payload_encode_failed",
                    details: ["target": WidgetSharedDefaults.dataKey]
                )
                return
            }
            self.commitEncodedWidgetData(encoded, lastUpdatedAt: updatedAt, defaults: defaults)
        }
    }

    private func clearWidgetForPrivacyIfNeeded(defaults: UserDefaults) -> Bool {
        let locked = UserPreferencesStore.shared.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false)
        guard locked || !UserPreferencesStore.shared.string(UserPreferenceKeys.clientSession).isEmpty else {
            return false
        }
        let changed = !defaults.bool(forKey: WidgetSharedDefaults.privacyKey) || defaults.data(forKey: WidgetSharedDefaults.dataKey) != nil
        defaults.set(true, forKey: WidgetSharedDefaults.privacyKey)
        defaults.set(Date().timeIntervalSince1970, forKey: WidgetSharedDefaults.redactedAtKey)
        for key in [WidgetSharedDefaults.dataKey, WidgetSharedDefaults.updatedAtKey, Self.lastWidgetSemanticKey] {
            defaults.removeObject(forKey: key)
        }
        if changed { reloadWidgetTimelines() }
        return true
    }

    nonisolated private static func encodeWidgetPayloads(_ widgetData: WidgetExportData) -> (data: Data, semantic: Data?)? {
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
            missingTodayLogCount: widgetData.missingTodayLogCount,
            lastUpdatedAt: 0
        )
        guard let data = try? JSONEncoder().encode(widgetData) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (data, try? encoder.encode(semanticSnapshot))
    }

    private func commitEncodedWidgetData(
        _ encoded: (data: Data, semantic: Data?),
        lastUpdatedAt: TimeInterval,
        defaults: UserDefaults
    ) {
        let previousSemanticData = defaults.data(forKey: Self.lastWidgetSemanticKey)
        defaults.set(encoded.data, forKey: WidgetSharedDefaults.dataKey)
        defaults.set(false, forKey: WidgetSharedDefaults.privacyKey)
        defaults.removeObject(forKey: WidgetSharedDefaults.redactedAtKey)
        defaults.set(lastUpdatedAt, forKey: WidgetSharedDefaults.updatedAtKey)
        if encoded.semantic == nil || encoded.semantic != previousSemanticData {
            if let semanticData = encoded.semantic {
                defaults.set(semanticData, forKey: Self.lastWidgetSemanticKey)
            }
            reloadWidgetTimelines()
        }
    }

    private func widgetSnapshot() -> WidgetSnapshot {
        let preferences = UserPreferencesStore.shared
        return WidgetSnapshot(
            projects: projects, siteTodos: siteTodos, progressTasks: progressTasks,
            warehouse: projectStore.projectWarehouseMovementsByProjectID,
            activity: projectStore.projectActivityIndexByID,
            priceSpikes: financeStore.materialPriceSpikeCountByProjectID,
            logged: projectStore.todayLogProjectIDs,
            reminderDays: preferences.backupReminderDays,
            latestBackupDate: preferences.latestSuccessfulBackupDate
        )
    }

    private func reloadWidgetTimelines() {
#if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedDefaults.widgetKind)
#endif
    }
}

/// Only value snapshots cross the main actor. Privacy and generation checks stay at commit.
struct WidgetSnapshot: Sendable {
    let projects: [Project]
    let siteTodos: [SiteTodo]
    let progressTasks: [ProgressTask]
    let warehouse: [UUID: [ProjectWarehouseMovement]]
    let activity: [UUID: ProjectActivitySummary]
    let priceSpikes: [UUID: Int]
    let logged: Set<UUID>
    let reminderDays: Int
    let latestBackupDate: Date?

    func build() -> WidgetExportData {
        let activeProjects = projects.filter { $0.status == .active || $0.status == .paused }
        let activeProjectIDs = Set(activeProjects.map(\.id))
        let stockLines = activeProjects.flatMap { project in
            WarehouseStockCalculator.stockLines(
                for: project.id,
                movements: warehouse[project.id] ?? []
            )
        }
        let missingReceiptCount = activeProjects.reduce(0) { count, project in
            count + (activity[project.id]?.unattachedReceiptCount ?? 0)
        }
        let priceSpikeCount = activeProjects.reduce(0) { count, project in
            count + priceSpikes[project.id, default: 0]
        }
        let backupOverdueCount = widgetBackupOverdueCount(latestBackupDate: latestBackupDate, reminderDays: reminderDays)
        let missingTodayLogCount = activeProjects.filter { !logged.contains($0.id) }.count
        return WidgetDataBuilder.build(
            projects: activeProjects.map {
                WidgetBuilderProjectInput(id: $0.id, name: $0.name, status: $0.status.rawValue, isActive: true)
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
            backupReminderDays: reminderDays,
            missingTodayLogCount: missingTodayLogCount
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
}
