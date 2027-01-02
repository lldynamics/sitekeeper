import Foundation

struct ConstructionMethodPackOfflineCacheSnapshot: Codable {
    let endpoint: String
    let payload: RemoteConstructionMethodPackPayload
    let cachedAt: TimeInterval
    let rawBytes: Int

    var cachedDate: Date? {
        guard cachedAt > 0 else { return nil }
        return Date(timeIntervalSince1970: cachedAt)
    }
}

enum ConstructionMethodPackOfflineCacheStore {
    private static let key = UserPreferenceKeys.constructionMethodPackOfflineCache

    private static func cacheURL(for identifier: UUID) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("construction-methods-\(identifier.uuidString).json")
    }

    private static func identifier(in data: Data) -> UUID? {
        guard data.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }

    private static func read(_ identifier: UUID) throws -> Data? {
        guard let url = cacheURL(for: identifier),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return nil }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: ConstructionMethodPackLimits.maximumCacheBytes + 1)
    }

    static func load(store: UserPreferencesStore = .shared) -> ConstructionMethodPackOfflineCacheSnapshot? {
        guard let reference = store.data(key) else { return nil }
        let data: Data
        if let id = identifier(in: reference) {
            guard let bytes = try? read(id) else { return nil }
            data = bytes
        } else {
            data = reference
        }
        guard data.count <= ConstructionMethodPackLimits.maximumCacheBytes,
              let snapshot = try? JSONDecoder().decode(ConstructionMethodPackOfflineCacheSnapshot.self, from: data),
              (try? ConstructionMethodPackLimits.validate(snapshot.payload)) != nil else { return nil }
        if identifier(in: reference) == nil {
            _ = write(data, store: store)
        }
        return snapshot
    }

    @discardableResult
    static func save(
        endpoint: URL,
        payload: RemoteConstructionMethodPackPayload,
        rawBytes: Int,
        store: UserPreferencesStore = .shared
    ) -> ConstructionMethodPackOfflineCacheSnapshot? {
        guard rawBytes >= 0, rawBytes <= ConstructionMethodPackLimits.maximumResponseBytes,
              (try? ConstructionMethodPackLimits.validate(payload)) != nil else { return nil }
        let snapshot = ConstructionMethodPackOfflineCacheSnapshot(
            endpoint: endpoint.absoluteString,
            payload: payload,
            cachedAt: Date().timeIntervalSince1970,
            rawBytes: rawBytes
        )
        guard let data = try? JSONEncoder().encode(snapshot),
              data.count <= ConstructionMethodPackLimits.maximumCacheBytes else { return nil }
        return write(data, store: store) ? snapshot : nil
    }

    // Keep only a short, validated cache-file token in preferences. A purged file is a cache miss.
    private static func write(_ data: Data, store: UserPreferencesStore) -> Bool {
        let id = store.data(key).flatMap(identifier(in:)) ?? UUID()
        guard let url = cacheURL(for: id) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            store.set(Data(id.uuidString.utf8), for: key)
            return true
        } catch {
            StorageIssueLog.recordEvent("construction_method.cache_write_failed", category: .fileStorage, error: error)
            return false
        }
    }

    static func clear(store: UserPreferencesStore = .shared) {
        if let id = store.data(key).flatMap(identifier(in:)), let url = cacheURL(for: id) {
            _ = try? FileOps.removeIfExists(
                at: url, context: .init(event: "construction_method.cache_clear", category: .fileStorage,
                                        source: "ConstructionMethodPackOfflineCacheStore")
            )
        }
        store.removeObject(for: key)
    }
}
