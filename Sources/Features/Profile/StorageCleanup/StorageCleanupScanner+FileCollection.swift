import Foundation

extension StorageCleanupScanner {
    static func scanPhotoEntries(store: BackupSnapshot) -> [StorageLargeFileItem] {
        var entries: [StorageLargeFileItem] = []
        var seen = Set<String>()
        func collect(_ fileName: String, projectId: UUID?, title: String, detail: String) {
            guard !fileName.isEmpty, seen.insert(AttachmentStoragePath.comparisonKey(fileName)).inserted else { return }
            let bytes = PhotoStorage.fileSize(for: fileName)
            guard bytes > 0 else { return }
            entries.append(StorageLargeFileItem(
                id: "photo-\(fileName)", category: .photo, title: title, detail: detail,
                projectId: projectId, projectName: projectName(for: projectId, projects: store.projects), bytes: bytes
            ))
        }
        for log in store.dailyLogs {
            if Task.isCancelled { return [] }
            for name in log.allPhotoFileNames {
                collect(name, projectId: log.projectId, title: name, detail: log.date.storageText)
            }
        }
        for todo in store.siteTodos {
            if Task.isCancelled { return [] }
            if let name = todo.rectificationBeforePhotoFileName {
                collect(name, projectId: todo.projectId, title: "\(todo.title) · \(AppLocalization.string("整改前"))", detail: name)
            }
            if let name = todo.rectificationAfterPhotoFileName {
                collect(name, projectId: todo.projectId, title: "\(todo.title) · \(AppLocalization.string("整改后"))", detail: name)
            }
        }
        collectAcceptancePhotos(in: store.projects, collect: collect)
        return entries
    }

    private static func collectAcceptancePhotos(in projects: [Project], collect: (String, UUID?, String, String) -> Void) {
        for project in projects {
            if Task.isCancelled { return }
            for record in project.acceptanceRecords {
                for name in record.photoFileNames {
                    collect(name, project.id, record.title, name)
                }
            }
        }
    }

    static func scanVideoEntries(
        store: BackupSnapshot,
        videoFileExtensions: Set<String>
    ) -> [StorageLargeFileItem] {
        var entries: [StorageLargeFileItem] = []
        var seenQuickNoteVideos = Set<String>()
        var seenDocumentVideos = Set<String>()

        for note in store.quickNotes {
            let projectName = projectName(for: note.projectId, projects: store.projects)
            for attachment in note.attachments where attachment.attachmentKind == .video {
                guard seenQuickNoteVideos.insert(attachment.fileName).inserted else { continue }
                let bytes = QuickNoteAttachmentStorage.fileSize(for: attachment.fileName)
                guard bytes > 0 else { continue }
                entries.append(
                    StorageLargeFileItem(
                        id: "video-\(attachment.fileName)",
                        category: .video,
                        title: attachment.displayName,
                        detail: note.title.isEmpty ? note.createdAt.storageText : note.title,
                        projectId: note.projectId,
                        projectName: projectName,
                        bytes: bytes
                    )
                )
            }
        }

        for document in store.projectDocuments {
            let ext = document.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard videoFileExtensions.contains(ext),
                  !isTicketCategory(document.category),
                  seenDocumentVideos.insert(document.fileName).inserted else { continue }
            let bytes = ProjectDocumentStorage.fileSize(for: document.fileName)
            guard bytes > 0 else { continue }
            entries.append(
                StorageLargeFileItem(
                    id: "video-doc-\(document.fileName)",
                    category: .video,
                    title: document.title.isEmpty ? document.fileName : document.title,
                    detail: document.fileName,
                    projectId: document.projectId,
                    projectName: projectName(for: document.projectId, projects: store.projects),
                    bytes: bytes
                )
            )
        }
        return entries
    }

    static func scanDrawingSourceEntries(
        store: BackupSnapshot,
        drawingFileExtensions: Set<String>
    ) -> [StorageLargeFileItem] {
        var seen = Set<String>()
        return store.projectDrawings.compactMap { drawing in
            let ext = drawing.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard drawingFileExtensions.contains(ext),
                  seen.insert(drawing.fileName).inserted else { return nil }
            let bytes = DrawingStorage.fileSize(for: drawing.fileName)
            guard bytes > 0 else { return nil }
            return StorageLargeFileItem(
                id: "drawing-\(drawing.fileName)",
                category: .drawing,
                title: drawing.name.isEmpty ? drawing.fileName : drawing.name,
                detail: "\(drawing.version) · \(drawing.fileName)",
                projectId: drawing.projectId,
                projectName: projectName(for: drawing.projectId, projects: store.projects),
                bytes: bytes
            )
        }
    }

    static func scanTicketEntries(store: BackupSnapshot) -> [StorageLargeFileItem] {
        var seen = Set<String>()
        return store.projectDocuments.compactMap { document in
            guard isTicketCategory(document.category),
                  seen.insert(document.fileName).inserted else { return nil }
            let bytes = ProjectDocumentStorage.fileSize(for: document.fileName)
            guard bytes > 0 else { return nil }
            let title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return StorageLargeFileItem(
                id: "ticket-\(document.id.uuidString)",
                category: .ticket,
                title: title.isEmpty ? document.fileName : title,
                detail: "\(document.category.displayName) · \(document.fileName)",
                projectId: document.projectId,
                projectName: projectName(for: document.projectId, projects: store.projects),
                bytes: bytes
            )
        }
    }

    static func scanBackupEntries(cloudBackups: [CloudBackupFile]) -> [StorageLargeFileItem] {
        cloudBackups.compactMap { backup in
            guard !backup.isPlaceholder, backup.byteSize > 0 else { return nil }
            return StorageLargeFileItem(
                id: "backup-\(backup.id)",
                category: .backup,
                title: backup.fileName,
                detail: backup.formattedModifiedAt,
                projectName: nil,
                bytes: backup.byteSize
            )
        }
    }
}
