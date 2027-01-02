import Foundation

extension FileQuarantineStore {
    struct FileIdentity: Equatable {
        let inode: UInt64
        let bytes: UInt64
        let modifiedAt: Date

        init(url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let inode = attributes[.systemFileNumber] as? NSNumber,
                  let bytes = attributes[.size] as? NSNumber,
                  let modifiedAt = attributes[.modificationDate] as? Date else {
                throw FileStorageError.readFailed(url.lastPathComponent)
            }
            self.inode = inode.uint64Value
            self.bytes = bytes.uint64Value
            self.modifiedAt = modifiedAt
        }
    }

    struct DeferredQuarantine {
        let sourceURL: URL
        let category: FileQuarantineCategory
        let originalFileName: String?
        let retentionDays: Int?
        let identity: FileIdentity
        let quarantineRoot: URL?
    }

    // Every access uses transactionLock, including draining failed requests on retry.
    final class ExportProtection: @unchecked Sendable {
        var leases: [UUID: Set<String>] = [:]
        var requests: [String: DeferredQuarantine] = [:]
    }

    struct QuarantineRequest {
        let sourceURL: URL
        let category: FileQuarantineCategory
        let originalFileName: String?
        let retentionDays: Int?

        init(
            sourceURL: URL,
            category: FileQuarantineCategory,
            originalFileName: String? = nil,
            retentionDays: Int? = nil
        ) {
            self.sourceURL = sourceURL
            self.category = category
            self.originalFileName = originalFileName
            self.retentionDays = retentionDays
        }
    }

    struct QuarantineBatchOutcome {
        let movedEntries: [FileQuarantineEntry]
        let deferredURLs: [URL]
        let missingURLs: [URL]
        let failures: [(request: QuarantineRequest, error: any Error)]
    }

    private struct StagedQuarantineMove {
        let request: QuarantineRequest
        let entry: FileQuarantineEntry
        let destinationURL: URL
    }

    static let exportProtection = ExportProtection()
    static func beginBackupExport(protecting fileURLs: Set<URL>) -> UUID {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let leaseID = UUID()
        exportProtection.leases[leaseID] = Set(fileURLs.map(canonicalPath(for:)))
        return leaseID
    }

    static func endBackupExport(_ leaseID: UUID, retaining fileURLs: Set<URL>) {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        guard exportProtection.leases.removeValue(forKey: leaseID) != nil else { return }
        let currentRetained = Set(fileURLs.map(canonicalPath(for:)))
        retryDeferredQuarantines(retainingPaths: currentRetained)
    }

    static func isQuarantineDeferred(for url: URL) -> Bool {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        return exportProtection.requests[canonicalPath(for: url)] != nil
    }

    static func quarantineBatch(_ requests: [QuarantineRequest]) -> QuarantineBatchOutcome {
        guard !requests.isEmpty else {
            return QuarantineBatchOutcome(movedEntries: [], deferredURLs: [], missingURLs: [], failures: [])
        }
        transactionLock.lock()
        defer { transactionLock.unlock() }

        let now = Date()
        let defaultRetention = configuredRetentionDays()
        var preparedRoot: URL?
        var rootPreparationError: (any Error)?
        var stagedMoves: [StagedQuarantineMove] = []
        var deferredURLs: [URL] = []
        var missingURLs: [URL] = []
        var failures: [(request: QuarantineRequest, error: any Error)] = []

        for request in requests {
            do {
                let fileName = request.originalFileName ?? request.sourceURL.lastPathComponent
                _ = try validatedOriginalURL(path: request.sourceURL.path, fileName: fileName, category: request.category)
                guard FileManager.default.fileExists(atPath: request.sourceURL.path) else {
                    missingURLs.append(request.sourceURL)
                    continue
                }
                if try deferIfExportProtected(request) {
                    deferredURLs.append(request.sourceURL)
                    continue
                }
                let root = try ensurePreparedBatchRoot(
                    preparedRoot: &preparedRoot,
                    rootPreparationError: &rootPreparationError,
                    now: now,
                    fallbackFileName: fileName
                )
                stagedMoves.append(try stageMove(request, in: root, now: now, defaultRetention: defaultRetention))
            } catch {
                failures.append((request, error))
            }
        }

        let committedEntries = commitStagedBatch(stagedMoves, failures: &failures)
        return QuarantineBatchOutcome(
            movedEntries: committedEntries,
            deferredURLs: deferredURLs,
            missingURLs: missingURLs,
            failures: failures
        )
    }

