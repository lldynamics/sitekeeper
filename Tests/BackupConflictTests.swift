import Testing
import Foundation
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct BackupConflictTests {
    @Test(arguments: [true, false])
    func backupMergeRenamesAcceptedAttachmentWhenNameIsAlreadyReferenced(localFileExists: Bool) async throws {
        let projectID = UUID()
        let localNoteID = UUID()
        let importedNoteID = UUID()
        let sharedFileName = "backup-merge-collision-\(UUID().uuidString).bin"
        let localData = Data([0x41, 0x42])
        let incomingData = Data([0x91, 0x92])
        let storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-merge-collision-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: storageDirectory)
        await store.awaitInitialLoad()
        var importedDestinationFileName: String?

        defer {
            QuickNoteAttachmentStorage.delete(fileName: sharedFileName)
            if let importedDestinationFileName {
                QuickNoteAttachmentStorage.delete(fileName: importedDestinationFileName)
            }
            try? FileManager.default.removeItem(at: storageDirectory)
        }

        let project = Project(id: projectID, name: "同名附件项目", location: "现场", status: .active)
        seedLocalNote(project: project, noteID: localNoteID, fileName: sharedFileName, store: store)
        let previousSnapshot = store.makeSnapshot(includePhotoFiles: false)

        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(incomingData, fileName: sharedFileName)
        let importedSnapshot = incomingNoteSnapshot(project: project, noteID: importedNoteID, fileName: sharedFileName)
        let archive = try BackupArchiveService.makeArchive(from: importedSnapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        try prepareCollision(localFileExists: localFileExists, localData: localData, sharedFileName: sharedFileName)

        let restoreTransaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        let counts = try await BackupImportCoordinator.commitAndPersistImport(
            restoreTransaction: restoreTransaction,
            importedSnapshot: importedSnapshot,
            previousSnapshot: previousSnapshot,
            importMode: .merge,
            store: store,
            sourceFileName: archive.fileURL.lastPathComponent
        )

        importedDestinationFileName = store.quickNotes
            .first(where: { $0.id == importedNoteID })?
            .attachments.first?.fileName
        #expect(counts.quickNoteAttachmentFileCount == 1)
        #expect(store.quickNotes.first(where: { $0.id == localNoteID })?.attachments.first?.fileName == sharedFileName)
        #expect(importedDestinationFileName != nil)
        #expect(importedDestinationFileName != sharedFileName)
        #expect(QuickNoteAttachmentStorage.data(for: sharedFileName) == (localFileExists ? localData : nil))
        if let importedDestinationFileName {
            #expect(QuickNoteAttachmentStorage.data(for: importedDestinationFileName) == incomingData)
        }
    }

    private func prepareCollision(localFileExists: Bool, localData: Data, sharedFileName: String) throws {
        if localFileExists {
            _ = try QuickNoteAttachmentStorage.saveDataOrThrow(localData, fileName: sharedFileName)
        } else {
            try FileManager.default.removeItem(at: QuickNoteAttachmentStorage.validatedFileURL(for: sharedFileName))
        }
    }

    @Test(arguments: [true, false])
    func backupMergeRestoresMissingDocumentWithoutOverwritingExistingData(localFileExists: Bool) async throws {
        let backupBytes = Data("original CSV".utf8)
        let localBytes = Data("updated CSV".utf8)
        let project = Project(name: "Restore test", location: "")
        let fileName = try ProjectDocumentStorage.saveDataOrThrow(data: backupBytes, projectId: project.id, fileExtension: "csv")
        let document = ProjectDocument(projectId: project.id, title: "Edited locally", fileName: fileName, fileType: "csv")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        defer {
            store.dataHealthScanTask?.cancel()
            try? FileManager.default.removeItem(at: ProjectDocumentStorage.fileURL(for: fileName))
            try? FileManager.default.removeItem(at: directory)
        }
        await store.awaitInitialLoad()
        store.replaceProjects([project])
        store.replaceProjectDocuments([document])
        try await store.flushSaveOrThrow()

        let local = store.makeSnapshot(includePhotoFiles: false)
        var imported = local
        imported.projectDocuments[0].title = "Earlier title"
        let archive = try BackupArchiveService.makeArchive(from: imported)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        let documentURL = try ProjectDocumentStorage.validatedFileURL(for: fileName)
        if localFileExists {
            try localBytes.write(to: documentURL, options: .atomic)
        } else {
            try FileManager.default.removeItem(at: documentURL)
        }
        let rawPreview = try BackupArchiveService.previewBackup(from: archive.fileURL)
        let preview = BackupImportCoordinator.previewWithLocalImpact(rawPreview, previous: local)
        let mergeFiles = try #require(preview.mergeFilePlan).get()
        let overwriteFiles = try #require(preview.overwriteFilePlan).get()
        #expect(mergeFiles.documentFileNames == (localFileExists ? [] : [fileName]))
        #expect(overwriteFiles.documentFileNames == [fileName])

        let result = try await BackupImportWorkflow.run(
            sourceURL: archive.fileURL, preparedMetadata: preview.snapshot,
            operations: LiveBackupImportWorkflowOperations(store: store, selectedImportMode: { .merge }),
            onEvent: { _ in }
        )
        #expect(result.restoredFileCount == mergeFiles.totalCount)
        #expect(store.projectDocuments.first?.title == document.title)
        #expect(store.projectDocuments.first?.fileName == fileName)
        #expect(ProjectDocumentStorage.data(for: fileName) == (localFileExists ? localBytes : backupBytes))
    }
}

