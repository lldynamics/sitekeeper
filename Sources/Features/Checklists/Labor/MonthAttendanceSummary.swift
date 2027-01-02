import Foundation

/// Names are only unique within an individual project. A nil project is the
/// unassigned group, distinct from the all-projects filter.
struct AttendanceTeam: Hashable, Identifiable {
    let projectID: UUID?
    let name: String

    var id: Self { self }

    static func key(for record: LaborRecord) -> Self {
        Self(projectID: record.projectId, name: AttendanceDay.teamName(record))
    }
}

struct MonthAttendanceSummary {
    let teams: [AttendanceTeam]
    let repeatedNames: Set<String>
    let workdaysByTeamDay: [AttendanceTeam: [Int: Decimal]]
    let hoursByTeamDay: [AttendanceTeam: [Int: Decimal]]
    let totalWorkdaysByTeam: [AttendanceTeam: Decimal]
    let totalHoursByTeam: [AttendanceTeam: Decimal]
    let totalAmountByTeam: [AttendanceTeam: MoneyValue]
    let deductionAmountByTeam: [AttendanceTeam: MoneyValue]
    let netAmountByTeam: [AttendanceTeam: MoneyValue]
    let unsettledAmountByTeam: [AttendanceTeam: MoneyValue]
    let unconfirmed: [AttendanceTeam: Int]
    let recordedDays: [AttendanceTeam: Set<Int>]
    let latestWorkdayRateByTeam: [AttendanceTeam: MoneyValue]

    func identifier(for team: AttendanceTeam) -> String {
        guard repeatedNames.contains(team.name) else { return team.name }
        return team.name + "-" + (team.projectID?.uuidString ?? "unassigned")
    }

    func missingTeams(on day: Int) -> [AttendanceTeam] {
        teams.filter { recordedDays[$0]?.contains(day) != true }
    }

    func newWorkday(for team: AttendanceTeam, date: BusinessDateValue, override: MoneyValue) -> LaborRecord {
        LaborRecord(date: date, workers: 1, hours: 1, workloadUnit: .workday,
                    unitRate: batchRate(for: team, override: override), teamName: team.name,
                    note: AppLocalization.string("labor.attendance.quickNote"), projectId: team.projectID)
    }

    func workdays(for team: AttendanceTeam, day: Int) -> Decimal {
        workdaysByTeamDay[team]?[day] ?? .zero
    }

    func hours(for team: AttendanceTeam, day: Int) -> Decimal {
        hoursByTeamDay[team]?[day] ?? .zero
    }

    func totalWorkdays(for team: AttendanceTeam) -> Decimal {
        totalWorkdaysByTeam[team] ?? .zero
    }

    func totalHours(for team: AttendanceTeam) -> Decimal {
        totalHoursByTeam[team] ?? .zero
    }

    func totalAmount(for team: AttendanceTeam) -> MoneyValue {
        totalAmountByTeam[team] ?? .zero
    }

    func deductionAmount(for team: AttendanceTeam) -> MoneyValue {
        deductionAmountByTeam[team] ?? .zero
    }

    func netAmount(for team: AttendanceTeam) -> MoneyValue {
        netAmountByTeam[team] ?? .zero
    }

    func unsettledAmount(for team: AttendanceTeam) -> MoneyValue {
        unsettledAmountByTeam[team] ?? .zero
    }

    var canExportSettlement: Bool {
        !recordedDays.isEmpty && unconfirmed.isEmpty &&
            teams.allSatisfy { !totalWorkdays(for: $0).isNaN && !totalHours(for: $0).isNaN } &&
            totalAmountByTeam.values.reduce(MoneyValue.zero, +).isValid &&
            deductionAmountByTeam.values.reduce(MoneyValue.zero, +).isValid &&
            netAmountByTeam.values.reduce(MoneyValue.zero, +).isValid &&
            unsettledAmountByTeam.values.reduce(MoneyValue.zero, +).isValid
    }

    func latestWorkdayRate(for team: AttendanceTeam) -> MoneyValue? {
        latestWorkdayRateByTeam[team]
    }

    func batchRate(for team: AttendanceTeam, override: MoneyValue) -> MoneyValue {
        // An explicit zero is different from a missing daily rate.
        override.isEmpty ? latestWorkdayRate(for: team) ?? .empty : override
    }

    @MainActor
    func copyableYesterday(
        _ records: [LaborRecord], selectedProjectId: UUID?, calendar: Calendar, now: Date
    ) -> [LaborRecord] {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return [] }
        let today = calendar.component(.day, from: now)
        return records.filter { record in
            guard selectedProjectId == nil || record.projectId == selectedProjectId,
                  let date = Formatters.parseDateOrDateTime(record.date),
                  calendar.isDate(date, inSameDayAs: yesterday) else { return false }
            return recordedDays[AttendanceTeam.key(for: record)]?.contains(today) != true
        }
    }
}

