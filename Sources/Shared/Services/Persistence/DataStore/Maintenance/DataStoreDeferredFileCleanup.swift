import Foundation

struct DataStoreDeferredFileCleanup {
    let summary: String
    let fileCount: Int
    let perform: () -> Void
}

extension DataStoreDeferredFileCleanup {
    private static func normalizedFileNames(_ fileNames: [String]) -> [String] {
        // Attachment metadata uses the exact filename; trimming can target a
        // different, still-referenced file during overwrite cleanup.
        Array(Set(fileNames.filter { !$0.isEmpty })).sorted()
    }

    static func combined(
        summary: String,
        cleanups: [DataStoreDeferredFileCleanup?]
    ) -> DataStoreDeferredFileCleanup {
        let validCleanups = cleanups.compactMap { $0 }
        let totalFileCount = validCleanups.reduce(0) { $0 + $1.fileCount }
        return DataStoreDeferredFileCleanup(
            summary: summary,
            fileCount: totalFileCount,
            perform: {
                for cleanup in validCleanups {
                    cleanup.perform()
                }
            }
        )
    }

    static func photoFiles(
        _ fileNames: [String],
        summary: String
    ) -> DataStoreDeferredFileCleanup? {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return nil }

        return DataStoreDeferredFileCleanup(
            summary: summary,
            fileCount: normalizedFileNames.count,
            perform: {
                PhotoStorage.delete(fileNames: normalizedFileNames)
            }
        )
    }

    static func deletePhotoFilesOrThrow(
        _ fileNames: [String],
        summary _: String
    ) throws {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        for fileName in normalizedFileNames {
            try PhotoStorage.deleteOrThrow(fileName: fileName)
            PhotoCache.shared.invalidate(fileName: fileName)
        }
    }

    static func drawingFiles(
        _ fileNames: [String],
        summary: String
    ) -> DataStoreDeferredFileCleanup? {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return nil }

        return DataStoreDeferredFileCleanup(
            summary: summary,
            fileCount: normalizedFileNames.count,
            perform: {
                DrawingStorage.delete(fileNames: normalizedFileNames)
            }
        )
    }

    static func deleteDrawingFilesOrThrow(
        _ fileNames: [String],
        summary _: String
    ) throws {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        for fileName in normalizedFileNames {
            try DrawingStorage.deleteOrThrow(fileName: fileName)
        }
    }

    static func quickNoteAttachmentFiles(
        _ fileNames: [String],
        summary: String
    ) -> DataStoreDeferredFileCleanup? {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return nil }

        return DataStoreDeferredFileCleanup(
            summary: summary,
            fileCount: normalizedFileNames.count,
            perform: {
                QuickNoteAttachmentStorage.delete(fileNames: normalizedFileNames)
            }
        )
    }

    static func deleteQuickNoteAttachmentFilesOrThrow(
        _ fileNames: [String],
        summary _: String
    ) throws {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        for fileName in normalizedFileNames {
            try QuickNoteAttachmentStorage.deleteOrThrow(fileName: fileName)
        }
    }

    static func quickNoteAttachments(
        _ attachments: [QuickNoteAttachment],
        summary: String
    ) -> DataStoreDeferredFileCleanup? {
        quickNoteAttachmentFiles(attachments.map(\.fileName), summary: summary)
    }

    static func projectDocumentFiles(
        _ fileNames: [String],
        summary: String
    ) -> DataStoreDeferredFileCleanup? {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return nil }

        return DataStoreDeferredFileCleanup(
            summary: summary,
            fileCount: normalizedFileNames.count,
            perform: {
                ProjectDocumentStorage.delete(fileNames: normalizedFileNames)
            }
        )
    }

    static func deleteProjectDocumentFilesOrThrow(
        _ fileNames: [String],
        summary _: String
    ) throws {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        for fileName in normalizedFileNames {
            try ProjectDocumentStorage.deleteOrThrow(fileName: fileName)
        }
    }

    static func permanentlyDeletePhotoFiles(_ fileNames: [String]) {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        PhotoStorage.deletePermanently(fileNames: normalizedFileNames)
    }

    static func permanentlyDeleteDrawingFiles(_ fileNames: [String]) {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        DrawingStorage.deletePermanently(fileNames: normalizedFileNames)
    }

    static func permanentlyDeleteQuickNoteAttachmentFiles(_ fileNames: [String]) {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        QuickNoteAttachmentStorage.deletePermanently(fileNames: normalizedFileNames)
    }

    static func permanentlyDeleteProjectDocumentFiles(_ fileNames: [String]) {
        let normalizedFileNames = normalizedFileNames(fileNames)
        guard !normalizedFileNames.isEmpty else { return }
        ProjectDocumentStorage.deletePermanently(fileNames: normalizedFileNames)
    }

    static func permanentlyDeleteRecoverableStoresAndCaches() {
        PhotoStorage.clearThumbnailCache()
        QuickNoteAttachmentStorage.clearThumbnailCache()
        FileQuarantineStore.purgeAll()
        StorageCleanupTrashStore.purgeAll()
        AppCADCache.clearAll()
        for key in [UserPreferenceKeys.quickNoteDraftAttachments, UserPreferenceKeys.quickNoteDraftContent,
                    UserPreferenceKeys.quickNoteDraftProjectId, UserPreferenceKeys.quickNoteConvertedMarkers] {
            UserPreferencesStore.shared.removeObject(for: key)
        }
    }

    static func removePrivateCopies(in directory: URL) throws {
        try StorePreviousVersion(storeURL: directory.appendingPathComponent("sitekeeper.json")).discard()
        let manager = FileManager.default
        let prefixes = ["sitekeeper_corrupt_", "sitekeeper_before_recovery_", "sitekeeper_before_schema3_", "sitekeeper_date_provenance_unreadable_"]
        for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard let prefix = prefixes.first(where: { stem.hasPrefix($0) }),
                  UUID(uuidString: String(stem.dropFirst(prefix.count))) != nil else { continue }
            try AttachmentStoragePath.validateFile(url)
            _ = try FileOps.removeIfExists(at: url, strategy: .permanent,
                context: .init(event: "datastore.clear.private_copy", category: .fileStorage, source: "clearAllBusinessData"))
            guard !manager.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    static func verifyClearAndRemoveCopies(in directory: URL) throws {
        try removePrivateCopies(in: directory)
        let manager = FileManager.default
        let remaining = PhotoStorage.allStoredFileNames().count + DrawingStorage.allStoredFileNames().count
            + ProjectDocumentStorage.allStoredFileNames().count + QuickNoteAttachmentStorage.allStoredFileNames().count
        let stores = [FileQuarantineStore.rootURL, StorageCleanupTrashStore.rootURL].compactMap { $0 }
        if remaining > 0 || stores.contains(where: { manager.fileExists(atPath: $0.path) }) {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("clear.remaining.files"))
        }
    }
}

