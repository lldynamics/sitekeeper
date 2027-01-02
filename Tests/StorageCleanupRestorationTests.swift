import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct StorageCleanupRestorationTests {
    @Test func restoredDrawingFiltersStaleLinksAndPreservesLaterCurrentVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-drawing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            try? FileManager.default.removeItem(at: directory)
        }
        let project = Project(name: "Drawings", location: "", status: .active)
        let otherProject = Project(name: "Other", location: "", status: .active)
        store.replaceProjects([project, otherProject])
        let keptTodo = SiteTodo(title: "keep", projectId: project.id)
        let deletedTodo = SiteTodo(title: "delete later", projectId: project.id)
        let otherTodo = SiteTodo(title: "other project", projectId: otherProject.id)
        let keptLog = DailyLog(date: BusinessDateValue(legacyText: "2026-10-15"), weather: "", content: "keep", workers: NumericInputSupport.quantity("1"), projectId: project.id)
        let deletedLog = DailyLog(date: BusinessDateValue(legacyText: "2026-10-15"), weather: "", content: "delete later", workers: NumericInputSupport.quantity("1"), projectId: project.id)
        let otherLog = DailyLog(date: BusinessDateValue(legacyText: "2026-10-15"), weather: "", content: "other project", workers: NumericInputSupport.quantity("1"), projectId: otherProject.id)
        let keptDocument = ProjectDocument(projectId: project.id, title: "keep", fileName: "keep.pdf")
        let deletedDocument = ProjectDocument(projectId: project.id, title: "delete later", fileName: "delete.pdf")
        let otherDocument = ProjectDocument(projectId: otherProject.id, title: "other project", fileName: "other.pdf")
        store.replaceSiteTodos([keptTodo, deletedTodo, otherTodo])
        store.replaceDailyLogs([keptLog, deletedLog, otherLog])
        store.replaceProjectDocuments([keptDocument, deletedDocument, otherDocument])
        let old = ProjectDrawing(
            projectId: project.id, name: "Plan", fileName: "v1.pdf", fileType: "pdf", version: "V1",
            linkedTodoIDs: [keptTodo.id, deletedTodo.id, otherTodo.id],
            linkedLogIDs: [keptLog.id, deletedLog.id, otherLog.id],
            linkedDocumentIDs: [keptDocument.id, deletedDocument.id, otherDocument.id]
        )
        store.replaceProjectDrawings([old])
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        store.clearProjectDrawingSourceReferences(projectId: project.id, drawingFileExtensions: ["pdf"])
        let delta = try before.scopedForRestoration(after: store)
        store.replaceSiteTodos([keptTodo, otherTodo])
        store.replaceDailyLogs([keptLog, otherLog])
        store.replaceProjectDocuments([keptDocument, otherDocument])
        let current = ProjectDrawing(projectId: project.id, name: "Plan", fileName: "v2.pdf", fileType: "pdf", version: "V2", note: "later current state")
        let untouched = ProjectDrawing(projectId: project.id, name: "Other plan", fileName: "other.pdf", fileType: "pdf", linkedTodoIDs: [deletedTodo.id])
        store.replaceProjectDrawings([current, untouched])
        try delta.restore(into: store)
        let restored = try #require(store.projectDrawings.first { $0.id == old.id })
        #expect(restored.linkedTodoIDs == [keptTodo.id])
        #expect(restored.linkedLogIDs == [keptLog.id])
        #expect(restored.linkedDocumentIDs == [keptDocument.id])
        #expect(!restored.isCurrentVersion)
        #expect(store.projectDrawings.first { $0.id == current.id }?.isCurrentVersion == true)
        #expect(store.projectDrawings.first { $0.id == current.id }?.note == "later current state")
        #expect(store.projectDrawings.first { $0.id == untouched.id }?.linkedTodoIDs == [deletedTodo.id])
    }

    @Test func restoringCleanupMergesReferencesAndPreservesLaterRecordChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-delta-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: directory) }
        let project = Project(name: "Clean", location: "", status: .active)
        let other = Project(name: "Other", location: "", status: .active)
        store.replaceProjects([project, other])
        let name = "cleanup-delta-\(UUID().uuidString).mov"
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(Data([1, 2, 3]), fileName: name)
        defer { StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: name)) }
        let attachment = QuickNoteAttachment(kind: .video, fileName: name)
        let original = QuickNote(content: "before", projectId: project.id, attachments: [attachment])
        let deletedLater = QuickNote(content: "delete later", projectId: other.id)
        store.replaceQuickNotes([original, deletedLater])
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(directory.appendingPathComponent("trash")) {
            let batch = try await StorageCleanupExecutionService.cleanupProjectFiles(
                store: store, projectId: project.id, category: .videos, retentionDays: 7,
                summary: "videos", videoFileExtensions: ["mov"], drawingSourceFileExtensions: ["pdf"]
            )
            #expect(batch.snapshot.quickNotes.isEmpty)
            #expect(batch.snapshot.delta?.quickNotes.count == 1)
            #expect(batch.interrupted == nil)
            #expect(batch.awaitingStoreCommit == nil)
            let committed = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: store.storeURL))
            #expect(committed.quickNotes.first { $0.id == original.id }?.attachments.isEmpty == true)
            let retainedAttachment = QuickNoteAttachment(kind: .file, fileName: "later.txt")
            var edited = try #require(store.quickNotes.first { $0.id == original.id })
            edited.content = "edited after cleanup"
            edited.attachments.append(retainedAttachment)
            let newNote = QuickNote(content: "added later", projectId: other.id)
            store.replaceQuickNotes([edited, newNote])
            // Decode the on-disk batch to prove the delta survives relaunch.
            let persisted = try #require(StorageCleanupTrashStore.loadBatches().first)
            try await StorageCleanupExecutionService.restoreCleanupTrash(persisted, store: store)
            let restored = try #require(store.quickNotes.first { $0.id == original.id })
            #expect(restored.content == "edited after cleanup")
            #expect(Set(restored.attachments.map(\.id)) == [attachment.id, retainedAttachment.id])
            #expect(store.quickNotes.contains { $0.id == newNote.id })
            #expect(!store.quickNotes.contains { $0.id == deletedLater.id })
            #expect(QuickNoteAttachmentStorage.data(for: name) == Data([1, 2, 3]))
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func interruptedCleanupCanOnlyFinishThroughSavedRestoration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let name = "pending-\(UUID().uuidString).mov"
        defer {
            store.cancelScheduledSave()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: name))
            try? FileManager.default.removeItem(at: directory)
        }
        let project = Project(name: "Recovery", location: "", status: .active)
        store.replaceProjects([project])
        let data = Data([1, 3, 5])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(data, fileName: name)
        let attachment = QuickNoteAttachment(kind: .video, fileName: name)
        store.replaceQuickNotes([QuickNote(content: "Recovery", projectId: project.id, attachments: [attachment])])
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(directory.appendingPathComponent("trash")) {
            var batch = try await StorageCleanupExecutionService.cleanupProjectFiles(
                store: store, projectId: project.id, category: .videos, retentionDays: 7,
                summary: "interrupted", videoFileExtensions: ["mov"], drawingSourceFileExtensions: ["pdf"]
            )
            // Simulate a crash after the move but before committing the manifest.
            batch.interrupted = true
            try StorageCleanupTrashStore.writeRecoveryBatch(batch)
            try StorageCleanupTrashTestSupport.writeManifest([])
            let pending = try #require(StorageCleanupTrashStore.loadBatches().first)
            #expect(pending.interrupted == true)
            #expect(throws: StorageCleanupTrashError.self) {
                try StorageCleanupExecutionService.permanentlyDeleteCleanupTrash(pending)
            }
            try await StorageCleanupExecutionService.restoreCleanupTrash(pending, store: store)
            #expect(QuickNoteAttachmentStorage.data(for: name) == data)
            #expect(store.quickNotes.first?.attachments.first?.id == attachment.id)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
        }
    }

    @Test func cleanupDeltaDoesNotResurrectLaterDeletedRowsOrProjects() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-deleted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: directory) }
        let project = Project(name: "Removed later", location: "", status: .active)
        store.replaceProjects([project])
        let note = QuickNote(projectId: project.id, attachments: [QuickNoteAttachment(kind: .video, fileName: "video.mov")])
        let document = ProjectDocument(projectId: project.id, title: "Receipt", category: .receipt, fileName: "receipt.pdf")
        store.replaceQuickNotes([note])
        store.replaceProjectDocuments([document])
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        store.clearProjectVideoReferences(projectId: project.id, videoFileExtensions: ["mov"])
        store.clearProjectTicketDocumentReferences(projectId: project.id)
        let delta = try before.scopedForRestoration(after: store)
        store.replaceQuickNotes([])
        store.replaceProjects([])
        try delta.restore(into: store)
        #expect(store.quickNotes.isEmpty)
        #expect(store.projectDocuments.isEmpty)
    }

    @Test func ticketRestorationPreservesNewFinancialValuesAndDocumentLinks() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-ticket-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: directory) }
        let project = Project(name: "Tickets", location: "", status: .active)
        store.replaceProjects([project])
        let ticket = ProjectDocument(projectId: project.id, title: "Receipt", category: .receipt, fileName: "receipt.pdf")
        let later = ProjectDocument(projectId: project.id, title: "Later", fileName: "later.pdf")
        let record = ProjectFinancialRecord(projectId: project.id, amount: NumericInputSupport.money("10"), linkedDocumentIds: [ticket.id])
        store.replaceProjectDocuments([ticket])
        store.replaceProjectFinancialRecords([record])
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        store.clearProjectTicketDocumentReferences(projectId: project.id)
        let delta = try before.scopedForRestoration(after: store)
        store.replaceProjectDocuments([later])
        var edited = try #require(store.projectFinancialRecords.first)
        edited.amount = NumericInputSupport.money("50")
        edited.linkedDocumentIds = [later.id]
        store.replaceProjectFinancialRecords([edited])
        try delta.restore(into: store)
        #expect(store.projectFinancialRecords.first?.amount.wireText == "50")
        #expect(Set(store.projectFinancialRecords.first?.linkedDocumentIds ?? []) == [ticket.id, later.id])
        #expect(Set(store.projectDocuments.map(\.id)) == [ticket.id, later.id])
    }

    @Test func legacyBatchIsRejectedBeforeMovingFilesOrRemovingBatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-legacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave()
        try? FileManager.default.removeItem(at: directory) }
        let name = "legacy-cleanup-\(UUID().uuidString).bin"
        let bytes = Data([8, 9])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(bytes, fileName: name)
        defer { StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: name)) }
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(directory.appendingPathComponent("trash")) {
            // A legacy JSON object has no delta key, just the seven original collections.
            let legacyData = Data(#"{"dailyLogs":[],"siteTodos":[],"quickNotes":[],"projectDrawings":[],"projectDocuments":[],"projectFinancialRecords":[],"projectWarehouseMovements":[]}"#.utf8)
            let snapshot = try JSONDecoder().decode(StorageCleanupUndoSnapshot.self, from: legacyData)
            let batch = try StorageCleanupTrashStore.quarantine(plan: .init(quickNoteAttachmentFileNames: [name]), snapshot: snapshot, summary: "legacy", retentionDays: 7)
            let current = QuickNote(content: "keep current")
            store.replaceQuickNotes([current])
            await #expect(throws: StorageCleanupRestoreError.self) { try await StorageCleanupExecutionService.restoreCleanupTrash(batch, store: store) }
            #expect(store.quickNotes.map(\.id) == [current.id])
            #expect(StorageCleanupTrashStore.loadBatches().map(\.id) == [batch.id])
            #expect(!QuickNoteAttachmentStorage.exists(fileName: name))
            let file = try #require(batch.files.first)
            let trashed = try StorageCleanupTrashStore.rootURLForTesting().appendingPathComponent(batch.id.uuidString).appendingPathComponent(file.kind.rawValue).appendingPathComponent(file.trashedFileName)
            #expect(try Data(contentsOf: trashed) == bytes)
        }
    }
}

