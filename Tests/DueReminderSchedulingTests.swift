import Foundation
import Testing
import UserNotifications
@testable import sitekeeper

@MainActor
struct DueReminderSchedulingTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 10))!
    }

    private func overdueSnapshot(count: Int = 60) -> DueReminderSnapshot {
        DueReminderSnapshot(
            projects: [],
            todos: (0..<count).map { SiteTodo(title: "Overdue \($0)", dueDate: BusinessDateValue(legacyText: "2026-10-14")) },
            financialRecords: []
        )
    }

    @Test func overdueBacklogLeavesFutureReminderScheduled() throws {
        let future = SiteTodo(title: "Tomorrow", dueDate: BusinessDateValue(legacyText: "2026-10-16"))
        let overdue = overdueSnapshot()
        let snapshot = DueReminderSnapshot(projects: [], todos: overdue.todos + [future], financialRecords: [])
        let plans = DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar)
        #expect(plans.count == 2)
        #expect(plans.contains { $0.identifier.hasSuffix(future.id.uuidString) })
        let summary = try #require(plans.first { $0.kind == .overdueSummary })
        #expect(summary.fireDate == now.addingTimeInterval(60))
        #expect(DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar, limit: 1)
            .map(\.kind) == [.todo])
        #expect(DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar, limit: 0).isEmpty)
    }

    @Test func futureQuotaAndClosedItemsAreRespected() {
        let future = (0..<70).map { SiteTodo(title: "Future \($0)", dueDate: BusinessDateValue(legacyText: "2026-10-16")) }
        let closed = SiteTodo(title: "Closed", dueDate: BusinessDateValue(legacyText: "2026-10-14"), isDone: true)
        let snapshot = DueReminderSnapshot(projects: [], todos: future + overdueSnapshot().todos + [closed], financialRecords: [])
        let plans = DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar)
        #expect(plans.count == 60)
        #expect(plans.allSatisfy { $0.kind == .todo && $0.fireDate > now })
    }

    @Test func storedGregorianDatesKeepTheirMeaningWithBuddhistSystemCalendar() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = buddhist.timeZone
        let tomorrow = SiteTodo(title: "Tomorrow", dueDate: BusinessDateValue(legacyText: "2026-10-16"))
        let plans = DueReminderPlanBuilder.makePlans(
            snapshot: DueReminderSnapshot(projects: [], todos: [tomorrow], financialRecords: []),
            now: now, calendar: buddhist
        )
        let plan = try #require(plans.first)
        #expect(plan.kind == .todo)
        #expect(plan.fireDate == gregorian.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: 9)))
    }

    @Test func summaryCombinesFinancialAndTodoItemsAndRejectsInvalidDates() throws {
        let financial = ProjectFinancialRecord(projectId: UUID(), direction: .income, amount: NumericInputSupport.money("100"), dueDate: BusinessDateValue(legacyText: "2026-10-14"), reminderStatus: .pending)
        let invalid = SiteTodo(title: "Invalid date", dueDate: BusinessDateValue(legacyText: "2026-02-30"))
        let snapshot = DueReminderSnapshot(projects: [], todos: overdueSnapshot(count: 1).todos + [invalid], financialRecords: [financial])
        let plans = DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar)
        let summary = try #require(plans.first)
        #expect(plans.count == 1)
        #expect(summary.kind == .overdueSummary)
        #expect(summary.body.contains("1"))
        #expect(!summary.body.contains("2"))
    }

    @Test func archivedAndCompletedProjectsDoNotScheduleNotifications() {
        let active = Project(name: "Active", location: "", status: .active)
        let archived = Project(name: "Archived", location: "", status: .archived)
        let completed = Project(name: "Completed", location: "", status: .completed)
        let todos = [
            SiteTodo(title: "Unassigned", dueDate: BusinessDateValue(legacyText: "2026-10-16"), projectId: nil),
            SiteTodo(title: "Active Todo", dueDate: BusinessDateValue(legacyText: "2026-10-16"), projectId: active.id),
            SiteTodo(title: "Archived Todo", dueDate: BusinessDateValue(legacyText: "2026-10-16"), projectId: archived.id),
            SiteTodo(title: "Completed Todo", dueDate: BusinessDateValue(legacyText: "2026-10-16"), projectId: completed.id)
        ]
        let records = [
            ProjectFinancialRecord(projectId: archived.id, direction: .income, amount: 100, dueDate: BusinessDateValue(legacyText: "2026-10-16"), reminderStatus: .pending)
        ]
        let snapshot = DueReminderSnapshot(projects: [active, archived, completed], todos: todos, financialRecords: records)
        let plans = DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar)
        #expect(plans.count == 2)
        #expect(plans.allSatisfy { !$0.body.contains("Archived") && !$0.body.contains("Completed") })
    }

    @Test func refreshPreservesPendingTriggerAndDoesNotRepeatDeliveredSummaryAfterRestart() async throws {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        var instant = now
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { instant }, calendar: calendar)
        await scheduler.refresh(snapshot: overdueSnapshot())
        let original = try #require(fixture.center.requests.values.first)
        instant = instant.addingTimeInterval(30)
        await scheduler.refresh(snapshot: overdueSnapshot(count: 1))
        #expect(fixture.center.added.count == 2)
        #expect(fixture.center.requests[original.identifier]?.content.body.contains("60") == false)
        #expect((fixture.center.requests[original.identifier]?.trigger as? UNCalendarNotificationTrigger)?.dateComponents
            == (original.trigger as? UNCalendarNotificationTrigger)?.dateComponents)

        // Simulate system delivery and then a cold app launch with the same preferences.
        fixture.center.requests.removeAll()
        let restarted = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { instant }, calendar: calendar)
        await restarted.refresh(snapshot: overdueSnapshot())
        #expect(fixture.center.requests.isEmpty)
        #expect(fixture.center.added.count == 2)
        instant = calendar.date(byAdding: .day, value: 1, to: instant)!
        await restarted.refresh(snapshot: overdueSnapshot())
        #expect(fixture.center.requests.count == 1)
        #expect(fixture.center.added.count == 3)
    }

    @Test func completionRemovesSummaryAndFailedSchedulingCanRetry() async {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        fixture.center.failNextAdd = true
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        await scheduler.refresh(snapshot: overdueSnapshot())
        #expect(!fixture.preferences.contains(UserPreferenceKeys.dueOverdueSummaryScheduledAt))
        await scheduler.refresh(snapshot: overdueSnapshot())
        #expect(fixture.center.requests.count == 1)
        await scheduler.refresh(snapshot: DueReminderSnapshot(projects: [], todos: [], financialRecords: []))
        #expect(fixture.center.requests.isEmpty)
    }

    @Test func enablingPrivacyLockRedactsPendingAndRevokesDeliveredCounts() async throws {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        await scheduler.refresh(snapshot: overdueSnapshot())
        let request = try #require(fixture.center.requests.values.first)
        #expect(request.content.body.contains("60"))
        fixture.center.delivered[request.identifier] = request
        fixture.preferences.set(true, for: UserPreferenceKeys.appLockBiometricEnabled)
        await scheduler.refresh(snapshot: overdueSnapshot())
        let updated = try #require(fixture.center.requests[request.identifier])
        #expect(updated.content.body == AppLocalization.string("打开应用查看到期事项。"))
        #expect(fixture.center.delivered[request.identifier] == nil)
    }

    @Test func failedPrivateSummaryReplacementRevokesCountsAndCanRetry() async throws {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        let future = SiteTodo(title: "Tomorrow", dueDate: BusinessDateValue(legacyText: "2026-10-16"))
        let snapshot = DueReminderSnapshot(projects: [], todos: overdueSnapshot().todos + [future], financialRecords: [])
        let unrelated = UNNotificationRequest(identifier: "other-feature", content: UNMutableNotificationContent(), trigger: nil)
        fixture.center.requests[unrelated.identifier] = unrelated
        await scheduler.refresh(snapshot: snapshot)
        let id = DueReminderPlanBuilder.overdueSummaryIdentifier(now: now, calendar: calendar)
        let original = try #require(fixture.center.requests[id])
        #expect(original.content.body.contains("60"))
        fixture.center.delivered[id] = original
        let remaining = Set(fixture.center.requests.keys).subtracting([id])
        #expect(remaining.count == 2)

        fixture.preferences.set(true, for: UserPreferenceKeys.appLockBiometricEnabled)
        fixture.center.beforeAdd = { #expect(Set(fixture.center.requests.keys) == remaining) }
        fixture.center.failNextAdd = true
        await scheduler.refresh(snapshot: snapshot)
        fixture.center.beforeAdd = nil
        #expect(Set(fixture.center.requests.keys) == remaining)
        #expect(fixture.center.delivered[id] == nil)
        #expect(!fixture.preferences.contains(UserPreferenceKeys.dueOverdueSummaryScheduledAt))

        await scheduler.refresh(snapshot: snapshot)
        #expect(fixture.center.requests[id]?.content.body == AppLocalization.string("打开应用查看到期事项。"))
        #expect(fixture.preferences.contains(UserPreferenceKeys.dueOverdueSummaryScheduledAt))
    }

    @Test func failedCountUpdateWithoutPrivacyLockPreservesPendingSummary() async throws {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        await scheduler.refresh(snapshot: overdueSnapshot())
        let original = try #require(fixture.center.requests.values.first)
        fixture.center.failNextAdd = true
        await scheduler.refresh(snapshot: overdueSnapshot(count: 1))
        #expect(fixture.center.requests[original.identifier]?.content.body == original.content.body)
        #expect(fixture.preferences.contains(UserPreferenceKeys.dueOverdueSummaryScheduledAt))
    }

    @Test func disablingWaitsForSuspendedAddThenRemovesOnlyAppRequests() async {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let unrelated = UNNotificationRequest(identifier: "other-feature", content: UNMutableNotificationContent(), trigger: nil)
        fixture.center.requests[unrelated.identifier] = unrelated
        let gate = ReminderAddGate()
        fixture.center.beforeAdd = { await gate.suspend() }
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        let refresh = Task { await scheduler.refresh(snapshot: overdueSnapshot(count: 1)) }
        await gate.waitUntilSuspended()
        let clear = Task { await scheduler.clearPendingNotifications() }
        await Task.yield()
        gate.resume()
        await refresh.value
        await clear.value
        #expect(Set(fixture.center.requests.keys) == ["other-feature"])
    }

    @Test func revokesDeletedAndLegacyDeliveredReminders() async throws {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let todo = SiteTodo(title: "Private job", dueDate: BusinessDateValue(legacyText: "2026-10-16"))
        let snapshot = DueReminderSnapshot(projects: [], todos: [todo], financialRecords: [])
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        await scheduler.refresh(snapshot: snapshot)
        let pending = try #require(fixture.center.requests.values.first)
        #expect(!pending.content.body.contains(todo.title))
        let legacy = UNMutableNotificationContent()
        legacy.body = todo.title
        fixture.center.delivered[pending.identifier] = UNNotificationRequest(identifier: pending.identifier, content: legacy, trigger: nil)
        fixture.center.delivered["other"] = UNNotificationRequest(identifier: "other", content: legacy, trigger: nil)
        await scheduler.refresh(snapshot: snapshot)
        #expect(Set(fixture.center.delivered.keys) == ["other"])
        fixture.center.delivered[pending.identifier] = pending
        await scheduler.refresh(snapshot: DueReminderSnapshot(projects: [], todos: [], financialRecords: []))
        #expect(Set(fixture.center.delivered.keys) == ["other"])
        fixture.center.delivered[pending.identifier] = pending
        await scheduler.clearPendingNotifications()
        #expect(Set(fixture.center.delivered.keys) == ["other"])
    }

    @Test func cancellingUndeliveredSummaryAllowsSameDayRescheduling() async {
        let fixture = ReminderFixture()
        defer { fixture.cleanUp() }
        let scheduler = DueReminderNotificationScheduler(center: fixture.center, preferences: fixture.preferences, now: { now }, calendar: calendar)
        await scheduler.refresh(snapshot: overdueSnapshot(count: 1))
        await scheduler.clearPendingNotifications()
        #expect(fixture.center.requests.isEmpty)
        #expect(!fixture.preferences.contains(UserPreferenceKeys.dueOverdueSummaryScheduledAt))
        await scheduler.refresh(snapshot: overdueSnapshot(count: 1))
        #expect(fixture.center.requests.count == 1)
        #expect(fixture.center.added.count == 2)
    }

    @Test func slashFormattedDatesAndCompletedProjectsAreHandledCorrectly() {
        let completedProject = Project(name: "Done", location: "", status: .completed)
        let activeProject = Project(name: "Active", location: "", status: .active)
        let ignoredTodo = SiteTodo(title: "Completed Project Todo", dueDate: BusinessDateValue(legacyText: "2026/10/16"), projectId: completedProject.id)
        let futureSlash = SiteTodo(title: "Future Slash", dueDate: BusinessDateValue(legacyText: "2026/10/16"), projectId: activeProject.id)
        let overdueSlash = SiteTodo(title: "Overdue Slash", dueDate: BusinessDateValue(legacyText: "2026/10/14"), projectId: activeProject.id)
        let snapshot = DueReminderSnapshot(
            projects: [completedProject, activeProject],
            todos: [ignoredTodo, futureSlash, overdueSlash],
            financialRecords: []
        )

        let plans = DueReminderPlanBuilder.makePlans(snapshot: snapshot, now: now, calendar: calendar, limit: 60)
        #expect(plans.map(\.kind) == [.todo, .overdueSummary])
        #expect(plans.contains { $0.identifier.hasSuffix(futureSlash.id.uuidString) })
        #expect(!plans.contains { $0.identifier.hasSuffix(ignoredTodo.id.uuidString) })
    }
}