extension BackupConflictTests {
    @Test func backupMergeDoesNotOverwriteLocalAttachmentOrRestoreRejectedOrphan() async throws {
        let projectID = UUID()
        let noteID = UUID()
        let localFileName = "backup-merge-local-\(UUID().uuidString).bin"
        let incomingFileName = "backup-merge-incoming-\(UUID().uuidString).bin"
        let localData = Data([0x11, 0x12])
        let incomingData = Data([0x21, 0x22])
        let storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-merge-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: storageDirectory)
        await store.awaitInitialLoad()

        defer {
            QuickNoteAttachmentStorage.delete(fileName: localFileName)
            QuickNoteAttachmentStorage.delete(fileName: incomingFileName)
            try? FileManager.default.removeItem(at: storageDirectory)
        }

        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(localData, fileName: localFileName)
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(incomingData, fileName: incomingFileName)

        let project = Project(id: projectID, name: "合并项目", location: "现场", status: .active)
        let localNote = QuickNote(
            id: noteID,
            projectId: projectID,
            attachments: [QuickNoteAttachment(kind: .file, fileName: localFileName)]
        )
        store.replaceProjects([project])
        store.replaceQuickNotes([localNote])
        let previousSnapshot = store.makeSnapshot(includePhotoFiles: false)

        let importedSnapshot = incomingNoteSnapshot(project: project, noteID: noteID, fileName: incomingFileName)
        let archive = try BackupArchiveService.makeArchive(from: importedSnapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        QuickNoteAttachmentStorage.delete(fileName: incomingFileName)

        let restoreTransaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        let counts = try await BackupImportCoordinator.commitAndPersistImport(
            restoreTransaction: restoreTransaction,
            importedSnapshot: importedSnapshot,
            previousSnapshot: previousSnapshot,
            importMode: .merge,
            store: store,
            sourceFileName: archive.fileURL.lastPathComponent
        )

        #expect(counts.quickNoteAttachmentFileCount == 0)
        #expect(store.quickNotes.first?.attachments.first?.fileName == localFileName)
        #expect(QuickNoteAttachmentStorage.data(for: localFileName) == localData)
        #expect(!QuickNoteAttachmentStorage.exists(fileName: incomingFileName))
    }

