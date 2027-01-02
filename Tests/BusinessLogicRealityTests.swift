import Foundation
import Testing
@testable import sitekeeper

struct BusinessLogicRealityTests {
    @MainActor
    @Test func dailyLogEditRestoresOnlyAfterConfirmationAndRebasesOnCurrentRecord() throws {
        let store = BusinessDraftStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID())"))
        defer { try? store.removeAll() }
        var log = DailyLog(date: .today(), weather: "晴", content: "原始内容", workers: 3,
                           linkedConstructionMethodIDs: [UUID()], projectId: UUID())
        let key = BusinessDraftStore.Key.dailyEdit(log.id)
        let first = DailyLogEditSession(log: log, store: store)
        #expect(first.isReady && first.fields.linkedMethodIDs == Set(log.linkedConstructionMethodIDs))
        first.fields.content = "待确认"
        first.fields.workers = "4."
        first.fields.date = BusinessDateValue(legacyText: "2026-09-17")
        first.persist(background: true)
        log.content = "已更新"
        let reopened = DailyLogEditSession(log: log, store: store)
        #expect(reopened.hasPendingDraft && !reopened.isReady)
        #expect(reopened.fields.content == log.content)
        reopened.persist()
        let saved = try #require(try store.load(DailyLogEditorState.self, key: key))
        #expect(saved.dateText == "2026-09-17" && saved.content == "待确认")
        reopened.restoreDraft(from: [log])
        #expect(reopened.isReady && !reopened.hasPendingDraft)
        #expect(reopened.fields.content == "待确认" && reopened.fields.workers == "4.")
        #expect(reopened.fields.date.storageText == "2026-09-17")
        #expect(reopened.fields.baseRecord == BusinessDraftStore.fingerprint(log))
        #expect(reopened.fields.baseRecord != saved.baseRecord)
    }

    @MainActor
    @Test func dailyLogEditDiscardsOnlyTheActiveDraftAndKeepsUnreadableBytes() throws {
        let store = BusinessDraftStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("discard-\(UUID())"))
        defer { try? store.removeAll() }
        let log = DailyLog(date: .today(), weather: "", content: "原始内容", workers: 1)
        let key = BusinessDraftStore.Key.dailyEdit(log.id)
        let first = DailyLogEditSession(log: log, store: store)
        first.fields.content = "修改"
        first.persist()
        let second = DailyLogEditSession(log: log, store: store)
        #expect(second.hasPendingDraft)
        second.discardDraft()
        #expect(second.isReady && !store.hasDraft(key))
        #expect(second.fields.content == log.content)
        second.fields.content = "再改"
        second.persist(background: true)
        second.fields.content = log.content
        second.persist()
        #expect(!store.hasDraft(key))
        try store.save("unreadable", key: key)
        let blocked = DailyLogEditSession(log: log, store: store)
        #expect(!blocked.isReady && blocked.errorMessage != nil)
        blocked.persist()
        blocked.discardDraft()
        #expect(try store.load(String.self, key: key) == "unreadable")
        var foreign = second.fields
        foreign.logId = UUID()
        try store.save(foreign, key: key)
        let mismatched = DailyLogEditSession(log: log, store: store)
        #expect(!mismatched.isReady && !mismatched.hasPendingDraft)
        mismatched.restoreDraft(from: [log])
        mismatched.persist()
        #expect(try store.load(DailyLogEditorState.self, key: key) == foreign)
    }

    @MainActor
    @Test func dailyLogQueryResetsPagingForEffectiveKeywordAndProjectChanges() {
        let project = UUID()
        let model = DailyLogQueryModel(initialProjectID: project)
        model.searchText = "  复核  "
        model.loadMore(after: 100)
        model.loadMore(after: 100)
        model.searchText = "复核"
        #expect(model.visibleLogCount == 200)
        model.isDateFilterActive = true
        let request = model.request(versions: ["dailyLogs": 3, "constructionMethods": 7], locale: .current)
        #expect(request.project == project && request.keyword == "复核")
        #expect(request.logsVersion == 3 && request.methodsVersion == 7)
        #expect(request.start == model.filterStart && request.end == model.filterEnd)
        model.clearFilters()
        #expect(!model.hasFilters && model.searchText == "复核")
        #expect(model.visibleLogCount == 100)
        model.loadMore(after: 100)
        model.clearFilters(includingSearch: true)
        #expect(model.visibleLogCount == 100)
        #expect(!model.request(versions: [:], locale: .current).needsWork)
    }

    @MainActor
    @Test func dailyLogPhotoSelectionPrunesFilteredItemsAndRejectsStaleBatchChanges() throws {
        var logs = [DailyLog(date: .today(), weather: "", content: "施工", workers: 1,
                             photos: [LogPhoto(fileName: "a.jpg"), LogPhoto(fileName: "b.jpg", tag: .hiddenWork)])]
        let model = DailyLogQueryModel()
        let selection = DailyLogPhotoSelection()
        let request = model.request(versions: [:], locale: .current)
        let photos = model.display(request, logs: logs, methods: []).photos
        let first = try #require(photos.first)
        for photo in photos { selection.toggle(photo) }
        #expect(selection.keys.count == 2)
        selection.filter = .general
        selection.prune(for: request, in: model)
        #expect(selection.keys == [first.selectionKey])
        selection.batchTag = .materialArrival
        model.searchText = "待筛选"
        let search = model.request(versions: [:], locale: .current)
        #expect(model.display(search, logs: logs, methods: []).photos.count == 2)
        let stale = selection.applyBatchTag(for: search, in: model, to: &logs)
        #expect(!stale && selection.keys.isEmpty)
        #expect(logs[0].photos.map(\.tag) == [.general, .hiddenWork])
        model.searchText = ""
        _ = model.display(request, logs: logs, methods: [])
        selection.toggle(first)
        let applied = selection.applyBatchTag(for: request, in: model, to: &logs)
        #expect(applied && selection.keys.isEmpty)
        #expect(logs[0].photos.map(\.tag) == [.materialArrival, .hiddenWork])
    }

    @MainActor
    @Test func dailyWeatherRequiresObservationAndSurvivesDraftRecovery() throws {
        let store = BusinessDraftStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("weather-test-\(UUID().uuidString)"))
        defer { try? store.removeAll() }
        let dates = ["2026-10-24", "2026-01-02"].compactMap(Formatters.date.date(from:))
        #expect(DailyLogEditorState().weather.isEmpty)
        for date in dates {
            var composer = DailyLogComposerState(initialDate: date)
            #expect(composer.weather.isEmpty)
            let key = BusinessDraftStore.Key.daily(projectID: UUID())
            for observation in ["", "大雨", "Rain"] {
                composer.weather = observation
                let draft = DailyLogFormDraft(composer: composer, recordID: UUID())
                try store.save(draft, key: key)
                let restarted = BusinessDraftStore(root: store.root)
                let loaded = try #require(try restarted.load(DailyLogFormDraft.self, key: key))
                let restored = try loaded.composer(store: restarted, key: key)
                #expect(restored.weather == observation)
                #expect(restored.date.date() == date)
            }
        }
    }

    @MainActor
    @Test func logCalendarFindsNativeAndLegacyRepresentationsOfTheSameDay() throws {
        let day = try #require(CalendarDay("2026-10-24"))
        let date = try #require(Formatters.date.date(from: day.storageText))
        let native = DailyLog(date: .day(day), weather: "", content: "待补天气", workers: .empty)
        let restored = DailyLog(date: BusinessDateValue(legacyText: day.storageText), weather: "大雨", content: "人工实况", workers: .empty)
        let alternateDates = ["2026/10/24", " 2026-10-24 ", "2026-10-24 12:00:00"]
        let legacyLogs = alternateDates.map {
            DailyLog(date: BusinessDateValue(legacyText: $0), weather: "大雨", content: "历史记录", workers: .empty)
        }
        let invalid = DailyLog(date: .unresolved("未知日期"), weather: "", content: "待核实", workers: .empty)
        let otherDay = DailyLog(date: BusinessDateValue(legacyText: "2026-10-25"), weather: "", content: "次日", workers: .empty)
        let expected = [native, restored] + legacyLogs
        let logs = DailyLogCalendarIndex(logs: expected + [invalid, otherDay]).logs(on: date)
        #expect(Set(logs.map(\.id)) == Set(expected.map(\.id)))
        #expect(logs.first(where: { $0.id == restored.id })?.weather == "大雨")
        #expect(logs.first(where: { $0.id == native.id })?.weather == "")
    }

    @Test func csvForSpreadsheetsPreservesChineseQuotesCommasAndMultilineCells() throws {
        let row = ReportBuilder.csv(["现场实况", "大雨,停工", "备注：\"核实\"", "第一行\n第二行"])
        let data = ReportBuilder.csvData(rows: [ReportBuilder.csv(["天气", "工况", "确认", "记录"]), row])
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        let text = try #require(String(data: data.dropFirst(3), encoding: .utf8))
        #expect(text == "\"天气\",\"工况\",\"确认\",\"记录\"\r\n\"现场实况\",\"大雨,停工\",\"备注：\"\"核实\"\"\",\"第一行\n第二行\"\r\n")
        #expect(!text.contains("<html"))
    }
}
