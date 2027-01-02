import Foundation
import Testing
@testable import sitekeeper

@MainActor
struct DashboardBusinessSearchTests {
    @Test func boundedResultsMatchFullRankingIncludingLateExactMatchesAndTies() {
        let a = Project(name: "East", location: "")
        let b = Project(name: "West", location: "")
        let day = BusinessDateValue(legacyText: "2026-10-12")
        var logs: [DailyLog] = []
        var records: [ProjectFinancialRecord] = []
        var todos: [SiteTodo] = []
        var notes: [QuickNote] = []
        for index in (0..<160).reversed() {
            let project = index.isMultiple(of: 2) ? a.id : b.id
            let label = "施工 \(index % 19)"
            logs.append(DailyLog(date: day, weather: "晴", content: label, workers: 1, projectId: project))
            records.append(ProjectFinancialRecord(projectId: project, amount: 12, counterparty: label))
            todos.append(SiteTodo(title: label, projectId: project))
            notes.append(QuickNote(title: label, content: "验收", projectId: project))
        }
        let exact = DailyLog(date: day, weather: "晴", content: "  施工\n", workers: 1, projectId: a.id)
        logs.append(exact)
        typealias Category = RealtimeSearchSuggestion.Category
        let groups: [Set<Category>] = [[.log], [.financial], [.todo], [.note], [.log, .financial, .todo, .note]]
        for categories in groups {
            func find(_ limit: Int) -> [RealtimeSearchSuggestion] {
                RealtimeSearchSuggestionBuilder.suggestions(
                    keyword: "施工", categories: categories, projects: [a, b], logs: logs, todos: todos,
                    notes: notes, financialRecords: records, projectID: a.id, limit: limit
                )
            }
            let all = find(1000)
            #expect(all.count == 80 * categories.count + (categories.contains(.log) ? 1 : 0))
            if categories.contains(.log) {
                #expect(all.first?.entityId == exact.id)
                #expect(all.first?.score == 308)
            }
            for limit in [1, 10, 64, 65] {
                #expect(find(limit) == Array(all.prefix(limit)))
            }
        }
    }

    @Test func repeatedFieldsPreserveExactPrefixSubstringAndMultiTermScoring() {
        for query in ["abc", "施工", "abc 施工", "abc abc", "不存在"] {
            var matcher = RealtimeSearchSuggestionBuilder.RecordMatcher(query)
            for value in ["", "\n ABC\u{3000}", "AbcD", "xABC", "施工记录", "abc 施工", "未匹配", "ABC"] {
                let fields = ["", value, "验收施工", "2026-10-28"]
                let expected = RealtimeSearchSuggestionBuilder.matchScore(query: query, fields: fields)
                #expect(matcher.score(fields) == expected)
                #expect(matcher.score(Array(fields.reversed())) == expected)
            }
        }
    }

    private func quote(projectID: UUID?, id: UUID = UUID(), name: String = "Search copper quote") -> QuoteItem {
        QuoteItem(id: id, name: name, unitPrice: NumericInputSupport.money("12"), quantity: NumericInputSupport.quantity("2"), unit: "m", notes: "Search notes", taxRate: .zero, discountRate: .zero, versionName: "V3", projectId: projectID)
    }

