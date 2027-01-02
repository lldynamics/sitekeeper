import Foundation
import Observation
import Testing
@testable import sitekeeper

extension DashboardSummaryTests {
    @Test func projectListCacheKeepsStableTiesAndInvalidatesOnRevisionsAndFilters() {
        let clock = DashboardSummaryTestClock()
        let projects = ProjectStore(now: { clock.now }, calendar: { clock.calendar })
        let finance = FinanceStore()
        let cache = ProjectListRowsCache()
        var first = Project(name: "A", location: "", expectedEndDate: .init(legacyText: "2026-10-28"), contractAmount: 600)
        let second = Project(name: "B", location: "", expectedEndDate: .init(legacyText: "2026-10-21"), contractAmount: 300)
        let unknown = Project(name: "C", location: "", status: .paused)
        projects.setProjects([unknown, first, second])
        var captures = 0
        func list(_ sort: ProjectSortOption, status: ProjectStatus? = nil) -> [Project] {
            cache.rows(projectStore: projects, financeStore: finance, status: status, overview: nil, sort: sort) {
                captures += 1
                return projects.projects.filter { status == nil || $0.status == status }
            }
        }
        #expect(list(.recentUpdate).map(\.id) == [unknown.id, first.id, second.id])
        for _ in 0..<100 { _ = list(.recentUpdate) }
        projects.setProjectContacts([])
        _ = list(.recentUpdate)
        #expect(captures == 1)
        projects.setQuickNotes([QuickNote(content: "New", projectId: second.id)])
        #expect(list(.recentUpdate).first?.id == second.id)
        #expect(list(.expectedEnd).map(\.id) == [second.id, first.id, unknown.id])
        #expect(list(.unpaidAmount).map(\.id) == [first.id, second.id, unknown.id])
        projects.setProjectFinancialRecords([
            ProjectFinancialRecord(projectId: first.id, direction: .income, category: .collection, amount: 400)
        ])
        #expect(list(.unpaidAmount).map(\.id) == [second.id, first.id, unknown.id])
        first.name = "Renamed"
        projects.setProjects([unknown, first, second])
        #expect(list(.unpaidAmount)[1].name == first.name)
        #expect(list(.unpaidAmount, status: .paused).map(\.id) == [unknown.id])
        let before = cache.generation
        clock.now = clock.now.addingTimeInterval(86400)
        #expect(projects.refreshDateSensitiveStateIfNeeded())
        _ = list(.unpaidAmount, status: .paused)
        #expect(cache.generation == before + 1)
    }

    @Test func warehousePreviewKeepsOriginalOrderAtTheThirdPlaceTie() {
        let projectID = UUID()
        let dates: [BusinessDateValue] = [
            .empty, .unresolved("legacy"), .init(legacyText: "2026-10-20"),
            .instant(Date(timeIntervalSince1970: 1_786_000_000)), .init(legacyText: "2026-10-21")
        ]
        var movements: [ProjectWarehouseMovement] = []
        for index in 0..<55 {
            let movement = ProjectWarehouseMovement(
                projectId: projectID, materialName: "Item \(index)", quantity: 1, createdAt: dates[index % dates.count]
            )
            movements.append(movement)
            let full = movements.sorted { $0.createdAt > $1.createdAt }
            #expect(DashboardSummaryBuilder.recentMovements(movements).map(\.id) == full.prefix(3).map(\.id))
        }
        #expect(DashboardSummaryBuilder.recentMovements([]).isEmpty)
    }

    @Test func cacheHitsDoNotCaptureOrBuildAndUnrelatedMutationsDoNotInvalidate() {
        let projects = ProjectStore()
        let finance = FinanceStore()
        let cache = DashboardSummaryCache()
        var captures = 0
        for _ in 0..<1_000 {
            _ = cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                captures += 1
                return DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        #expect(captures == 1)
        #expect(cache.buildCount == 1)
        projects.setHistoryRecords([])
        projects.setProjectContacts([])
        projects.setQuickNotes([])
        projects.setProjectDrawings([])
        _ = cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
            captures += 1
            return DashboardSummaryInput(projectStore: projects, financeStore: finance)
        }
        #expect(captures == 1)
        #expect(cache.buildCount == 1)
    }

