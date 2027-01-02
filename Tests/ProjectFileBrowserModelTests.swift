import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct ProjectFileBrowserModelTests {
    @Test func fileSearchPaginatesDistinctResultsAndResets() async throws {
        let project = Project(name: "Test", location: "")
        let documents = (0..<61).map { index in
            ProjectDocument(projectId: project.id, title: "Evidence \(index)", fileName: "doc-\(index).pdf")
        }
        let data = try ProjectFilePreparedData.build(ProjectFileBrowserSnapshot(
            projects: [project], filesByProject: [project.id: .init(documents: documents + [documents[0]])]
        ))
        let ids = try await data.searchIndex.search(keyword: "Evidence")
        #expect(ids.count == 61)
        #expect(Set(ids).count == 61)
        var page = ProjectFileSearchPage()
        #expect(ids.prefix(page.limit).count == 30)
        page.showMore(total: ids.count)
        #expect(ids.prefix(page.limit).count == 60)
        page.showMore(total: ids.count)
        #expect(Array(ids.prefix(page.limit)) == ids)
        page.reset()
        #expect(page.limit == 30)
    }

    @Test func repeatedGraphemesKeepSinglePostingAndStableFileOrder() async throws {
        let date = Date(timeIntervalSince1970: 1000)
        let index = try ProjectFileSearchIndexService(rows: [
            .init(id: "a", searchableText: "重复重复 👩‍🔧图纸 Café", sortDate: date),
            .init(id: "b", searchableText: "重复重复 👩‍🔧图纸 cafe", sortDate: date),
            .init(id: "c", searchableText: "重复 复重", sortDate: date)
        ])
        for term in ["重复重复", "👩‍🔧图", " CAFÉ ", "图"] {
            let matches = try await index.search(keyword: term)
            #expect(matches == ["a", "b"])
        }
        let partial = try await index.search(keyword: "重复")
        #expect(partial == ["a", "b", "c"])
    }

    @Test func filenameSearchKeepsItsProjectWhenChangingCategory() {
        let project = UUID()
        let unrelated = UUID()
        #expect(ProjectFileBrowserSelection.projectID(current: project, projectMatches: [], fileMatches: [project]) == project)
        #expect(ProjectFileBrowserSelection.projectID(current: project, projectMatches: [unrelated], fileMatches: [project]) == project)
        #expect(ProjectFileBrowserSelection.projectID(current: project, projectMatches: [unrelated], fileMatches: []) == unrelated)
        #expect(ProjectFileBrowserSelection.projectID(current: project, projectMatches: [], fileMatches: []) == nil)
    }

    @Test func realFilePreparationRunsOffMainAndMatchesSynchronousCollection() async throws {
        let files = try ProjectFileBrowserTestFiles()
        defer { files.remove() }
        let model = ProjectFileBrowserModel { snapshot in
            #expect(!Thread.isMainThread)
            return try ProjectFilePreparedData.build(snapshot)
        }
        await model.refresh(snapshot: files.snapshot, signature: 1, keyword: "Acceptance", debounce: .zero)
        let data = try #require(model.data(for: 1))
        let records = try #require(files.snapshot.filesByProject[files.project.id])
        for category in ProjectFileCategory.allCases {
            let expected = ProjectFileCollector.items(in: records, category: category)
            let actual = data.items(for: files.project.id, category: category)
            #expect(Set(actual.map(\.id)) == Set(expected.map(\.id)))
            for item in actual {
                let original = try #require(expected.first { $0.id == item.id })
                #expect(item.title == original.title && item.url == original.url)
                #expect(item.exists == original.exists && item.size == original.size)
                #expect(item.sortDate == original.sortDate && item.documentStatus == original.documentStatus)
                #expect(item.documentLedgerIssueCount == original.documentLedgerIssueCount)
            }
        }
        #expect(model.resultIDs.count == files.documents.count)
        #expect(data.items(for: files.project.id, health: .missing).count == 1)
        #expect(data.items(for: files.project.id, health: .returnedDocuments).count == 1)
        #expect(data.inspections.first?.missingFiles.count == 1)
        #expect(data.items(for: files.project.id, category: .drawings).first?.size == 7)
    }

    @Test func cacheReusesPreparedFilesUntilVersionChangesIncludingEmptyResults() async throws {
        let files = try ProjectFileBrowserTestFiles()
        defer { files.remove() }
        let count = FilePreparationProbe()
        let model = ProjectFileBrowserModel { snapshot in
            count.markStarted()
            return try ProjectFilePreparedData.build(snapshot)
        }
        await model.refresh(snapshot: files.snapshot, signature: 1, keyword: "Acceptance", debounce: .zero)
        let first = try #require(model.data(for: 1))
        let removed = try #require(first.items(for: files.project.id, category: .drawings).first)
        try FileManager.default.removeItem(at: removed.url)
        await model.refresh(snapshot: files.snapshot, signature: 1, keyword: "不存在", debounce: .zero)
        #expect(count.starts == 1)
        #expect(model.resultIDs.isEmpty)
        #expect(model.data(for: 1)?.items(for: files.project.id, category: .drawings).first?.exists == true)
        await model.refresh(snapshot: files.snapshot, signature: 2, keyword: "", debounce: .zero)
        #expect(count.starts == 2)
        #expect(model.data(for: 1) == nil)
        #expect(model.data(for: 2)?.items(for: files.project.id, category: .drawings).first?.exists == false)

        let empty = ProjectFileBrowserSnapshot(projects: [], filesByProject: [:])
        await model.refresh(snapshot: empty, signature: 3, keyword: "", debounce: .zero)
        await model.refresh(snapshot: empty, signature: 3, keyword: "again", debounce: .zero)
        #expect(count.starts == 3)
        #expect(model.data(for: 3)?.resultsByID.isEmpty == true)
    }

    @Test func modelSnapshotDoesNotReadLaterStoreMutations() async throws {
        let store = ProjectStore()
        let project = Project(name: "Original", location: "")
        store.setProjects([project])
        store.setProjectDocuments([ProjectDocument(projectId: project.id, title: "Acceptance", fileName: "missing.pdf")])
        let snapshot = ProjectFileBrowserSnapshot(projectStore: store)
        let signature = store.fileSearchVersion
        store.setProjects([])
        store.setProjectDocuments([])
        let model = ProjectFileBrowserModel()
        await model.refresh(snapshot: snapshot, signature: signature, keyword: "Acceptance", debounce: .zero)
        #expect(model.resultIDs.count == 1)
        #expect(model.prepared?.resultsByID.values.first?.project.name == "Original")
        await model.refresh(snapshot: ProjectFileBrowserSnapshot(projectStore: store),
                            signature: store.fileSearchVersion, keyword: "Acceptance", debounce: .zero)
        #expect(model.resultIDs.isEmpty)
    }

    @Test func cancelledPreparationNeverPublishesPartialFiles() async throws {
        let gate = FilePreparationProbe()
        let snapshot = ProjectFileBrowserSnapshot(projects: [], filesByProject: [:])
        let model = ProjectFileBrowserModel { snapshot in
            gate.markStarted()
            try gate.waitForRelease()
            return try ProjectFilePreparedData.build(snapshot)
        }
        let request = Task { await model.refresh(snapshot: snapshot, signature: 1, keyword: "", debounce: .zero) }
        defer { gate.release()
        request.cancel() }
        try await waitForStart(gate)
        request.cancel()
        gate.release()
        await request.value
        #expect(model.prepared == nil && model.loadedSignature == nil)
        #expect(!model.isPreparing && !model.isSearching)
    }

    @Test func slowerOldVersionCannotOverwriteNewerFiles() async throws {
        let gate = FilePreparationProbe()
        let old = Project(name: "Old", location: "")
        let new = Project(name: "New", location: "")
        let model = ProjectFileBrowserModel { snapshot in
            if snapshot.projects.first?.id == old.id {
                gate.markStarted()
                try gate.waitForRelease()
            }
            return try ProjectFilePreparedData.build(snapshot)
        }
        let earlier = Task {
            await model.refresh(snapshot: .init(projects: [old], filesByProject: [:]),
                                signature: 1, keyword: "Old", debounce: .zero)
        }
        defer { gate.release()
        earlier.cancel() }
        try await waitForStart(gate)
        await model.refresh(snapshot: .init(projects: [new], filesByProject: [:]),
                            signature: 2, keyword: "New", debounce: .zero)
        gate.release()
        await earlier.value
        #expect(model.loadedSignature == 2 && model.keyword == "New")
        #expect(model.prepared?.inspections.map(\.project.id) == [new.id])
    }

    private func waitForStart(_ gate: FilePreparationProbe) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while gate.starts == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(gate.starts > 0)
    }
}