    static func quarantineGroupAtomically(
        _ requests: [QuarantineRequest]
    ) throws -> (movedEntries: [FileQuarantineEntry], deferredCount: Int) {
        guard !requests.isEmpty else { return ([], 0) }
        transactionLock.lock()
        defer { transactionLock.unlock() }

        for request in requests {
            let fileName = request.originalFileName ?? request.sourceURL.lastPathComponent
            _ = try validatedOriginalURL(path: request.sourceURL.path, fileName: fileName, category: request.category)
        }

        let now = Date()
        let defaultRetention = configuredRetentionDays()
        var preparedRoot: URL?
        var rootPreparationError: (any Error)?
        var stagedMoves: [StagedQuarantineMove] = []
        var deferredPaths: [(path: String, previous: DeferredQuarantine?)] = []

        do {
            for request in requests {
                guard FileManager.default.fileExists(atPath: request.sourceURL.path) else { continue }
                let path = canonicalPath(for: request.sourceURL)
                if exportProtection.leases.values.contains(where: { $0.contains(path) }) {
                    let previous = exportProtection.requests[path]
                    exportProtection.requests[path] = DeferredQuarantine(
                        sourceURL: request.sourceURL, category: request.category,
                        originalFileName: request.originalFileName, retentionDays: request.retentionDays,
                        identity: try FileIdentity(url: request.sourceURL), quarantineRoot: rootURL
                    )
                    deferredPaths.append((path, previous))
                    continue
                }
                let fileName = request.originalFileName ?? request.sourceURL.lastPathComponent
                let root = try ensurePreparedBatchRoot(
                    preparedRoot: &preparedRoot,
                    rootPreparationError: &rootPreparationError,
                    now: now,
                    fallbackFileName: fileName
                )
                stagedMoves.append(try stageMove(request, in: root, now: now, defaultRetention: defaultRetention))
            }
            try appendToManifest(stagedMoves.map(\.entry))
        } catch {
            rollbackStagedMoves(stagedMoves)
            for item in deferredPaths.reversed() {
                exportProtection.requests[item.path] = item.previous
            }
            throw error
        }

        let entries = stagedMoves.map(\.entry)
        for entry in entries { invalidateCache(for: entry) }
        return (entries, deferredPaths.count)
    }

    private static func deferIfExportProtected(_ request: QuarantineRequest) throws -> Bool {
        let path = canonicalPath(for: request.sourceURL)
        guard exportProtection.leases.values.contains(where: { $0.contains(path) }) else { return false }
        exportProtection.requests[path] = DeferredQuarantine(
            sourceURL: request.sourceURL, category: request.category,
            originalFileName: request.originalFileName, retentionDays: request.retentionDays,
            identity: try FileIdentity(url: request.sourceURL), quarantineRoot: rootURL
        )
        return true
    }

    private static func ensurePreparedBatchRoot(
        preparedRoot: inout URL?,
        rootPreparationError: inout (any Error)?,
        now: Date,
        fallbackFileName: String
    ) throws -> URL {
        if let preparedRoot { return preparedRoot }
        if let rootPreparationError { throw rootPreparationError }
        do {
            guard let rootURL else { throw FileStorageError.deleteFailed(fallbackFileName) }
            try AttachmentStoragePath.validateDirectory(rootURL)
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            _ = purgeExpiredEntries(now: now)
            preparedRoot = rootURL
            return rootURL
        } catch {
            rootPreparationError = error
            throw error
        }
    }

