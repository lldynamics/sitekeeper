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
    private static let maxEntries = 100

    private static var defaultStoreURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("CADViewStates.json")
    }

    static func load(for fileURL: URL, storeURL: URL? = nil) -> CADPersistedViewState? {
        let dict = loadAll(storeURL: storeURL)
        return dict[key(for: fileURL)] ?? dict[fileURL.standardizedFileURL.path]
    }

    static func save(_ state: CADPersistedViewState, for fileURL: URL, storeURL: URL? = nil) {
        var dict = loadAll(storeURL: storeURL)
        var entry = state
        entry.updatedAt = Date().timeIntervalSinceReferenceDate
        let stableKey = key(for: fileURL)
        let legacyKey = fileURL.standardizedFileURL.path
        if stableKey != legacyKey {
            dict.removeValue(forKey: legacyKey)
        }
        dict[stableKey] = entry

        if dict.count > maxEntries {
            let sortedKeys = dict.sorted { $0.value.updatedAt < $1.value.updatedAt }.map(\.key)
            for staleKey in sortedKeys.prefix(dict.count - maxEntries) {
                dict.removeValue(forKey: staleKey)
            }
        }
        guard let target = storeURL ?? defaultStoreURL else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: target, options: .atomic)
    }

    static func clearAll(storeURL: URL? = nil) {
        guard let target = storeURL ?? defaultStoreURL else { return }
        _ = try? FileOps.removeIfExists(
            at: target,
            strategy: .permanent,
            context: .init(event: "cad_view_state.clear_all", category: .fileStorage, source: "AppCADViewStateStore.clearAll")
        )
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

    private static func loadAll(storeURL: URL?) -> [String: CADPersistedViewState] {
        guard let target = storeURL ?? defaultStoreURL,
              let data = try? Data(contentsOf: target),
              let decoded = try? JSONDecoder().decode([String: CADPersistedViewState].self, from: data)
        else {
            return [:]
        }
        return decoded
    }
}
