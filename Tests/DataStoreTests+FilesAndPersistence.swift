import Testing
import Foundation
@testable import sitekeeper

// MARK: - File references and persistence
extension DataStoreTests {
    @Test func projectFileCleanupRemovesDocumentsDrawingsAndUnlinksReferences() throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let projectA = UUID()
        let projectB = UUID()
        let (targetNote, otherNote) = cleanupNotes(projectA: projectA, projectB: projectB)
        let (videoDocument, ticketDocument, otherDocument) = cleanupDocuments(projectA: projectA, projectB: projectB)
        let targetDrawing = ProjectDrawing(projectId: projectA, name: "图纸", fileName: "target.dwg", fileType: "dwg")
        let sharedDrawing = ProjectDrawing(projectId: projectA, name: "共享图纸", fileName: "shared.dwg", fileType: "dwg")
        let otherSharedDrawing = ProjectDrawing(projectId: projectB, name: "其他图纸", fileName: "shared.dwg", fileType: "dwg")
        let (financial, movement) = linkedRecords(projectA: projectA, videoDocument: videoDocument, ticketDocument: ticketDocument)
        testStore.replaceQuickNotes([targetNote, otherNote])
        testStore.replaceProjectDocuments([videoDocument, ticketDocument, otherDocument])
        testStore.replaceProjectDrawings([targetDrawing, sharedDrawing, otherSharedDrawing])
        testStore.replaceProjectFinancialRecords([financial])
        testStore.replaceProjectWarehouseMovements([movement])

        let videoResult = testStore.clearProjectVideoReferences(
            projectId: projectA,
            videoFileExtensions: ["mov", "mp4"]
        )
        let cleanedNote = try #require(testStore.quickNotes.first { $0.id == targetNote.id })
        let untouchedNote = try #require(testStore.quickNotes.first { $0.id == otherNote.id })
        #expect(cleanedNote.attachments.map(\.fileName) == ["keep.jpg"])
        #expect(untouchedNote.attachments.map(\.fileName) == ["shared.mov"])
        #expect(!testStore.projectDocuments.contains { $0.id == videoDocument.id })
        #expect(testStore.projectDocuments.contains { $0.id == ticketDocument.id })
        #expect(testStore.projectDocuments.contains { $0.id == otherDocument.id })
        #expect(testStore.projectFinancialRecords.first?.linkedDocumentIds == [ticketDocument.id])
        #expect(testStore.projectWarehouseMovements.first?.linkedDocumentIds == [ticketDocument.id])
        #expect(videoResult.quickNoteAttachmentFileNames == Set(["site.mov"]))
        #expect(videoResult.projectDocumentFileNames == Set(["clip.mp4"]))

        let drawingResult = testStore.clearProjectDrawingSourceReferences(
            projectId: projectA,
            drawingFileExtensions: ["dwg", "dxf"]
        )
        #expect(!testStore.projectDrawings.contains { $0.id == targetDrawing.id })
        #expect(!testStore.projectDrawings.contains { $0.id == sharedDrawing.id })
        #expect(testStore.projectDrawings.contains { $0.id == otherSharedDrawing.id })
        #expect(drawingResult.drawingFileNames == Set(["target.dwg"]))

