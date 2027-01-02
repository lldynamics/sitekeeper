import Foundation
import Testing
@testable import sitekeeper

struct DashboardSearchModelTests {
    @Test @MainActor func dashboardAcceptsOnlyTheDisplayedResultAndKeepsItsSearchScope() async {
        let selection = DashboardSearchSelection()
        let projectID = UUID()
        selection.text = "  Review\n"
        selection.projectID = projectID
        selection.category = .note
        let request = DashboardSearchRequest(keyword: "Review", projectID: projectID, category: .note)
        let row = suggestion("Review")
        let model = DashboardSearchModel { _, _ in [row] }
        #expect(!selection.accept(row, displayedFor: request, current: request, model: model))
        await model.refresh(snapshot: .init(), request: request, debounce: .zero)
        let differentRow = suggestion("Review")
        #expect(!selection.accept(differentRow, displayedFor: request, current: request, model: model))
        #expect(selection.text == "  Review\n")
        #expect(selection.accept(row, displayedFor: request, current: request, model: model))
        #expect(selection.text.isEmpty)
        #expect(selection.projectID == projectID)
        #expect(selection.category == .note)
        #expect(!selection.accept(row, displayedFor: request, current: request, model: model))
    }

    @Test @MainActor func staleDashboardTapCannotClearNewSearchOrOpenAnotherLibrarysRecord() async {
        let selection = DashboardSearchSelection()
        selection.text = "Review"
        let original = DashboardSearchRequest(keyword: "Review", collectionVersions: [4], libraryEpoch: 1, masked: false)
        let row = suggestion("Review")
        let model = DashboardSearchModel { _, _ in [row] }
        await model.refresh(snapshot: .init(), request: original, debounce: .zero)
        var restored = original
        restored.libraryEpoch += 1
        var changed = original
        changed.collectionVersions = [5]
        var masked = original
        masked.masked = true
        for current in [restored, changed, masked] {
            #expect(!selection.accept(row, displayedFor: original, current: current, model: model))
            #expect(selection.text == "Review")
            #expect(model.suggestions(for: current).isEmpty)
        }
        selection.projectID = UUID()
        #expect(!selection.accept(row, displayedFor: original, current: original, model: model))
        selection.projectID = nil
        selection.category = .financial
        #expect(!selection.accept(row, displayedFor: original, current: original, model: model))
        selection.category = nil
        selection.text = "New search"
        #expect(!selection.accept(row, displayedFor: original, current: original, model: model))
        #expect(selection.text == "New search")
    }

    @Test @MainActor func pendingSearchIsDistinctFromCompletedEmptyResults() async {
        let model = DashboardSearchModel { _, _ in [] }
        let request = DashboardSearchRequest(keyword: "not found", collectionVersions: [1])
        #expect(!model.isSearching(for: .init(keyword: "   ")))
        #expect(model.isSearching(for: request))
        await model.refresh(snapshot: .init(), request: request, debounce: .zero)
        #expect(!model.isSearching(for: request))
        #expect(model.suggestions(for: request).isEmpty)
        var changed = request
        changed.collectionVersions = [2]
        #expect(model.isSearching(for: changed))
        changed.limit = 0
        #expect(!model.isSearching(for: changed))
    }

    @Test func projectListSearchFindsCustomersManagersAndPinyinInTheFilteredScope() {
        let a = Project(name: "万科中心机电改造", location: "上海浦东", customerName: "新城建设", managerName: "张建国")
        let b = Project(name: "Café", location: "新区", status: .paused, customerName: "第二公司")
        func find(_ term: String, in source: [Project]) -> ProjectListSearchResult {
            ProjectListSearchResult(request: .init(keyword: term, generation: 1, locale: .current), source: source)
        }
        for keyword in ["新城", "张建国", "WKZX", "wanke", "万科 浦东", "zjg"] {
            let result = find(keyword, in: [b, a])
            #expect(result.projects.map(\.id) == [a.id])
            #expect(result.suggestions.map(\.entityId) == [a.id])
        }
        let filtered = find("张建国", in: [b])
        #expect(filtered.projects.isEmpty && filtered.suggestions.isEmpty)
        #expect(find("cafe", in: [a, b]).projects.map(\.id) == [b.id])
    }

