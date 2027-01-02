import Foundation
import PDFKit
import Testing
@testable import sitekeeper

@MainActor
struct LaborSettlementRegressionTests {
    private let date = BusinessDateValue(legacyText: "2026-12-01")

    private func record(_ projectID: UUID, rate: MoneyValue = 300, deduction: MoneyValue = .empty) -> LaborRecord {
        LaborRecord(date: date, workers: 1, hours: 1, workloadUnit: .workday,
                    unitRate: rate, teamName: "Team A", note: "", projectId: projectID,
                    advanceDeduction: deduction)
    }

    private func plan(_ projectID: UUID, _ records: [LaborRecord]) -> LaborSettlementFinancePlan {
        LaborSettlementWorkflowService.buildPlan(
            projectID: projectID, selectedIDs: Set(records.map(\.id)), allRecords: records,
            existingFinancialRecordIDs: []
        )
    }

    private func summary(_ records: [LaborRecord], projectID: UUID? = nil) throws -> MonthAttendanceSummary {
        let month = try #require(Formatters.parseDateOrDateTime(date))
        return MonthAttendanceSummary.build(records, calendar: .current, selectedMonth: month,
                                            selectedProjectId: projectID, quickTeamName: "")
    }

    @Test func signedDeductionsMatchAcrossOverviewExportAttendanceAndPosting() throws {
        let projectID = UUID()
        let overpaid = record(projectID, deduction: 500)
        let payable = record(projectID, rate: 800, deduction: 100)
        var paid = record(projectID, rate: 180, deduction: 60)
        paid.isSettled = true
        let rows = [overpaid, payable, paid]
        let totals = LaborSettlementTotals(rows)
        let month = try summary(rows)
        #expect(totals.total == 1280)
        #expect(totals.net == 620)
        #expect(totals.settled == 120)
        #expect(totals.unsettled == 500)
        #expect(month.unsettledAmount(for: AttendanceTeam.key(for: overpaid)) == totals.unsettled)
        #expect(month.netAmount(for: AttendanceTeam.key(for: overpaid)) == totals.net)
        #expect(month.canExportSettlement)
        #expect(plan(projectID, [overpaid, payable]).netPayableMoney == totals.unsettled)
        #expect(plan(projectID, [overpaid]).netPayableMoney == -200)
        #expect(!plan(projectID, [overpaid]).canPostFinanceRecord)
        let html = String(decoding: LaborRecordExportBuilder.makeHTML(records: rows, projects: []), as: UTF8.self)
        #expect(html.contains(AppLocalization.string("待结算") + " " + ReportBuilder.money(totals.unsettled)))
        #expect(html.contains(ReportBuilder.money(-200)))
    }

    @Test func priceAndUnitProblemsPreventFormalSettlementAndDoNotDisplayZero() throws {
        let id = UUID()
        let day = try #require(date.calendarDay())
        var legacy = record(id)
        legacy.workloadUnit = .legacyUnspecified
        var broken = record(id)
        broken.hours = QuantityValue(.nan)
        let invalid = [legacy, broken, record(id, rate: .empty), record(id, deduction: MoneyValue(.nan))]
        let valid = record(id)
        for row in invalid {
            let records = [valid, row]
            let scope = LaborSettlementScope(projectID: id, team: "", trade: "", start: day, end: day,
                                             signerName: "", records: records, projects: [])
            #expect(!scope.canExportSettlement)
            #expect(!plan(id, records).canPostFinanceRecord)
            #expect(!LaborSettlementTotals(records).unsettled.isValid)
            let month = try summary(records)
            #expect(!month.canExportSettlement)
            #expect(!month.unsettledAmount(for: AttendanceTeam.key(for: row)).isValid)
        }
        let totals = LaborSettlementTotals([broken])
        #expect(!totals.workdays.isValid)
        #expect(LaborSettlementTotals.workloadText(totals.workdays, unit: "d") == AppLocalization.string("数量待核对"))
        #expect(LaborSettlementScope.displayMoney(totals.unsettled) == AppLocalization.string("待核对"))
        #expect(LaborSettlementTotals([record(id, rate: 0)]).isValid)
    }

    @Test func allProjectsRateAndCopyWorkAcrossMonthBoundary() throws {
        let a = UUID(), b = UUID()
        var yesterday = record(b, rate: 410)
        yesterday.date = BusinessDateValue(legacyText: "2026-11-30")
        yesterday.teamName = "Team B"
        let today = record(a)
        var later = record(b, rate: 320)
        later.date = BusinessDateValue(legacyText: "2026-12-02")
        let records = [later, today, yesterday]
        let month = try summary(records)
        let onlyA = try summary(records, projectID: a)
        #expect(month.batchRate(for: AttendanceTeam.key(for: later), override: .empty) == 320)
        #expect(onlyA.batchRate(for: AttendanceTeam.key(for: today), override: .empty) == 300)
        #expect(month.batchRate(for: AttendanceTeam.key(for: today), override: 0) == 0)
        #expect(month.batchRate(for: AttendanceTeam(projectID: a, name: "New Team"), override: .empty).isEmpty)
        let now = try #require(Formatters.parseDateOrDateTime(date))
        let emptyMonth = try summary([yesterday])
        #expect(emptyMonth.teams.isEmpty)
        #expect(emptyMonth.copyableYesterday([yesterday], selectedProjectId: nil, calendar: .current, now: now).map(\.id) == [yesterday.id])
        #expect(plan(a, records).suggestedCounterparty == "Team A")
        #expect(plan(b, [yesterday]).suggestedCounterparty == "Team B")
        #expect(plan(b, records).suggestedCounterparty.isEmpty)
    }

