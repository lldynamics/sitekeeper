import Foundation
import os

/// Drafts are independent of production attachments and are never swept by photo cleanup.
/// Each write replaces one complete metadata file; photo blobs are committed first.
struct BusinessDraftStore {
    enum Key: Equatable {
        case daily(projectID: UUID?)
        case dailyEdit(UUID)
        case finance(projectID: UUID)
        case financeEdit(UUID)
        case todo(projectID: UUID?)
        case todoEdit(UUID)
        case quick(QuickEntryKind, projectID: UUID)

        var fileName: String {
            switch self {
            case .daily(let id): return "daily-\(id?.uuidString ?? "unassigned")"
            case .dailyEdit(let id): return "daily-edit-\(id.uuidString)"
            case .finance(let id): return "finance-\(id.uuidString)"
            case .financeEdit(let id): return "finance-edit-\(id.uuidString)"
            case .todo(let id): return "todo-\(id?.uuidString ?? "unassigned")"
            case .quick(let kind, let id): return "quick-\(kind.rawValue)-\(id.uuidString)"
            case .todoEdit(let id): return "todo-edit-\(id.uuidString)"
            }
        }
    }

    static func scoped(to storeURL: URL) -> BusinessDraftStore {
        BusinessDraftStore(root: storeURL.deletingLastPathComponent().appendingPathComponent("BusinessDrafts", isDirectory: true))
    }

    // One FIFO for automatic writes and explicit save/discard barriers. No timer:
    // the first change is submitted immediately. Superseded queued work can be
    // dropped because each submission contains the complete form and photo set.
    private static let writes = DispatchQueue(label: "sitekeeper.business-drafts", qos: .userInitiated)
    private static let latest = OSAllocatedUnfairLock(initialState: [URL: UUID]())
    private static let receiptStages = OSAllocatedUnfairLock(initialState: [UUID: URL]())

    @MainActor
    func persist<Value: Encodable & Sendable>(
        _ value: Value, key: Key, photos: [(UUID, Data)] = [], background: Bool,
        completion: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let url = metadata(key)
        let token = UUID()
        let write: @Sendable () -> String? = {
            do {
                for (id, bytes) in photos { try savePhoto(bytes, id: id, key: key) }
                try writeMetadata(value, key: key)
                return nil
            } catch {
                return String(format: AppLocalization.string("草稿保存失败，请保留此页面并重试：%@"), error.localizedDescription)
            }
        }
        if !background {
            Self.invalidate(url)
            completion(Self.writes.sync(execute: write))
            return
        }
        Self.latest.withLock { $0[url] = token }
        Self.writes.async {
            guard Self.latest.withLock({ $0[url] == token }) else { return }
            let message = write()
            DispatchQueue.main.async {
                let current = Self.latest.withLock { requests in
                    guard requests[url] == token else { return false }
                    requests[url] = nil
                    return true
                }
                if current { completion(message) }
            }
        }
    }

    private static func invalidate(_ url: URL) {
        latest.withLock { $0[url] = nil }
    }

    func removeAll() throws {
        Self.latest.withLock { pending in
            pending = pending.filter { $0.key.deletingLastPathComponent().deletingLastPathComponent().path != root.path }
        }
        try Self.writes.sync { try removeDirectories() }
    }

    private func removeDirectories() throws {
        Self.receiptStages.withLock { pending in
            pending = pending.filter { $0.value.deletingLastPathComponent().path != root.path }
        }
        _ = try FileOps.removeIfExists(at: root, context: .init(event: "business_draft.clear_all", category: .fileStorage, source: "BusinessDraftStore.removeAll"))
    }

    let root: URL

    private func directory(_ key: Key) -> URL { root.appendingPathComponent(key.fileName, isDirectory: true) }
    private func metadata(_ key: Key) -> URL { directory(key).appendingPathComponent("draft.json") }

    func hasDraft(_ key: Key) -> Bool {
        let url = metadata(key)
        return Self.latest.withLock { $0[url] != nil } || FileManager.default.fileExists(atPath: url.path)
    }