    @Test func projectCompletionsAreBoundedButRowsKeepSortOrderAndAllMatches() {
        var projects = (0..<80).reversed().map { index in
            Project(name: "Site \(index % 13)", location: "", status: index.isMultiple(of: 3) ? .completed : .active)
        }
        let exact = Project(name: "Site", location: "")
        projects.append(exact)
        let result = ProjectListSearchResult(
            request: .init(keyword: "Site", generation: 1, locale: .current), source: projects
        )
        let all = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Site", categories: [.project], projects: projects, limit: 200)
        #expect(result.projects.map(\.id) == projects.map(\.id))
        #expect(result.suggestions == Array(all.prefix(6)))
        #expect(result.suggestions.first?.entityId == exact.id)
        for limit in [1, 6, 64, 65] {
            let ranked = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Site", categories: [.project], projects: projects, limit: limit)
            #expect(ranked == Array(all.prefix(limit)))
        }
        let limited = RealtimeSearchSuggestionBuilder.suggestions(
            keyword: "Site", categories: [.project], projects: projects, projectID: projects[0].id
        )
        #expect(limited.map(\.entityId) == [projects[0].id])
    }
}

extension DashboardSearchModelTests {
    @Test func boundedRankingMatchesFullSortForEveryTieBreakAndLimit() {
        let categories = RealtimeSearchSuggestion.Category.allCases
        let titles = ["工地2", "工地10", "alpha", "Alpha", "éclair", "同名"]
        let input = (0..<600).reversed().map { index in
            RealtimeSearchSuggestion(id: String(format: "%04d", index), category: categories[index % categories.count],
                                     entityId: UUID(), title: titles[index % titles.count], subtitle: "", score: index % 4)
        }
        // This is the pre-optimization ordering contract, independent of top K.
        let fullySorted = input.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.category != rhs.category { return lhs.category.rawValue < rhs.category.rawValue }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        for limit in [-1, 0, 1, 5, 10, 64, 1000] {
            #expect(RealtimeSearchSuggestionBuilder.topSuggestions(input, limit: limit) == Array(fullySorted.prefix(max(0, limit))))
        }
    }

    @Test @MainActor func slowerEarlierQueryCannotOverwriteNewQueryOrFilter() async {
        let gate = SearchTestGate()
        let older = suggestion("old"), newer = suggestion("new")
        let model = DashboardSearchModel { _, request in
            if request.keyword == "old" { await gate.suspend() }
            return request.keyword == "old" ? [older] : [newer]
        }
        let oldRequest = DashboardSearchRequest(keyword: "old")
        let newRequest = DashboardSearchRequest(keyword: "new", category: .note)
        let oldTask = Task { await model.refresh(snapshot: .init(), request: oldRequest, debounce: .zero) }
        await gate.waitUntilStarted()
        await model.refresh(snapshot: .init(), request: newRequest, debounce: .zero)
        #expect(model.suggestions(for: oldRequest).isEmpty)
        await gate.release()
        await oldTask.value
        #expect(model.suggestions(for: newRequest) == [newer])
    }

    @Test @MainActor func cancelledWorkerCannotPublishAndReceivesCancellation() async {
        let gate = SearchTestGate()
        let record = suggestion("record")
        let model = DashboardSearchModel { _, _ in
            await gate.suspend()
            await gate.recordCancellation(Task.isCancelled)
            return [record]
        }
        let request = DashboardSearchRequest(keyword: "record")
        let task = Task { await model.refresh(snapshot: .init(), request: request, debounce: .zero) }
        await gate.waitUntilStarted()
        task.cancel()
        await gate.release()
        await task.value
        #expect(model.suggestions(for: request).isEmpty)
        #expect(await gate.wasCancelled)
    }

    @Test @MainActor func sameKeywordWithNewProjectCannotBeOverwrittenByEarlierScope() async {
        let gate = SearchTestGate()
        let firstProject = UUID(), secondProject = UUID()
        let old = suggestion("first project"), current = suggestion("second project")
        let model = DashboardSearchModel { _, request in
            if request.projectID == firstProject { await gate.suspend() }
            return request.projectID == firstProject ? [old] : [current]
        }
        let first = DashboardSearchRequest(keyword: "record", projectID: firstProject, category: .note)
        let second = DashboardSearchRequest(keyword: "record", projectID: secondProject, category: .note)
        let task = Task { await model.refresh(snapshot: .init(), request: first, debounce: .zero) }
        await gate.waitUntilStarted()
        await model.refresh(snapshot: .init(), request: second, debounce: .zero)
        await gate.release()
        await task.value
        #expect(model.suggestions(for: second) == [current])
    }

