import Foundation

struct CADPersistedViewState: Codable, Equatable, Sendable {
    var layoutIndex: Int
    var centerX: Double
    var centerY: Double
    var pointsPerWorldUnit: Double
    var rotationRadians: Double
    var isFitted: Bool
    var hiddenLayerNames: [String]
    var measurementUnitRaw: String
    var calibrationFactor: Double
    var updatedAt: TimeInterval
    var scales: [String: Double]?
    var bookmarks: [CADBookmark]?

    func toViewportState() -> CADViewportState {
        CADViewportState(
            center: SIMD2<Double>(centerX, centerY),
            pointsPerWorldUnit: pointsPerWorldUnit,
            rotationRadians: rotationRadians,
            isFitted: isFitted
        )
    }
}

@MainActor
enum AppCADViewStateStore {
    nonisolated private static let maxEntries = 100
    private static let ioQueue = DispatchQueue(label: "sitekeeper.cad.viewstate.io", qos: .utility)
    private static var cachedDefaultDict: [String: CADPersistedViewState]?
    private static var pendingDefault: [String: (legacyKey: String, state: CADPersistedViewState)] = [:]
    private static var inFlightDefault: [String: (legacyKey: String, state: CADPersistedViewState)] = [:]
    private static var flushTask: Task<Void, Never>?
    private static var storeGeneration = 0