    @Test func backupOverwriteImpactListsOnlyExistingFilesRemovedByImportedSnapshot() throws {
        let projectId = UUID()
        let removedPhotoFile = try PhotoStorage.saveOrThrow(original: BackupImportExportTestSupport.makeJPEGData(), fileName: "backup-overwrite-photo-remove-\(UUID().uuidString).jpg")
        let retainedPhotoFile = try PhotoStorage.saveOrThrow(original: BackupImportExportTestSupport.makeJPEGData(), fileName: "backup-overwrite-photo-keep-\(UUID().uuidString).jpg")
        let (removedDrawing, retainedDrawing) = try saveOverwriteDrawingPair(projectId: projectId)
        let removedDocumentFile = try ProjectDocumentStorage.saveDataOrThrow(data: Data([0x20, 0x21]), projectId: projectId, fileExtension: "pdf")
        let retainedDocumentFile = try ProjectDocumentStorage.saveDataOrThrow(data: Data([0x22, 0x23]), projectId: projectId, fileExtension: "pdf")
        let removedAttachmentFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x30, 0x31]), fileName: "backup-overwrite-attachment-remove-\(UUID().uuidString).bin")
        let retainedAttachmentFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x32, 0x33]), fileName: "backup-overwrite-attachment-keep-\(UUID().uuidString).bin")
        let missingPhotoFile = "backup-overwrite-missing-\(UUID().uuidString).jpg"

        defer {
            PhotoStorage.delete(fileNames: [removedPhotoFile, retainedPhotoFile])
            DrawingStorage.delete(fileName: removedDrawing.fileName)
            DrawingStorage.delete(fileName: retainedDrawing.fileName)
            ProjectDocumentStorage.delete(fileName: removedDocumentFile)
            ProjectDocumentStorage.delete(fileName: retainedDocumentFile)
            QuickNoteAttachmentStorage.delete(fileName: removedAttachmentFile)
            QuickNoteAttachmentStorage.delete(fileName: retainedAttachmentFile)
        }

        let previous = overwriteSnapshot(
            projectId: projectId, projectName: "覆盖前项目", logContent: "覆盖前日志",
            photoFiles: [removedPhotoFile, retainedPhotoFile, missingPhotoFile],
            drawings: [removedDrawing, retainedDrawing],
            documents: [("旧票据", removedDocumentFile), ("保留票据", retainedDocumentFile)],
            attachments: [removedAttachmentFile, retainedAttachmentFile]
        )
        let imported = overwriteSnapshot(
            projectId: projectId, projectName: "覆盖后项目", logContent: "覆盖后日志",
            photoFiles: [retainedPhotoFile], drawings: [retainedDrawing],
            documents: [("保留票据", retainedDocumentFile)],
            attachments: [retainedAttachmentFile]
        )

        let impact = BackupImportCoordinator.overwrittenLocalFiles(previous: previous, imported: imported)

        #expect(impact.photoFileNames == [removedPhotoFile])
        #expect(impact.drawingFileNames == [removedDrawing.fileName])
        #expect(impact.documentFileNames == [removedDocumentFile])
        #expect(impact.quickNoteAttachmentFileNames == [removedAttachmentFile])
        #expect(!impact.photoFileNames.contains(missingPhotoFile))

        let cleaned = BackupImportCoordinator.cleanupOverwrittenFiles(previous: previous, imported: imported)
        #expect(cleaned == impact)
        #expect(!PhotoStorage.exists(fileName: removedPhotoFile))
        #expect(PhotoStorage.exists(fileName: retainedPhotoFile))
        #expect(!DrawingStorage.exists(fileName: removedDrawing.fileName))
        #expect(DrawingStorage.exists(fileName: retainedDrawing.fileName))
        #expect(!ProjectDocumentStorage.exists(fileName: removedDocumentFile))
        #expect(ProjectDocumentStorage.exists(fileName: retainedDocumentFile))
        #expect(!QuickNoteAttachmentStorage.exists(fileName: removedAttachmentFile))
        #expect(QuickNoteAttachmentStorage.exists(fileName: retainedAttachmentFile))
    }

    private func saveOverwriteDrawingPair(projectId: UUID) throws -> (ProjectDrawing, ProjectDrawing) {
        let removedDrawing = try DrawingStorage.saveImportedDataOrThrow(
            data: Data([0x10, 0x11]),
            sourceFileName: "overwrite-remove.dwg",
            projectId: projectId
        )
        let retainedDrawing = try DrawingStorage.saveImportedDataOrThrow(
            data: Data([0x12, 0x13]),
            sourceFileName: "overwrite-keep.dwg",
            projectId: projectId
        )
        return (removedDrawing, retainedDrawing)
    }

    private func overwriteSnapshot(
        projectId: UUID, projectName: String, logContent: String, photoFiles: [String],
        drawings: [ProjectDrawing], documents: [(title: String, fileName: String)], attachments: [String]
    ) -> BackupSnapshot {
        BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: projectName, location: "现场", status: .active)],
            dailyLogs: [
                DailyLog(
                    date: BusinessDateValue(legacyText: "2026-05-03"),
                    weather: "晴",
                    content: logContent,
                    workers: NumericInputSupport.quantity("2"),
                    photos: photoFiles.map { LogPhoto(fileName: $0) },
                    projectId: projectId
                )
            ],
            historyRecords: [],
            projectDrawings: drawings,
            projectDocuments: documents.map {
                ProjectDocument(projectId: projectId, title: $0.title, fileName: $0.fileName)
            },
            quickNotes: [
                QuickNote(
                    projectId: projectId,
                    attachments: attachments.map { QuickNoteAttachment(kind: .file, fileName: $0) }
                )
            ],
            templates: []
        )
    }
}

