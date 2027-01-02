import Testing
import Foundation
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct BackupImportTests {
    @Test func backupPreviewFromFileURLLoadsMetadataOnly() throws {
        let projectId = UUID()
        let quickNoteFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x0A, 0x0B]), fileName: "backup-preview-\(UUID().uuidString).bin")
        defer { QuickNoteAttachmentStorage.delete(fileName: quickNoteFile) }

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "预览项目", location: "现场", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [QuickNote(projectId: projectId, attachments: [QuickNoteAttachment(kind: .file, fileName: quickNoteFile)])],
            templates: []
        )

        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }

        let preview = try BackupArchiveService.previewBackup(from: archive.fileURL)
        #expect(preview.snapshot.projects.count == 1)
        #expect(preview.quickNoteAttachmentFileCount == 1)
        #expect(preview.snapshot.quickNoteAttachmentFiles.isEmpty)
    }

    @Test func backupDecodeFromFileURLRestoresEmbeddedFiles() throws {
        let projectId = UUID()
        let quickNoteFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x1A, 0x1B, 0x1C]), fileName: "backup-decode-\(UUID().uuidString).bin")
        defer { QuickNoteAttachmentStorage.delete(fileName: quickNoteFile) }

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "解包项目", location: "现场", status: .active)],
            dailyLogs: [],
            historyRecords: [],
            quickNotes: [QuickNote(projectId: projectId, attachments: [QuickNoteAttachment(kind: .file, fileName: quickNoteFile)])],
            templates: []
        )

        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }

        let restored = try BackupArchiveService.decodeBackup(from: archive.fileURL)
        #expect(restored.projects.count == 1)
        #expect(restored.quickNoteAttachmentFiles.map(\.fileName).contains(quickNoteFile))
    }

    @Test func fixedLegacyBackupZipFixtureStillImports() throws {
        let fixtureURL = try BackupImportExportTestSupport.writeFixedLegacyBackupZipFixture()
        let attachmentFileName = BackupImportExportTestSupport.fixedLegacyBackupZipAttachmentFileName
        let attachmentData = BackupImportExportTestSupport.fixedLegacyBackupZipAttachmentData
        defer {
            try? FileManager.default.removeItem(at: fixtureURL)
            QuickNoteAttachmentStorage.delete(fileName: attachmentFileName)
        }

        QuickNoteAttachmentStorage.delete(fileName: attachmentFileName)

        let preview = try BackupArchiveService.previewBackup(from: fixtureURL)
        #expect(preview.snapshot.projects.first?.name == "旧ZIP样本项目")
        #expect(preview.snapshot.quickNotes.first?.attachments.first?.fileName == attachmentFileName)
        #expect(preview.snapshot.quickNoteAttachmentFiles.isEmpty)
        #expect(preview.quickNoteAttachmentFileCount == 1)

        let decoded = try BackupArchiveService.decodeBackup(from: fixtureURL)
        #expect(decoded.schemaVersion == BackupSnapshot.currentSchemaVersion)
        #expect(decoded.projects.first?.location == "一号楼")
        #expect(decoded.quickNoteAttachmentFiles.first?.fileName == attachmentFileName)
        #expect(decoded.quickNoteAttachmentFiles.first?.data == attachmentData)

        #expect(!QuickNoteAttachmentStorage.exists(fileName: attachmentFileName))
        let restored = try BackupArchiveService.restoreEmbeddedFiles(from: fixtureURL)
        #expect(restored.quickNoteAttachmentFileCount == 1)
        #expect(QuickNoteAttachmentStorage.data(for: attachmentFileName) == attachmentData)
    }

    @Test func backupRestoreEmbeddedFilesStreamsFromZip() throws {
        let projectId = UUID()
        let quickNoteFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x2A, 0x2B, 0x2C]), fileName: "backup-stream-\(UUID().uuidString).bin")

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "流式恢复项目", location: "现场", status: .active)],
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

        QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile) == false)

        let restored = try BackupArchiveService.restoreEmbeddedFiles(from: archive.fileURL)
        #expect(restored.quickNoteAttachmentFileCount == 1)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile))
    }

    @Test func backupPrepareEmbeddedFileRestoreDoesNotCommitBeforeTransactionCommit() throws {
        let projectId = UUID()
        let quickNoteFile = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([0x6A, 0x6B]), fileName: "backup-transaction-\(UUID().uuidString).bin")

        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [Project(id: projectId, name: "事务恢复项目", location: "现场", status: .active)],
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

        QuickNoteAttachmentStorage.delete(fileName: quickNoteFile)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile) == false)

        let transaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        #expect(transaction.counts.quickNoteAttachmentFileCount == 1)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile) == false)

        let restored = try transaction.commit()
        #expect(restored.quickNoteAttachmentFileCount == 1)
        #expect(QuickNoteAttachmentStorage.exists(fileName: quickNoteFile))
    }

    @Test func backupRestoreEmbeddedFilesHandlesSampleZipEntry() throws {
        try BackupImportExportTestSupport.assertEmbeddedRestoreRoundtrip(
            targetSize: 2 * 1024 * 1024,
            filePrefix: "backup-stream-sample"
        )
    }

    @Test func backupRestoreEmbeddedFilesHandlesLargeZipEntry() throws {
        guard BackupImportExportTestSupport.shouldRunLargeBackupStressTests else { return }
        try BackupImportExportTestSupport.assertEmbeddedRestoreRoundtrip(
            targetSize: 32 * 1024 * 1024,
            filePrefix: "backup-large-stream"
        )
    }
}