extension DataStore {
    func unreferencedPhotos(_ names: [String], excludingDraft key: BusinessDraftStore.Key? = nil) -> [String] {
        guard !names.isEmpty,
              let drafts = try? BusinessDraftStore.scoped(to: storeURL).pendingPhotoKeys(excluding: key) else { return [] }
        return unreferencedPhotos(names, protectedByDrafts: drafts)
    }

    func unreferencedPhotos(_ names: [String], protectedByDrafts drafts: Set<String>) -> [String] {
        let protected = drafts.union(PhotoStorage.referencedFileNames(logs: dailyLogs, todos: siteTodos, projects: projects)
            .map { AttachmentStoragePath.comparisonKey($0) })
        return names.filter { !protected.contains(AttachmentStoragePath.comparisonKey($0)) }
    }

    func unusedNoteAttachments(_ candidates: [QuickNoteAttachment], drafts: [QuickNoteAttachment]) -> [QuickNoteAttachment] {
        let active = quickNotes.flatMap(\.attachments) + drafts
        let shared = constructionMethods.flatMap { $0.attachments + $0.tutorialAttachments }
        let keys = Set((active + shared).map { AttachmentStoragePath.comparisonKey($0.fileName) })
        return candidates.filter { !keys.contains(AttachmentStoragePath.comparisonKey($0.fileName)) }
    }
}