@MainActor
private struct ReminderFixture {
    let suite = "DueReminderSchedulingTests.\(UUID().uuidString)"
    let center = FakeReminderCenter()
    let preferences: UserPreferencesStore

    init() {
        preferences = UserPreferencesStore(defaults: UserDefaults(suiteName: suite)!)
    }

    func cleanUp() { preferences.removePersistentDomain(forName: suite) }
}

@MainActor
private final class FakeReminderCenter: DueReminderNotificationDelivering {
    var requests: [String: UNNotificationRequest] = [:]
    var added: [String] = []
    var delivered: [String: UNNotificationRequest] = [:]
    var failNextAdd = false
    var beforeAdd: (() async -> Void)?

    func requestAuthorization(options _: UNAuthorizationOptions) async throws -> Bool { true }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(requests.values) }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        for identifier in identifiers { requests.removeValue(forKey: identifier) }
    }

    func deliveredNotificationRequests() async -> [UNNotificationRequest] { Array(delivered.values) }
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        for identifier in identifiers { delivered.removeValue(forKey: identifier) }
    }

    func add(_ request: UNNotificationRequest) async throws {
        await beforeAdd?()
        if failNextAdd {
            failNextAdd = false
            throw CocoaError(.fileWriteUnknown)
        }
        requests[request.identifier] = request
        added.append(request.identifier)
    }
}

@MainActor
private final class ReminderAddGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation {
            continuation = $0
            started?.resume()
            started = nil
        }
    }

    func waitUntilSuspended() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { started = $0 }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