extension StorageCleanupRestorationTests {
    @Test func failedStoreWriteProtectsCleanupAndPreservesLateEdits() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        let name = UUID().uuidString + ".mov"
        defer {
            store.cancelScheduledSave()
            StorageCleanupTrashTestSupport.removeFileIfExists(QuickNoteAttachmentStorage.fileURL(for: name))
            try? FileManager.default.removeItem(at: dir)
        }
        let project = Project(name: "Cleanup", location: "")
        let attachment = QuickNoteAttachment(kind: .video, fileName: name)
        let note = QuickNote(content: "before", projectId: project.id, attachments: [attachment])
        let data = Data([5, 3, 1])
        _ = try QuickNoteAttachmentStorage.saveDataOrThrow(data, fileName: name)
        store.replaceProjects([project])
        store.replaceQuickNotes([note])
        try await store.flushSaveOrThrow()
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(dir.appendingPathComponent("trash")) {
            let original = dir.appendingPathComponent("saved.json")
            do {
                _ = try await StorageCleanupExecutionService.cleanupProjectFiles(
                    store: store, projectId: project.id, category: .videos, retentionDays: 7,
                    summary: "injected failure", videoFileExtensions: ["mov"], drawingSourceFileExtensions: []
                ) {
                    try interruptCleanupSave(store: store, name: name, original: original)
                }
                Issue.record("Writing metadata to a directory must fail")
            } catch {
                #expect(store.persistenceErrorMessage != nil)
            }
            try FileManager.default.removeItem(at: store.storeURL)
            try FileManager.default.moveItem(at: original, to: store.storeURL)
            #expect(store.quickNotes.first?.content == "later edit")
            #expect(store.quickNotes.first?.attachments.first?.id == attachment.id)
            #expect(QuickNoteAttachmentStorage.data(for: name) == data)
            #expect(StorageCleanupTrashStore.purgeExpiredBatches(now: .distantFuture) == 0)
            let pending = try #require(StorageCleanupTrashStore.loadBatches().first)
            #expect(pending.interrupted == true)
            try await StorageCleanupExecutionService.restoreCleanupTrash(pending, store: store)
            #expect(StorageCleanupTrashStore.loadBatches().isEmpty)
            #expect(store.quickNotes.first?.attachments.count == 1)
        }
    }

    private func interruptCleanupSave(store: DataStore, name: String, original: URL) throws {
        let batch = try #require(StorageCleanupTrashStore.loadBatches().first)
        #expect(batch.interrupted == true)
        #expect(batch.awaitingStoreCommit == true)
        #expect(throws: DataStore.PersistenceBlockedError.self) { try store.requireNoBackupExport() }
        #expect(!QuickNoteAttachmentStorage.exists(fileName: name))
        var edited = try #require(store.quickNotes.first)
        edited.content = "later edit"
        store.replaceQuickNotes([edited])
        try FileManager.default.moveItem(at: store.storeURL, to: original)
        try FileManager.default.createDirectory(at: store.storeURL, withIntermediateDirectories: false)
    }

    @Test func startupRecoversOnlyFilesStillInTheDurableStore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        let name = UUID().uuidString + ".dwg"
        let original = DrawingStorage.fileURL(for: name)
        defer {
            store.cancelScheduledSave()
            StorageCleanupTrashTestSupport.removeFileIfExists(original)
            try? FileManager.default.removeItem(at: dir)
        }
        let data = Data([8, 6, 4])
        try StorageCleanupTrashTestSupport.write(data, to: original)
        let project = Project(name: "Startup", location: "")
        store.replaceProjects([project])
        store.replaceProjectDrawings([ProjectDrawing(projectId: project.id, name: "Plan", fileName: name, fileType: "dwg")])
        try await store.flushSaveOrThrow()
        try await StorageCleanupTrashStore.withAsyncRootURLForTesting(dir.appendingPathComponent("trash")) {
            var mutation = ProjectFileCleanupMutation(store: store)
            let before = mutation.snapshot
            let plan = mutation.clearProjectDrawingSourceReferences(projectId: project.id, drawingFileExtensions: ["dwg"])
            let batch = try StorageCleanupTrashStore.quarantine(plan: .init(plan),
                snapshot: before.scopedForRestoration(after: mutation.snapshot), summary: "crash", retentionDays: 1)
            #expect(!DrawingStorage.exists(fileName: name))
            #expect(batch.interrupted == true)
            _ = try await DataStorePersistenceActor(storeURL: store.storeURL).loadSnapshot()
            #expect(DrawingStorage.data(for: name) == data)
            #expect(StorageCleanupTrashStore.purgeExpiredBatches(now: .distantFuture) == 0)
            let replacement = Data([0, 1])
            try replacement.write(to: original)
            _ = try await DataStorePersistenceActor(storeURL: store.storeURL).loadSnapshot()
            #expect(DrawingStorage.data(for: name) == replacement)
            mutation.apply(to: store)
            try await store.flushSaveOrThrow()
            try FileManager.default.removeItem(at: original)
            _ = try await DataStorePersistenceActor(storeURL: store.storeURL).loadSnapshot()
            #expect(!DrawingStorage.exists(fileName: name))
            #expect(StorageCleanupTrashStore.loadBatches().first?.interrupted == true)
        }
    }

    @Test func restoringCADPreservesExactAnchorsWithoutReplacingLaterLocations() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            try? FileManager.default.removeItem(at: dir)
        }
        let project = Project(name: "Anchors", location: "")
        let drawing = ProjectDrawing(projectId: project.id, name: "Plan", fileName: "floor.dwg", fileType: "dwg", version: "V3")
        var reference = ProjectDrawing(projectId: project.id, name: "Detail", fileName: "detail.dxf", fileType: "dxf")
        reference.cadWorkspace = CADWorkspace(references: ["floor.dwg": drawing.id])
        let anchor = CADAnchor(drawingID: drawing.id, version: "V3", location: "(1,2)", x: 1.0000000000123, y: 2)
        var todos = ["keep", "moved", "repinned"].map { SiteTodo(title: $0, projectId: project.id) }
        for index in todos.indices {
            todos[index].cadAnchor = anchor
            todos[index].drawingIssueLocation = anchor.location
        }
        store.replaceProjects([project])
        store.replaceProjectDrawings([drawing, reference])
        store.replaceSiteTodos(todos)
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        store.clearProjectDrawingSourceReferences(projectId: project.id, drawingFileExtensions: ["dwg"])
        #expect(store.siteTodos.allSatisfy { $0.cadAnchor == nil })
        let scoped = try before.scopedForRestoration(after: store)
        var updated = store.siteTodos
        updated[0].title = "later title"
        updated[1].drawingIssueLocation = "(3,4)"
        updated[2].cadAnchor = CADAnchor(drawingID: reference.id, version: "V1", location: "(1,2)", x: 1, y: 2)
        store.replaceSiteTodos(updated)
        try JSONDecoder().decode(StorageCleanupUndoSnapshot.self, from: JSONEncoder().encode(scoped)).restore(into: store)
        #expect(store.siteTodos[0].title == "later title")
        #expect(store.siteTodos[0].cadAnchor?.x == anchor.x)
        #expect(store.siteTodos[0].cadAnchor?.version == "V3")
        #expect(store.siteTodos[1].cadAnchor == nil)
        #expect(store.siteTodos[2].cadAnchor?.drawingID == reference.id)
        #expect(store.projectDrawings.first { $0.id == reference.id }?.cadWorkspace?.references?["floor.dwg"] == drawing.id)
    }

    @MainActor @Test func invoiceRestoresDrawingAndChangeOrderLinks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            try? FileManager.default.removeItem(at: dir)
        }
        var project = Project(name: "Renovation", location: "", status: .active)
        let invoice = ProjectDocument(projectId: project.id, title: "Invoice", category: .invoice, fileName: "a.pdf")
        project.changeOrders = [ProjectChangeOrder(title: "extra work", documentIDs: [invoice.id])]
        store.replaceProjects([project])
        store.replaceProjectDocuments([invoice])
        store.replaceProjectDrawings([ProjectDrawing(projectId: project.id, name: "plan", fileName: "plan.pdf", fileType: "pdf", linkedDocumentIDs: [invoice.id])])
        let before = StorageCleanupUndoSnapshot.capture(from: store)
        store.clearProjectTicketDocumentReferences(projectId: project.id)
        let delta = try before.scopedForRestoration(after: store)
        try JSONDecoder().decode(StorageCleanupUndoSnapshot.self, from: JSONEncoder().encode(delta)).restore(into: store)
        #expect(store.projectDrawings.first?.linkedDocumentIDs == [invoice.id])
        #expect(store.projects.first?.changeOrders.first?.documentIDs == [invoice.id])
        store.clearProjectTicketDocumentReferences(projectId: project.id)
        before.rollback(into: store)
        #expect(store.projects.first?.changeOrders.first?.documentIDs == [invoice.id])
    }
}