private final class FilePreparationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var count = 0

    var starts: Int { lock.withLock { count } }
    func markStarted() { lock.withLock { count += 1 } }
    func release() { semaphore.signal() }
    func waitForRelease() throws {
        guard semaphore.wait(timeout: .now() + 3) == .success else { throw CancellationError() }
    }
}

final class ProjectFileBrowserTestFiles {
    let project = Project(name: "File Test Site", location: "")
    private(set) var documents: [ProjectDocument] = []
    private var fileURLs: [URL] = []
    private var records = ProjectFileCollectionSnapshot()

    var snapshot: ProjectFileBrowserSnapshot {
        .init(projects: [project], filesByProject: [project.id: records])
    }

    init(documentCount: Int = 3) throws {
        let prefix = UUID().uuidString
        do {
            for index in 0..<documentCount {
                let name = "\(prefix)-\(index).pdf"
                if index != documentCount - 1 {
                    try write(ProjectDocumentStorage.fileURL(for: name), size: 64)
                }
                documents.append(ProjectDocument(
                    projectId: project.id, title: "Acceptance \(index)", fileName: name,
                    submissionStatus: index == documentCount - 1 ? .returned : .archived,
                    createdAt: BusinessDateValue(legacyText: "2026-10-15 10:00")
                ))
            }
            records.documents = documents
            try addOtherCategories(prefix: prefix)
        } catch {
            remove()
            throw error
        }
    }

