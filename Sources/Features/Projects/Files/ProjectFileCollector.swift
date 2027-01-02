import Foundation

enum ProjectFileCollector {
    @MainActor
    static func items(for projectId: UUID, category: ProjectFileCategory, projectStore: ProjectStore) -> [ProjectFileItem] {
        items(in: ProjectFileCollectionSnapshot(projectId: projectId, projectStore: projectStore), category: category)
    }

    static func items(in snapshot: ProjectFileCollectionSnapshot, category: ProjectFileCategory,
                      orderSameDateByID: Bool = false) -> [ProjectFileItem] {
        let items = switch category {
        case .images:
            imageItems(in: snapshot)
        case .drawings:
            drawingItems(in: snapshot)
        case .documents:
            documentItems(in: snapshot)
        case .quickNoteAttachments:
            quickNoteAttachmentItems(in: snapshot)
        }
        return items.sorted {
            if orderSameDateByID, $0.sortDate == $1.sortDate { return $0.id < $1.id }
            return $0.sortDate > $1.sortDate
        }
    }

    @MainActor
    static func allItems(for projectId: UUID, projectStore: ProjectStore) -> [ProjectFileItem] {
        let snapshot = ProjectFileCollectionSnapshot(projectId: projectId, projectStore: projectStore)
        return ProjectFileCategory.allCases.flatMap { items(in: snapshot, category: $0) }
    }

    private static func imageItems(in snapshot: ProjectFileCollectionSnapshot) -> [ProjectFileItem] {
        var result: [ProjectFileItem] = []
        var cache: [String: PhotoMetadata] = [:]

        for log in snapshot.logs {
            for photo in log.photoAttachments {
                result.append(photoItem(
                    id: "log-\(log.id.uuidString)-\(photo.fileName)",
                    title: photo.note.isEmpty ? AppLocalization.string("施工日志照片") : photo.note,
                    subtitle: "\(log.date) · \(photo.tag.displayName)",
                    sortText: log.date,
                    fileName: photo.fileName, cache: &cache
                ))
            }
        }

        for todo in snapshot.todos {
            if let fileName = todo.rectificationBeforePhotoFileName {
                result.append(photoItem(
                    id: "todo-before-\(todo.id.uuidString)",
                    title: String(format: AppLocalization.string("%@ · 整改前"), todo.title),
                    subtitle: todo.dueDate.storageText,
                    sortText: todo.dueDate,
                    fileName: fileName, cache: &cache
                ))
            }
            if let fileName = todo.rectificationAfterPhotoFileName {
                result.append(photoItem(
                    id: "todo-after-\(todo.id.uuidString)",
                    title: String(format: AppLocalization.string("%@ · 整改后"), todo.title),
                    subtitle: Formatters.displayDateText(todo.completedAt ?? todo.dueDate),
                    sortText: todo.completedAt ?? todo.dueDate,
                    fileName: fileName, cache: &cache
                ))
            }
        }

        for record in snapshot.acceptanceRecords {
            for name in record.photoFileNames {
                result.append(photoItem(
                    id: "acceptance-\(record.id.uuidString)-\(name)", title: record.title,
                    subtitle: Formatters.displayDateText(record.inspectedAt), sortText: record.inspectedAt,
                    fileName: name, cache: &cache
                ))
            }
        }

        return result + quickNoteImages(in: snapshot)
    }

    private static func quickNoteImages(in snapshot: ProjectFileCollectionSnapshot) -> [ProjectFileItem] {
        var result: [ProjectFileItem] = []
        for note in snapshot.quickNotes {
            for attachment in note.attachments where [.photo, .drawing].contains(attachment.attachmentKind) {
                result.append(quickNoteItem(
                    note: note,
                    attachment: attachment,
                    category: .images,
                    title: attachment.displayName == attachment.fileName ? attachment.attachmentKind.title : attachment.displayName
                ))
            }
        }

        return result
    }

    private static func drawingItems(in snapshot: ProjectFileCollectionSnapshot) -> [ProjectFileItem] {
        snapshot.drawings
            .map { drawing in
                let url = DrawingStorage.fileURL(for: drawing.fileName)
                let metadata = fileMetadata(at: url)
                return ProjectFileItem(
                    id: "drawing-\(drawing.id.uuidString)",
                    title: drawing.name,
                    subtitle: "\(drawing.version) · \(Formatters.displayDateText(drawing.importedAt))",
                    fileType: drawing.fileType,
                    url: url,
                    exists: metadata.exists,
                    size: metadata.size,
                    category: .drawings,
                    systemImage: ProjectDetailDrawingHelper.drawingIcon(drawing.fileType),
                    thumbnailToken: nil,
                    sortDate: parsedDate(from: drawing.importedAt),
                    documentStatus: nil,
                    drawingIdentity: CADPreviewIdentity(drawing)
                )
            }
    }

