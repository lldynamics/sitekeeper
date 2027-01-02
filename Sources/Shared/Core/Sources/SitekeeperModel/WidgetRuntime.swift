import Foundation

/// The extension checks cached entries again at display time, after any change to the lock.
public struct WidgetSnapshotReader {
    private let defaults: UserDefaults?

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public var requiresUnlock: Bool {
        defaults?.bool(forKey: WidgetSharedDefaults.privacyKey) ?? true
    }

    public func wasRedacted(_ data: WidgetExportData) -> Bool {
        guard let defaults else { return true }
        let cutoff = defaults.double(forKey: WidgetSharedDefaults.redactedAtKey)
        return cutoff > 0 && data.lastUpdatedAt <= cutoff
    }

    public func read(onDecodeError: (Error, Int) -> Void) -> WidgetExportData {
        let empty = WidgetExportData(projects: [], pendingTodos: 0, materialStockCount: 0, lowStockCount: 0, lastUpdatedAt: 0)
        guard !requiresUnlock, let data = defaults?.data(forKey: WidgetSharedDefaults.dataKey) else { return empty }
        do {
            let snapshot = try JSONDecoder().decode(WidgetExportData.self, from: data)
            return wasRedacted(snapshot) ? empty : snapshot
        } catch {
            onDecodeError(error, data.count)
            return empty
        }
    }
}

public struct WidgetTimelineSchedule: Sendable {
    public let nextMidnight: Date
    public let nextUpdate: Date

    public init(now: Date, calendar: Calendar = .current) {
        let fourHoursLater = calendar.date(byAdding: .hour, value: 4, to: now) ?? now.addingTimeInterval(4 * 3600)
        nextMidnight = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 0, second: 5),
            matchingPolicy: .nextTime
        ) ?? fourHoursLater
        nextUpdate = min(fourHoursLater, nextMidnight)
    }
}

public enum WidgetSharedStorageIssueLog {
    private static var sharedLog: LogFile? {
        let suite = WidgetSharedDefaults.suiteName
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suite),
              let defaults = UserDefaults(suiteName: suite) else { return nil }
        return LogFile(directory: group, defaults: defaults)
    }

    @discardableResult
    public static func record(_ message: String, source: String? = nil) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalizedSource = source?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourcePrefix = normalizedSource.map { $0.isEmpty ? "" : "[\($0)] " } ?? ""
        let entry = "[\(timestampString(for: Date()))] \(sourcePrefix)\(trimmed)"
        return sharedLog?.append(entry) ?? false
    }

    public static func entries() -> [String] { sharedLog?.entries() ?? [] }

    public static func clear() {
        sharedLog?.clear()
    }

    // Both the extension and the app participate in the same coordinated read-modify-write.
    // An atomic replacement lets readers see a complete snapshot without taking the writer lock.
    public struct LogFile {
        private let directory: URL
        private let defaults: UserDefaults
        private var file: URL { directory.appendingPathComponent("storage-issues.json") }
        private var key: String { WidgetSharedDefaults.storageIssueLogKey }

        public init(directory: URL, defaults: UserDefaults) {
            self.directory = directory
            self.defaults = defaults
        }

        public func entries() -> [String] { (try? read(file)) ?? [] }

        public func append(_ entry: String) -> Bool { update(adding: entry) }

        @discardableResult
        public func clear() -> Bool { update(adding: nil) }

        private func read(_ url: URL) throws -> [String] {
            do {
                return try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
            } catch CocoaError.fileReadNoSuchFile {
                return defaults.stringArray(forKey: key) ?? []
            }
        }

        private func update(adding entry: String?) -> Bool {
            var error: NSError?
            var saved = false
            NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { url in
                do {
                    var entries = [String]()
                    if let entry {
                        entries = try read(url)
                        entries.insert(entry, at: 0)
                    }
                    try JSONEncoder().encode(Array(entries.prefix(120))).write(to: url, options: .atomic)
                    defaults.removeObject(forKey: key)
                    saved = true
                } catch {
                    // Preserve unreadable data. The caller can use its process-local fallback.
                    saved = false
                }
            }
            return error == nil && saved
        }
    }

    private static func timestampString(for date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