    nonisolated private static var defaultStoreURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("CADViewStates.json")
    }

    static func load(for fileURL: URL, storeURL: URL? = nil) -> CADPersistedViewState? {
        let stableKey = key(for: fileURL)
        if storeURL == nil, let pending = pendingDefault[stableKey] ?? inFlightDefault[stableKey] {
            return pending.state
        }
        let dict: [String: CADPersistedViewState]
        if storeURL == nil, let cached = cachedDefaultDict {
            dict = cached
        } else {
            dict = loadAll(storeURL: storeURL) ?? [:]
            if storeURL == nil { cachedDefaultDict = dict }
        }
        return dict[stableKey] ?? dict[fileURL.standardizedFileURL.path]
    }

    static func save(_ state: CADPersistedViewState, for fileURL: URL, storeURL: URL? = nil) {
        guard let target = storeURL ?? defaultStoreURL else { return }
        var entry = state
        entry.updatedAt = Date().timeIntervalSinceReferenceDate
        let stableKey = key(for: fileURL)
        let legacyKey = fileURL.standardizedFileURL.path
        if storeURL == nil {
            if !inFlightDefault.isEmpty { flushPending() }
            storeGeneration &+= 1
            pendingDefault.removeValue(forKey: stableKey)
            inFlightDefault.removeValue(forKey: stableKey)
            let updated: [String: CADPersistedViewState]? = ioQueue.sync {
                Self.mergeAndWrite(batch: [stableKey: (legacyKey: legacyKey, state: entry)], to: target)
            }
            if let updated { cachedDefaultDict = updated }
            return
        }
        guard var dict = loadAll(storeURL: storeURL) else { return }
        if stableKey != legacyKey { dict.removeValue(forKey: legacyKey) }
        dict[stableKey] = entry
        trim(&dict)
        _ = writeDictionary(dict, to: target)
    }

    static func scheduleSave(_ state: CADPersistedViewState, for fileURL: URL) {
        let stableKey = key(for: fileURL)
        let legacyKey = fileURL.standardizedFileURL.path
        var entry = state
        entry.updatedAt = Date().timeIntervalSinceReferenceDate
        pendingDefault[stableKey] = (legacyKey: legacyKey, state: entry)
        if var cached = cachedDefaultDict {
            if stableKey != legacyKey { cached.removeValue(forKey: legacyKey) }
            cached[stableKey] = entry
            cachedDefaultDict = cached
        }
        flushTask?.cancel()
        flushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            flushTask = nil
            await flushPendingAsync()
        }
    }

    static func flushPending() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDefault.isEmpty || !inFlightDefault.isEmpty, let target = defaultStoreURL else { return }
        storeGeneration &+= 1
        let batch = inFlightDefault.merging(pendingDefault) { _, latest in latest }
        pendingDefault.removeAll()
        inFlightDefault.removeAll()
        let updated: [String: CADPersistedViewState]? = ioQueue.sync {
            Self.mergeAndWrite(batch: batch, to: target)
        }
        if let updated { cachedDefaultDict = updated } else { pendingDefault = batch }
    }

    /// Triggers an immediate off-main-thread write without blocking UI transitions (e.g. CAD dismissal).
    static func flushPendingInBackground() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDefault.isEmpty else { return }
        Task { @MainActor in
            await flushPendingAsync()
        }
    }

    private static func flushPendingAsync() async {
        guard !pendingDefault.isEmpty, let target = defaultStoreURL else { return }
        let batch = inFlightDefault.merging(pendingDefault) { _, latest in latest }
        storeGeneration &+= 1
        let gen = storeGeneration
        inFlightDefault = batch
        pendingDefault.removeAll()
        let updated: [String: CADPersistedViewState]? = await withCheckedContinuation { cont in
            ioQueue.async {
                cont.resume(returning: Self.mergeAndWrite(batch: batch, to: target))
            }
        }
        guard gen == storeGeneration else { return }
        inFlightDefault.removeAll()
        if let updated {
            var merged = updated
            for (stableKey, entry) in pendingDefault {
                if stableKey != entry.legacyKey { merged.removeValue(forKey: entry.legacyKey) }
                merged[stableKey] = entry.state
            }
            cachedDefaultDict = merged
        } else {
            pendingDefault = batch.merging(pendingDefault) { _, latest in latest }
        }
    }

    nonisolated private static func mergeAndWrite(
        batch: [String: (legacyKey: String, state: CADPersistedViewState)],
        to target: URL
    ) -> [String: CADPersistedViewState]? {
        var dict: [String: CADPersistedViewState] = [:]
        if FileManager.default.fileExists(atPath: target.path) {
            do {
                let data = try Data(contentsOf: target)
                dict = try JSONDecoder().decode([String: CADPersistedViewState].self, from: data)
            } catch {
                StorageIssueLog.recordEvent(
                    "cad_view_state.decode_failed",
                    category: .fileStorage,
                    details: ["file": target.lastPathComponent],
                    error: error
                )
                return nil
            }
        }
        for (stableKey, entry) in batch {
            if stableKey != entry.legacyKey { dict.removeValue(forKey: entry.legacyKey) }
            dict[stableKey] = entry.state
        }
        trim(&dict)
        guard writeDictionary(dict, to: target) else { return nil }
        return dict
    }

    nonisolated private static func trim(_ dict: inout [String: CADPersistedViewState]) {
        guard dict.count > maxEntries else { return }
        let sortedKeys = dict.filter {
            ($0.value.bookmarks ?? []).isEmpty && ($0.value.scales ?? [:]).isEmpty && $0.value.calibrationFactor == 1
        }.sorted { $0.value.updatedAt < $1.value.updatedAt }.map(\.key)
        for staleKey in sortedKeys.prefix(dict.count - maxEntries) {
            dict.removeValue(forKey: staleKey)
        }
    }

    nonisolated private static func writeDictionary(_ dict: [String: CADPersistedViewState], to target: URL) -> Bool {
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(dict)
            try data.write(to: target, options: .atomic)
            _ = BackupArchiveSecurity.applyDataProtection(to: target)
            return true
        } catch {
            StorageIssueLog.recordEvent(
                "cad_view_state.save_failed",
                category: .fileStorage,
                details: ["file": target.lastPathComponent],
                error: error
            )
            return false
        }
    }

    static func discard(for urls: [URL], storeURL: URL? = nil) {
        guard !urls.isEmpty, let target = storeURL ?? defaultStoreURL else { return }
        if storeURL == nil {
            flushPending()
            storeGeneration &+= 1
            for url in urls {
                let id = key(for: url)
                pendingDefault.removeValue(forKey: id)
                inFlightDefault.removeValue(forKey: id)
            }
        }
        guard var states = loadAll(storeURL: storeURL) else { return }
        for url in urls {
            states.removeValue(forKey: key(for: url))
            states.removeValue(forKey: url.standardizedFileURL.path)
        }
        if ioQueue.sync(execute: { Self.writeDictionary(states, to: target) }), storeURL == nil {
            cachedDefaultDict = states
        }
    }

    static func clearAll(storeURL: URL? = nil) {
        if storeURL == nil {
            storeGeneration &+= 1
            flushTask?.cancel()
            flushTask = nil
            pendingDefault.removeAll()
            inFlightDefault.removeAll()
            cachedDefaultDict = nil
        }
        guard let target = storeURL ?? defaultStoreURL else { return }
        let remove = {
            _ = try? FileOps.removeIfExists(
                at: target,
                strategy: .permanent,
                context: .init(event: "cad_view_state.clear_all", category: .fileStorage, source: "AppCADViewStateStore.clearAll")
            )
        }
        if storeURL == nil {
            ioQueue.sync(execute: remove)
        } else {
            remove()
        }
    }

    private static func key(for fileURL: URL) -> String {
        let path = fileURL.standardizedFileURL.path
        for directory in [FileManager.SearchPathDirectory.documentDirectory, .applicationSupportDirectory, .cachesDirectory] {
            if let root = FileManager.default.urls(for: directory, in: .userDomainMask).first?.standardizedFileURL.path {
                let prefix = root.hasSuffix("/") ? root : root + "/"
                if path.hasPrefix(prefix) {
                    let rel = String(path.dropFirst(prefix.count))
                    return "sandbox:\(directory.rawValue)/\(rel)"
                }
            }
        }
        return path
    }

    nonisolated private static func loadAll(storeURL: URL?) -> [String: CADPersistedViewState]? {
        guard let target = storeURL ?? defaultStoreURL else { return nil }
        guard FileManager.default.fileExists(atPath: target.path) else { return [:] }
        do {
            let data = try Data(contentsOf: target)
            return try JSONDecoder().decode([String: CADPersistedViewState].self, from: data)
        } catch {
            StorageIssueLog.recordEvent(
                "cad_view_state.decode_failed",
                category: .fileStorage,
                details: ["file": target.lastPathComponent],
                error: error
            )
            return nil
        }
    }
}

extension AppCADViewStateStore {
    static func prepareCache() async {
        guard cachedDefaultDict == nil, let target = defaultStoreURL else { return }
        let generation = storeGeneration
        let values: [String: CADPersistedViewState] = await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: Self.loadAll(storeURL: target) ?? [:])
            }
        }
        guard generation == storeGeneration, cachedDefaultDict == nil, !Task.isCancelled else { return }
        cachedDefaultDict = values
    }
}
