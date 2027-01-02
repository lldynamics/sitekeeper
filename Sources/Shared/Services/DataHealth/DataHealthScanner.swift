import Foundation
import SitekeeperModel

struct DataHealthScanStorage {
    var photoExists: (String) -> Bool = PhotoStorage.exists(fileName:)
    var projectDocumentExists: (String) -> Bool = ProjectDocumentStorage.exists(fileName:)
    var quickNoteAttachmentExists: (String) -> Bool = QuickNoteAttachmentStorage.exists(fileName:)
    var orphanPhotoFileNames: ([DailyLog], [SiteTodo], [Project]) -> [String] = PhotoStorage.orphanFileNames(logs:todos:projects:)
    var orphanDrawingFileNames: ([ProjectDrawing]) -> [String] = DrawingStorage.orphanFileNames(for:)
    var orphanProjectDocumentFileNames: ([ProjectDocument]) -> [String] = ProjectDocumentStorage.orphanFileNames(for:)
    var orphanQuickNoteAttachmentFileNames: ([QuickNote], [QuickNoteAttachment]) -> [String] = QuickNoteAttachmentStorage.orphanFileNames(for:extraAttachments:)
    var photoFileSize: (String) -> Int = PhotoStorage.fileSize(for:)
    var projectDocumentFileSize: (String) -> Int = ProjectDocumentStorage.fileSize(for:)
    var drawingExists: (String) -> Bool = DrawingStorage.exists(fileName:)
    var drawingFileSize: (String) -> Int = DrawingStorage.fileSize(for:)
    var quickNoteAttachmentFileSize: (String) -> Int = QuickNoteAttachmentStorage.fileSize(for:)
    var photoThumbnailCacheBytes: () -> Int = PhotoStorage.thumbnailCacheUsageBytes
    var quickNoteThumbnailCacheBytes: () -> Int = QuickNoteAttachmentStorage.thumbnailCacheUsageBytes
    var cloudBackupBytes: () -> Int = {
        do {
            return try CloudBackupService.listBackups().reduce(0) { $0 + $1.byteSize }
        } catch {
            StorageIssueLog.recordEvent(
                "data_health.cloud_backup_size_failed",
                category: .cloudBackup,
                details: ["source": "DataHealthScanStorage.cloudBackupBytes"],
                error: error
            )
            return 0
        }
    }
}