        let ticketResult = testStore.clearProjectTicketDocumentReferences(projectId: projectA)
        #expect(!testStore.projectDocuments.contains { $0.id == ticketDocument.id })
        #expect(testStore.projectDocuments.contains { $0.id == otherDocument.id })
        #expect(testStore.projectFinancialRecords.first?.linkedDocumentIds.isEmpty == true)
        #expect(testStore.projectWarehouseMovements.first?.linkedDocumentIds.isEmpty == true)
        #expect(ticketResult.projectDocumentFileNames == Set(["receipt.pdf"]))
    }

    private func cleanupNotes(projectA: UUID, projectB: UUID) -> (QuickNote, QuickNote) {
        let targetNote = QuickNote(
            title: "现场视频",
            projectId: projectA,
            attachments: [
                QuickNoteAttachment(kind: .video, fileName: "site.mov"),
                QuickNoteAttachment(kind: .video, fileName: "shared.mov"),
                QuickNoteAttachment(kind: .photo, fileName: "keep.jpg")
            ]
        )
        let otherNote = QuickNote(
            title: "其他项目",
            projectId: projectB,
            attachments: [
                QuickNoteAttachment(kind: .video, fileName: "shared.mov")
            ]
        )
        return (targetNote, otherNote)
    }

    private func cleanupDocuments(projectA: UUID, projectB: UUID) -> (ProjectDocument, ProjectDocument, ProjectDocument) {
        let videoDocument = ProjectDocument(
            projectId: projectA,
            title: "视频资料",
            category: .construction,
            fileName: "clip.mp4",
            fileType: "mp4"
        )
        let ticketDocument = ProjectDocument(
            projectId: projectA,
            title: "收据",
            category: .receipt,
            fileName: "receipt.pdf"
        )
        let otherDocument = ProjectDocument(
            projectId: projectB,
            title: "其他资料",
            category: .construction,
            fileName: "other.mp4",
            fileType: "mp4"
        )
        return (videoDocument, ticketDocument, otherDocument)
    }

    private func linkedRecords(projectA: UUID, videoDocument: ProjectDocument, ticketDocument: ProjectDocument) -> (ProjectFinancialRecord, ProjectWarehouseMovement) {
        let financial = ProjectFinancialRecord(
            projectId: projectA,
            amount: NumericInputSupport.money("100"),
            linkedDocumentIds: [videoDocument.id, ticketDocument.id]
        )
        let movement = ProjectWarehouseMovement(
            projectId: projectA,
            materialName: "电线",
            unit: "卷",
            quantity: NumericInputSupport.quantity("1"),
            linkedDocumentIds: [videoDocument.id, ticketDocument.id]
        )
        return (financial, movement)
    }

    @Test func relatedDataCountIncludesMaterialSheetDrafts() {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let project = Project(name: "草稿项目", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        testStore.replaceProjects([project])
        testStore.replaceMaterialSheetDrafts([
            MaterialSheetDraft(title: "D1", projectId: project.id),
            MaterialSheetDraft(title: "D2", projectId: project.id),
            MaterialSheetDraft(title: "No Project", projectId: nil)
        ])

        #expect(testStore.relatedDataCount(for: project.id) == 2)
    }

    @Test func removeProjectCascadePreservesSharedFilesAndProtectsDocumentLinks() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let (photoFile, docFile, methodAttachment) = try saveSharedFiles()
        defer {
            PhotoStorage.delete(fileNames: [photoFile])
            ProjectDocumentStorage.delete(fileName: docFile)
            QuickNoteAttachmentStorage.delete(fileName: methodAttachment)
        }

        let sharedDocB = ProjectDocument(projectId: UUID(), title: "B共享资料", fileName: docFile)
        let projectAID = UUID()
        let changeOrderDoc = ProjectDocument(projectId: projectAID, title: "增项资料", fileName: "co-\(UUID().uuidString).pdf")
        let reverseFinancial = ProjectFinancialRecord(projectId: projectAID, amount: NumericInputSupport.money("80"))
        let reverseDoc = ProjectDocument(
            projectId: projectAID,
            title: "反向关联票据",
            fileName: "rev-\(UUID().uuidString).pdf",
            linkedFinancialRecordId: reverseFinancial.id
        )
        let co = ProjectChangeOrder(title: "现场签证", documentIDs: [changeOrderDoc.id])
        let projectA = Project(id: projectAID, name: "A", location: "", changeOrders: [co])
        let projectB = Project(id: sharedDocB.projectId, name: "B", location: "")

        let movement = ProjectWarehouseMovement(
            projectId: projectA.id,
            materialName: "电缆",
            unit: "米",
            quantity: NumericInputSupport.quantity("10"),
            linkedDocumentIds: [changeOrderDoc.id, reverseDoc.id]
        )

        seedSharedFiles(projectA: projectA, projectB: projectB, photoFile: photoFile, methodAttachment: methodAttachment)
        let docA = ProjectDocument(projectId: projectA.id, title: "A共享资料", fileName: docFile)
        testStore.replaceProjectDocuments([docA, sharedDocB, changeOrderDoc, reverseDoc])
        testStore.replaceProjectFinancialRecords([reverseFinancial])
        testStore.replaceProjectWarehouseMovements([movement])

        verifyWarehouseDocumentProtection(movement: movement, changeOrderDoc: changeOrderDoc, reverseDoc: reverseDoc)

        let docDeletion = ProjectDetailFinanceDocumentActions.executeDocumentDeletion(
            ids: Set([docA.id]),
            store: testStore,
            documentCleanupMode: .immediate,
            recordsAuditImmediately: true
        )
        #expect(docDeletion?.removableDocumentFileNames.isEmpty == true)
        #expect(ProjectDocumentStorage.exists(fileName: docFile))

        let projectDeletion = testStore.removeProjectCascade(projectA.id)
        try await testStore.commitProjectDeletion(projectDeletion)
        #expect(PhotoStorage.exists(fileName: photoFile))
        #expect(QuickNoteAttachmentStorage.exists(fileName: methodAttachment))
    }

    private func saveSharedFiles() throws -> (String, String, String) {
        let photoFile = try PhotoStorage.saveOrThrow(
            original: TestFixtures.makeJPEGData(),
            fileName: "shared-project-photo-\(UUID().uuidString).jpg"
        )
        let docFile = try ProjectDocumentStorage.savePDFOrThrow(
            data: Data([0x25, 0x50, 0x44, 0x46]),
            projectId: UUID()
        )
        let methodAttachment = try QuickNoteAttachmentStorage.saveDataOrThrow(
            Data([0x0A, 0x0B]),
            fileName: "shared-method-attachment-\(UUID().uuidString).bin"
        )
        return (photoFile, docFile, methodAttachment)
    }

    private func seedSharedFiles(projectA: Project, projectB: Project, photoFile: String, methodAttachment: String) {
        testStore.replaceProjects([projectA, projectB])
        testStore.replaceDailyLogs([
            DailyLog(date: BusinessDateValue(legacyText: "2026-05-16"), weather: "晴", content: "A日志", workers: NumericInputSupport.quantity("1"), photos: [LogPhoto(fileName: photoFile)], projectId: projectA.id),
            DailyLog(date: BusinessDateValue(legacyText: "2026-05-16"), weather: "晴", content: "B日志", workers: NumericInputSupport.quantity("1"), photos: [LogPhoto(fileName: photoFile)], projectId: projectB.id)
        ])
        testStore.replaceQuickNotes([
            QuickNote(title: "A随手记", projectId: projectA.id, attachments: [QuickNoteAttachment(kind: .file, fileName: methodAttachment)])
        ])
        testStore.replaceConstructionMethods([
            ConstructionMethod(title: "工法", attachments: [QuickNoteAttachment(kind: .file, fileName: methodAttachment)])
        ])
    }

    private func verifyWarehouseDocumentProtection(movement: ProjectWarehouseMovement, changeOrderDoc: ProjectDocument, reverseDoc: ProjectDocument) {
        let warehouseDeletion = ProjectWarehouseDeletionActions.execute(
            ids: Set([movement.id]),
            deleteAttachments: true,
            store: testStore
        )
        #expect(warehouseDeletion?.documents == nil)
        #expect(testStore.projectDocuments.contains { $0.id == changeOrderDoc.id })
        #expect(testStore.projectDocuments.contains { $0.id == reverseDoc.id })
    }

    // MARK: - flushSave

    @Test func flushSaveWritesToDisk() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: true)
        let project = Project(name: "flush test", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01"))
        testStore.appendProject(project)
        await testStore.flushSave()

        let restored = DataStore(storageDirectory: storageDirectory)
        await restored.awaitInitialLoad()
        #expect(restored.projects.contains { $0.name == "flush test" })
    }

    @Test func flushSaveReplacesPendingScheduleSave() async throws {
        testStore.clearAllBusinessData(deleteStoredFiles: true)
        testStore.appendProject(Project(name: "flush pending", location: "", status: .active, startDate: BusinessDateValue(legacyText: "2025-01-01"), expectedEndDate: BusinessDateValue(legacyText: "2025-06-01")))
        testStore.scheduleSave()
        await testStore.flushSave()

        let restored = DataStore(storageDirectory: storageDirectory)
        await restored.awaitInitialLoad()
        #expect(restored.projects.contains { $0.name == "flush pending" })
    }

    @Test func cancelledClearRearmsAutosaveBeforeAndAfterApplyingEmptySnapshot() async throws {
        for cancelBeforeStarting in [true, false] {
            let project = Project(name: UUID().uuidString, location: "")
            testStore.appendProject(project)
            let task = Task { @MainActor in
                if cancelBeforeStarting { withUnsafeCurrentTask { $0?.cancel() } }
                return await testStore.clearAllBusinessDataAsync(deleteStoredFiles: false) { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            #expect(await task.value == false)
            #expect(!testStore.isApplyingBackup && testStore.hasUnpersistedMutations)
            #expect(testStore.scheduledSaveTask != nil)
            await testStore.scheduledSaveTask?.value
            await testStore.persistTask?.value
            let reopened = DataStore(storageDirectory: storageDirectory)
            await reopened.awaitInitialLoad()
            #expect(reopened.projects.contains { $0.id == project.id })
        }
    }

    @Test func clearAllBusinessDataAsyncCancelsPendingSaveAndPurgesQuarantine() async throws {
        let project = Project(
            name: "pending-before-clear",
            location: "",
            status: .active,
            startDate: BusinessDateValue(legacyText: "2025-01-01"),
            expectedEndDate: BusinessDateValue(legacyText: "2025-06-01")
        )
        testStore.appendProject(project)
        testStore.scheduleSave()

        let quarantineRoot = storageDirectory.appendingPathComponent("QuarantineTestRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: quarantineRoot, withIntermediateDirectories: true)
        FileQuarantineStore.withRootURLForTesting(quarantineRoot) {
            FileQuarantineStore.purgeAll()
            #expect(FileQuarantineStore.loadEntries().isEmpty)
        }

        let copy = storageDirectory.appendingPathComponent("sitekeeper_before_schema3_\(UUID().uuidString).json")
        let other = storageDirectory.appendingPathComponent("sitekeeper_before_schema3_personal.json")
        for file in [copy, other] { try Data([1]).write(to: file) }
        #expect(await testStore.clearAllBusinessDataAsync(deleteStoredFiles: true))
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(testStore.projects.isEmpty)

        let reopened = DataStore(storageDirectory: storageDirectory)
        await reopened.awaitInitialLoad()
        #expect(reopened.projects.isEmpty)
        #expect(FileQuarantineStore.loadEntries().isEmpty)
    }
}

extension DataStoreTests {
    @Test func deliveryOriginalInspectionUsesOneProjectAndReportsMissingFiles() async throws {
        let project = Project(name: "核验", location: "")
        testStore.appendProject(project)
        let source = storageDirectory.appendingPathComponent("floor.dxf")
        try Data([1, 2, 3]).write(to: source)
        let saved = try DrawingStorage.saveImportedFileOrThrow(from: source, projectId: project.id)
        defer { DrawingStorage.deletePermanently(fileNames: [saved.fileName]) }
        let missing = ProjectDrawing(projectId: project.id, name: "missing", fileName: UUID().uuidString + ".pdf", fileType: "pdf")
        let other = ProjectDrawing(projectId: UUID(), name: "foreign", fileName: UUID().uuidString + ".pdf", fileType: "pdf")
        testStore.replaceProjectDrawings([saved, missing, other])
        let snapshot = ProjectDetailSnapshot(project: project, projectId: project.id, projectStore: testStore.projectStore,
                                             financeStore: testStore.financeStore)
        let version = testStore.dataVersion
        let result = try await snapshot.inspectOriginals(version: version)
        #expect(result.projectID == project.id)
        #expect(result.version == version)
        #expect(result.missing.count == 1)
        #expect(result.bytes == 3)
    }

    @Test func receiptArchiveRequiresValidFieldsAndDuplicateApproval() async throws {
        let project = Project(name: "票据", location: "")
        testStore.appendProject(project)
        func draft(_ amount: String, _ day: String) -> ProjectFinancialRecord? {
            IncomingExternalFileService.receipt(projectID: project.id, amount: amount, date: day,
                                                party: "供应商", invoice: " A001 ", note: "")
        }
        #expect(draft("0", "2026-03-20") == nil)
        #expect(draft("-1", "2026-03-20") == nil)
        #expect(draft("10", "invalid") == nil)
        let prior = try #require(draft("10", "2026-03-20"))
        testStore.appendProjectFinancialRecord(prior)
        let duplicate = try #require(draft("10", "2026-03-20"))
        let request = IncomingExternalFileService.Request(
            target: .receiptOCR, projectID: project.id, title: "票", category: .receipt,
            note: "", expense: duplicate
        )
        let source = storageDirectory.appendingPathComponent("test.jpg")
        try Data([1, 2, 3]).write(to: source)
        let staged = try IncomingExternalFileService.stageIncomingFile(from: source)
        defer {
            IncomingExternalFileService.cleanupStagedFile(staged)
            ProjectDocumentStorage.deletePermanently(fileNames: testStore.projectDocuments.map(\.fileName))
        }
        #expect(request.warnings(in: testStore.projectFinancialRecords).map(\.id) == [prior.id])
        await #expect(throws: DataStore.PersistenceBlockedError.self) {
            try await IncomingExternalFileService.archive(staged, request: request, approvedDuplicates: [], store: testStore)
        }
        #expect(testStore.projectDocuments.isEmpty)
        #expect(testStore.projectFinancialRecords.count == 1)
        try await IncomingExternalFileService.archive(staged, request: request, approvedDuplicates: [prior.id], store: testStore)
        let document = try #require(testStore.projectDocuments.first)
        let record = try #require(testStore.projectFinancialRecords.first { $0.id == request.expense?.id })
        #expect(document.linkedFinancialRecordId == record.id)
        #expect(record.linkedDocumentIds == [document.id])
    }

    @Test func incomingSameNamePreservesBothNotesAndDrawingVersions() async throws {
        let project = Project(name: "归档", location: "")
        testStore.appendProject(project)
        let source = storageDirectory.appendingPathComponent("plan.dxf")
        defer {
            QuickNoteAttachmentStorage.deletePermanently(fileNames: testStore.quickNotes.flatMap(\.attachments).map(\.fileName))
            DrawingStorage.deletePermanently(fileNames: testStore.projectDrawings.map(\.fileName))
        }
        for byte: UInt8 in [1, 2] {
            try Data([byte]).write(to: source)
            let staged = try IncomingExternalFileService.stageIncomingFile(from: source)
            defer { IncomingExternalFileService.cleanupStagedFile(staged) }
            for target in [IncomingArchiveTarget.quickNote, .drawing] {
                let request = IncomingExternalFileService.Request(
                    target: target, projectID: project.id, title: "", category: .construction, note: ""
                )
                try await IncomingExternalFileService.archive(staged, request: request, approvedDuplicates: [], store: testStore)
            }
        }
        let attachments = testStore.quickNotes.flatMap(\.attachments)
        #expect(attachments.map(\.originalName) == ["plan.dxf", "plan.dxf"])
        #expect(Set(attachments.map(\.fileName)).count == 2)
        let payloads = try attachments.map { try Data(contentsOf: QuickNoteAttachmentStorage.fileURL(for: $0.fileName)) }
        #expect(Set(payloads) == [Data([1]), Data([2])])
        #expect(testStore.projectDrawings.map(\.version).sorted() == ["V1", "V2"])
        #expect(testStore.projectDrawings.filter(\.isCurrentVersion).map(\.version) == ["V2"])
    }
}
