import Foundation

extension AppCADMarkupStore {
    static func key(for fileURL: URL) -> String {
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

    nonisolated static func loadAll(storeURL: URL?) -> [String: CADMarkupEnvelope] {
        guard let target = storeURL,
              let data = try? Data(contentsOf: target),
              let decoded = try? JSONDecoder().decode([String: CADMarkupEnvelope].self, from: data)
        else {
            return [:]
        }
        return decoded
    }
}
