import Foundation
import os

enum StorageCleanupTrashStore {
    private final class RollbackFailureState: @unchecked Sendable {
        private let lock = NSLock()
        private var fileNames = Set<String>()

        func replace(with newValue: Set<String>) -> Set<String> {
            lock.lock()
            defer { lock.unlock() }
            let previous = fileNames
            fileNames = newValue
            return previous
        }

        func contains(_ fileName: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return fileNames.contains(fileName)
        }
    }

    private static let rootDirectoryName = "StorageCleanupTrash"
    private static let manifestFileName = "manifest.json"
    static let recoveryFileName = "recovery.json"
    private static let transactionLock = NSRecursiveLock()
    // Maintenance guards on the main actor must not wait on a large file copy.
    private static let restoreTokens = OSAllocatedUnfairLock(initialState: [UUID: UUID]())
    private static var activeRestores: [UUID: UUID] { restoreTokens.withLock { $0 } }
    private static let rollbackFailureState = RollbackFailureState()

    static var rootURL: URL? {
        RecoverableDeletionStorage.rootURL(named: rootDirectoryName)
    }

    private static var manifestURL: URL? {
        RecoverableDeletionStorage.manifestURL(
            rootDirectoryName: rootDirectoryName,
            manifestFileName: manifestFileName
        )
    }

    static func withRootURLForTesting<T>(_ rootURL: URL, perform body: () throws -> T) rethrows -> T {
        try RecoverableDeletionStorage.withRootURLForTesting(
            rootURL,
            rootDirectoryName: rootDirectoryName,
            perform: body
        )
    }

    static func rootURLForTesting() throws -> URL {
        try RecoverableDeletionStorage.createRootDirectory(named: rootDirectoryName)
    }

    static func manifestURLForTesting() throws -> URL {
        try rootURLForTesting().appendingPathComponent(manifestFileName)
    }

    static func withRollbackRestoreFailuresForTesting<T>(
        fileNames: Set<String>,
        perform body: () throws -> T
    ) rethrows -> T {
        let previous = rollbackFailureState.replace(with: fileNames)
        defer {
            _ = rollbackFailureState.replace(with: previous)
        }
        return try body()
    }

    static func loadBatches() -> [StorageCleanupTrashBatch] {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        var batches: [StorageCleanupTrashBatch] = []
        do {
            batches = try RecoverableDeletionStorage.loadManifest(
                rootDirectoryName: rootDirectoryName,
                manifestFileName: manifestFileName,
                default: []
            )
        } catch RecoverableDeletionStorageError.rootUnavailable {
            return []
        } catch {
            StorageIssueLog.recordEvent(
                "storage_cleanup.trash_manifest_read_failed",
                category: .dataStore,
                details: [
                    "source": "StorageCleanupTrashStore.loadBatches",
                    "manifest_file": manifestURL?.lastPathComponent ?? manifestFileName
                ],
                error: error
            )
        }
        for recoveredBatch in loadRecoveryBatches() where !batches.contains(where: { $0.id == recoveredBatch.id }) {
            batches.append(recoveredBatch)
        }
        return batches.sorted { lhs, rhs in lhs.createdAt > rhs.createdAt }
    }

    private static func loadBatchesForMutation() throws -> [StorageCleanupTrashBatch] {
        do {
            let batches: [StorageCleanupTrashBatch] = try RecoverableDeletionStorage.loadManifest(
                rootDirectoryName: rootDirectoryName, manifestFileName: manifestFileName, default: []
            )
            let ids = Set(batches.map(\.id))
            return batches + loadRecoveryBatches().filter { !ids.contains($0.id) }
        } catch {
            throw StorageCleanupTrashError.manifestReadFailed
        }
    }

    /// Only the primary store may reconcile shared attachments. An isolated test
    /// store must also supply a private trash directory beside its metadata.
    static func recoverPendingCleanup(for snapshot: BackupSnapshot, storeURL: URL) {
        let directory = storeURL.deletingLastPathComponent().standardizedFileURL
        let expected = RecoverableDeletionStorage.rootOverrideForTesting(named: rootDirectoryName)?
            .deletingLastPathComponent() ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard storeURL.lastPathComponent == "sitekeeper.json", directory == expected?.standardizedFileURL,
              let rootURL, FileManager.default.fileExists(atPath: rootURL.path) else { return }
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let pending = loadBatches().filter { $0.awaitingStoreCommit == true && $0.interrupted == true }
        guard !pending.isEmpty else { return }

        // A crash after the move but before the store commit leaves old references.
        // Copy only missing, referenced originals. Never replace a newer file, drop
        // the recovery copy or resurrect records absent from the durable snapshot.
        recoverReferencedFiles(in: pending, snapshot: snapshot, activeRestores: activeRestores)
    }
}