    func remove() {
        for url in fileURLs { try? FileManager.default.removeItem(at: url) }
    }

    private func write(_ url: URL, size: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: size).write(to: url)
        fileURLs.append(url)
    }

    private func addOtherCategories(prefix: String) throws {
        let drawing = "\(prefix)-drawing.pdf"
        let photo = "\(prefix)-photo.jpg"
        let attachment = "\(prefix)-attachment.bin"
        try write(DrawingStorage.fileURL(for: drawing), size: 7)
        try write(PhotoStorage.fileURL(for: photo), size: 5)
        try write(QuickNoteAttachmentStorage.fileURL(for: attachment), size: 9)
        records.drawings = [ProjectDrawing(projectId: project.id, name: "Drawing", fileName: drawing, fileType: "pdf")]
        records.logs = [DailyLog(date: BusinessDateValue(legacyText: "2026-10-15"), weather: "", content: "", workers: NumericInputSupport.quantity("1"), photoFileName: photo, projectId: project.id)]
        records.todos = [SiteTodo(title: "Rectification", rectificationBeforePhotoFileName: photo, projectId: project.id)]
        records.quickNotes = [QuickNote(projectId: project.id, attachments: [.init(kind: .file, fileName: attachment)])]
    }
}

extension ProjectFileBrowserModelTests {
    @Test func fileScansRespectCategoryAndReuseMetadataForInspection() async throws {
        let fixture = try ProjectFileBrowserTestFiles()
        defer { fixture.remove() }
        let records = try #require(fixture.snapshot.filesByProject[fixture.project.id])
        let key = ProjectFileScanKey(projectID: fixture.project.id, version: 1, category: .documents)
        let scan = try await ProjectFileScan.load(records, key: key)
        #expect(scan.key == key)
        #expect(scan.items.count == fixture.documents.count)
        #expect(scan.items.allSatisfy { $0.category == .documents })
        var availability = ProjectFileAvailability()
        for item in scan.items { availability.insert(item) }
        fixture.remove()
        let inspection = ProjectDocumentDeliveryInspection(
            project: fixture.project, documents: records.documents, drawings: [], logs: [], quickNotes: [],
            available: availability
        )
        #expect(inspection.missingFiles.count == 1)
    }

