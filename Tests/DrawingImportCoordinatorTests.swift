import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DrawingImportCoordinatorTests {
    @Test func exhaustedDrawingVersionsAreRejectedWithoutOverflow() {
        let projectID = UUID()
        var drawing = ProjectDrawing(projectId: projectID, name: "平面图", fileName: "plan.pdf", fileType: "pdf", version: "V\(Int.max)")
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: drawing.name, drawings: [drawing]) == nil)
        drawing.version = String(Int.max)
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: drawing.name, drawings: [drawing]) == nil)
        drawing.version = "V9999999999999999999999999999999999999"
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: drawing.name, drawings: [drawing]) == nil)
        drawing.version = "V9"
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: drawing.name, drawings: [drawing]) == "V10")
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: "其他图纸", drawings: [drawing]) == "V1")
        drawing.version = "现场修订"
        #expect(ProjectDetailDrawingHelper.nextDrawingVersion(name: drawing.name, drawings: [drawing]) == "V1")
    }

    @Test func exhaustedDrawingVersionDoesNotReplaceExistingDrawing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("drawing-version-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("平面图.pdf")
        let sourceData = Data("test drawing".utf8)
        try sourceData.write(to: sourceURL)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let projectID = UUID()
        let existing = ProjectDrawing(projectId: projectID, name: "平面图", fileName: "existing.pdf",
                                      fileType: "pdf", version: "V\(Int.max)")
        store.replaceProjects([Project(id: projectID, name: "项目", location: "")])
        store.replaceProjectDrawings([existing])

        let result = FileQuarantineStore.withRootURLForTesting(directory.appendingPathComponent("quarantine")) {
            DrawingImportCoordinator.importDrawings([sourceURL], projectId: projectID, strategy: .createNewVersion,
                                                   store: store, replacementCleanupSummary: "drawing-version-test")
        }
        #expect(result.importedCount == 0)
        #expect(result.failures.count == 1)
        #expect(store.projectDrawings.map(\.id) == [existing.id])
        #expect(store.projectDrawings.first?.isCurrentVersion == true)
        #expect(try Data(contentsOf: sourceURL) == sourceData)
    }

    @Test func unsupportedSingleFileReturnsFailureWithoutAddingDrawing() throws {
        let store = DataStore()
        let projectId = UUID()
        store.replaceProjects([Project(id: projectId, name: "测试项目", location: "")])

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("not-a-drawing-\(UUID().uuidString).txt")
        try Data("not a drawing".utf8).write(to: fileURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let result = DrawingImportCoordinator.importDrawings(
            [fileURL],
            projectId: projectId,
            strategy: .createNewVersion,
            store: store,
            replacementCleanupSummary: "drawingImportCoordinatorTests.unsupported"
        )

        #expect(result.importedCount == 0)
        #expect(result.replacedCount == 0)
        #expect(result.failures.count == 1)
        #expect(result.failures.first?.fileName == fileURL.lastPathComponent)
        #expect(result.operationMessage.contains(fileURL.lastPathComponent))
        #expect(store.projectDrawings.isEmpty)
    }

    @Test func zipWithoutDrawingEntriesReturnsFailureWithoutAddingDrawing() throws {
        let store = DataStore()
        let projectId = UUID()
        store.replaceProjects([Project(id: projectId, name: "测试项目", location: "")])

        let archiveURL = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "drawing-empty-zip")
        var zip = try StreamingZipArchiveWriter(fileURL: archiveURL)
        try zip.addFile(path: "notes/readme.txt", data: Data("no drawings".utf8))
        let finishedURL = try zip.finish()
        defer { try? FileManager.default.removeItem(at: finishedURL) }

        let result = DrawingImportCoordinator.importDrawings(
            [finishedURL],
            projectId: projectId,
            strategy: .createNewVersion,
            store: store,
            replacementCleanupSummary: "drawingImportCoordinatorTests.emptyZip"
        )

        #expect(result.importedCount == 0)
        #expect(result.replacedCount == 0)
        #expect(result.failures.count == 1)
        #expect(result.failures.first?.fileName == finishedURL.lastPathComponent)
        #expect(result.failures.first?.reason.contains("ZIP") == true)
        #expect(result.operationMessage.contains(finishedURL.lastPathComponent))
        #expect(store.projectDrawings.isEmpty)
    }
}

