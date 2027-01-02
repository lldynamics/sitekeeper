import Foundation

extension DataStore {
    var isExportingBackup: Bool { activeBackupExportCount > 0 }

    // Attachment directories are shared across windows. Reserve them on the main
    // actor before moving files to a worker, without blocking ordinary saves.
    private static var cleanupInProgress = false

    func withCleanupLease<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        try requireMaintenanceAllowed()
        Self.cleanupInProgress = true
        defer { Self.cleanupInProgress = false }
        return try await operation()
    }

    private func requireNoCleanup() throws {
        guard !Self.cleanupInProgress, !StorageCleanupTrashStore.hasActiveRestore else {
            throw PersistenceBlockedError(message: AppLocalization.string("正在清理或恢复文件，请等待完成后重试。"))
        }
    }

    /// Snapshot creation belongs inside this scope. The lease survives every suspension
    /// until file readers finish, including their cancellation/failure cleanup.
    func withBackupExport<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        try requireNoCleanup()
        guard loadState == .ready, !isApplyingBackup else {
            throw PersistenceBlockedError(message: persistenceErrorMessage)
        }
        activeBackupExportCount += 1
        let fileLease = FileQuarantineStore.beginBackupExport(protecting: referencedFileURLsForBackupProtection())
        defer {
            FileQuarantineStore.endBackupExport(fileLease, retaining: referencedFileURLsForBackupProtection())
            activeBackupExportCount -= 1
        }
        return try await operation()
    }

    func requireNoBackupExport() throws {
        try requireNoCleanup()
        guard !isExportingBackup else {
            throw PersistenceBlockedError(message: AppLocalization.string("正在导出备份，请等待完成后再清理或恢复。"))
        }
    }

    private func referencedFileURLsForBackupProtection() -> Set<URL> {
        let photos = PhotoStorage.referencedFileNames(logs: dailyLogs, todos: siteTodos, projects: projects)
        let extraAttachments = constructionMethods.flatMap(\.attachments) + constructionMethods.flatMap(\.tutorialAttachments)
        let attachments = QuickNoteAttachmentStorage.referencedFileNames(for: quickNotes, extraAttachments: extraAttachments)
        return Set(photos.map(PhotoStorage.fileURL(for:))
            + photos.map(PhotoStorage.thumbnailStorageURL(for:))
            + projectDrawings.map { DrawingStorage.fileURL(for: $0.fileName) }
            + projectDocuments.map { ProjectDocumentStorage.fileURL(for: $0.fileName) }
            + attachments.map(QuickNoteAttachmentStorage.fileURL(for:)))
    }
}