@MainActor
private struct MonthAttendanceTotals {
    var teamSet = Set<AttendanceTeam>()
    var workdaysByTeamDay: [AttendanceTeam: [Int: Decimal]] = [:]
    var hoursByTeamDay: [AttendanceTeam: [Int: Decimal]] = [:]
    var totalWorkdaysByTeam: [AttendanceTeam: Decimal] = [:]
    var totalHoursByTeam: [AttendanceTeam: Decimal] = [:]
    var totalAmountByTeam: [AttendanceTeam: MoneyValue] = [:]
    var deductionAmountByTeam: [AttendanceTeam: MoneyValue] = [:]
    var netAmountByTeam: [AttendanceTeam: MoneyValue] = [:]
    var unsettledAmountByTeam: [AttendanceTeam: MoneyValue] = [:]
    var latest = [AttendanceTeam: Date]()
    var unconfirmed = [AttendanceTeam: Int]()
    var recordedDays: [AttendanceTeam: Set<Int>] = [:]
    var latestWorkdayRateByTeam: [AttendanceTeam: MoneyValue] = [:]

    mutating func add(_ record: LaborRecord, date: Date, day: Int) {
        let team = AttendanceTeam.key(for: record)
        recordedDays[team, default: []].insert(day)
        teamSet.insert(team)
        let workload = record.hours.isValid ? record.totalWorkload.calculationValue : .nan
        switch record.workloadUnit {
        case .workday:
            let current = workdaysByTeamDay[team]?[day] ?? .zero
            workdaysByTeamDay[team, default: [:]][day] = DecimalMath.add(current, workload)
            totalWorkdaysByTeam[team] = DecimalMath.add(totalWorkdaysByTeam[team] ?? .zero, workload)
            // build() has already applied the project filter, including the all-projects scope.
            if record.unitRate.isPositive, date >= (latest[team] ?? .distantPast) {
                latest[team] = date
                latestWorkdayRateByTeam[team] = record.unitRate
            }
        case .hour:
            let current = hoursByTeamDay[team]?[day] ?? .zero
            hoursByTeamDay[team, default: [:]][day] = DecimalMath.add(current, workload)
            totalHoursByTeam[team] = DecimalMath.add(totalHoursByTeam[team] ?? .zero, workload)
        case .legacyUnspecified:
            unconfirmed[team, default: 0] += 1
        }

        let net = ReportBuilder.laborNetPayable(record)
        totalAmountByTeam[team, default: .zero] += LaborSettlementScope.amount(record)
        deductionAmountByTeam[team, default: .zero] += ReportBuilder.laborAdvanceDeduction(record)
        netAmountByTeam[team, default: .zero] += net
        if !record.isSettled {
            unsettledAmountByTeam[team, default: .zero] += net
        }
    }

    mutating func summary(quickTeamName: String, quickProjectID: UUID?) -> MonthAttendanceSummary {
        let trimmed = quickTeamName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            teamSet.insert(AttendanceTeam(projectID: quickProjectID, name: trimmed))
        }
        var seen = Set<String>(), repeated = Set<String>()
        for team in teamSet where !seen.insert(team.name).inserted {
            repeated.insert(team.name)
        }
        let sorted = teamSet.sorted { a, b in
            if a.name != b.name { return a.name < b.name }
            return (a.projectID?.uuidString ?? "") < (b.projectID?.uuidString ?? "")
        }
        return MonthAttendanceSummary(
            teams: sorted,
            repeatedNames: repeated,
            workdaysByTeamDay: workdaysByTeamDay,
            hoursByTeamDay: hoursByTeamDay,
            totalWorkdaysByTeam: totalWorkdaysByTeam,
            totalHoursByTeam: totalHoursByTeam,
            totalAmountByTeam: totalAmountByTeam,
            deductionAmountByTeam: deductionAmountByTeam,
            netAmountByTeam: netAmountByTeam,
            unsettledAmountByTeam: unsettledAmountByTeam,
            unconfirmed: unconfirmed,
            recordedDays: recordedDays,
            latestWorkdayRateByTeam: latestWorkdayRateByTeam
        )
    }
}

extension MonthAttendanceSummary {
    @MainActor
    static func build(
        _ records: [LaborRecord], calendar: Calendar, selectedMonth: Date,
        selectedProjectId: UUID?, quickTeamName: String, quickProjectID: UUID? = nil
    ) -> MonthAttendanceSummary {
        let comps = calendar.dateComponents([.year, .month], from: selectedMonth)
        var totals = MonthAttendanceTotals()
        for record in records {
            guard selectedProjectId == nil || record.projectId == selectedProjectId else { continue }
            guard let date = Formatters.parseDateOrDateTime(record.date) else { continue }
            let rc = calendar.dateComponents([.year, .month, .day], from: date)
            guard rc.year == comps.year, rc.month == comps.month, let day = rc.day else { continue }
            totals.add(record, date: date, day: day)
        }
        return totals.summary(quickTeamName: quickTeamName, quickProjectID: selectedProjectId ?? quickProjectID)
    }
}