extension StorageCleanupTrashStore {
    static func quarantine(
        plan: DeferredProjectFileCleanupPlan,
        snapshot: StorageCleanupUndoSnapshot,
        summary: String,
        retentionDays: Int
    ) throws -> StorageCleanupTrashBatch {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let sources = trashSources(for: plan)
        for source in sources { _ = try source.kind.validatedOriginalURL(for: source.fileName) }
        do {
            try RecoverableDeletionStorage.createRootDirectory(named: rootDirectoryName)
        } catch {
            throw StorageCleanupTrashError.rootUnavailable
        }

        let batchID = UUID()
        let createdAt = Date()
        let expiresAt = Calendar.current.date(
            byAdding: .day,
            value: max(retentionDays, 1),
            to: createdAt
        ) ?? createdAt.addingTimeInterval(TimeInterval(max(retentionDays, 1) * 24 * 60 * 60))

        let files = try sources.compactMap { try plannedFile($0) }
        guard !files.isEmpty else { throw StorageCleanupTrashError.noFilesToTrash }
        var batch = StorageCleanupTrashBatch(id: batchID, summary: summary, createdAt: createdAt,
            expiresAt: expiresAt, snapshot: snapshot, files: files, interrupted: true,
            awaitingStoreCommit: snapshot.delta == nil ? nil : true)
        try batch.captureSharedAcceptancePhotos()
        guard let directory = rootURL?.appendingPathComponent(batchID.uuidString, isDirectory: true) else {
            throw StorageCleanupTrashError.rootUnavailable
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            // Recovery can retry even when only a prefix of these moves completed.
            try writeRecoveryBatch(batch)
            for file in files { try moveToTrash(file, batchID: batchID) }
            var batches = try loadBatchesForMutation()
            batches.removeAll { $0.id == batchID }
            // File-only batches have no business metadata to commit. A project cleanup
            // remains protected from expiry and deletion through the DataStore flush.
            if batch.awaitingStoreCommit != true { batch.interrupted = nil }
            batches.append(batch)
            try saveBatches(batches)
            saveRecoveryBatch(batch)
            return batch
        } catch {
            batch.interrupted = true
            rollback(batch: batch)
            throw error
        }
    }

    @MainActor
    static func withAsyncRootURLForTesting<T>(_ rootURL: URL, perform body: @MainActor () async throws -> T) async rethrows -> T {
        try await RecoverableDeletionStorage.withAsyncRootURLForTesting(rootURL, rootDirectoryName: rootDirectoryName, perform: body)
    }

    static func copyBackAfterFailedCleanup(_ batch: StorageCleanupTrashBatch) {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        guard batch.interrupted == true, batch.awaitingStoreCommit == true else { return }
        for file in batch.files {
            do {
                try restore(file: file, batchID: batch.id, keepCopy: true)
            } catch {
                StorageIssueLog.recordEvent("storage_cleanup.copy_back_failed", category: .fileStorage,
                    details: ["batch_id": batch.id.uuidString], error: error)
            }
        }
    }

    static func finishCleanup(_ batch: StorageCleanupTrashBatch) throws -> StorageCleanupTrashBatch {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        var batches = try loadBatchesForMutation()
        let matches = batches.indices.filter { batches[$0].id == batch.id }
        guard activeRestores[batch.id] == nil, matches.count == 1, let index = matches.first,
              batches[index].files == batch.files, batches[index].interrupted == true,
              batches[index].awaitingStoreCommit == true else {
            throw StorageCleanupTrashError.manifestWriteFailed
        }
        batches[index].interrupted = nil
        batches[index].awaitingStoreCommit = nil
        try saveBatches(batches)
        saveRecoveryBatch(batches[index])
        return batches[index]
    }

    struct PreparedRestore: Sendable {
        fileprivate let batch: StorageCleanupTrashBatch
        fileprivate let token: UUID
    }

    static func prepareRestore(_ batch: StorageCleanupTrashBatch) throws -> PreparedRestore {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        var batches = try loadBatchesForMutation()
        let matching = batches.indices.filter { batches[$0].id == batch.id }
        guard activeRestores[batch.id] == nil, matching.count == 1,
              let index = matching.first, batches[index].files == batch.files else {
            throw StorageCleanupTrashError.restoreFailed(batch.summary)
        }
        try validateFiles(in: batch)
        if batches[index].interrupted != true {
            batches[index].interrupted = true
            try saveBatches(batches)
            try writeRecoveryBatch(batches[index])
        }
        for file in batch.files {
            try restore(file: file, batchID: batch.id, keepCopy: true)
        }
        let prepared = PreparedRestore(batch: batches[index], token: UUID())
        restoreTokens.withLock { $0[batch.id] = prepared.token }
        return prepared
    }

    static func releaseRestore(_ prepared: PreparedRestore) {
        restoreTokens.withLock { tokens in
            if tokens[prepared.batch.id] == prepared.token { tokens[prepared.batch.id] = nil }
        }
    }