    @Test func logQueryNormalizesReversedDaysAndKeepsPreviousVisibleResults() async {
        let first = BusinessDateValue(legacyText: "2026-06-09")
        let last = BusinessDateValue(legacyText: "2026-06-10")
        let logs = [
            DailyLog(date: first, weather: "", content: "Earlier", workers: 1),
            DailyLog(date: last, weather: "", content: "Later", workers: 1)
        ]
        let request = DailyLogQuery(logsVersion: 1, methodsVersion: 1, keyword: "", project: nil,
                                    start: last.date(), end: first.date(), calendar: .current, locale: .current)
        #expect(request.matching(logs, titles: [:]).map(\.id) == logs.map(\.id))
        let model = DailyLogQueryModel()
        await model.refresh(request, logs: logs, titles: [:])
        let updated = DailyLogQuery(logsVersion: 2, methodsVersion: 1, keyword: "", project: nil,
                                    start: last.date(), end: first.date(), calendar: .current, locale: .current)
        let visible = model.display(updated, logs: [logs[1]], methods: [])
        #expect(visible.logs.map(\.id) == [logs[1].id])
    }

    @Test func photoWallBatchEditsOnlySelectedVisiblePhotos() throws {
        let first = UUID()
        let second = UUID()
        let visible = LogPhoto(fileName: "shared.jpg")
        let otherTag = LogPhoto(fileName: visible.fileName, tag: .hiddenWork)
        var logs = [
            DailyLog(date: .today(), weather: "", content: "", workers: 1,
                     photos: [LogPhoto(fileName: visible.fileName)], projectId: first),
            DailyLog(date: .today(), weather: "", content: "", workers: 1, photoFileName: "legacy.jpg",
                     photos: [visible, otherTag, LogPhoto(fileName: "unchecked.jpg")], projectId: second)
        ]
        let model = DailyLogQueryModel()
        let request = DailyLogQuery(logsVersion: 1, methodsVersion: 1, keyword: "", project: second,
                                    start: nil, end: nil, calendar: .current, locale: .current)
        let all = DailyLogResults(logs, titles: [:]).photos
        let keys = Set(all.filter { $0.photo.fileName != "unchecked.jpg" }.map(\.selectionKey))
        let legacy = try #require(all.first { $0.photo.fileName == "legacy.jpg" })
        _ = model.display(request, logs: [logs[1]], methods: [])
        let selection = model.selectedPhotos(for: request, tag: .general, keys: keys)
        #expect(selection.map(\.id) == [legacy.id, visible.id])
        let changed = PhotoWallItem.apply(.materialArrival, to: selection, in: &logs)
        #expect(changed)
        #expect(logs[0].photos.map(\.tag) == [.general])
        #expect(logs[1].photos.map(\.tag) == [.materialArrival, .hiddenWork, .general, .materialArrival])
        #expect(logs[1].photos.last?.id == legacy.id)
        let repeated = PhotoWallItem.apply(.materialArrival, to: selection, in: &logs)
        #expect(!repeated)
    }