enum DataHealthScanner {
    static func scan(
        input: DataHealthScanInput,
        reason: DataHealthScanReason,
        scannedAt: Date = Date(),
        includeSupplementalMetrics: Bool = true,
        storage: DataHealthScanStorage = DataHealthScanStorage()
    ) -> DataHealthScanSummary {
        let projectIds = Set(input.projects.map(\.id))
        let quickNoteAttachments = input.quickNotes.flatMap(\.attachments)
        let methodAttachments = input.constructionMethods.flatMap(\.attachments)
            + input.constructionMethods.flatMap(\.tutorialAttachments)
        let allQuickNoteAttachments = quickNoteAttachments + methodAttachments
        let referencedPhotoNames = PhotoStorage.referencedFileNames(
            logs: input.dailyLogs, todos: input.siteTodos, projects: input.projects
        )

        let fileSnapshot = scanFiles(
            input, storage: storage, referencedPhotoNames: referencedPhotoNames,
            allQuickNoteAttachments: allQuickNoteAttachments, methodAttachments: methodAttachments
        )

        let invalidLinks = invalidReferences(input, projectIDs: projectIds)
        let invalidProjectRefs = invalidProjectReferenceCount(input: input, projectIds: projectIds) + invalidLinks.additional.count
        let storageIssueEntries = input.storageIssues.sorted()

        let storageUsage: DataHealthStorageUsageSnapshot?
        let widgetHealth: WidgetDataHealthSnapshot?
        if includeSupplementalMetrics {
            storageUsage = buildStorageUsageSnapshot(
                input: input,
                referencedPhotoNames: referencedPhotoNames,
                allQuickNoteAttachments: allQuickNoteAttachments,
                storage: storage
            )
            widgetHealth = readWidgetHealthSnapshot()
        } else {
            storageUsage = nil
            widgetHealth = nil
        }

        return DataHealthScanSummary(
            scannedAt: scannedAt,
            reason: reason,
            missingPhotoFiles: fileSnapshot.missingPhotoFileNames.count,
            missingDocumentFiles: fileSnapshot.missingDocumentFileNames.count,
            missingQuickNoteAttachmentFiles: fileSnapshot.missingQuickNoteAttachmentFileNames.count,
            orphanPhotoFiles: fileSnapshot.orphanPhotoFileNames.count,
            orphanDrawingFiles: fileSnapshot.orphanDrawingFileNames.count,
            orphanDocumentFiles: fileSnapshot.orphanDocumentFileNames.count,
            orphanQuickNoteAttachmentFiles: fileSnapshot.orphanQuickNoteAttachmentFileNames.count,
            orphanAttachmentMappings: invalidLinks.financial.count,
            orphanWarehouseAttachmentMappings: invalidLinks.warehouse.count,
            danglingDocumentLinks: invalidLinks.documents.count,
            invalidProjectRefs: invalidProjectRefs,
            storageIssues: storageIssueEntries.count,
            fileSnapshot: fileSnapshot,
            storageIssueEntries: storageIssueEntries,
            widgetHealth: widgetHealth,
            storageUsage: storageUsage,
            invalidLinks: invalidLinks
        )
    }

    private static func scanFiles(
        _ input: DataHealthScanInput, storage: DataHealthScanStorage, referencedPhotoNames: Set<String>,
        allQuickNoteAttachments: [QuickNoteAttachment], methodAttachments: [QuickNoteAttachment]
    ) -> DataHealthScanFileSnapshot {
        let missingPhotoFileNames = referencedPhotoNames.filter { !storage.photoExists($0) }.sorted()
        let missingDocumentFileNames = input.projectDocuments
            .filter { !storage.projectDocumentExists($0.fileName) }
            .map(\.fileName)
            .sorted()
        let missingQuickNoteAttachmentFileNames = allQuickNoteAttachments
            .filter { !storage.quickNoteAttachmentExists($0.fileName) }
            .map(\.fileName)
            .sorted()
        let orphanPhotoFileNames: [String]
        do {
            let protected = try input.draftStoreURL.map { try BusinessDraftStore.scoped(to: $0).pendingPhotoKeys() } ?? []
            orphanPhotoFileNames = storage.orphanPhotoFileNames(input.dailyLogs, input.siteTodos, input.projects)
                .filter { !protected.contains(AttachmentStoragePath.comparisonKey($0)) }.sorted()
        } catch {
            orphanPhotoFileNames = []
            StorageIssueLog.recordEvent("photo.draft_scan_failed", category: .fileStorage, error: error)
        }
        let orphanDrawingFileNames = storage.orphanDrawingFileNames(input.projectDrawings).sorted()
        let orphanDocumentFileNames = storage.orphanProjectDocumentFileNames(input.projectDocuments).sorted()
        let orphanQuickNoteAttachmentFileNames = storage.orphanQuickNoteAttachmentFileNames(input.quickNotes, methodAttachments).sorted()
        let missingDrawings = Set(input.projectDrawings.map(\.fileName).filter { $0.isEmpty || !storage.drawingExists($0) })
        return DataHealthScanFileSnapshot(
            missingPhotoFileNames: missingPhotoFileNames,
            missingDocumentFileNames: missingDocumentFileNames,
            missingDrawingFileNames: missingDrawings.sorted(),
            missingQuickNoteAttachmentFileNames: missingQuickNoteAttachmentFileNames,
            orphanPhotoFileNames: orphanPhotoFileNames,
            orphanDrawingFileNames: orphanDrawingFileNames,
            orphanDocumentFileNames: orphanDocumentFileNames,
            orphanQuickNoteAttachmentFileNames: orphanQuickNoteAttachmentFileNames
        )
    }