    @Test @MainActor func alreadyCancelledEmptyRequestCannotClearPublishedResults() async {
        let record = suggestion("record")
        let model = DashboardSearchModel { _, _ in [record] }
        let request = DashboardSearchRequest(keyword: "record")
        await model.refresh(snapshot: .init(), request: request, debounce: .zero)
        let cancelled = Task { await model.refresh(snapshot: .init(), request: .init(keyword: ""), debounce: .zero) }
        cancelled.cancel()
        await cancelled.value
        #expect(model.suggestions(for: request) == [record])
    }

    @Test @MainActor func cancelledDebounceNeverStartsSearch() async {
        let calls = DashboardSearchCalls()
        let model = DashboardSearchModel { _, _ in
            await calls.record()
            return []
        }
        let task = Task { await model.refresh(snapshot: .init(), request: .init(keyword: "record"), debounce: .seconds(60)) }
        task.cancel()
        await task.value
        #expect(await calls.count == 0)
    }

    @Test @MainActor func emptyQueryClearsRowsAndInvalidatesOlderWork() async {
        let gate = SearchTestGate()
        let record = suggestion("record")
        let model = DashboardSearchModel { _, _ in
            await gate.suspend()
            return [record]
        }
        let request = DashboardSearchRequest(keyword: "record")
        let task = Task { await model.refresh(snapshot: .init(), request: request, debounce: .zero) }
        await gate.waitUntilStarted()
        let empty = DashboardSearchRequest(keyword: " \n ")
        await model.refresh(snapshot: .init(), request: empty, debounce: .zero)
        await gate.release()
        await task.value
        #expect(model.suggestions(for: empty).isEmpty)
        #expect(model.suggestions(for: request).isEmpty)
    }

    @Test @MainActor func requestChangesImmediatelyHidePreviousRowsBeforeRefreshStarts() async {
        let record = suggestion("record")
        let model = DashboardSearchModel { _, _ in [record] }
        let request = DashboardSearchRequest(keyword: "record", collectionVersions: [1])
        await model.refresh(snapshot: .init(), request: request, debounce: .zero)
        #expect(model.suggestions(for: request) == [record])
        var project = request
        project.projectID = UUID()
        var category = request
        category.category = .financial
        var data = request
        data.collectionVersions = [2]
        var language = request
        language.language = "en"
        var keyword = request
        keyword.keyword = "other"
        var timezone = request
        timezone.timeZoneIdentifier = "Asia/Shanghai"
        for changed in [project, category, data, language, keyword, timezone] {
            #expect(model.suggestions(for: changed).isEmpty)
        }
    }

    @Test @MainActor func timezoneRefreshHidesOldDatesAndRejectsEarlierTimezoneWorker() async {
        let gate = SearchTestGate()
        let shanghai = suggestion("2026-10-28 08:00"), losAngeles = suggestion("2026-10-27 17:00")
        let model = DashboardSearchModel { _, request in
            if request.timeZoneIdentifier == "Asia/Shanghai" { await gate.suspend() }
            return request.timeZoneIdentifier == "Asia/Shanghai" ? [shanghai] : [losAngeles]
        }
        let first = DashboardSearchRequest(keyword: "record", timeZoneIdentifier: "Asia/Shanghai")
        let changed = DashboardSearchRequest(keyword: "record", timeZoneIdentifier: "America/Los_Angeles")
        let task = Task { await model.refresh(snapshot: .init(), request: first, debounce: .zero) }
        await gate.waitUntilStarted()
        await model.refresh(snapshot: .init(), request: changed, debounce: .zero)
        #expect(model.suggestions(for: first).isEmpty)
        await gate.release()
        await task.value
        #expect(model.suggestions(for: changed) == [losAngeles])
    }