    @Test func quoteEditIsSearchableImmediatelyAfterRestartAndFailureDoesNotOverwriteNewerEdit() async throws {
        enum Failure: Error { case injected }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let original = quote(projectID: nil, name: "SharedSearch")
        let edited = quote(projectID: nil, id: original.id, name: "SharedSearch Revised")
        do {
            try await store.commitQuoteForm(original, editing: false) { throw Failure.injected }
            Issue.record("Expected failed insertion")
        } catch Failure.injected {}
        #expect(store.quoteItems.isEmpty)
        try await store.commitQuoteForm(original, editing: false)
        do {
            try await store.commitQuoteForm(edited, editing: true) { throw Failure.injected }
            Issue.record("Expected failed update")
        } catch Failure.injected {}
        #expect(store.quoteItems.map(\.name) == [original.name])
        try await store.commitQuoteForm(edited, editing: true)
        let reopened = DataStore(storageDirectory: directory)
        await reopened.awaitInitialLoad()
        let rows = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Revised", quotes: reopened.quoteItems)
        #expect(rows.map(\.entityId) == [original.id])
        #expect(rows.map(\.title) == [edited.name])
        let newer = quote(projectID: nil, id: original.id, name: "Latest")
        do {
            try await reopened.commitQuoteForm(original, editing: true) {
                #expect(reopened.updateQuoteItem(newer))
                throw Failure.injected
            }
            Issue.record("Expected failed concurrent update")
        } catch Failure.injected {}
        #expect(reopened.quoteItems.map(\.name) == [newer.name])
        try await reopened.flushSaveOrThrow()
    }

    @Test func findsQuoteNameInvoiceNumberDrawingNumberAndDocumentArchiveNumber() {
        let project = Project(name: "Project", location: "")
        let quote = quote(projectID: project.id)
        let finance = ProjectFinancialRecord(projectId: project.id, amount: NumericInputSupport.money("123.45"), invoiceNumber: "INV-unique-708")
        let drawing = ProjectDrawing(projectId: project.id, name: "Electrical", drawingNumber: "DWG-unique-709", fileName: "missing.dwg", fileType: "dwg")
        let document = ProjectDocument(projectId: project.id, title: "Acceptance", fileName: "missing.pdf", archiveNumber: "DOC-unique-710")
        for (keyword, category, id) in [("copper", RealtimeSearchSuggestion.Category.quote, quote.id), ("INV-unique-708", .financial, finance.id), ("DWG-unique-709", .drawing, drawing.id), ("DOC-unique-710", .file, document.id)] {
            let result = RealtimeSearchSuggestionBuilder.suggestions(keyword: keyword, projects: [project], quotes: [quote], financialRecords: [finance], drawings: [drawing], documents: [document])
            #expect(result.map(\.entityId) == [id])
            #expect(result.first?.category == category)
            #expect(result.first?.subtitle.contains(project.name) == true)
        }
    }

    @Test func projectAndCategoryFiltersExcludeOtherProjectsAndGlobalCatalogs() {
        let first = Project(name: "Search first", location: ""), second = Project(name: "Search second", location: "")
        let one = quote(projectID: first.id), two = quote(projectID: second.id), unassigned = quote(projectID: nil)
        let finance = ProjectFinancialRecord(projectId: first.id, amount: NumericInputSupport.money("1"), counterparty: "Search vendor")
        let result = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Search", categories: [.quote], projects: [first, second], quotes: [one, two, unassigned], financialRecords: [finance], projectID: first.id)
        #expect(result.map(\.entityId) == [one.id])
        let all = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Search", categories: [.quote], quotes: [one, two, unassigned])
        #expect(Set(all.map(\.entityId)) == [one.id, two.id, unassigned.id])
    }

    @Test func projectScopeAlsoAppliesToExistingRecordsAndRelatedContacts() {
        let first = UUID(), second = UUID()
        let contact = ProjectContact(projectId: second, relatedProjectIds: [first], name: "Search related")
        let one = SiteTodo(title: "Search one", projectId: first), two = SiteTodo(title: "Search two", projectId: second)
        let note = QuickNote(title: "Search note", content: "", projectId: second)
        let result = RealtimeSearchSuggestionBuilder.suggestions(keyword: "Search", categories: [.contact, .todo, .note], contacts: [contact], todos: [one, two], notes: [note], projectID: first)
        #expect(Set(result.map(\.entityId)) == [contact.id, one.id])
    }

