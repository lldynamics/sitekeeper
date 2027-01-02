import WidgetKit
import SwiftUI
import SitekeeperModel

@main
struct SitekeeperWidgetBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        SitekeeperWidget()
    }
}

struct SitekeeperProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(
            date: Date(),
            data: WidgetExportData(
                projects: [
                    WidgetProjectSummary(
                        id: UUID(),
                        name: WidgetLocalizedText.string(for: "widget_placeholder_project_primary"),
                        status: "active",
                        progress: 0.65,
                        todoCount: 3
                    ),
                    WidgetProjectSummary(
                        id: UUID(),
                        name: WidgetLocalizedText.string(for: "widget_placeholder_project_secondary"),
                        status: "active",
                        progress: 0.32,
                        todoCount: 5
                    )
                ],
                pendingTodos: 8,
                materialStockCount: 42,
                lowStockCount: 3,
                missingReceiptCount: 2,
                priceSpikeCount: 1,
                backupOverdueCount: 1,
                lastUpdatedAt: Date().timeIntervalSince1970
            ),
            isPlaceholder: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        let data = WidgetDataStore.shared
        let entry = WidgetEntry(date: Date(), data: data)
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        let now = Date()
        let data = WidgetDataStore.shared
        let entry = WidgetEntry(date: now, data: data)
        let schedule = WidgetTimelineSchedule(now: now)
        var entries = [entry]
        if schedule.nextMidnight > now {
            entries.append(WidgetEntry(date: schedule.nextMidnight, data: data))
        }
        let timeline = Timeline(entries: entries, policy: .after(schedule.nextUpdate))
        completion(timeline)
    }
}

struct WidgetEntry: TimelineEntry {
    let date: Date
    let data: WidgetExportData
    let isPlaceholder: Bool

    init(date: Date, data: WidgetExportData, isPlaceholder: Bool = false) {
        self.date = date
        self.data = data.refreshingTimeSensitiveRisks(at: date)
        self.isPlaceholder = isPlaceholder
    }

    var updateLabel: String {
        guard let stored = data.lastUpdatedDate else { return widgetText("widget_updated_unknown") }
        guard data.isCurrentDay(at: date) else { return widgetText("widget_refresh_needed") }
        return widgetLocalizedUpdate("widget_updated_time_format", WidgetDateFormatters.timeOnly.string(from: stored))
    }
}

struct SitekeeperWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    var entry: SitekeeperProvider.Entry

    var body: some View {
        if !entry.isPlaceholder && (WidgetDataStore.requiresUnlock || WidgetDataStore.wasRedacted(entry.data)) {
            Image(systemName: "lock.fill").font(.title).accessibilityLabel(Text("widget_configuration_display_name"))
        } else {
            switch family {
        case .systemSmall:
            SmallWidgetView(entry: entry)
        case .systemMedium:
            MediumWidgetView(entry: entry)
        case .systemLarge:
            LargeWidgetView(entry: entry)
        default:
            MediumWidgetView(entry: entry)
            }
        }
    }
}

struct SitekeeperWidget: Widget {
    let kind: String = WidgetSharedDefaults.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SitekeeperProvider()) { entry in
            SitekeeperWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(Text("widget_configuration_display_name"))
        .description(Text("widget_configuration_description"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