    @Test func photoWallRejectsPreviousResultsWhileFiltering() async {
        let day = BusinessDateValue(legacyText: "2026-06-09")
        let logs = [DailyLog(date: day, weather: "", content: "Earlier", workers: 1, photoFileName: "a.jpg")]
        let model = DailyLogQueryModel()
        let all = DailyLogQuery(logsVersion: 1, methodsVersion: 1, keyword: "", project: nil,
                                start: nil, end: nil, calendar: .current, locale: .current)
        let keys = Set(model.display(all, logs: logs, methods: []).photos.map(\.selectionKey))
        let search = DailyLogQuery(logsVersion: 1, methodsVersion: 1, keyword: "Later", project: nil,
                                   start: day.date(), end: day.date(), calendar: .current, locale: .current)
        #expect(model.display(search, logs: logs, methods: []).photos.count == 1)
        #expect(model.selectedPhotos(for: search, tag: nil, keys: keys).isEmpty)
        await model.refresh(search, logs: logs, titles: [:])
        #expect(model.editableResults(for: search)?.photos.isEmpty == true)
        #expect(model.selectedPhotos(for: search, tag: nil, keys: keys).isEmpty)
    }

    @Test func todoDraftMatchesBaselineOnlyAfterAllEditsAreReverted() {
        let record = SiteTodo(title: "Test")
        var draft = SiteTodoFormDraft(record: record, baseRecord: BusinessDraftStore.fingerprint(record))
        #expect(draft.matchesBaseline(editing: true))
        draft.record.title = "Updated"
        #expect(!draft.matchesBaseline(editing: true))
        draft.record = record
        draft.afterPhotoID = UUID()
        #expect(!draft.matchesBaseline(editing: true))
        draft.afterPhotoID = nil
        #expect(draft.matchesBaseline(editing: true))
    }

    @Test func relatedProjectsPreservePromotionOrderAndExcludePrimary() {
        let primary = UUID()
        let first = UUID()
        let second = UUID()
        let added = UUID()
        let contact = ProjectContact(projectId: primary, relatedProjectIds: [first, second], name: "Test")
        #expect(contact.orderedRelatedProjectIDs(selecting: [second, primary, added, first]) == [first, second, added])
    }

    @Test func ganttUsesUTCMidnightsAcrossDaylightSavingTransitions() throws {
        let day = try #require(CalendarDay("2026-03-08"))
        let tomorrow = ProgressGanttLayoutEngine.shiftDay(day, by: 1)
        let date = ProgressGanttLayoutEngine.dateFromDay(day)
        #expect(tomorrow.storageText == "2026-03-09")
        #expect(ProgressGanttLayoutEngine.dateFromDay(tomorrow).timeIntervalSince(date) == 86400)
        #expect(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) == 0)
    }

    @Test func dailyLogWorkersRejectInvalidNumbers() {
        let view = DailyLogView()
        #expect(view.isWorkersInputInvalid("-3"))
        #expect(view.isWorkersInputInvalid("bad"))
        #expect(!view.isWorkersInputInvalid(""))
        #expect(!view.isWorkersInputInvalid("3"))
    }
}

extension ProjectFileBrowserModelTests {
    @Test func standaloneAcceptancePhotosStayVisibleInCountsSearchAndInspection() throws {
        let store = ProjectStore()
        var project = Project(name: "Test", location: "")
        let missing = "\(UUID().uuidString).jpg"
        let record = ProjectAcceptanceRecord(title: "Acceptance", photoFileNames: [missing])
        project.acceptanceRecords = [record]
        store.setProjects([project])
        let summary = ProjectFileSummary(projectId: project.id, projectStore: store)
        #expect(summary.imageCount == 1)
        let data = try ProjectFilePreparedData.build(ProjectFileBrowserSnapshot(projectStore: store))
        let items = data.items(for: project.id, category: .images, health: .missing)
        #expect(items.map(\.title) == [record.title])
        #expect(data.inspections.first?.missingFiles.count == 1)
    }
}
