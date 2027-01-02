import Foundation
import SitekeeperModel

enum StorageIssueCategory: String {
    case cloudBackup = "cloud-backup"
    case dataStore = "datastore"
    case zipArchive = "zip-archive"
    case fileStorage = "file-storage"
}

enum StorageIssueLog {
    private static let localFallbackKey = WidgetSharedDefaults.storageIssueLogKey
    private static let maxEntries = 120
    private static let localFallbackLock = NSLock()

    static func record(_ message: String, category: StorageIssueCategory? = nil) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let taggedMessage = category.map { "[\($0.rawValue)] \(trimmed)" } ?? trimmed
        if WidgetSharedStorageIssueLog.record(taggedMessage) {
            return
        }
        recordLocalFallback(taggedMessage)
    }

    static func entries() -> [String] {
        localFallbackLock.lock()
        let localEntries = UserPreferencesStore.shared.stringArray(localFallbackKey)
        localFallbackLock.unlock()
        return combinedEntries(
            shared: WidgetSharedStorageIssueLog.entries(),
            localFallback: localEntries
        )
    }

    static func clear() {
        WidgetSharedStorageIssueLog.clear()
        localFallbackLock.lock()
        defer { localFallbackLock.unlock() }
        UserPreferencesStore.shared.removeObject(for: localFallbackKey)
    }

    private static func recordLocalFallback(_ message: String) {
        let entry = "[\(Formatters.now())] \(message)"
        localFallbackLock.lock()
        defer { localFallbackLock.unlock() }
        let preferenceStore = UserPreferencesStore.shared
        var entries = preferenceStore.stringArray(localFallbackKey)
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        preferenceStore.set(entries, for: localFallbackKey)
    }

    private static func combinedEntries(shared: [String], localFallback: [String]) -> [String] {
        var seen = Set<String>()
        return Array((shared + localFallback).filter { seen.insert($0).inserted }.prefix(maxEntries))
    }

    static func recordEvent(
        _ event: String,
        category: StorageIssueCategory? = nil,
        details: [String: String] = [:],
        error: Error? = nil
    ) {
        let normalizedEvent = event.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedEvent.isEmpty else { return }

        var components = ["event=\(sanitizedValue(normalizedEvent))"]
        for key in details.keys.sorted() {
            let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedKey.isEmpty else { continue }
            let value = details[key] ?? ""
            components.append("\(sanitizedValue(normalizedKey))=\(sanitizedValue(value))")
        }
        if let error {
            components.append("error=\(sanitizedValue(error.localizedDescription))")
        }
        record(components.joined(separator: " "), category: category)
    }

    private static func sanitizedValue(_ raw: String) -> String {
        let collapsedWhitespace = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsedWhitespace.isEmpty else { return "n/a" }
        return collapsedWhitespace
            .replacingOccurrences(of: "\"", with: "'")
    }
}