    @Test func cacheHitStillRegistersVersionObservation() async {
        let projects = ProjectStore()
        let finance = FinanceStore()
        let cache = DashboardSummaryCache()
        func get() {
            _ = cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        get()
        await confirmation(expectedCount: 1) { changed in
            withObservationTracking {
                get()
            } onChange: {
                changed()
            }
            projects.setDailyLogs([])
        }
        get()
        #expect(cache.buildCount == 2)
    }

    @Test func everyRelevantCollectionAndSameCountEditsInvalidate() {
        let projects = ProjectStore()
        let finance = FinanceStore()
        let project = Project(name: "原项目", location: "", contractAmount: 100)
        projects.setProjects([project])
        let mutations: [() -> Void] = [
            { projects.setProjects([Project(id: project.id, name: "更名", location: "", status: .paused, contractAmount: 200)]) },
            { projects.setDailyLogs([]) }, { projects.setSiteTodos([]) }, { projects.setProgressTasks([]) },
            { projects.setProjectFinancialRecords([]) }, { projects.setProjectDocuments([]) },
            { projects.setProjectWarehouseMovements([]) }, { finance.setMaterialItems([]) },
            { finance.setQuoteItems([]) }, { finance.setLaborRecords([]) }
        ]
        let cache = DashboardSummaryCache()
        func get() -> DashboardSummaryModel {
            cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        _ = get()
        for (index, mutate) in mutations.enumerated() {
            mutate()
            _ = get()
            #expect(cache.buildCount == index + 2)
        }
        #expect(get().businessSummary.contractAmount == 200)
        projects.setProjects([Project(id: project.id, name: "完工", location: "", status: .completed, contractAmount: 200)])
        #expect(get().activeProjects.isEmpty)
        #expect(get().businessSummary.contractAmount == 0)
    }

    @Test func todoAndLogChangesReuseFinancialWorkButAmountsInvalidateIt() {
        let projects = ProjectStore()
        let finance = FinanceStore()
        let project = Project(name: "工地", location: "", status: .active)
        projects.setProjects([project])
        let cache = DashboardSummaryCache()
        func read() -> DashboardSummaryModel {
            cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        #expect(read().openTodos.isEmpty)
        projects.setSiteTodos([SiteTodo(title: "验收", projectId: project.id)])
        projects.setDailyLogs([])
        #expect(read().openTodos.count == 1)
        #expect(cache.businessBuildCount == 1)
        finance.setMaterialItems([MaterialItem(name: "砂", quantity: 2, unit: "吨", unitPrice: 20, projectId: project.id)])
        #expect(read().businessSummary.materialCost == 40)
        #expect(cache.businessBuildCount == 2)
    }

    @Test func cachedWorkSurvivesOtherEditsAndRefreshesForTasksTodosProjectsAndDay() {
        let clock = DashboardSummaryTestClock()
        let projects = ProjectStore(now: { clock.now }, calendar: { clock.calendar })
        let finance = FinanceStore()
        let cache = DashboardSummaryCache()
        var project = Project(name: "A", location: "")
        projects.setProjects([project])
        var task = ProgressTask(
            projectId: project.id, title: "Inspect", startDate: .empty,
            dueDate: .init(legacyText: "2026-10-27"), completion: 0, note: ""
        )
        var todo = SiteTodo(title: "Check", dueDate: .init(legacyText: "2026-10-28"), projectId: project.id)
        projects.setSiteTodos([todo])
        projects.setProgressTasks([task])
        func read() -> DashboardSummaryModel {
            cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        #expect(read().overdueItems.map(\.title) == ["Inspect"])
        projects.setDailyLogs([])
        #expect(read().todayTodoCountsByProject[project.id] == 1)
        projects.setProjectFinancialRecords([])
        #expect(read().prioritiesByProject[project.id]?.first?.id == todo.id)
        #expect(cache.workBuildCount == 1)
        task.completion = 1
        projects.setProgressTasks([task])
        #expect(read().overdueItems.isEmpty)
        todo.title = "Renamed"
        projects.setSiteTodos([todo])
        #expect(read().todayTodos.first?.title == "Renamed")
        clock.now = clock.now.addingTimeInterval(86400)
        #expect(projects.refreshDateSensitiveStateIfNeeded())
        #expect(read().overdueItems.map(\.title) == ["Renamed"])
        #expect(read().todayTodos.isEmpty)
        project.status = .completed
        projects.setProjects([project])
        #expect(read().overdueItems.isEmpty)
        #expect(read().prioritiesByProject.isEmpty)
        #expect(cache.workBuildCount == 5)
    }

    @Test func dayAndTimezoneChangesInvalidateWithoutRecordEdits() {
        let clock = DashboardSummaryTestClock()
        let projects = ProjectStore(now: { clock.now }, calendar: { clock.calendar })
        let finance = FinanceStore()
        let plan = ProjectPaymentPlan(title: "收款", direction: .income, counterparty: "客户", installments: [
            ProjectPaymentInstallment(title: "一期", dueDate: BusinessDateValue(legacyText: "2026-10-29"), amount: 100)
        ])
        let project = Project(name: "跨日", location: "", expectedEndDate: BusinessDateValue(legacyText: "2026-10-27"), contractAmount: 100, paymentPlans: [plan])
        projects.setProjects([project])
        projects.setDailyLogs([log(projectID: project.id)])
        projects.setSiteTodos([todo(projectID: project.id)])
        let cache = DashboardSummaryCache()
        func get() -> DashboardSummaryModel {
            cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }
        }
        #expect(get().todayLogs.count == 1)
        #expect(get().businessSummary.scope?.duePlanAmount == 0)
        #expect(get().businessSummary.scope?.futurePlanAmount == 100)
        clock.now = ISO8601DateFormatter().date(from: "2026-10-28T16:00:00Z")!
        #expect(projects.refreshDateSensitiveStateIfNeeded())
        #expect(get().todayLogs.isEmpty)
        #expect(get().overdueTodos.count == 1)
        #expect(get().businessSummary.scope?.duePlanAmount == 100)
        #expect(get().businessSummary.scope?.futurePlanAmount == 0)
        #expect(cache.buildCount == 2)
        clock.calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        #expect(projects.refreshDateSensitiveStateIfNeeded())
        #expect(get().todayLogs.count == 1)
        #expect(get().businessSummary.scope?.duePlanAmount == 0)
        #expect(get().businessSummary.scope?.futurePlanAmount == 100)
        #expect(cache.buildCount == 3)
    }
}

extension DashboardSummaryTests {
    @Test func todaySeparatesExpensesFromLaborAndUsesTheProjectDay() {
        let clock = DashboardSummaryTestClock()
        let projects = ProjectStore(now: { clock.now }, calendar: { clock.calendar })
        let finance = FinanceStore()
        let active = Project(name: "在建", location: "", contractAmount: 100)
        let paused = Project(name: "暂停", location: "", status: .paused, contractAmount: 80, paidAmount: 10)
        let done = Project(name: "完工", location: "", status: .completed, contractAmount: 200)
        projects.setProjects([active, paused, done])
        let today = BusinessDateValue(legacyText: "2026-10-28")
        let yesterday = BusinessDateValue(legacyText: "2026-10-27")
        let midnight = BusinessDateValue.instant(ISO8601DateFormatter().date(from: "2026-10-27T16:00:00Z")!)
        projects.setProjectFinancialRecords([
            ProjectFinancialRecord(projectId: active.id, date: midnight, amount: 20),
            ProjectFinancialRecord(projectId: active.id, date: today, direction: .income, category: .collection, amount: 150),
            ProjectFinancialRecord(projectId: active.id, date: today, amount: 90, status: .draft),
            ProjectFinancialRecord(projectId: active.id, date: today, amount: 90, status: .archived),
            ProjectFinancialRecord(projectId: paused.id, date: today, amount: 3),
            ProjectFinancialRecord(projectId: paused.id, date: yesterday, amount: 5),
            ProjectFinancialRecord(projectId: done.id, date: today, amount: 100)
        ])
        finance.setLaborRecords([
            LaborRecord(date: today, workers: 2, hours: 4, unitRate: 100, note: "", projectId: active.id),
            LaborRecord(date: midnight, workers: 1, hours: 2, unitRate: .empty, note: "", projectId: active.id),
            LaborRecord(date: today, workers: 1, hours: 1, workloadUnit: .legacyUnspecified, unitRate: 2, note: "", projectId: paused.id),
            LaborRecord(date: today, workers: 1, hours: 2, unitRate: 0, note: "", projectId: paused.id),
            LaborRecord(date: yesterday, workers: 1, hours: 2, note: "", projectId: active.id),
            LaborRecord(date: today, workers: 1, hours: 2, note: "", projectId: done.id)
        ])
        let result = DashboardSummaryBuilder.build(DashboardSummaryInput(projectStore: projects, financeStore: finance)).business
        #expect(result.today.contractUnpaid == 70)
        #expect(result.today.expense == 23)
        #expect(result.today.laborCount == 4)
        #expect(result.today.laborReviewCount == 2)
        #expect(result.todayByProject[active.id]?.contractUnpaid == 0)
        #expect(result.todayByProject[active.id]?.expense == 20)
        #expect(result.todayByProject[active.id]?.laborCount == 2)
        #expect(result.todayByProject[paused.id]?.laborReviewCount == 1)
        #expect(result.todayByProject[done.id] == nil)
    }

    @Test func missingTodayExpenseIsUnknownUntilCorrectedAndDayRolloverClearsIt() {
        let clock = DashboardSummaryTestClock()
        let projects = ProjectStore(now: { clock.now }, calendar: { clock.calendar })
        let finance = FinanceStore()
        let project = Project(name: "今日账目", location: "")
        projects.setProjects([project])
        let cache = DashboardSummaryCache()
        func read() -> DashboardTodayMetrics {
            cache.value(revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance)) {
                DashboardSummaryInput(projectStore: projects, financeStore: finance)
            }.business.today
        }
        let today = BusinessDateValue(legacyText: "2026-10-28")
        var expense = ProjectFinancialRecord(projectId: project.id, date: today, amount: .empty)
        projects.setProjectFinancialRecords([expense])
        #expect(read().expense == nil)
        projects.setSiteTodos([todo(projectID: project.id)])
        #expect(read().expense == nil)
        #expect(cache.businessBuildCount == 1)
        expense.amount = 12
        projects.setProjectFinancialRecords([expense])
        #expect(read().expense == 12)
        clock.now = clock.now.addingTimeInterval(86400)
        #expect(projects.refreshDateSensitiveStateIfNeeded())
        #expect(read().expense == 0)
    }

    @Test func projectRankingReusesRowsUntilActivityOrLanguageChanges() {
        let projects = ProjectStore()
        let finance = FinanceStore()
        let rows = DashboardProjectRowsCache()
        var builds = 0
        func read(_ language: String = "zh-Hans") {
            _ = rows.value(
                revision: DashboardSummaryRevision(projectStore: projects, financeStore: finance),
                activityVersions: projects.dashboardCollectionVersions, locale: Locale(identifier: language)
            ) {
                builds += 1
                return []
            }
        }
        read()
        read()
        #expect(builds == 1)
        projects.setQuickNotes([QuickNote(content: "新记录")])
        read()
        projects.setProjectDrawings([])
        read()
        read("en")
        #expect(builds == 4)
    }

    @Test func fourFavoritesAreStableAndNeverLoseAnEntry() {
        let defaults = DashboardFocus.standard.ranked("")
        #expect(Array(defaults.prefix(4)) == [.log, .todo, .photo, .book])
        #expect(Array(DashboardFocus.quoting.ranked("").prefix(4)) == [.quote, .materials, .log, .book])
        for focus in DashboardFocus.allCases {
            let customized = focus.ranked("scan,quote,invalid,scan,todo,labor")
            #expect(Array(customized.prefix(4)) == [.scan, .quote, .todo, .labor])
            #expect(customized.count == DashboardFocus.Shortcut.allCases.count)
            #expect(Set(customized) == Set(DashboardFocus.Shortcut.allCases))
        }
    }
}
