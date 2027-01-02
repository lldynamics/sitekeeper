import Testing
import Foundation
import AVFoundation
import UIKit
import PDFKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct QuickNoteImportTests {

    // 干净安装首次导入 — 目录不存在时应自动创建
    @Test func freshInstallDirectoryCreatedOnFileImport() throws {
        // 先删除附件目录模拟干净安装
        QuickNoteAttachmentStorage.clearAttachmentsDirectory()

        let tmpDir = FileManager.default.temporaryDirectory
        let source = tmpDir.appendingPathComponent("test_import_\(UUID().uuidString).txt")
        try "hello world".write(to: source, atomically: true, encoding: .utf8)

        let attachment = try QuickNoteAttachmentStorage.importFileOrThrow(from: source)
        #expect(!attachment.fileName.isEmpty)
        #expect(attachment.attachmentKind == .file)
        #expect(attachment.originalName == source.lastPathComponent)

        // 验证文件确实存在
        let targetURL = QuickNoteAttachmentStorage.fileURL(for: attachment.fileName)
        #expect(FileManager.default.fileExists(atPath: targetURL.path))
    }

    @Test func freshInstallDirectoryCreatedOnVideoImport() async throws {
        QuickNoteAttachmentStorage.clearAttachmentsDirectory()

        let tmpDir = FileManager.default.temporaryDirectory
        let source = tmpDir.appendingPathComponent("test_video_\(UUID().uuidString).mov")
        try Data([0x00, 0x01, 0x02]).write(to: source)

        let result = try await QuickNoteAttachmentStorage.importVideoOrThrow(from: source)
        #expect(!result.fileName.isEmpty)
        #expect(result.originalName == source.lastPathComponent)

        let targetURL = QuickNoteAttachmentStorage.fileURL(for: result.fileName)
        #expect(FileManager.default.fileExists(atPath: targetURL.path))
    }

    // 重复导入不冲突
    @Test func duplicateImportCreatesUniqueFiles() throws {
        QuickNoteAttachmentStorage.clearAttachmentsDirectory()

        let tmpDir = FileManager.default.temporaryDirectory
        let source = tmpDir.appendingPathComponent("test_dup_\(UUID().uuidString).txt")
        try "content".write(to: source, atomically: true, encoding: .utf8)

        let a1 = try QuickNoteAttachmentStorage.importFileOrThrow(from: source)
        let a2 = try QuickNoteAttachmentStorage.importFileOrThrow(from: source)

        #expect(a1.fileName != a2.fileName)
        #expect(a1.originalName == a2.originalName)

        let u1 = QuickNoteAttachmentStorage.fileURL(for: a1.fileName)
        let u2 = QuickNoteAttachmentStorage.fileURL(for: a2.fileName)
        #expect(u1 != u2)
        #expect(FileManager.default.fileExists(atPath: u1.path))
        #expect(FileManager.default.fileExists(atPath: u2.path))
    }

    @Test func quickNoteRemovalDefersAttachmentDeletionUntilCommit() throws {
        QuickNoteAttachmentStorage.clearAttachmentsDirectory()
        defer { QuickNoteAttachmentStorage.clearAttachmentsDirectory() }

        let fileName = try QuickNoteAttachmentStorage.saveDataOrThrow(
            Data([0x01, 0x02, 0x03]),
            fileName: "delete-deferred-\(UUID().uuidString).bin"
        )
        let attachment = QuickNoteAttachment(kind: .file, fileName: fileName)
        let note = QuickNote(title: "待删除", attachments: [attachment])
        let store = DataStore()
        store.clearAllBusinessData(deleteStoredFiles: false)
        store.replaceQuickNotes([note])

        let deletion = store.removeQuickNotes(
            ids: Set([note.id]),
            deferredFileCleanup: DataStoreDeferredFileCleanup.quickNoteAttachments(
                [attachment],
                summary: "quickNote.attachments"
            )
        )

        #expect(store.quickNotes.isEmpty)
        #expect(QuickNoteAttachmentStorage.exists(fileName: fileName))
        #expect(deletion.restoredItems(current: store.quickNotes, id: \.id).map(\.id) == [note.id])

        deletion.performDeferredFileCleanup()
        #expect(!QuickNoteAttachmentStorage.exists(fileName: fileName))
    }

    @Test func quickNoteAttachmentThrowingCleanupDeletesFile() throws {
        QuickNoteAttachmentStorage.clearAttachmentsDirectory()
        defer { QuickNoteAttachmentStorage.clearAttachmentsDirectory() }

        let fileName = try QuickNoteAttachmentStorage.saveDataOrThrow(
            Data([0x0D, 0x0E, 0x0F]),
            fileName: "quick-note-throwing-cleanup-\(UUID().uuidString).bin"
        )
        #expect(QuickNoteAttachmentStorage.exists(fileName: fileName))

        try DataStoreDeferredFileCleanup.deleteQuickNoteAttachmentFilesOrThrow(
            [fileName],
            summary: "quickNoteImportTests.throwingCleanup"
        )

        #expect(!QuickNoteAttachmentStorage.exists(fileName: fileName))
    }
}

