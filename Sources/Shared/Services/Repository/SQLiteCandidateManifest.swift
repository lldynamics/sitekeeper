import Foundation
import CryptoKit
import Darwin

struct SQLiteCandidateManifest: Codable, Sendable {
    enum Phase: String, Codable, Sendable { case preserving, preserved, importing, verified, ready, failed, rolledBack }
    var version = 1
    let id: UUID
    let sourceSHA256: String
    let auditSHA256: String?
    var phase: Phase = .preserving
    var recordCounts: [String: Int] = [:]
    var error: String?
    let createdAt: Date
}

struct SQLiteCandidateAsset: Codable, Equatable, Sendable {
    let family: RepositoryAssetFamily
    let fileName: String
    let byteCount: Int
    let sha256: String
}

enum SQLiteCandidateFaultPoint: Equatable, Sendable {
    case beforePreservation, preserved, schemaCreated
    case imported(RepositoryCollection)
    case beforeCommit, importCommitted, verified, beforeReady
}

struct SQLiteCandidateOptions: Sendable {
    var fault: @Sendable (SQLiteCandidateFaultPoint) throws -> Void = { _ in }
    var availableBytes: @Sendable (URL) throws -> Int64 = { url in
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: url.path)
        return (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }
    /// Fault-testing hook for SQLITE_FULL; nil leaves SQLite's limit unchanged.
    var maximumPageCount: Int?
}

enum CandidateFiles {
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        BackupArchiveSecurity.applyDataProtection(to: url)
    }

    static func readRegularFile(_ url: URL) throws -> Data {
        try withRegularFile(url) { handle, size in
            let data = try handle.readToEnd() ?? Data()
            guard data.count == size else { throw RepositoryError.sourceChanged }
            return data
        }
    }

    /// Bind the bytes and metadata to one open inode. A fresh lstat also detects
    /// replacement of the original pathname while the descriptor was being read.
    private static func withRegularFile<T>(_ url: URL, read: (FileHandle, Int) throws -> T) throws -> T {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw RepositoryError.invalidRecord(url.lastPathComponent) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat()
        guard fstat(descriptor, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              let size = Int(exactly: before.st_size), size >= 0 else {
            throw RepositoryError.invalidRecord(url.lastPathComponent)
        }
        let result = try read(handle, size)
        var after = stat()
        guard lstat(url.path, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw RepositoryError.sourceChanged
        }
        return result
    }

    static func freshValues(_ url: URL, keys: Set<URLResourceKey>) throws -> URLResourceValues {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try fresh.resourceValues(forKeys: keys)
    }

    static func manifest(in directory: URL) throws -> SQLiteCandidateManifest {
        for url in [directory.deletingLastPathComponent(), directory] {
            let values = try freshValues(url, keys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw RepositoryError.invalidCandidate }
        }
        let data = try readRegularFile(directory.appendingPathComponent("candidate.json"))
        let manifest = try JSONDecoder().decode(SQLiteCandidateManifest.self, from: data)
        guard manifest.version == 1, manifest.id == UUID(uuidString: directory.lastPathComponent) else {
            throw RepositoryError.invalidCandidate
        }
        return manifest
    }

    private static func asset(_ reference: RepositoryAttachment, at url: URL) throws -> SQLiteCandidateAsset {
        try withRegularFile(url) { handle, size in
            var hasher = SHA256()
            var remaining = size
            while remaining > 0 {
                try Task.checkCancellation()
                guard let bytes = try handle.read(upToCount: min(1_048_576, remaining)), !bytes.isEmpty else {
                    throw RepositoryError.sourceChanged
                }
                remaining -= bytes.count
                hasher.update(data: bytes)
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return SQLiteCandidateAsset(family: reference.family, fileName: reference.fileName, byteCount: size, sha256: digest)
        }
    }

    static func auditData(for source: URL) throws -> Data? {
        let audit = DateProvenanceAuditFile.fileURL(forStore: source)
        return FileManager.default.fileExists(atPath: audit.path) ? try readRegularFile(audit) : nil
    }

    static func requireNoPendingRestore(for source: URL) throws {
        let root = BackupArchiveRestoreJournal.transactionsRoot(for: source)
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else { throw RepositoryError.pendingRestore }
    }

    static func assets(for dataset: RepositoryDataset, directories: [RepositoryAssetFamily: URL]) throws -> [SQLiteCandidateAsset] {
        var seen = Set<String>()
        var result: [SQLiteCandidateAsset] = []
        for row in dataset.records.values.flatMap({ $0 }) {
            for reference in try RepositoryDataset.attachments(for: row) {
                let key = reference.family.rawValue + "/" + reference.fileName
                guard seen.insert(key).inserted else { continue }
                guard let root = directories[reference.family] else { throw RepositoryError.missingAssetRoot(reference.family.rawValue) }
                let url = root.appendingPathComponent(reference.fileName)
                guard try freshValues(root, keys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw RepositoryError.invalidRecord(reference.fileName)
                }
                result.append(try asset(reference, at: url))
            }
        }
        return result.sorted { ($0.family.rawValue, $0.fileName) < ($1.family.rawValue, $1.fileName) }
    }

    /// Legacy decoders can generate missing IDs. Migration must instead stop and report them.
    static func requireStableIDs(in data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RepositoryError.invalidRecord("root") }
        for collection in RepositoryCollection.allCases {
            guard let objects = root[collection.rawValue] as? [[String: Any]] else { continue }
            var ids = Set<UUID>()
            for object in objects {
                guard let raw = object["id"] as? String, let id = UUID(uuidString: raw) else { throw RepositoryError.invalidRecord(collection.rawValue + "/id") }
                guard ids.insert(id).inserted else { throw RepositoryError.duplicateID(collection.rawValue + "/" + raw) }
                try validateChildren(object, path: collection.rawValue)
            }
        }
    }

    static func validateChildren(_ object: [String: Any], path: String) throws {
        let fields = ["photos", "attachments", "tutorialAttachments", "paymentPlans", "installments",
                      "changeOrders", "statusHistory", "items", "markups", "records", "acceptanceRecords",
                      "measurements", "strokes", "issuePins"]
        for field in fields {
            guard let children = object[field] as? [[String: Any]] else { continue }
            var ids = Set<UUID>()
            for child in children {
                guard let raw = child["id"] as? String, let id = UUID(uuidString: raw), ids.insert(id).inserted else {
                    throw RepositoryError.invalidRecord(path + "/" + field + "/id")
                }
                try validateChildren(child, path: path + "/" + field)
            }
        }
        if let review = object["review"] as? [String: Any], let history = review["history"], !(history is NSNull) {
            guard let rows = history as? [[String: Any]] else { throw RepositoryError.invalidRecord(path + "/review/history") }
            try validateChildren(["records": rows], path: path + "/review/history")
        }
        for key in ["cadWorkspace", "pdfWorkspace"] {
            if let workspace = object[key] as? [String: Any] {
                try validateChildren(workspace, path: path + "/" + key)
            }
        }
    }
}
