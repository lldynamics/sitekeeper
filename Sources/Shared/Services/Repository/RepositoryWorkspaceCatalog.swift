import Foundation

struct RepositoryWorkspaceEntry: Identifiable, Sendable {
    let id: UUID
    let directory: URL
    let createdAt: Date
    var byteCount: Int64 = 0
    var phase: SQLiteCandidateManifest.Phase = .ready
}

/// Disk discovery and opening (including schema upgrades) stay off MainActor.
actor RepositoryWorkspaceCatalog {
    func entries(beside source: URL, includingUnavailable: Bool = false) throws -> [RepositoryWorkspaceEntry] {
        let root = RepositoryWorkspaceMaintenance.root(beside: source)
        let lease = try RepositoryWorkspaceLease(root: root)
        defer { withExtendedLifetime(lease) {} }
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        guard try CandidateFiles.freshValues(root, keys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw RepositoryError.invalidCandidate }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]).compactMap { directory in
            guard let manifest = try? CandidateFiles.manifest(in: directory),
                  manifest.phase == .ready || (includingUnavailable && [.failed, .rolledBack].contains(manifest.phase)) else { return nil }
            return RepositoryWorkspaceEntry(id: manifest.id, directory: directory, createdAt: manifest.createdAt,
                byteCount: try RepositoryWorkspaceMaintenance.byteCount(in: directory), phase: manifest.phase)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    func open(_ entry: RepositoryWorkspaceEntry) throws -> SQLiteBusinessRepository {
        try SQLiteBusinessRepository(candidateDirectory: entry.directory)
    }

    func create(source: URL, assets: [RepositoryAssetFamily: URL]) async throws -> RepositoryWorkspaceEntry {
        let result = try await SQLiteCandidateBuilder().build(sourceURL: source, assetDirectories: assets)
        return RepositoryWorkspaceEntry(id: result.manifest.id, directory: result.directory, createdAt: result.manifest.createdAt)
    }
}