    @Test func equalTitlesHaveStableIdentityOrderAndSearchRespectsLimits() {
        let first = quote(projectID: nil, id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let second = quote(projectID: nil, id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "Search", quotes: [second, first], limit: 1).map(\.entityId) == [first.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "  ", quotes: [first]).isEmpty)
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "Search", quotes: [first], limit: 0).isEmpty)
    }

    @Test func financialSearchPreservesStatusesAndMatchesLongNotesAndCounterparty() {
        let projectID = UUID()
        let record = ProjectFinancialRecord(projectId: projectID, amount: NumericInputSupport.money("1"), counterparty: "Unique supplier", status: .archived, note: String(repeating: "x", count: 2000) + " tail-token")
        for keyword in ["supplier", "tail-token"] {
            let result = RealtimeSearchSuggestionBuilder.suggestions(keyword: keyword, financialRecords: [record])
            #expect(result.map(\.entityId) == [record.id])
            #expect(result.first?.subtitle.contains(record.status.displayName) == true)
        }
    }

    @Test func drawingFocusResolvesExactHistoricalRecordAndRoutesToItsEditorOnce() {
        let drawing = ProjectDrawing(projectId: UUID(), name: "Historical", fileName: "missing.pdf", fileType: "pdf", isCurrentVersion: false)
        let routing = ProjectDetailOnAppearRouter.resolve(autoOpenFinancialAdd: false, didAutoOpenFinancialAdd: false, autoOpenDocumentScanSetup: false, didAutoOpenDocumentScanSetup: false, autoOpenDeliveryGuide: false, didAutoOpenDeliveryGuide: false, focus: .drawing(drawing.id), didOpenFocusedItem: false, financialRecords: [], documents: [], contacts: [], drawings: [drawing])
        guard let item = routing.focusedItem else { Issue.record("Missing drawing focus")
        return }
        #expect(item.mode == .assets)
        var selected: UUID?
        ProjectDetailFocusedItemApplier.apply(item, setFinancialRecord: { _ in Issue.record("Wrong editor") }, setDocument: { _ in Issue.record("Wrong editor") }, setContact: { _ in Issue.record("Wrong editor") }, setDrawing: { selected = $0.id })
        #expect(selected == drawing.id)
        #expect(ProjectDetailFocusRouter.resolve(focus: .drawing(UUID()), financialRecords: [], documents: [], contacts: [], drawings: [drawing]) == nil)
    }

    @Test func searchSupportsPinyinInitialsFullPinyinAndMultiTermQueries() {
        let project = Project(name: "万科中心机电改造", location: "上海浦东", status: .active)
        let material = MaterialPriceEntry(name: "镀锌线管", specification: "DN20", brand: "联塑", unit: "根", referencePrice: NumericInputSupport.money("18"))
        let contact = ProjectContact(projectId: project.id, name: "张建国", role: .customer, company: "万科地产", phone: "13800001111")

        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "wkzx", projects: [project]).map(\.entityId) == [project.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "wanke", projects: [project]).map(\.entityId) == [project.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "dxxg", materials: [material]).map(\.entityId) == [material.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "zjg", projects: [project], contacts: [contact]).map(\.entityId) == [contact.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "万科 浦东", projects: [project]).map(\.entityId) == [project.id])
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "wk dn20", projects: [project], materials: [material]).isEmpty)
        #expect(RealtimeSearchSuggestionBuilder.suggestions(keyword: "dxxg dn20", materials: [material]).map(\.entityId) == [material.id])
    }

    @Test func calendarDayASCIIParserMatchesGregorianLeapRules() {
        #expect(CalendarDay("2024-02-29") == CalendarDay(year: 2024, month: 2, day: 29))
        #expect(CalendarDay("2000/2/29") == CalendarDay(year: 2000, month: 2, day: 29))
        #expect(CalendarDay("2023-02-29") == nil)
        #expect(CalendarDay("1900-02-29") == nil)
        #expect(CalendarDay("2026-13-01") == nil)
        #expect(CalendarDay("2026-04-31") == nil)
        #expect(CalendarDay("2026-01-05 12:00") == nil)
        #expect(CalendarDay(" 2026-01-05") == nil)
    }
}
