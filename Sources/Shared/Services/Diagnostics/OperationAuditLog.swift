import Foundation

struct OperationAuditEntry: Codable, Identifiable, Sendable {
    enum Action: String, Codable, Sendable {
        case `import`
        case restore
        case cleanup
        case repair
        case delete
    }

    enum Outcome: String, Codable, Sendable {
        case started
        case succeeded
        case failed
        case cancelled
    }

    let id: UUID
    let timestamp: TimeInterval
    let action: Action
    let outcome: Outcome
    let summary: String
    let detail: String
    let source: String
}

extension OperationAuditEntry {
    /// Audit summaries, details and source fields may contain user-supplied data.
    var redactedForExport: Self {
        Self(id: id, timestamp: timestamp, action: action, outcome: outcome,
             summary: AppLocalization.string("audit.redacted"), detail: "", source: "")
    }
}

enum OperationAuditLog {
    static let didChange = Notification.Name("OperationAuditLog.didChange")
    private static let key = UserPreferenceKeys.operationAuditLogEntries
    private static let maxEntries = 240
    private static let lock = NSLock()

    static func record(
        action: OperationAuditEntry.Action,
        outcome: OperationAuditEntry.Outcome,
        summary: String,
        detail: String = "",
        source: String = ""
    ) {
        let normalizedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSummary.isEmpty else { return }

        let normalizedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)

        let entry = OperationAuditEntry(
            id: UUID(),
            timestamp: Date().timeIntervalSince1970,
            action: action,
            outcome: outcome,
            summary: normalizedSummary,
            detail: normalizedDetail,
            source: normalizedSource
        )
        var loadError: (any Error)?
        var saveError: (any Error)?
        lock.lock()
        var entries = loadEntriesLocked(errorOut: &loadError)
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        saveEntriesLocked(entries, errorOut: &saveError)
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: nil)

        if let loadError {
            StorageIssueLog.recordEvent(
                "operation_audit.load_failed",
                category: .dataStore,
                details: ["store": key],
                error: loadError
            )
        }
        if let saveError {
            StorageIssueLog.recordEvent(
                "operation_audit.save_failed",
                category: .dataStore,
                details: ["store": key],
                error: saveError
            )
        }
    }

    static func entries() -> [OperationAuditEntry] {
        var loadError: (any Error)?
        lock.lock()
        let decoded = loadEntriesLocked(errorOut: &loadError)
        lock.unlock()
        if let loadError {
            StorageIssueLog.recordEvent(
                "operation_audit.load_failed",
                category: .dataStore,
                details: ["store": key],
                error: loadError
            )
        }
        return decoded.sorted { lhs, rhs in
            if lhs.timestamp == rhs.timestamp {
                return lhs.id.uuidString > rhs.id.uuidString
            }
            return lhs.timestamp > rhs.timestamp
        }
    }

    static func clear() {
        lock.lock()
        UserPreferencesStore.shared.removeObject(for: key)
        UserPreferencesStore.shared.removeObject(for: key + ".unreadable")
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    private static func loadEntriesLocked(errorOut: inout (any Error)?) -> [OperationAuditEntry] {
        let preferenceStore = UserPreferencesStore.shared
        guard let data = preferenceStore.data(key), !data.isEmpty else {
            return []
        }
        do {
            return try JSONDecoder().decode([OperationAuditEntry].self, from: data)
        } catch {
            errorOut = error
            preferenceStore.set(data, for: key + ".unreadable")
            preferenceStore.removeObject(for: key)
            return []
        }
    }

    private static func saveEntriesLocked(_ entries: [OperationAuditEntry], errorOut: inout (any Error)?) {
        let preferenceStore = UserPreferencesStore.shared
        do {
            let data = try JSONEncoder().encode(entries)
            preferenceStore.set(data, for: key)
        } catch {
            errorOut = error
        }
    }
}