    @Test func identicallyNamedTeamsKeepSeparateAttendanceRatesAndOwnership() throws {
        let a = UUID(), b = UUID()
        let aToday = record(a, rate: 220)
        var bYesterday = record(b, rate: 490)
        bYesterday.date = BusinessDateValue(legacyText: "2026-12-02")
        var unassigned = record(a, rate: 350)
        unassigned.date = bYesterday.date
        unassigned.projectId = nil
        let rows = [aToday, bYesterday, unassigned]
        let month = try summary(rows)
        let teamA = AttendanceTeam.key(for: aToday)
        let teamB = AttendanceTeam.key(for: bYesterday)
        let noProject = AttendanceTeam.key(for: unassigned)
        #expect(Set(month.teams) == Set([teamA, teamB, noProject]))
        #expect(month.identifier(for: teamA) != month.identifier(for: teamB))
        #expect(month.netAmount(for: teamA) == 220)
        #expect(month.netAmount(for: teamB) == 490)
        #expect(month.netAmount(for: noProject) == 350)
        #expect(Set(month.missingTeams(on: 1)) == Set([teamB, noProject]))
        let bAdded = month.newWorkday(for: teamB, date: date, override: .empty)
        #expect(bAdded.projectId == b && bAdded.unitRate == 490)
        let unassignedAdded = month.newWorkday(for: noProject, date: date, override: .empty)
        #expect(unassignedAdded.projectId == nil && unassignedAdded.unitRate == 350)
        let now = try #require(Formatters.parseDateOrDateTime(date))
        let selection = AttendanceDay(team: noProject.name, date: now, filter: nil, rate: "")
        #expect(selection.matches(unassignedAdded))
        #expect(!selection.matches(aToday))
        #expect(!selection.matches(bAdded))
        let prior = BusinessDateValue(legacyText: "2026-11-30")
        var sameA = aToday
        sameA.id = UUID()
        sameA.date = prior
        bYesterday.date = prior
        unassigned.date = prior
        let candidates = [sameA, bYesterday, unassigned, aToday]
        let fresh = try summary(candidates)
        let copied = fresh.copyableYesterday(candidates, selectedProjectId: nil, calendar: .current, now: now)
        #expect(copied.map(\.id) == [bYesterday.id, unassigned.id])
        let copiedB = fresh.copyableYesterday(candidates, selectedProjectId: b, calendar: .current, now: now)
        #expect(copiedB.map(\.id) == [bYesterday.id])
    }

    @Test func staleAndAlreadySettledRecordsCannotBePosted() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        let project = Project(name: "A", location: "")
        store.appendProject(project)
        let row = record(project.id)
        let preview = plan(project.id, [row])
        var edited = row
        edited.unitRate = 500
        var settled = row
        settled.isSettled = true
        for current in [edited, settled] {
            store.replaceLaborRecords([current])
            do {
                _ = try await store.settleLaborRecordsWithFinance(
                    plan: preview, counterparty: "", date: date, note: "", createFinancialExpense: true
                )
                Issue.record("Expected stale-source rejection")
            } catch BusinessWorkflowError.staleSource {}
            #expect(store.projectFinancialRecords.isEmpty)
            #expect(store.laborRecords.first?.matchesSettlementSnapshot(current) == true)
            #expect(!store.savingPaymentProjects.contains(project.id))
        }
        try await store.flushSaveOrThrow()
    }

    @Test func failedSettlementProtectsConcurrentEditsAndReleasesProjectLock() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DataStore(storageDirectory: dir)
        await store.awaitInitialLoad()
        let project = Project(name: "A", location: "")
        let other = Project(name: "B", location: "")
        store.appendProject(project)
        store.appendProject(other)
        let target = record(project.id)
        let addition = record(other.id)
        store.appendLaborRecord(target)
        let preview = plan(project.id, [target])
        do {
            _ = try await LaborSettlementWorkflowService.settleAndRecordExpense(
                plan: preview, counterparty: "Team A", date: date, note: "", createFinancialExpense: true, store: store
            ) {
                #expect(store.savingPaymentProjects.contains(project.id))
                #expect(!store.savingPaymentProjects.contains(other.id))
                do {
                    _ = try await store.settleLaborRecordsWithFinance(
                        plan: preview, counterparty: "", date: self.date, note: "", createFinancialExpense: true
                    )
                    Issue.record("Expected in-progress rejection")
                } catch BusinessWorkflowError.operationInProgress {}
                var concurrent = try #require(store.laborRecords.first)
                concurrent.note = "Edited while saving"
                store.updateLaborRecord(concurrent)
                store.appendLaborRecord(addition)
                throw CancellationError()
            }
            Issue.record("Expected persistence failure")
        } catch is CancellationError {}
        #expect(store.projectFinancialRecords.isEmpty)
        #expect(store.laborRecords.map(\.id) == [target.id, addition.id])
        let result = try #require(store.laborRecords.first)
        #expect(!result.isSettled)
        #expect(result.linkedFinancialRecordID == nil)
        #expect(result.note == "Edited while saving")
        #expect(!store.savingPaymentProjects.contains(project.id))
        try await store.flushSaveOrThrow()
    }

    @Test func oversizedTeamNamePaginatesWithoutDroppingLastLineOrSignature() throws {
        var row = record(UUID())
        row.teamName = String(repeating: "工", count: 2000) + "\nZZZ"
        let data = LaborRecordExportBuilder.makeSettlementPDF(records: [row], projects: [], dateRangeText: "2026-12")
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount > 1 && pdf.pageCount < 50)
        let text = try #require(pdf.string)
        #expect(text.contains("ZZZ"))
        #expect(text.contains(AppLocalization.string("待签字")))
    }
}
