import Foundation

extension DataStoreDeferredFileCleanup {
    /// Metadata has committed. Quarantine independent obsolete files in one manifest
    /// update; an unavailable file must not prevent cleanup of the other families.
    static func quarantineOverwrittenFiles(_ impact: BackupFileImpactSummary) {
        var requests: [FileQuarantineStore.QuarantineRequest] = []
        requests.reserveCapacity(impact.totalCount + impact.photoFileCount)
        var failures = 0
        func append(_ names: [String], category: FileQuarantineCategory, resolve: (String) throws -> URL) {
            for name in names {
                do {
                    requests.append(.init(sourceURL: try resolve(name), category: category, originalFileName: name))
                } catch {
                    failures += 1
                }
            }
        }
        append(impact.photoFileNames, category: .photoOriginal, resolve: PhotoStorage.validatedFileURL(for:))
        append(impact.photoFileNames, category: .photoThumbnail, resolve: PhotoStorage.validatedThumbnailFileURL(for:))
        append(impact.drawingFileNames, category: .drawing, resolve: DrawingStorage.validatedFileURL(for:))
        append(impact.documentFileNames, category: .projectDocument, resolve: ProjectDocumentStorage.validatedFileURL(for:))
        append(impact.quickNoteAttachmentFileNames, category: .quickNoteAttachment, resolve: QuickNoteAttachmentStorage.validatedFileURL(for:))
        let outcome = FileQuarantineStore.quarantineBatch(requests)
        failures += outcome.failures.count
        guard failures > 0 else { return }
        StorageIssueLog.recordEvent(
            "backup.import.cleanup_overwritten_files_failed",
            category: .fileStorage,
            details: [
                "source": "BackupImportCoordinator.cleanupOverwrittenFiles",
                "planned_files": "\(impact.totalCount)",
                "moved_entries": "\(outcome.movedEntries.count)",
                "failed_entries": "\(failures)"
            ],
            error: outcome.failures.first?.error
        )
    }
}