    /// Scan the draft directory once, without decoding text or loading attachments.
    func dailyComposerProjectIDs() throws -> Set<UUID> {
        try Task.checkCancellation()
        // The first background save may not have created the directory yet.
        Self.writes.sync {}
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        let prefix = "daily-"
        var result = Set<UUID>()
        for name in try manager.contentsOfDirectory(atPath: root.path) {
            try Task.checkCancellation()
            guard name.hasPrefix(prefix),
                  let id = UUID(uuidString: String(name.dropFirst(prefix.count))),
                  manager.fileExists(atPath: metadata(.daily(projectID: id)).path) else { continue }
            result.insert(id)
        }
        return result
    }

    func load<Value: Decodable>(_ type: Value.Type, key: Key) throws -> Value? {
        let url = metadata(key)
        Self.writes.sync {}
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    /// Metadata-only lookup. Call off the main actor when used to populate gallery status.
    func dailyLogDraftSourcePhotoIDs(projectID: UUID?) throws -> Set<UUID> {
        guard let draft = try load(DailyLogFormDraft.self, key: .daily(projectID: projectID)) else { return [] }
        guard draft.projectId == projectID else { throw CocoaError(.fileReadCorruptFile) }
        return Set(draft.photos.compactMap(\.sourcePhotoID))
    }

    func save<Value: Encodable>(_ value: Value, key: Key) throws {
        Self.invalidate(metadata(key))
        try Self.writes.sync { try writeMetadata(value, key: key) }
    }

    private func writeMetadata<Value: Encodable>(_ value: Value, key: Key) throws {
        let data = try JSONEncoder().encode(value)
        try FileManager.default.createDirectory(at: directory(key), withIntermediateDirectories: true)
        try BackupArchiveSecurity.writeProtectedAtomically(data, to: metadata(key))
    }

    func savePhoto(_ data: Data, id: UUID, key: Key) throws {
        try FileManager.default.createDirectory(at: directory(key), withIntermediateDirectories: true)
        let url = directory(key).appendingPathComponent(id.uuidString + ".photo")
        // PhotoDraft IDs identify immutable imported bytes. Notes/tags live in metadata.
        if !FileManager.default.fileExists(atPath: url.path) {
            try BackupArchiveSecurity.writeProtectedAtomically(data, to: url)
        }
    }

    func registerPhotoAttempt(id: UUID, count: Int, key: Key) throws {
        let names = (0..<count).map { index in id.uuidString + (index == 0 ? "" : "-\(index)") + ".jpg" }
        let previous = try pendingPhotoFiles(key: key)
        try FileManager.default.createDirectory(at: directory(key), withIntermediateDirectories: true)
        let url = directory(key).appendingPathComponent("pending-photos.json")
        try BackupArchiveSecurity.writeProtectedAtomically(
            JSONEncoder().encode(Array(Set(previous + names)).sorted()),
            to: url
        )
    }

    func pendingPhotoFiles(key: Key) throws -> [String] {
        let url = directory(key).appendingPathComponent("pending-photos.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
    }

    func photo(id: UUID, key: Key) throws -> Data {
        try Data(contentsOf: directory(key).appendingPathComponent(id.uuidString + ".photo"))
    }

    @MainActor
    func complete(key: Key, persist: () async throws -> Void) async throws {
        try await persist()
        try discard(key: key)
    }

    static func fingerprint<Value: Encodable>(_ value: Value) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }

    func discard(key: Key) throws {
        Self.invalidate(metadata(key))
        try Self.writes.sync { try removeDirectory(key) }
    }

    private func removeDirectory(_ key: Key) throws {
        let url = directory(key)
        Self.receiptStages.withLock { pending in pending = pending.filter { $0.value.path != url.path } }
        _ = try FileOps.removeIfExists(at: url, context: .init(event: "business_draft.discard", category: .fileStorage, source: "BusinessDraftStore.discard"))
    }

    func removeProjectDrafts(projectID: UUID) {
        for kind in QuickEntryKind.allCases { try? discard(key: .quick(kind, projectID: projectID)) }
        for key in [Key.daily(projectID: projectID), Key.finance(projectID: projectID), Key.todo(projectID: projectID)] {
            try? discard(key: key)
        }
    }

    func discardEditDrafts(
        dailyLogIDs: [UUID] = [],
        siteTodoIDs: [UUID] = [],
        financialRecordIDs: [UUID] = []
    ) {
        for id in dailyLogIDs { try? discard(key: .dailyEdit(id)) }
        for id in siteTodoIDs { try? discard(key: .todoEdit(id)) }
        for id in financialRecordIDs { try? discard(key: .financeEdit(id)) }
    }
}

extension BusinessDraftStore {
    // Keep expensive provider reads outside the draft queue. A discard barrier
    // revokes any in-flight publication before it can recreate the directory.
    func beginReceiptStage(id: UUID, key: Key) {
        Self.writes.sync { Self.receiptStages.withLock { $0[id] = directory(key) } }
    }