    private static func documentItems(in snapshot: ProjectFileCollectionSnapshot) -> [ProjectFileItem] {
        snapshot.documents
            .map { document in
                let url = ProjectDocumentStorage.fileURL(for: document.fileName)
                let metadata = fileMetadata(at: url)
                return ProjectFileItem(
                    id: "document-\(document.id.uuidString)",
                    title: document.title,
                    subtitle: "\(document.category.displayName) · \(Formatters.displayDateText(document.createdAt))",
                    fileType: document.fileType,
                    url: url,
                    exists: metadata.exists,
                    size: metadata.size,
                    category: .documents,
                    systemImage: ProjectDetailFinanceDocumentHelper.documentIcon(document.category),
                    thumbnailToken: nil,
                    sortDate: parsedDate(from: document.createdAt),
                    documentStatus: document.submissionStatus,
                    documentLedgerIssueCount: documentLedgerIssueCount(document)
                )
            }
    }

    private static func documentLedgerIssueCount(_ document: ProjectDocument) -> Int {
        let missingResponsible = document.responsiblePerson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let missingFormedDate = document.formedAt.isEmpty
        return (missingResponsible ? 1 : 0) + (missingFormedDate ? 1 : 0)
    }

    private static func quickNoteAttachmentItems(in snapshot: ProjectFileCollectionSnapshot) -> [ProjectFileItem] {
        snapshot.quickNotes
            .flatMap { note in
                note.attachments
                    .filter { ![QuickNoteAttachmentKind.photo, .drawing].contains($0.attachmentKind) }
                    .map { attachment in
                        quickNoteItem(note: note, attachment: attachment, category: .quickNoteAttachments)
                    }
            }
    }

    private typealias PhotoMetadata = (url: URL, exists: Bool, size: Int)

    private static func photoItem(id: String, title: String, subtitle: String, sortText: BusinessDateValue,
                                  fileName: String, cache: inout [String: PhotoMetadata]) -> ProjectFileItem {
        let metadata: PhotoMetadata
        if let existing = cache[fileName] {
            metadata = existing
        } else {
            let url = PhotoStorage.fileURL(for: fileName)
            let values = fileMetadata(at: url)
            metadata = (url, values.exists, values.size)
            cache[fileName] = metadata
        }
        let url = metadata.url
        return ProjectFileItem(
            id: id,
            title: title,
            subtitle: subtitle,
            fileType: url.pathExtension.isEmpty ? "jpg" : url.pathExtension,
            url: url,
            exists: metadata.exists,
            size: metadata.size,
            category: .images,
            systemImage: "photo",
            thumbnailToken: .photo(fileName: fileName),
            sortDate: parsedDate(from: sortText),
            documentStatus: nil
        )
    }

    private static func quickNoteItem(
        note: QuickNote,
        attachment: QuickNoteAttachment,
        category: ProjectFileCategory,
        title: String? = nil
    ) -> ProjectFileItem {
        let url = QuickNoteAttachmentStorage.fileURL(for: attachment.fileName)
        let metadata = fileMetadata(at: url)
        return ProjectFileItem(
            id: "quicknote-\(note.id.uuidString)-\(attachment.id.uuidString)",
            title: title ?? attachment.displayName,
            subtitle: "\(Formatters.displayDateText(note.createdAt)) · \(attachment.attachmentKind.title)",
            fileType: url.pathExtension.isEmpty ? attachment.attachmentKind.title : url.pathExtension,
            url: url,
            exists: metadata.exists,
            size: metadata.size,
            category: category,
            systemImage: attachment.attachmentKind.systemImage,
            thumbnailToken: .quickNote(kind: attachment.attachmentKind, fileName: attachment.fileName),
            sortDate: parsedDate(from: note.createdAt),
            documentStatus: nil
        )
    }

    private static func fileMetadata(at validatedURL: URL) -> (exists: Bool, size: Int) {
        guard validatedURL.isFileURL else { return (false, 0) }
        do {
            let values = try validatedURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return (false, 0) }
            return (true, values.fileSize ?? values.totalFileAllocatedSize ?? 0)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return (false, 0)
        } catch {
            DocumentStorageIssueLogger.record("project_file.metadata_failed", fileName: validatedURL.lastPathComponent, error: error)
            return (false, 0)
        }
    }

    static func parsedDate(from raw: BusinessDateValue) -> Date {
        if let date = Formatters.parseDateOrDateTime(raw) {
            return date
        }
        if let date = Formatters.date.date(from: raw) {
            return date
        }
        return .distantPast
    }
}