    static func invalidReferences(_ input: DataHealthScanInput, projectIDs: Set<UUID>) -> DataHealthInvalidLinks {
        let documents = Dictionary(input.projectDocuments.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        let financial = Dictionary(input.projectFinancialRecords.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        var links = DataHealthInvalidLinks()
        for record in input.projectFinancialRecords {
            for id in record.linkedDocumentIds where documents[id] != record.projectId {
                links.financial.insert(.init(record.id, id))
            }
        }
        for movement in input.projectWarehouseMovements {
            for id in movement.linkedDocumentIds where documents[id] != movement.projectId {
                links.warehouse.insert(.init(movement.id, id))
            }
        }
        for document in input.projectDocuments {
            if let id = document.linkedFinancialRecordId, financial[id] != document.projectId {
                links.documents.insert(.init(document.id, id))
            }
            if let id = document.replacesDocumentId, id == document.id || documents[id] != document.projectId {
                links.additional.insert(.init(.predecessor, document.projectId, document.id, id))
            }
            if let id = document.replacedByDocumentId, id == document.id || documents[id] != document.projectId {
                links.additional.insert(.init(.successor, document.projectId, document.id, id))
            }
        }
        collectProjectLinks(input, documents: documents, projectIDs: projectIDs, into: &links)
        collectDrawingLinks(input, documents: documents, into: &links)
        return links
    }

    private static func collectProjectLinks(
        _ input: DataHealthScanInput, documents: [UUID: UUID], projectIDs: Set<UUID>, into links: inout DataHealthInvalidLinks
    ) {
        for draft in input.materialSheetDrafts {
            if let id = draft.projectId, !projectIDs.contains(id) {
                links.additional.insert(.init(.materialDraft, nil, draft.id, id))
            }
        }
        for contact in input.projectContacts {
            for id in contact.relatedProjectIds where !projectIDs.contains(id) {
                links.additional.insert(.init(.sharedContact, contact.projectId, contact.id, id))
            }
        }
        for project in input.projects {
            for order in project.changeOrders {
                for id in order.documentIDs where documents[id] != project.id {
                    links.additional.insert(.init(.changeOrder, project.id, order.id, id))
                }
            }
            for record in project.acceptanceRecords {
                if let id = record.archivedDocumentID, documents[id] != project.id {
                    links.additional.insert(.init(.acceptance, project.id, record.id, id))
                }
            }
        }
    }

    private static func collectDrawingLinks(
        _ input: DataHealthScanInput, documents: [UUID: UUID], into links: inout DataHealthInvalidLinks
    ) {
        let drawings = Dictionary(input.projectDrawings.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        for drawing in input.projectDrawings {
            for id in drawing.linkedDocumentIDs where documents[id] != drawing.projectId {
                links.additional.insert(.init(.drawingDocument, drawing.projectId, drawing.id, id))
            }
            for (key, id) in drawing.cadWorkspace?.references ?? [:] where id == drawing.id || drawings[id] != drawing.projectId {
                links.additional.insert(.init(.drawingReference, drawing.projectId, drawing.id, id, key))
            }
        }
        for todo in input.siteTodos {
            if let anchor = todo.cadAnchor, drawings[anchor.drawingID] == nil || drawings[anchor.drawingID] != todo.projectId {
                links.additional.insert(.init(.todoAnchor, todo.projectId, todo.id, anchor.drawingID))
            }
        }
    }

    private static func invalidProjectReferenceCount(input: DataHealthScanInput, projectIds: Set<UUID>) -> Int {
        invalidOptionalProjectCount(input.materialItems.map(\.projectId), projectIds: projectIds)
            + invalidOptionalProjectCount(input.quoteItems.map(\.projectId), projectIds: projectIds)
            + invalidOptionalProjectCount(input.laborRecords.map(\.projectId), projectIds: projectIds)
            + invalidOptionalProjectCount(input.dailyLogs.map(\.projectId), projectIds: projectIds)
            + invalidOptionalProjectCount(input.siteTodos.map(\.projectId), projectIds: projectIds)
            + invalidOptionalProjectCount(input.quickNotes.map(\.projectId), projectIds: projectIds)
            + input.progressTasks.filter { !projectIds.contains($0.projectId) }.count
            + input.projectDrawings.filter { !projectIds.contains($0.projectId) }.count
            + input.projectContacts.filter { !projectIds.contains($0.projectId) }.count
            + input.projectFinancialRecords.filter { !projectIds.contains($0.projectId) }.count
            + input.projectDocuments.filter { !projectIds.contains($0.projectId) }.count
            + input.projectWarehouseMovements.filter { !projectIds.contains($0.projectId) }.count
    }

    private static func invalidOptionalProjectCount(_ ids: [UUID?], projectIds: Set<UUID>) -> Int {
        ids.compactMap { $0 }.filter { !projectIds.contains($0) }.count
    }

    private static func buildStorageUsageSnapshot(
        input: DataHealthScanInput,
        referencedPhotoNames: Set<String>,
        allQuickNoteAttachments: [QuickNoteAttachment],
        storage: DataHealthScanStorage
    ) -> DataHealthStorageUsageSnapshot {
        let photoStorageBytes = referencedPhotoNames.reduce(0) { total, fileName in
            total + storage.photoFileSize(fileName)
        }
        let projectDocumentBytes = Set(input.projectDocuments.map(\.fileName)).reduce(0) { total, fileName in
            total + storage.projectDocumentFileSize(fileName)
        }
        let projectDrawingBytes = Set(input.projectDrawings.map(\.fileName)).reduce(0) { total, fileName in
            total + storage.drawingFileSize(fileName)
        }
        let quickNoteAttachmentBytes = Set(allQuickNoteAttachments.map(\.fileName)).reduce(0) { total, fileName in
            total + storage.quickNoteAttachmentFileSize(fileName)
        }
        let historyRecordBytes = (try? JSONEncoder().encode(input.historyRecords).count) ?? 0

        return DataHealthStorageUsageSnapshot(
            photoStorageBytes: photoStorageBytes,
            projectDocumentBytes: projectDocumentBytes,
            projectDrawingBytes: projectDrawingBytes,
            quickNoteAttachmentBytes: quickNoteAttachmentBytes,
            photoThumbnailCacheBytes: storage.photoThumbnailCacheBytes(),
            quickNoteThumbnailCacheBytes: storage.quickNoteThumbnailCacheBytes(),
            cloudBackupBytes: storage.cloudBackupBytes(),
            historyRecordBytes: historyRecordBytes
        )
    }

    private static func readWidgetHealthSnapshot() -> WidgetDataHealthSnapshot {
        guard let defaults = UserDefaults(suiteName: WidgetSharedDefaults.suiteName) else {
            return WidgetDataHealthSnapshot(
                appGroupReadable: false,
                lastUpdatedAt: nil,
                projectCount: 0,
                pendingTodos: 0
            )
        }

        let data: WidgetExportData
        if let raw = defaults.data(forKey: WidgetSharedDefaults.dataKey),
           let decoded = try? JSONDecoder().decode(WidgetExportData.self, from: raw) {
            data = decoded
        } else {
            data = WidgetExportData(projects: [], pendingTodos: 0, materialStockCount: 0, lowStockCount: 0)
        }
        let timestamp = defaults.double(forKey: WidgetSharedDefaults.updatedAtKey)
        return WidgetDataHealthSnapshot(
            appGroupReadable: true,
            lastUpdatedAt: timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil,
            projectCount: data.projects.count,
            pendingTodos: data.pendingTodos
        )
    }
}
