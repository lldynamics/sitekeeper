import Foundation

enum ThumbnailCachePath {
    static func canonicalPath(for url: URL) -> String {
        guard url.isFileURL else { return url.absoluteString }
        let standardized = url.standardizedFileURL
        var cursor = standardized
        var trailingComponents: [String] = []
        let fileManager = FileManager.default
        while cursor.path != "/", !cursor.path.isEmpty, !fileManager.fileExists(atPath: cursor.path) {
            let previousPath = cursor.path
            trailingComponents.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
            if cursor.path == previousPath {
                break
            }
        }
        let resolvedBase: String
        if let cPath = realpath(cursor.path, nil) {
            defer { free(cPath) }
            resolvedBase = String(cString: cPath)
        } else {
            resolvedBase = cursor.resolvingSymlinksInPath().standardizedFileURL.path
        }
        guard !trailingComponents.isEmpty else { return resolvedBase }
        var resolvedURL = URL(fileURLWithPath: resolvedBase)
        for component in trailingComponents.reversed() {
            resolvedURL.appendPathComponent(component)
        }
        return resolvedURL.standardizedFileURL.path
    }
}

/// Resource changes restart only the corresponding visible thumbnail requests.
struct ThumbnailCacheInvalidation: Sendable {
    private enum Scope: Sendable {
        case resource(String)
        case directory(String)
        case all
    }

    private let scope: Scope

    static let notificationName = Notification.Name("sitekeeper.thumbnailCacheInvalidated")
    static let all = ThumbnailCacheInvalidation(scope: .all)

    static func resource(_ url: URL) -> ThumbnailCacheInvalidation {
        ThumbnailCacheInvalidation(scope: .resource(ThumbnailCachePath.canonicalPath(for: url)))
    }

    static func directory(_ url: URL) -> ThumbnailCacheInvalidation {
        let canonical = ThumbnailCachePath.canonicalPath(for: url)
        let prefix = canonical.hasSuffix("/") ? canonical : canonical + "/"
        return ThumbnailCacheInvalidation(scope: .directory(prefix))
    }

    func affects(canonicalPath path: String) -> Bool {
        switch scope {
        case let .resource(target):
            return path == target
        case let .directory(prefix):
            return path.hasPrefix(prefix)
        case .all:
            return true
        }
    }

    func affects(_ resourceURL: URL) -> Bool {
        affects(canonicalPath: ThumbnailCachePath.canonicalPath(for: resourceURL))
    }
}