extension DrawingImportCoordinatorTests {
    @MainActor @Test func replacingSameDrawingPreservesReferenceIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("floor.pdf")
        try Data("test".utf8).write(to: source)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer {
            store.cancelScheduledSave()
            try? FileManager.default.removeItem(at: directory)
        }
        let project = Project(name: "A", location: "")
        var first = ProjectDrawing(projectId: project.id, name: "floor", fileName: UUID().uuidString + ".pdf", fileType: "pdf")
        let a = PDFNormalizedPoint(x: 0, y: 0)
        let b = PDFNormalizedPoint(x: 1, y: 1)
        first.pdfWorkspace = PDFBlueprintWorkspace(
            pageScales: [.init(pageIndex: 0, pointA: a, pointB: b, realWorldMeters: 2, pageWidthPoints: 50, pageHeightPoints: 50)],
            strokes: [.init(pageIndex: 0, points: [a, b])]
        )
        store.replaceProjects([project])
        store.replaceProjectDrawings([first])
        let result = DrawingImportCoordinator.importDrawings([source], projectId: project.id, strategy: .replaceSameFormat,
            store: store, replacementCleanupSummary: "test")
        #expect(result.replacedCount == 1)
        #expect(store.projectDrawings.map(\.id) == [first.id])
        let replacement = try #require(store.projectDrawings.first)
        defer { StorageCleanupTrashTestSupport.removeFileIfExists(DrawingStorage.fileURL(for: replacement.fileName)) }
        #expect(replacement.pdfWorkspace == first.pdfWorkspace)
        let pin = PDFBlueprintIssuePin(pageIndex: 0, point: a, todoID: UUID(), title: "Check")
        store.mutateProjectDrawing(id: replacement.id) {
            $0.pdfWorkspace?.issuePins.append(pin)
            $0.linkedTodoIDs.append(pin.todoID)
            $0.issueStatus = .open
        }
        var edit = replacement
        edit.note = "Revision"
        ProjectDetailAssetActions.saveDrawing(edit, store: store)
        #expect(store.projectDrawings.first?.pdfWorkspace?.issuePins == [pin])
        #expect(store.projectDrawings.first?.linkedTodoIDs == [pin.todoID])
        #expect(store.projectDrawings.first?.issueStatus == .open)
        #expect(store.projectDrawings.first?.note == "Revision")
    }
}

extension DrawingImportCoordinatorTests {
    @Test func backgroundBatchPersistsReplacementLinksAndOldVersionFlagTogether() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let project = Project(name: "A", location: "")
        store.replaceProjects([project])
        let urls = ["floor.pdf", "north.pdf", "floor.dwg"].map { directory.appendingPathComponent($0) }
        for url in urls { try Data("test".utf8).write(to: url) }
        defer {
            for drawing in store.projectDrawings {
                StorageCleanupTrashTestSupport.removeFileIfExists(DrawingStorage.fileURL(for: drawing.fileName))
            }
        }
        let cancelled = Task { @MainActor in
            try await DrawingImportCoordinator.importAndSave(urls, projectId: project.id, strategy: .createNewVersion,
                store: store, replacementCleanupSummary: "test", progress: { _, _ in }, committing: {})
        }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
        #expect(store.projectDrawings.isEmpty)
        let imported = try await DrawingImportCoordinator.importAndSave(urls, projectId: project.id,
            strategy: .createNewVersion, store: store, replacementCleanupSummary: "test", progress: { _, _ in }, committing: {})
        #expect(imported.importedCount == 3)
        let first = try #require(store.projectDrawings.first)
        #expect(!first.isCurrentVersion)
        let link = UUID()
        store.mutateProjectDrawing(id: first.id) { $0.linkedDocumentIDs = [link] }
        let result = try await DrawingImportCoordinator.importAndSave([urls[0]], projectId: project.id,
            strategy: .replaceSameFormat, store: store, replacementCleanupSummary: "test", progress: { _, _ in }, committing: {})
        #expect(result.replacedCount == 1)
        let restored = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: store.storeURL))
        #expect(restored.projectDrawings.count == 3)
        let new = try #require(restored.projectDrawings.first { $0.id == first.id })
        #expect(new.linkedDocumentIDs == [link] && !new.isCurrentVersion && new.fileName != first.fileName)
        #expect(DrawingStorage.exists(fileName: new.fileName))
        #expect(!DrawingStorage.exists(fileName: first.fileName))
    }
}

extension DrawingImportCoordinatorTests {
    @Test @MainActor func reportedFailureAfterWriteCompensatesBeforeDroppingStagedOriginal() async throws {
        enum Injected: Error { case afterWrite }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Import", location: "")
        store.appendProject(project)
        let file = root.appendingPathComponent("test.pdf")
        try Data("test".utf8).write(to: file)
        try await store.flushSaveOrThrow()
        var generated: String?
        do {
            _ = try await DrawingImportCoordinator.importAndSave([file], projectId: project.id,
                strategy: .createNewVersion, store: store, replacementCleanupSummary: "test",
                persist: {
                    generated = store.projectDrawings.first?.fileName
                    try await store.flushSaveOrThrow()
                    throw Injected.afterWrite
                }, progress: { _, _ in }, committing: {})
            Issue.record("Expected the injected failure")
        } catch Injected.afterWrite {}
        let name = try #require(generated)
        #expect(store.projectDrawings.isEmpty)
        let reopened = DataStore(storageDirectory: root)
        await reopened.awaitInitialLoad()
        #expect(reopened.projectDrawings.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: DrawingStorage.fileURL(for: name).path))
        #expect(try Data(contentsOf: file) == Data("test".utf8))
    }
}