extension BackupImportTests {
    private func acceptanceSnapshot(photo: String) -> BackupSnapshot {
        var project = Project(name: "验收", location: "")
        project.acceptanceRecords = [ProjectAcceptanceRecord(title: "检查", photoFileNames: [photo])]
        return BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [project],
            dailyLogs: [], historyRecords: [], templates: []
        )
    }

    @Test(arguments: [ImportMode.merge, .overwrite])
    func acceptanceOnlyPhotoSurvivesHandoffMergeAndOverwrite(mode: ImportMode) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let name = try PhotoStorage.saveOrThrow(original: BackupImportExportTestSupport.makeJPEGData(), logId: UUID())
        var restoredName: String?
        defer {
            store.dataHealthScanTask?.cancel()
            PhotoStorage.delete(fileNames: Array(Set([name, restoredName].compactMap { $0 })))
            try? FileManager.default.removeItem(at: directory)
        }
        let bytes = try #require(PhotoStorage.data(for: name))
        let incoming = acceptanceSnapshot(photo: name)
        let projectID = incoming.projects[0].id
        let sliced = try #require(ProjectHandoffPackageService.makeProjectSnapshot(projectID: projectID, from: incoming))
        let archive = try BackupArchiveService.makeArchive(
            from: sliced, progress: nil, shouldCancel: nil, cloudBackupScope: mode == .merge ? .partial : nil
        )
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        let localBytes = Data("local".utf8)
        try localBytes.write(to: PhotoStorage.validatedFileURL(for: name), options: .atomic)
        store.replaceProjects(acceptanceSnapshot(photo: name).projects)
        try await store.flushSaveOrThrow()
        let preview = BackupImportCoordinator.previewWithLocalImpact(
            try BackupArchiveService.previewBackup(from: archive.fileURL), previous: store.makeSnapshot(includePhotoFiles: false)
        )
        #expect(preview.allowsReplacement == (mode == .overwrite))
        #expect(preview.overwrittenLocalFiles.photoFileNames.isEmpty)
        let mergeFiles = try #require(preview.mergeFilePlan).get()
        let overwriteFiles = try #require(preview.overwriteFilePlan).get()
        #expect(mergeFiles.photoFileNames == [name])
        #expect(overwriteFiles.photoFileNames == [name])
        let result = try await BackupImportWorkflow.run(
            sourceURL: archive.fileURL, preparedMetadata: preview.snapshot,
            operations: LiveBackupImportWorkflowOperations(store: store, selectedImportMode: { mode }), onEvent: { _ in }
        )
        let project = try #require(store.projects.first { $0.id == projectID })
        restoredName = project.acceptanceRecords.first?.photoFileNames.first
        let destination = try #require(restoredName)
        #expect(result.restoredFileCount == 1)
        #expect((destination == name) == (mode == .overwrite))
        #expect(PhotoStorage.data(for: destination) == bytes)
        #expect(PhotoStorage.data(for: name) == (mode == .merge ? localBytes : bytes))
    }

    @Test func missingAcceptancePhotoBlocksReplacementAtPreviewAndCommit() throws {
        let snapshot = acceptanceSnapshot(photo: "missing-\(UUID().uuidString).jpg")
        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        let preview = try BackupArchiveService.previewBackup(from: archive.fileURL)
        #expect(!preview.allowsReplacement)
        let prepared = try BackupImportCoordinator.prepareImport(
            importedSnapshot: preview.snapshot, previousSnapshot: snapshot, overwritesExistingFiles: true
        )
        let transaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        defer { transaction.cancel() }
        #expect(throws: BackupArchiveError.self) { try transaction.commit(policy: prepared.restorePolicy) }
    }

    @Test func acceptancePhotoRecoveryRequiresBothProjectAndRecordToMatch() throws {
        let name = "shared-\(UUID().uuidString).jpg"
        let previous = acceptanceSnapshot(photo: name)
        var incoming = previous
        var addedProject = Project(name: "新项目", location: "")
        addedProject.acceptanceRecords = previous.projects[0].acceptanceRecords
        incoming.projects = [addedProject]
        let independent = try BackupImportCoordinator.prepareImport(
            importedSnapshot: incoming, previousSnapshot: previous, overwritesExistingFiles: false
        )
        #expect(independent.snapshot.projects[0].acceptanceRecords[0].photoFileNames != [name])
        let matching = try BackupImportCoordinator.prepareImport(
            importedSnapshot: previous, previousSnapshot: previous, overwritesExistingFiles: false
        )
        #expect(matching.restorePolicy.photoFileDestinations?[name] == name)
        incoming.projects = previous.projects
        incoming.projects[0].acceptanceRecords = [ProjectAcceptanceRecord(title: "不同记录", photoFileNames: [name])]
        let unrelated = try BackupImportCoordinator.prepareImport(
            importedSnapshot: incoming, previousSnapshot: previous, overwritesExistingFiles: false
        )
        #expect(unrelated.restorePolicy.photoFileDestinations?[name] == nil)
    }

    @Test func acceptanceArchiveNeverLinksAnUnrelatedLocalDocumentOnMerge() throws {
        var local = acceptanceSnapshot(photo: "local.jpg")
        var incoming = acceptanceSnapshot(photo: "incoming.jpg")
        let document = ProjectDocument(projectId: incoming.projects[0].id, title: "验收", fileName: "archive.pdf")
        incoming.projectDocuments = [document]
        incoming.projects[0].acceptanceRecords[0].archivedDocumentID = document.id
        local.projectDocuments = [document]
        local.projectDocuments[0].projectId = local.projects[0].id
        #expect(throws: BackupArchiveError.self) {
            try BackupImportCoordinator.prepareImport(importedSnapshot: incoming, previousSnapshot: local, overwritesExistingFiles: false)
        }
        let overwrite = try BackupImportCoordinator.prepareImport(
            importedSnapshot: incoming, previousSnapshot: local, overwritesExistingFiles: true
        )
        #expect(overwrite.snapshot.projects[0].acceptanceRecords[0].archivedDocumentID == document.id)
    }
}

