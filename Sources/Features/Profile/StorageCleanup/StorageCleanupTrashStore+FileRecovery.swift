import Foundation

extension StorageCleanupTrashStore {
    static func trashSources(for plan: DeferredProjectFileCleanupPlan) -> [StorageCleanupTrashSource] {
        var sources: [StorageCleanupTrashSource] = []
        sources += plan.photoFileNames.sorted().flatMap { fileName in
            [
                StorageCleanupTrashSource(kind: .photoOriginal, fileName: fileName),
                StorageCleanupTrashSource(kind: .photoThumbnail, fileName: fileName)
            ]
        }
        sources += plan.quickNoteAttachmentFileNames.sorted().map {
            StorageCleanupTrashSource(kind: .quickNoteAttachment, fileName: $0)
        }
        sources += plan.projectDocumentFileNames.sorted().map {
            StorageCleanupTrashSource(kind: .projectDocument, fileName: $0)
        }
        sources += plan.drawingFileNames.sorted().map { fileName in
            StorageCleanupTrashSource(kind: .drawing, fileName: fileName)
        }
        return sources.filter { !$0.fileName.isEmpty }
    }

    static func plannedFile(_ source: StorageCleanupTrashSource) throws -> StorageCleanupTrashFile? {
        let url = try source.kind.validatedOriginalURL(for: source.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let id = UUID()
        let name = source.fileName.utf8.count > 218 ? id.uuidString : "\(id.uuidString)-\(source.fileName)"
        return StorageCleanupTrashFile(id: id, kind: source.kind, originalFileName: source.fileName, trashedFileName: name)
    }

    static func moveToTrash(_ file: StorageCleanupTrashFile, batchID: UUID) throws {
        let sourceURL = try file.kind.validatedOriginalURL(for: file.originalFileName)
        guard let destination = trashURL(batchID: batchID, kind: file.kind, trashedFileName: file.trashedFileName) else {
            throw StorageCleanupTrashError.rootUnavailable
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: sourceURL, to: destination)
            _ = BackupArchiveSecurity.applyDataProtection(to: destination)
            file.kind.invalidateCache(for: file.originalFileName)
        } catch {
            throw StorageCleanupTrashError.moveToTrashFailed(file.originalFileName)
        }
    }