// MARK: - Transaction rollback
extension BackupConflictTests {
    @Test func backupPreparedEmbeddedFileRestoreRollbackRestoresExistingFile() throws {
        let projectId = UUID()
        let quickNoteFile = "backup-transaction-rollback-\(UUID().uuidString).bin"
        let oldData = Data([0x11, 0x22, 0x33])
        let newData = Data([0xAA, 0xBB, 0xCC])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(newData, fileName: quickNoteFile)

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "事务回滚恢复项目", location: "现场", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [QuickNote(projectId: projectId, attachments: [QuickNoteAttachment(kind: .file, fileName: quickNoteFile)])],
            templates: []
        )

        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer {
            QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
            try? FileManager.default.removeItem(at: archive.fileURL)
        }

        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(oldData, fileName: quickNoteFile)
        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == oldData)

        let transaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        _ = try transaction.commit()
        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == newData)

        transaction.rollback()
        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == oldData)
    }

    @Test func backupPreparedEmbeddedFileRestoreDeinitRollsBackWhenNotFinalized() throws {
        let projectId = UUID()
        let quickNoteFile = "backup-transaction-deinit-\(UUID().uuidString).bin"
        let oldData = Data([0x31, 0x32, 0x33])
        let newData = Data([0xC1, 0xC2, 0xC3])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(newData, fileName: quickNoteFile)

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "事务释放回滚项目", location: "现场", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [QuickNote(projectId: projectId, attachments: [QuickNoteAttachment(kind: .file, fileName: quickNoteFile)])],
            templates: []
        )

        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer {
            QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
            try? FileManager.default.removeItem(at: archive.fileURL)
        }

        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(oldData, fileName: quickNoteFile)
        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == oldData)

        var transaction: BackupArchiveService.EmbeddedFileRestoreTransaction? = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        _ = try transaction?.commit()
        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == newData)
        transaction = nil

        #expect(QuickNoteAttachmentStorage.data(for: quickNoteFile) == oldData)
    }
}

private extension BackupConflictTests {
    func seedLocalNote(project: Project, noteID: UUID, fileName: String, store: DataStore) {
        store.replaceProjects([project])
        store.replaceQuickNotes([
            QuickNote(
                id: noteID,
                projectId: project.id,
                attachments: [QuickNoteAttachment(kind: .file, fileName: fileName)]
            )
        ])
    }

    func incomingNoteSnapshot(project: Project, noteID: UUID, fileName: String) -> BackupSnapshot {
        BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [project],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [
                QuickNote(
                    id: noteID,
                    projectId: project.id,
                    attachments: [QuickNoteAttachment(kind: .file, fileName: fileName)]
                )
            ],
            templates: []
        )
    }
}