extension BackupImportTests {
    @Test func overwriteQuarantineContinuesAfterAnInvalidOrMissingFile() throws {
        let name = "valid-\(UUID().uuidString).bin"
        let bytes = Data([7, 8, 9])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(bytes, fileName: name)
        let trash = FileManager.default.temporaryDirectory.appendingPathComponent("overwrite-trash-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: QuickNoteAttachmentStorage.fileURL(for: name))
            try? FileManager.default.removeItem(at: trash)
        }
        let impact = BackupFileImpactSummary(quickNoteAttachmentFileNames: ["../invalid.bin", "missing-\(UUID().uuidString).bin", name])
        try FileQuarantineStore.withRootURLForTesting(trash) {
            DataStoreDeferredFileCleanup.quarantineOverwrittenFiles(impact)
            #expect(!QuickNoteAttachmentStorage.exists(fileName: name))
            let entries = try FileQuarantineStore.loadManifest().entries
            #expect(entries.map(\.originalFileName) == [name])
            let entry = try #require(entries.first)
            try FileQuarantineStore.restore(entry)
            #expect(QuickNoteAttachmentStorage.data(for: name) == bytes)
        }
    }
}

extension BackupImportTests {
    @Test func missingAcceptanceDocumentRowBlocksOverwriteAndNewProjectMergeOnly() throws {
        var incoming = acceptanceSnapshot(photo: "unused.jpg")
        incoming.projects[0].acceptanceRecords[0].photoFileNames = []
        incoming.projects[0].acceptanceRecords[0].archivedDocumentID = UUID()
        let archive = try BackupArchiveService.makeArchive(from: incoming)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        #expect(archive.missingFiles.isEmpty)
        let preview = try BackupArchiveService.previewBackup(from: archive.fileURL)
        #expect(preview.incomingFiles.isEmpty)
        #expect(!preview.allowsReplacement)
        let local = acceptanceSnapshot(photo: "local.jpg")
        for overwrite in [true, false] {
            #expect(throws: BackupArchiveError.self) {
                try BackupImportCoordinator.prepareImport(
                    importedSnapshot: preview.snapshot, previousSnapshot: local, overwritesExistingFiles: overwrite
                )
            }
        }
        // Existing local projects are preserved wholesale in a merge. Historical
        // broken links in them must not prevent unrelated records from importing.
        _ = try BackupImportCoordinator.prepareImport(
            importedSnapshot: preview.snapshot, previousSnapshot: incoming, overwritesExistingFiles: false
        )
    }

    @Test(arguments: [true, false])
    func duplicateRecordIDInAnotherProjectCannotRepairLocalAcceptancePhoto(isLog: Bool) throws {
        let name = "missing-\(UUID().uuidString).jpg"
        var local = acceptanceSnapshot(photo: name)
        var incoming = acceptanceSnapshot(photo: name)
        let id = UUID()
        func attach(_ owner: UUID, to snapshot: inout BackupSnapshot) {
            if isLog {
                snapshot.dailyLogs = [DailyLog(
                    id: id, date: .empty, weather: "", content: "", workers: .empty, photoFileName: name, projectId: owner
                )]
            } else {
                snapshot.siteTodos = [SiteTodo(id: id, title: "Before", rectificationBeforePhotoFileName: name, projectId: owner)]
            }
        }
        let localID = local.projects[0].id
        let incomingID = incoming.projects[0].id
        attach(localID, to: &local)
        attach(incomingID, to: &incoming)
        let plan = try BackupImportCoordinator.prepareImport(
            importedSnapshot: incoming, previousSnapshot: local, overwritesExistingFiles: false
        )
        let destination = try #require(plan.restorePolicy.photoFileDestinations?[name])
        #expect(destination != name)
        #expect(plan.snapshot.projects[0].acceptanceRecords[0].photoFileNames == [destination])
    }

    @Test func duplicateProjectAssetIDsCanOnlyRepairOriginalsForTheSameOwner() throws {
        let name = "missing-\(UUID().uuidString).pdf"
        var local = acceptanceSnapshot(photo: "local.jpg")
        let owner = local.projects[0].id
        local.projectDocuments = [ProjectDocument(projectId: owner, title: "Archive", fileName: name)]
        local.projectDrawings = [ProjectDrawing(projectId: owner, name: "Plan", fileName: name, fileType: "pdf")]
        local.quickNotes = [QuickNote(projectId: owner, attachments: [QuickNoteAttachment(kind: .file, fileName: name)])]
        var incoming = local
        let other = Project(name: "Other", location: "")
        incoming.projects = [other]
        incoming.projectDocuments[0].projectId = other.id
        incoming.projectDrawings[0].projectId = other.id
        incoming.quickNotes[0].projectId = other.id
        for sameOwner in [true, false] {
            let plan = try BackupImportCoordinator.prepareImport(
                importedSnapshot: sameOwner ? local : incoming, previousSnapshot: local, overwritesExistingFiles: false
            )
            let expected = sameOwner ? name : nil
            #expect(plan.restorePolicy.documentFileDestinations?[name] == expected)
            #expect(plan.restorePolicy.drawingFileDestinations?[name] == expected)
            #expect(plan.restorePolicy.quickNoteAttachmentFileDestinations?[name] == expected)
        }
    }
}