// MARK: - Audio sessions and recording failures

extension QuickNoteImportTests {
    @Test func audioRecorderRejectsDeniedMicrophonePermission() async {
        let session = FakeQuickNoteAudioSession()
        session.permissionAllowed = false
        let recorderFactory = FakeQuickNoteAudioRecorderFactory()
        let fileStore = FakeQuickNoteAudioFileStore()
        let recorder = QuickNoteAudioRecorder(
            session: session,
            recorderFactory: recorderFactory,
            fileStore: fileStore
        )

        do {
            _ = try await recorder.toggleRecording()
            Issue.record("拒绝麦克风权限时不应开始录音")
        } catch QuickNoteAudioRecorderError.permissionDenied {
            #expect(!recorder.isRecording)
            #expect(session.permissionRequestCount == 1)
            #expect(session.configureCount == 0)
            #expect(recorderFactory.makeCount == 0)
            #expect(fileStore.preparedURLs.isEmpty)
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    @Test func audioRecorderStopsWhenInputIsUnavailable() async {
        let session = FakeQuickNoteAudioSession()
        session.inputAvailable = false
        let recorderFactory = FakeQuickNoteAudioRecorderFactory()
        let fileStore = FakeQuickNoteAudioFileStore()
        let recorder = QuickNoteAudioRecorder(
            session: session,
            recorderFactory: recorderFactory,
            fileStore: fileStore
        )

        do {
            _ = try await recorder.toggleRecording()
            Issue.record("没有音频输入时不应开始录音")
        } catch QuickNoteAudioRecorderError.inputUnavailable {
            #expect(!recorder.isRecording)
            #expect(session.configureCount == 1)
            #expect(session.deactivateCount == 1)
            #expect(recorderFactory.makeCount == 0)
            #expect(fileStore.preparedURLs.isEmpty)
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    @Test func audioRecorderCleansTemporaryFileWhenStartFails() async {
        let session = FakeQuickNoteAudioSession()
        let fakeRecording = FakeQuickNoteAudioRecording()
        fakeRecording.recordResult = false
        let recorderFactory = FakeQuickNoteAudioRecorderFactory(recording: fakeRecording)
        let fileStore = FakeQuickNoteAudioFileStore(fileName: "failed-recording.m4a")
        let recorder = QuickNoteAudioRecorder(
            session: session,
            recorderFactory: recorderFactory,
            fileStore: fileStore
        )

        do {
            _ = try await recorder.toggleRecording()
            Issue.record("录音启动失败时不应进入录音状态")
        } catch QuickNoteAudioRecorderError.startFailed {
            #expect(!recorder.isRecording)
            #expect(session.deactivateCount == 1)
            #expect(fakeRecording.prepareCount == 1)
            #expect(fakeRecording.recordCount == 1)
            #expect(fakeRecording.stopCount == 0)
            #expect(fileStore.deletedRecordings.map { $0.fileName } == ["failed-recording.m4a"])
            #expect(fileStore.deletedRecordings.first?.summary == "quickNoteAudioRecorder.failedRecording")
        } catch {
            Issue.record("收到意外错误：\(error.localizedDescription)")
        }
    }

    @Test func audioRecorderStopReturnsAudioAttachment() async throws {
        let session = FakeQuickNoteAudioSession()
        let fakeRecording = FakeQuickNoteAudioRecording()
        fakeRecording.currentTime = 8.25
        let recorderFactory = FakeQuickNoteAudioRecorderFactory(recording: fakeRecording)
        let fileStore = FakeQuickNoteAudioFileStore(fileName: "site-voice-note.m4a")
        let recorder = QuickNoteAudioRecorder(
            session: session,
            recorderFactory: recorderFactory,
            fileStore: fileStore
        )

        let firstToggle = try await recorder.toggleRecording()
        #expect(firstToggle == nil)
        #expect(recorder.isRecording)
        #expect(fakeRecording.isMeteringEnabled)
        #expect(fakeRecording.prepareCount == 1)
        #expect(fakeRecording.recordCount == 1)

        let stoppedAttachment = try await recorder.toggleRecording()
        let attachment = try #require(stoppedAttachment)
        #expect(!recorder.isRecording)
        #expect(attachment.attachmentKind == .audio)
        #expect(attachment.fileName == "site-voice-note.m4a")
        #expect(attachment.durationSeconds == Optional(8.25))
        #expect(fakeRecording.stopCount == 1)
        #expect(session.deactivateCount == 1)
        #expect(fileStore.deletedRecordings.isEmpty)
    }
}

private final class FakeQuickNoteAudioSession: QuickNoteAudioSessionControlling {
    var permissionAllowed = true
    var inputAvailable = true
    var configureError: Error?
    private(set) var permissionRequestCount = 0
    private(set) var configureCount = 0
    private(set) var deactivateCount = 0

    var isInputAvailable: Bool {
        inputAvailable
    }

    func requestRecordPermission() async -> Bool {
        permissionRequestCount += 1
        return permissionAllowed
    }

    func configureForRecording() throws {
        configureCount += 1
        if let configureError {
            throw configureError
        }
    }

    func deactivateAfterRecording() {
        deactivateCount += 1
    }
}

private final class FakeQuickNoteAudioRecorderFactory: QuickNoteAudioRecorderCreating {
    var makeError: Error?
    private let recording: FakeQuickNoteAudioRecording
    private(set) var makeCount = 0
    private(set) var requestedURL: URL?
    private(set) var requestedSettings: [String: Any] = [:]

    init(recording: FakeQuickNoteAudioRecording = FakeQuickNoteAudioRecording()) {
        self.recording = recording
    }

    func makeRecorder(url: URL, settings: [String: Any]) throws -> any QuickNoteAudioRecording {
        makeCount += 1
        requestedURL = url
        requestedSettings = settings
        if let makeError {
            throw makeError
        }
        return recording
    }
}

private final class FakeQuickNoteAudioRecording: QuickNoteAudioRecording {
    var isMeteringEnabled = false
    var currentTime: TimeInterval = 0
    var prepareResult = true
    var recordResult = true
    private(set) var prepareCount = 0
    private(set) var recordCount = 0
    private(set) var stopCount = 0

    func prepareToRecord() -> Bool {
        prepareCount += 1
        return prepareResult
    }

    func record() -> Bool {
        recordCount += 1
        return recordResult
    }

    func stop() {
        stopCount += 1
    }
}

private final class FakeQuickNoteAudioFileStore: QuickNoteAudioRecordingFileStoring {
    let fileName: String
    var prepareError: Error?
    private(set) var preparedURLs: [URL] = []
    private(set) var deletedRecordings: [(fileName: String, summary: String)] = []

    init(fileName: String = "quick-note-audio-test.m4a") {
        self.fileName = fileName
    }

    func makeFileName(extension ext: String) -> String {
        fileName
    }

    func fileURL(for fileName: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    }

    func prepareDirectory(for recordingURL: URL) throws {
        preparedURLs.append(recordingURL)
        if let prepareError {
            throw prepareError
        }
    }

    func deleteRecording(fileName: String, summary: String) {
        deletedRecordings.append((fileName, summary))
    }
}

extension QuickNoteImportTests {
    @Test func recorderOwnershipExpiresAndStaleCleanupCannotClearNextOwner() throws {
        let coordinator = QuickNoteAudioPlaybackCoordinator()
        var owner: NSObject? = NSObject()
        let oldID = UUID()
        coordinator.registerActiveRecorder(owner: try #require(owner), id: oldID) {}
        #expect(coordinator.hasActiveRecorder)
        owner = nil
        #expect(!coordinator.hasActiveRecorder)
        let newOwner = NSObject()
        let newID = UUID()
        coordinator.registerActiveRecorder(owner: newOwner, id: newID) {}
        withExtendedLifetime(newOwner) {
            #expect(!coordinator.clearActiveRecorder(id: oldID))
            #expect(coordinator.hasActiveRecorder)
            #expect(coordinator.clearActiveRecorder(id: newID))
            #expect(!coordinator.hasActiveRecorder)
        }
    }

    @Test func recordingResourcesReadFreshSizesFromSameURL() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([0]).write(to: url)
        let initial = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(initial == 1)
        try Data(repeating: 1, count: 4096).write(to: url)
        let latest = try QuickNoteAudioRecorder.recordingResources(at: url)
        #expect(latest.fileSize == 4096)
    }

    @Test func quickNoteAmountsKeepGroupingAndDoNotParseNumericSuffixes() {
        let grouped = QuickNoteSmartParser.parse("收到甲方回款1,250,500元,采购水泥50袋")
        #expect(grouped.financial?.amountText == "1250500")
        #expect(grouped.financial?.direction == .income)
        #expect(QuickNoteSmartParser.parse("支付1.2345万").financial?.amountText == "12345")
        #expect(QuickNoteSmartParser.parse("收款¥1,234.5678").financial?.amountText == "1234.5678")
        for invalid in ["1.23456万元", "12,34元", "¥12,345,67", "-3500元", String(repeating: "9", count: 45) + "万"] {
            #expect(QuickNoteSmartParser.parse(invalid).financial == nil)
        }
        #expect(QuickNoteSmartParser.parse("付给老李3500块钱，给小王500块").materials.isEmpty)
        #expect(QuickNoteSmartParser.parse("采购瓷砖30块").materials.first?.quantityText == "30")
        let contact = ProjectContact(projectId: UUID(), name: "张三", role: .team)
        #expect(QuickNoteSmartParser.parse("张三5个", contacts: [contact]).materials.isEmpty)
    }

    @Test func quickNotePDFPaginatesOneContinuousParagraphAndRejectsMissingImages() throws {
        let text = String(repeating: "施工记录", count: 1300) + "\nENDOFNOTE"
        let result = try #require(QuickNoteEditSheet.makeProjectDocumentPDF(projectName: nil, text: text, imageNames: []))
        let document = try #require(PDFDocument(data: result.data))
        #expect(document.pageCount > 1)
        #expect(document.pageCount == result.pageCount)
        #expect(document.page(at: document.pageCount - 1)?.string?.contains("ENDOFNOTE") == true)
        let missing = QuickNoteEditSheet.makeProjectDocumentPDF(projectName: nil, text: "note", imageNames: ["\(UUID()).jpg"])
        #expect(missing == nil)
    }

    @Test func failedConversionOnlyRollsBackItsOwnUnchangedInsert() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave() }
        let project = Project(name: "Site", location: "A")
        let note = QuickNote(title: "Visit", projectId: project.id)
        store.replaceProjects([project])
        store.replaceQuickNotes([note])
        let first = SiteTodo(title: "First", projectId: project.id)
        let second = SiteTodo(title: "Second", projectId: project.id)
        let other = SiteTodo(title: "Unrelated", projectId: project.id)
        do {
            try await store.commitQuickNoteConversion(
                [first, second], noteID: note.id, projectID: project.id, current: { store.siteTodos },
                append: store.appendSiteTodo, remove: store.rollbackUnlinkedSiteTodoInserts,
                persist: {
                    var edited = second
                    edited.title = "New title"
                    store.updateSiteTodo(edited)
                    store.appendSiteTodo(other)
                    throw CocoaError(.fileWriteOutOfSpace)
                }
            )
            Issue.record("Failed persistence must throw")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteOutOfSpace)
        }
        #expect(Set(store.siteTodos.map(\.id)) == [second.id, other.id])
        #expect(store.siteTodos.first(where: { $0.id == second.id })?.title == "New title")
    }

    @Test func riskTodoBatchDeduplicatesAndPreservesConcurrentEdits() {
        let marker = "\n[dashboard-risk:backup-overdue]"
        let global = SiteTodo(title: "backup", note: "note" + marker)
        let project = SiteTodo(title: "project", note: "project" + marker, projectId: UUID())
        let pending = DashboardRiskTodoBatch.pending([global, project, project], existing: [global])
        #expect(pending.map(\.id) == [project.id])
        var edited = project
        edited.title = "edited"
        let rollback = DashboardRiskTodoBatch.rollbackIDs([global, project], current: [global, edited])
        #expect(rollback == [global.id])
    }

    @Test func failedTodoInsertsPreserveNewDrawingLinksAndIndependentPDFPins() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        defer { store.cancelScheduledSave() }
        let project = Project(name: "Site", location: "A")
        store.replaceProjects([project])
        let linked = SiteTodo(title: "Linked", projectId: project.id)
        let pinned = SiteTodo(title: "Pinned", projectId: project.id)
        let batch = [linked, pinned, SiteTodo(title: "Unlinked", projectId: project.id)]
        store.replaceSiteTodos(batch)
        var drawing = ProjectDrawing(projectId: project.id, name: "A", fileName: "a.pdf", fileType: "pdf", linkedTodoIDs: [linked.id])
        let pin = PDFBlueprintIssuePin(pageIndex: 0, point: PDFNormalizedPoint(x: 0.5, y: 0.5), todoID: pinned.id)
        drawing.pdfWorkspace = PDFBlueprintWorkspace(issuePins: [pin])
        store.appendProjectDrawing(drawing)
        store.rollbackUnlinkedSiteTodoInserts(ids: DashboardRiskTodoBatch.rollbackIDs(batch, current: store.siteTodos))
        #expect(Set(store.siteTodos.map(\.id)) == [linked.id, pinned.id])
        #expect(store.projectDrawings.first?.linkedTodoIDs == [linked.id])
        #expect(store.projectDrawings.first?.pdfWorkspace?.issuePins == [pin])
    }
}