    @Test @MainActor func replacingAnySourceWithEqualRevisionsInvalidatesRows() async {
        let store = NSObject(), otherStore = NSObject()
        let projectStore = ProjectStore(), otherProjectStore = ProjectStore()
        let financeStore = FinanceStore(), otherFinanceStore = FinanceStore()
        let record = suggestion("record")
        let model = DashboardSearchModel { _, _ in [record] }
        let request = DashboardSearchRequest(
            keyword: "record", category: .note, collectionVersions: [1, 2, 3],
            storeSource: ObjectIdentifier(store), projectSource: ObjectIdentifier(projectStore),
            financeSource: ObjectIdentifier(financeStore)
        )
        await model.refresh(snapshot: .init(), request: request, debounce: .zero)
        var otherRoot = request
        otherRoot.storeSource = ObjectIdentifier(otherStore)
        var otherProject = request
        otherProject.projectSource = ObjectIdentifier(otherProjectStore)
        var otherFinance = request
        otherFinance.financeSource = ObjectIdentifier(otherFinanceStore)
        for changed in [otherRoot, otherProject, otherFinance] {
            #expect(changed.collectionVersions == request.collectionVersions)
            #expect(model.suggestions(for: changed).isEmpty)
        }
        let oldNote = QuickNote(title: "record old", content: "")
        let newNote = QuickNote(title: "record new", content: "")
        let liveModel = DashboardSearchModel()
        await liveModel.refresh(snapshot: .init(notes: [oldNote]), request: request, debounce: .zero)
        await liveModel.refresh(snapshot: .init(notes: [newNote]), request: otherProject, debounce: .zero)
        #expect(liveModel.suggestions(for: otherProject).map(\.entityId) == [newNote.id])
        #expect(liveModel.suggestions(for: request).isEmpty)
    }

    @Test @MainActor func sameCountEditAndDeletionRefreshFromNewSnapshot() async {
        let model = DashboardSearchModel()
        var project = Project(name: "旧项目", location: "")
        let note = QuickNote(title: "现场记录", content: "", projectId: project.id)
        let request = DashboardSearchRequest(keyword: "新项目", category: .note, collectionVersions: [1])
        await model.refresh(snapshot: .init(projects: [project], notes: [note]), request: request, debounce: .zero)
        #expect(model.suggestions(for: request).isEmpty)
        project.name = "新项目"
        var edited = request
        edited.collectionVersions = [2]
        await model.refresh(snapshot: .init(projects: [project], notes: [note]), request: edited, debounce: .zero)
        #expect(model.suggestions(for: edited).map(\.entityId) == [note.id])
        var deleted = edited
        deleted.collectionVersions = [3]
        await model.refresh(snapshot: .init(projects: [project]), request: deleted, debounce: .zero)
        #expect(model.suggestions(for: deleted).isEmpty)
    }

    @Test @MainActor func independentSearchOwnersDoNotInvalidateEachOther() async {
        let gate = SearchTestGate()
        let firstRecord = suggestion("first"), secondRecord = suggestion("second")
        let first = DashboardSearchModel { _, _ in await gate.suspend()
        return [firstRecord] }
        let second = DashboardSearchModel { _, _ in [secondRecord] }
        let one = DashboardSearchRequest(keyword: "first"), two = DashboardSearchRequest(keyword: "second")
        let task = Task { await first.refresh(snapshot: .init(), request: one, debounce: .zero) }
        await gate.waitUntilStarted()
        await second.refresh(snapshot: .init(), request: two, debounce: .zero)
        await gate.release()
        await task.value
        #expect(first.suggestions(for: one) == [firstRecord])
        #expect(second.suggestions(for: two) == [secondRecord])
    }

    private func suggestion(_ title: String) -> RealtimeSearchSuggestion {
        .init(id: title, category: .note, entityId: UUID(), title: title, subtitle: "", score: 300)
    }
}

private actor DashboardSearchCalls {
    private(set) var count = 0
    func record() { count += 1 }
}

extension DashboardSearchModelTests {
    @Test @MainActor func amountMaskRejectsOldResultsAndExcludesNumericFields() async {
        let gate = SearchTestGate()
        let store = DashboardSearchSnapshot(
            materials: [MaterialPriceEntry(name: "Beam", unit: "m", referencePrice: 97321)],
            financialRecords: [ProjectFinancialRecord(projectId: UUID(), amount: 97321, counterparty: "Partner")]
        )
        let plain = DashboardSearchRequest(keyword: "97321", masked: false)
        let masked = DashboardSearchRequest(keyword: "97321", masked: true)
        #expect(store.suggestions(for: plain).count == 2)
        #expect(store.suggestions(for: masked).isEmpty)
        let title = store.suggestions(for: .init(keyword: "Partner", masked: true)).first?.title
        #expect(title?.contains(AppPrivacyMask.placeholder) == true)
        let model = DashboardSearchModel { snapshot, request in
            if !request.masked { await gate.suspend() }
            return snapshot.suggestions(for: request)
        }
        let late = Task { await model.refresh(snapshot: store, request: plain, debounce: .zero) }
        await gate.waitUntilStarted()
        await model.refresh(snapshot: store, request: masked, debounce: .zero)
        await gate.release()
        await late.value
        #expect(model.suggestions(for: plain).isEmpty)
        #expect(model.suggestions(for: masked).isEmpty)
    }
}
