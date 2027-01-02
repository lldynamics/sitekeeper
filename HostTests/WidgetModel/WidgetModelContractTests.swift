import Foundation
import SitekeeperModel
import Testing

struct WidgetModelContractTests {
    @Test func appAndExtensionKeepTheirSharedStorageKeys() {
        #expect(WidgetSharedDefaults.suiteName == "group.com.chengjinfang.sitekeeper")
        #expect(WidgetSharedDefaults.widgetKind == "SitekeeperWidget")
        #expect(WidgetSharedDefaults.privacyKey == "widget_requires_unlock")
        #expect(WidgetSharedDefaults.redactedAtKey == "widget_redacted_at")
        #expect(WidgetSharedDefaults.dataKey == "widget_data")
        #expect(WidgetSharedDefaults.updatedAtKey == "widget_data_updated_at")
        #expect(WidgetSharedDefaults.languageCodeKey == "languageCode")
        #expect(WidgetSharedDefaults.appleLanguagesKey == "AppleLanguages")
        #expect(WidgetSharedDefaults.storageIssueLogKey == "storageIssueLogEntries")
    }

    @Test func legacyJSONKeepsProjectFieldsAndDefaultsMissingRiskCounts() throws {
        let legacy = """
        {
          "projects":[{"id":"10000000-0000-0000-0000-000000000001","name":"A","status":"进行中","progress":0.5,"todoCount":1}],
          "pendingTodos":2,"materialStockCount":3,"lowStockCount":1
        }
        """
        let snapshot = try JSONDecoder().decode(WidgetExportData.self, from: Data(legacy.utf8))
        let project = try #require(snapshot.projects.first)
        #expect(project.id.uuidString == "10000000-0000-0000-0000-000000000001")
        #expect(project.name == "A")
        #expect(WidgetProjectStatus.parse(project.status) == .active)
        #expect(project.progress == 0.5 && project.todoCount == 1)
        #expect(snapshot.activeProjectCount == 1)
        #expect(snapshot.pendingTodos == 2 && snapshot.materialStockCount == 3 && snapshot.lowStockCount == 1)
        #expect(snapshot.missingReceiptCount == 0 && snapshot.priceSpikeCount == 0)
        #expect(snapshot.backupOverdueCount == 0 && snapshot.backupLastSuccessAt == 0 && snapshot.backupReminderDays == 0)
        #expect(snapshot.missingTodayLogCount == 0 && snapshot.lastUpdatedDate == nil)

        let encoded = try JSONEncoder().encode(snapshot)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(Set(object.keys) == [
            "projects", "activeProjectCount", "pendingTodos", "materialStockCount", "lowStockCount",
            "missingReceiptCount", "priceSpikeCount", "backupOverdueCount", "backupLastSuccessAt",
            "backupReminderDays", "missingTodayLogCount", "lastUpdatedAt"
        ])
        let projects = try #require(object["projects"] as? [[String: Any]])
        let summary = try #require(projects.first)
        #expect(Set(summary.keys) == ["id", "name", "status", "progress", "todoCount"])
    }

    @Test func publishedSnapshotRespectsTheLockAndRedactionCutoff() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = WidgetSnapshotReader(defaults: defaults)
        let project = WidgetProjectSummary(id: UUID(), name: "A", status: "paused", progress: 0.5, todoCount: 1)
        let snapshot = WidgetExportData(
            projects: [project], pendingTodos: 1, materialStockCount: 2, lowStockCount: 0, lastUpdatedAt: 100
        )
        let decodeError: (Error, Int) -> Void = { _, _ in Issue.record("Unexpected snapshot decode failure") }
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "widget_data")
        defaults.set(false, forKey: "widget_requires_unlock")
        let cached = reader.read(onDecodeError: decodeError)
        #expect(cached.projects.first?.id == project.id)
        defaults.set(true, forKey: "widget_requires_unlock")
        #expect(reader.requiresUnlock)
        #expect(reader.read(onDecodeError: decodeError).projects.isEmpty)
        defaults.set(100.0, forKey: "widget_redacted_at")
        defaults.set(false, forKey: "widget_requires_unlock")
        #expect(reader.wasRedacted(cached))
        #expect(reader.read(onDecodeError: decodeError).lastUpdatedDate == nil)
        defaults.set(Data(#"{"pendingTodos":2,"lastUpdatedAt":101}"#.utf8), forKey: "widget_data")
        #expect(reader.read(onDecodeError: decodeError).pendingTodos == 2)
        #expect(WidgetSnapshotReader(defaults: nil).requiresUnlock)
    }

    @Test func builderAndTimelineKeepTheOriginalPublicationDateAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let now = midnight.addingTimeInterval(-60)
        let site = WidgetBuilderProjectInput(id: UUID(), name: "Site", status: "active", isActive: true)
        let snapshot = WidgetDataBuilder.build(
            projects: [site, site],
            todos: [WidgetBuilderTodoInput(projectId: site.id, isDone: false, dueDate: "2026-12-30")],
            tasks: [WidgetBuilderTaskInput(projectId: site.id, completion: 0.75)],
            stockLines: [WidgetBuilderStockInput(quantity: -1)], backupReminderDays: 7,
            missingTodayLogCount: 1, now: now, calendar: calendar
        )
        let schedule = WidgetTimelineSchedule(now: now, calendar: calendar)
        #expect(schedule.nextUpdate == midnight.addingTimeInterval(5))
        #expect(schedule.nextUpdate == schedule.nextMidnight)
        #expect(snapshot.activeProjectCount == 1 && snapshot.projects.first?.progress == 0.75)
        #expect(snapshot.pendingTodos == 1 && snapshot.lowStockCount == 1)
        #expect(snapshot.isCurrentDay(at: now, calendar: calendar))
        let refreshed = snapshot.refreshingTimeSensitiveRisks(at: schedule.nextUpdate)
        #expect(refreshed.lastUpdatedDate == now)
        #expect(refreshed.backupOverdueCount == 1)
        #expect(!refreshed.isCurrentDay(at: schedule.nextUpdate, calendar: calendar))
        let health = WidgetDataHealthSnapshot(
            appGroupReadable: true, lastUpdatedAt: refreshed.lastUpdatedDate,
            projectCount: refreshed.activeProjectCount, pendingTodos: refreshed.pendingTodos
        )
        let encoded = try JSONEncoder().encode(health)
        #expect(try JSONDecoder().decode(WidgetDataHealthSnapshot.self, from: encoded) == health)
    }

    @Test func sharedLogPreservesCorruptFilesAndMigratesLegacyEntries() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set(["legacy"], forKey: "storageIssueLogEntries")
        let app = WidgetSharedStorageIssueLog.LogFile(directory: directory, defaults: defaults)
        let widget = WidgetSharedStorageIssueLog.LogFile(directory: directory, defaults: defaults)
        #expect(app.append("new"))
        #expect(widget.entries() == ["new", "legacy"])
        #expect(defaults.object(forKey: "storageIssueLogEntries") == nil)
        let file = directory.appendingPathComponent("storage-issues.json")
        let corrupt = Data("invalid".utf8)
        try corrupt.write(to: file, options: .atomic)
        #expect(!widget.append("ignored"))
        #expect(try Data(contentsOf: file) == corrupt)
        #expect(app.clear())
        #expect(widget.entries().isEmpty)
    }
}