    func endReceiptStage(id: UUID) {
        Self.receiptStages.withLock { $0[id] = nil }
    }

    func publishReceipt(_ original: DraftReceipt, key: Key, from temporary: URL) throws {
        try Self.writes.sync {
            try Task.checkCancellation()
            let target = directory(key)
            guard Self.receiptStages.withLock({ $0[original.id] == target }) else { throw CancellationError() }
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: temporary, to: receiptURL(original, key: key))
            endReceiptStage(id: original.id)
        }
    }
}

extension BusinessDraftStore {
    /// Commit a new record once. A retained draft can never overwrite a saved record.
    @MainActor
    func commitNewFinancialRecord(
        _ record: ProjectFinancialRecord,
        in store: DataStore,
        persist: (() async throws -> Void)? = nil
    ) async throws {
        await store.awaitInitialLoad()
        guard store.loadState == .ready, !store.isApplyingBackup,
              store.projects.contains(where: { $0.id == record.projectId }),
              !store.projectFinancialRecords.contains(where: { $0.id == record.id }) else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        }
        try ProjectPaymentMetrics.validateAllocation(record, projects: store.projects, records: store.projectFinancialRecords)
        var committed = false
        store.appendProjectFinancialRecord(record)
        do {
            try await complete(key: .finance(projectID: record.projectId)) {
                if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
                committed = true
            }
        } catch {
            if !committed,
               let live = store.projectFinancialRecords.first(where: { $0.id == record.id }),
               Self.fingerprint(live) == Self.fingerprint(record) {
                store.removeProjectFinancialRecords(ids: [record.id])
            }
            throw error
        }
    }
}

extension BusinessDraftStore {
    @MainActor
    func commitNewDailyLog(
        _ log: DailyLog,
        in store: DataStore,
        persist: (() async throws -> Void)? = nil
    ) async throws {
        await store.awaitInitialLoad()
        guard store.loadState == .ready, !store.isApplyingBackup,
              log.projectId.map({ id in store.projects.contains { $0.id == id } }) ?? true,
              !store.dailyLogs.contains(where: { $0.id == log.id }) else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        }
        var committed = false
        store.insertDailyLogAtTop(log)
        do {
            try await complete(key: .daily(projectID: log.projectId)) {
                if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
                committed = true
            }
        } catch {
            if !committed, let live = store.dailyLogs.first(where: { $0.id == log.id }),
               Self.fingerprint(live) == Self.fingerprint(log) {
                store.removeDailyLogs(ids: [log.id])
            }
            throw error
        }
    }
}

extension BusinessDraftStore {
    // An unreadable pending manifest must block removal, not be interpreted as an empty draft.
    func pendingPhotoKeys(excluding key: Key? = nil) throws -> Set<String> {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        var keys = Set<String>()
        for directory in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            if directory.lastPathComponent == key?.fileName { continue }
            let url = directory.appendingPathComponent("pending-photos.json")
            guard manager.fileExists(atPath: url.path) else { continue }
            try AttachmentStoragePath.validateFile(url)
            let names = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
            keys.formUnion(names.map { AttachmentStoragePath.comparisonKey($0) })
        }
        return keys
    }

    @MainActor
    func cleanupPendingPhotos(key: Key, in store: DataStore, summary: String) throws {
        let pending = try pendingPhotoFiles(key: key)
        guard !pending.isEmpty else { return }
        let candidates = try store.unreferencedPhotos(pending, protectedByDrafts: pendingPhotoKeys(excluding: key))
        // Registration precedes the batch write. A failed attempt can leave neither file,
        // or only a thumbnail, and a retry must still be able to discard its draft.
        for name in candidates {
            let original = try PhotoStorage.validatedFileURL(for: name)
            let thumbnail = try PhotoStorage.validatedThumbnailFileURL(for: name)
            if FileManager.default.fileExists(atPath: original.path) || FileManager.default.fileExists(atPath: thumbnail.path) {
                try DataStoreDeferredFileCleanup.deletePhotoFilesOrThrow([name], summary: summary)
            }
        }
    }
}