    static func restore(_ batch: StorageCleanupTrashBatch) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        var batches = try loadBatchesForMutation()
        guard activeRestores[batch.id] == nil else { throw StorageCleanupTrashError.restoreFailed(batch.summary) }
        // An invalid later recovery entry must not partially move earlier files.
        try validateFiles(in: batch)
        for file in batch.files {
            try restore(file: file, batchID: batch.id)
        }
        try removeBatchDirectory(batch.id)
        batches.removeAll { $0.id == batch.id }
        try saveBatches(batches)
    }

    static var hasActiveRestore: Bool { !activeRestores.isEmpty }

    static func purgeAll() {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        guard activeRestores.isEmpty, let rootURL else { return }
        do {
            _ = try FileOps.removeIfExists(
                at: rootURL,
                strategy: .permanent,
                context: .init(
                    event: "storage_cleanup.purge_all",
                    category: .fileStorage,
                    source: "StorageCleanupTrashStore.purgeAll"
                )
            )
        } catch {
            StorageIssueLog.recordEvent(
                "storage_cleanup.purge_all_failed",
                category: .dataStore,
                error: error
            )
        }
    }

    static func purgeExpiredBatches(now: Date) -> Int {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let batches: [StorageCleanupTrashBatch]
        do {
            batches = try loadBatchesForMutation()
        } catch {
            StorageIssueLog.recordEvent("storage_cleanup.trash_manifest_read_failed", category: .dataStore, error: error)
            return 0
        }
        var removed = 0
        for batch in batches where activeRestores[batch.id] == nil && batch.expiresAt <= now && batch.interrupted != true {
            do {
                // Persist removal first. A manifest failure must leave all recovery files intact.
                try permanentlyDelete(batch)
                removed += 1
            } catch {
                StorageIssueLog.recordEvent(
                    "storage_cleanup.trash_expired_delete_failed",
                    category: .dataStore,
                    details: ["batch_id": batch.id.uuidString],
                    error: error
                )
            }
        }
        return removed
    }

    private static func validateFiles(in batch: StorageCleanupTrashBatch) throws {
        for file in batch.files {
            _ = try file.kind.validatedOriginalURL(for: file.originalFileName)
            guard trashURL(batchID: batch.id, kind: file.kind, trashedFileName: file.trashedFileName) != nil else {
                throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
            }
        }
    }

    private static func saveBatches(_ batches: [StorageCleanupTrashBatch]) throws {
        let sorted = batches.sorted { lhs, rhs in lhs.createdAt > rhs.createdAt }
        do {
            try RecoverableDeletionStorage.saveManifest(
                sorted,
                rootDirectoryName: rootDirectoryName,
                manifestFileName: manifestFileName
            )
        } catch RecoverableDeletionStorageError.rootUnavailable {
            throw StorageCleanupTrashError.rootUnavailable
        } catch {
            throw StorageCleanupTrashError.manifestWriteFailed
        }
    }
}

extension StorageCleanupTrashStore {
    static func permanentlyDelete(_ batch: StorageCleanupTrashBatch) throws {
        guard batch.interrupted != true else {
            throw StorageCleanupTrashError.permanentDeleteFailed(batch.summary)
        }
        try removeBatch(batch, afterRestore: false)
    }

    // Only the restore path obtains this receipt. Keep the recovery copy until the store save succeeds.
    static func finishRestore(_ prepared: PreparedRestore) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let batch = prepared.batch
        guard activeRestores[batch.id] == prepared.token else { throw StorageCleanupTrashError.restoreFailed(batch.summary) }
        defer { releaseRestore(prepared) }
        try removeBatch(batch, afterRestore: true)
    }

    private static func removeBatch(_ batch: StorageCleanupTrashBatch, afterRestore: Bool) throws {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        var batches = try loadBatchesForMutation()
        let matching = batches.filter { $0.id == batch.id }
        guard matching.count == 1, let current = matching.first, current.files == batch.files,
              afterRestore || (activeRestores[batch.id] == nil && current.interrupted != true) else {
            throw StorageCleanupTrashError.permanentDeleteFailed(batch.summary)
        }
        try validateFiles(in: current)
        if afterRestore && current.interrupted == true {
            // A different operation may have changed the originals while persistence was suspended.
            for file in current.files {
                let original = try file.kind.validatedOriginalURL(for: file.originalFileName)
                guard let copy = trashURL(batchID: current.id, kind: file.kind, trashedFileName: file.trashedFileName),
                      FileManager.default.fileExists(atPath: original.path),
                      !FileManager.default.fileExists(atPath: copy.path)
                        || FileManager.default.contentsEqual(atPath: original.path, andPath: copy.path) else {
                    throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
                }
            }
        }
        do {
            batches.removeAll { $0.id == batch.id }
            try saveBatches(batches)
            try removeBatchDirectory(batch.id)
        } catch {
            throw StorageCleanupTrashError.permanentDeleteFailed(batch.summary)
        }
    }
}

extension StorageCleanupTrashStore {
    static func shouldFailRollbackRestoreForTesting(_ fileName: String) -> Bool {
        rollbackFailureState.contains(fileName)
    }
}
