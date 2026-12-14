import WidgetKit
import SwiftUI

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
            )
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
        let fourHoursLater = Calendar.current.date(byAdding: .hour, value: 4, to: now) ?? now.addingTimeInterval(4 * 3600)
        let nextMidnight = Calendar.current.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 0, second: 5),
            matchingPolicy: .nextTime
        ) ?? fourHoursLater
        let nextUpdate = min(fourHoursLater, nextMidnight)
        let timeline = Timeline(entries: [entry], policy: .after(nextUpdate))
        completion(timeline)
    }
}

struct WidgetEntry: TimelineEntry {
    let date: Date
    let data: WidgetExportData

    init(date: Date, data: WidgetExportData) {
        self.date = date
        self.data = data.refreshingTimeSensitiveRisks(at: date)
    }

    var lastUpdatedDate: Date {
        data.lastUpdatedDate ?? date
    }
}

struct SitekeeperWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    var entry: SitekeeperProvider.Entry

    var body: some View {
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