    private static func stageMove(
        _ request: QuarantineRequest,
        in rootURL: URL,
        now: Date,
        defaultRetention: Int
    ) throws -> StagedQuarantineMove {
        let manager = FileManager.default
        let resolvedOriginalFileName = request.originalFileName ?? request.sourceURL.lastPathComponent
        let effectiveRetentionDays = normalizedRetentionDays(request.retentionDays ?? defaultRetention)
        let expiresAt = Calendar.current.date(byAdding: .day, value: effectiveRetentionDays, to: now)
            ?? now.addingTimeInterval(TimeInterval(effectiveRetentionDays * 24 * 60 * 60))
        let categoryDirectory = rootURL.appendingPathComponent(request.category.rawValue, isDirectory: true)
        let trashedFileName = quarantineLeaf(resolvedOriginalFileName)
        let destinationURL = try AttachmentStoragePath.fileURL(for: trashedFileName, in: categoryDirectory)
        let relativePath = request.category.rawValue + "/" + trashedFileName

        try manager.createDirectory(at: categoryDirectory, withIntermediateDirectories: true)
        try manager.moveItem(at: request.sourceURL, to: destinationURL)

        let entry = FileQuarantineEntry(
            id: UUID(),
            category: request.category,
            originalPath: request.sourceURL.path,
            originalFileName: resolvedOriginalFileName,
            quarantinedRelativePath: relativePath,
            createdAt: now,
            expiresAt: expiresAt
        )
        return StagedQuarantineMove(request: request, entry: entry, destinationURL: destinationURL)
    }

    private static func appendToManifest(_ entries: [FileQuarantineEntry]) throws {
        guard !entries.isEmpty else { return }
        var manifest = try loadManifest()
        manifest.entries.append(contentsOf: entries)
        try saveManifest(manifest)
    }

    private static func commitStagedBatch(
        _ stagedMoves: [StagedQuarantineMove],
        failures: inout [(request: QuarantineRequest, error: any Error)]
    ) -> [FileQuarantineEntry] {
        guard !stagedMoves.isEmpty else { return [] }
        do {
            let entries = stagedMoves.map(\.entry)
            try appendToManifest(entries)
            for entry in entries { invalidateCache(for: entry) }
            return entries
        } catch {
            rollbackStagedMoves(stagedMoves)
            for move in stagedMoves {
                StorageIssueLog.recordEvent(
                    "quarantine.manifest_write_failed",
                    category: .fileStorage,
                    details: ["category": move.entry.category.rawValue, "file": move.entry.originalFileName],
                    error: error
                )
                failures.append((move.request, FileStorageError.deleteFailed(move.entry.originalFileName)))
            }
            return []
        }
    }

    private static func rollbackStagedMoves(_ stagedMoves: [StagedQuarantineMove]) {
        let manager = FileManager.default
        for move in stagedMoves.reversed() {
            try? manager.createDirectory(
                at: move.request.sourceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if manager.fileExists(atPath: move.destinationURL.path) {
                try? manager.moveItem(at: move.destinationURL, to: move.request.sourceURL)
            }
        }
    }

    private static func retryDeferredQuarantines(retainingPaths: Set<String>) {
        var eligible: [(path: String, request: QuarantineRequest)] = []
        for (path, deferred) in Array(exportProtection.requests) {
            guard !exportProtection.leases.values.contains(where: { $0.contains(path) }) else { continue }
            guard deferred.quarantineRoot == rootURL else { continue }
            do {
                guard !retainingPaths.contains(path), FileManager.default.fileExists(atPath: path) else {
                    exportProtection.requests.removeValue(forKey: path)
                    continue
                }
                // A replacement at the same pathname belongs to a later operation.
                guard try FileIdentity(url: deferred.sourceURL) == deferred.identity else {
                    exportProtection.requests.removeValue(forKey: path)
                    continue
                }
                eligible.append((
                    path,
                    QuarantineRequest(
                        sourceURL: deferred.sourceURL,
                        category: deferred.category,
                        originalFileName: deferred.originalFileName,
                        retentionDays: deferred.retentionDays
                    )
                ))
            } catch {
                StorageIssueLog.recordEvent(
                    "quarantine.deferred_delete_failed", category: .fileStorage,
                    details: ["file": deferred.sourceURL.lastPathComponent], error: error
                )
            }
        }
        guard !eligible.isEmpty else { return }
        let outcome = quarantineBatch(eligible.map(\.request))
        var failedPaths = Set<String>()
        for failure in outcome.failures {
            failedPaths.insert(canonicalPath(for: failure.request.sourceURL))
            StorageIssueLog.recordEvent(
                "quarantine.deferred_delete_failed", category: .fileStorage,
                details: ["file": failure.request.sourceURL.lastPathComponent], error: failure.error
            )
        }
        for item in eligible where !failedPaths.contains(item.path) {
            exportProtection.requests.removeValue(forKey: item.path)
        }
    }
}