    static func restore(file: StorageCleanupTrashFile, batchID: UUID, keepCopy: Bool = false) throws {
        guard let trashedURL = trashURL(
            batchID: batchID,
            kind: file.kind,
            trashedFileName: file.trashedFileName
        ) else {
            throw StorageCleanupTrashError.rootUnavailable
        }

        let originalURL = try file.kind.validatedOriginalURL(for: file.originalFileName)
        let manager = FileManager.default
        guard manager.fileExists(atPath: trashedURL.path) else {
            if manager.fileExists(atPath: originalURL.path) {
                file.kind.invalidateCache(for: file.originalFileName)
                return
            }
            throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
        }

        do {
            try manager.createDirectory(
                at: originalURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if keepCopy {
                if manager.fileExists(atPath: originalURL.path) {
                    guard manager.contentsEqual(atPath: originalURL.path, andPath: trashedURL.path) else {
                        throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
                    }
                } else {
                    try manager.copyItem(at: trashedURL, to: originalURL)
                    _ = BackupArchiveSecurity.applyDataProtection(to: originalURL)
                }
            } else if manager.fileExists(atPath: originalURL.path) {
                _ = try FileOps.removeIfExists(
                    at: trashedURL,
                    context: .init(
                        event: "storage_cleanup.trash_restore_cleanup",
                        category: .fileStorage,
                        source: "StorageCleanupTrashStore.restore"
                    )
                )
            } else {
                try manager.moveItem(at: trashedURL, to: originalURL)
                _ = BackupArchiveSecurity.applyDataProtection(to: originalURL)
            }
            file.kind.invalidateCache(for: file.originalFileName)
        } catch {
            throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
        }
    }

    // Before publishing a mutation, no metadata save is possible. Use the
    // verified restore path so a conflicting original never destroys the copy.
    static func rollbackUnappliedCleanup(_ batch: StorageCleanupTrashBatch) {
        guard batch.interrupted == true, batch.awaitingStoreCommit == true else { return }
        do {
            let prepared = try prepareRestore(batch)
            defer { releaseRestore(prepared) }
            try finishRestore(prepared)
        } catch {
            copyBackAfterFailedCleanup(batch)
            StorageIssueLog.recordEvent("storage_cleanup.unapplied_rollback_failed", category: .fileStorage,
                details: ["batch_id": batch.id.uuidString], error: error)
        }
    }

    static func rollback(batch: StorageCleanupTrashBatch) {
        var restoredAllFiles = true
        for file in batch.files.reversed() {
            do {
                if shouldFailRollbackRestoreForTesting(file.originalFileName) {
                    throw StorageCleanupTrashError.restoreFailed(file.originalFileName)
                }
                try restore(file: file, batchID: batch.id)
            } catch {
                restoredAllFiles = false
                StorageIssueLog.recordEvent(
                    "storage_cleanup.trash_rollback_restore_failed",
                    category: .dataStore,
                    details: [
                        "source": "StorageCleanupTrashStore.rollback",
                        "batch_id": batch.id.uuidString,
                        "file": file.originalFileName
                    ],
                    error: error
                )
            }
        }
        // A failed restore means the trash batch may hold the only remaining
        // copy. Keep it intact so the operation can be retried safely.
        guard restoredAllFiles else {
            saveRecoveryBatch(batch)
            return
        }
        try? removeBatchDirectory(batch.id)
    }

    static func saveRecoveryBatch(_ batch: StorageCleanupTrashBatch) {
        do {
            try writeRecoveryBatch(batch)
        } catch {
            StorageIssueLog.recordEvent(
                "storage_cleanup.trash_recovery_manifest_write_failed",
                category: .dataStore,
                details: [
                    "source": "StorageCleanupTrashStore.saveRecoveryBatch",
                    "batch_id": batch.id.uuidString
                ],
                error: error
            )
        }
    }

    static func writeRecoveryBatch(_ batch: StorageCleanupTrashBatch) throws {
        guard let recoveryURL = rootURL?
            .appendingPathComponent(batch.id.uuidString, isDirectory: true)
            .appendingPathComponent(recoveryFileName) else { throw StorageCleanupTrashError.rootUnavailable }
        try AttachmentStoragePath.validateFile(recoveryURL)
        let data = try JSONEncoder().encode(batch)
        try data.write(to: recoveryURL, options: .atomic)
        _ = BackupArchiveSecurity.applyDataProtection(to: recoveryURL)
    }

    static func loadRecoveryBatches() -> [StorageCleanupTrashBatch] {
        guard let rootURL else { return [] }
        let directories: [URL]
        do {
            try AttachmentStoragePath.validateDirectory(rootURL)
            directories = try FileManager.default.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            return []
        }

        return directories.compactMap { directory in
            guard UUID(uuidString: directory.lastPathComponent) != nil,
                  (try? AttachmentStoragePath.validateDirectory(directory)) != nil,
                  (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                return nil
            }
            let recoveryURL = directory.appendingPathComponent(recoveryFileName)
            guard (try? AttachmentStoragePath.validateFile(recoveryURL)) != nil,
                  let data = try? Data(contentsOf: recoveryURL),
                  let batch = try? JSONDecoder().decode(StorageCleanupTrashBatch.self, from: data),
                  batch.id.uuidString == directory.lastPathComponent else { return nil }
            return batch
        }
    }

    static func trashURL(
        batchID: UUID,
        kind: StorageCleanupTrashFileKind,
        trashedFileName: String
    ) -> URL? {
        guard let rootURL else { return nil }
        let directory = rootURL.appendingPathComponent(batchID.uuidString, isDirectory: true)
            .appendingPathComponent(kind.rawValue, isDirectory: true)
        return try? AttachmentStoragePath.fileURL(for: trashedFileName, in: directory)
    }

    static func removeBatchDirectory(_ batchID: UUID) throws {
        guard let batchURL = rootURL?.appendingPathComponent(batchID.uuidString, isDirectory: true) else {
            throw StorageCleanupTrashError.rootUnavailable
        }
        try AttachmentStoragePath.validateDirectory(batchURL)
        guard FileManager.default.fileExists(atPath: batchURL.path) else { return }
        do {
            _ = try FileOps.removeIfExists(
                at: batchURL,
                context: .init(
                    event: "storage_cleanup.trash_batch_remove",
                    category: .fileStorage,
                    source: "StorageCleanupTrashStore.removeBatchDirectory"
                )
            )
        } catch {
            throw StorageCleanupTrashError.permanentDeleteFailed(batchID.uuidString)
        }
    }
}

struct StorageCleanupTrashSource {
    let kind: StorageCleanupTrashFileKind
    let fileName: String
}
