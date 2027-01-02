import SwiftUI

struct AttendanceDay: Identifiable {
    let id = UUID()
    let team: String
    let date: Date
    let filter: UUID?
    let rate: String
    var isNewTeam = false

    static func displayWorkload(_ value: Decimal) -> String {
        value.isNaN ? "—" : DecimalFieldStorage.value(value).text
    }

    static func teamName(_ record: LaborRecord) -> String {
        let team = record.teamName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !team.isEmpty { return team }
        let workType = record.workType.trimmingCharacters(in: .whitespacesAndNewlines)
        return workType.isEmpty ? AppLocalization.string("未分组") : workType
    }

    func matches(_ record: LaborRecord) -> Bool {
        guard !isNewTeam, record.projectId == filter, Self.teamName(record) == team,
              let recorded = Formatters.parseDateOrDateTime(record.date) else { return false }
        return Calendar.current.isDate(recorded, inSameDayAs: date)
    }

    func newRecord(duration: String, price: String, projectID: UUID?) -> LaborRecord? {
        guard (isNewTeam && filter == nil) || filter == projectID,
              InputValidator.validate(duration, kind: .days, requirement: .requiredPositive).isValid,
              InputValidator.validate(price, kind: .laborRate, requirement: .optionalNonNegative).isValid else { return nil }
        return LaborRecord(date: .day(CalendarDay(date: date)), workers: NumericInputSupport.quantity("1"),
                           hours: NumericInputSupport.quantity(duration), workloadUnit: .workday,
                           unitRate: NumericInputSupport.money(price), teamName: team,
                           note: AppLocalization.string("labor.attendance.quickNote"), projectId: projectID)
    }
}

struct AttendanceDaySheet: View {
    private enum Assignment: Hashable {
        case choose, unassigned, project(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store
    let day: AttendanceDay
    let onAdd: () -> Void
    @State private var assignment: Assignment
    @State private var didSuggestProject = false
    @State private var quantity = "1"
    @State private var price: String
    @State private var editing: LaborRecord?
    @State private var notice: OperationToastNotice?
    @State private var deletion = UndoableDeletionCoordinator()

    init(day: AttendanceDay, onAdd: @escaping () -> Void) {
        self.day = day
        self.onAdd = onAdd
        _price = State(initialValue: day.rate)
        _assignment = State(initialValue: day.filter.map(Assignment.project) ?? (day.isNewTeam ? .choose : .unassigned))
    }

    private var addition: LaborRecord? {
        let id: UUID?
        switch assignment {
        case .choose: return nil
        case .unassigned: id = nil
        case .project(let projectID):
            guard store.projects.contains(where: { $0.id == projectID }) else { return nil }
            id = projectID
        }
        return day.newRecord(duration: quantity, price: price, projectID: id)
    }

    var body: some View {
        let records = store.laborRecords.filter(day.matches)
        NavigationStack {
            Form {
                if !records.isEmpty {
                    Section(AppLocalization.string("当日记录")) {
                        ForEach(records) { record in
                            Button { editing = record } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text([store.projects.first { $0.id == record.projectId }?.name ?? AppLocalization.string("未关联项目"),
                                          record.workType].filter { !$0.isEmpty }.joined(separator: " · "))
                                    Text("\(record.workers.wireText) × \(record.hours.wireText) \(record.workloadUnit.displayName) · \(LaborSettlementScope.displayMoney(ReportBuilder.laborNetPayable(record)))")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if record.isSettled { Text(AppLocalization.string("已结清")).font(.caption) }
                                }
                            }
                            .disabled(!store.canEditBusinessData)
                            .accessibilityIdentifier("attendance-record-" + record.id.uuidString)
                        }
                    }
                }
                Section(AppLocalization.string("新增人工记录")) {
                    if day.filter == nil, day.isNewTeam {
                        Picker(AppLocalization.string("归属项目"), selection: $assignment) {
                            Text(AppLocalization.string("选择工程")).tag(Assignment.choose)
                            Text(AppLocalization.string("不关联工程")).tag(Assignment.unassigned)
                            ForEach(store.projects) { project in Text(project.name).tag(Assignment.project(project.id)) }
                        }
                    } else if let project = store.projects.first(where: { $0.id == day.filter }) {
                        LabeledContent(AppLocalization.string("当前工程"), value: project.name)
                    }
                    HStack {
                        ForEach(["0.5", "1", "1.5"], id: \.self) { value in
                            Button { quantity = value } label: {
                                Text("\(value) \(AppLocalization.string("工天"))").frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .tint(quantity == value ? Color.appPrimaryAction : Color.secondary)
                            .accessibilityIdentifier("attendance-preset-" + value)
                        }
                    }
                    LabeledContent(AppLocalization.string("工天")) {
                        TextField(AppLocalization.string("工天"), text: $quantity.numericInput(.days))
                            .formNumericKeyboard().multilineTextAlignment(.trailing)
                    }
                    NumericInputValidationHint(validation: InputValidator.validate(quantity, kind: .days, requirement: .requiredPositive))
                    LabeledContent(AppLocalization.string("元/天")) {
                        TextField(AppLocalization.string("元/天"), text: $price.numericInput(.laborRate))
                            .formNumericKeyboard().multilineTextAlignment(.trailing)
                    }
                    NumericInputValidationHint(validation: InputValidator.validate(price, kind: .laborRate, requirement: .optionalNonNegative))
                    Button(AppLocalization.string("确认新增工天")) {
                        guard store.canEditBusinessData, let record = addition else { return }
                        store.appendLaborRecord(record)
                        store.scheduleSave()
                        onAdd()
                        dismiss()
                    }
                    .disabled(!store.canEditBusinessData || addition == nil)
                    .accessibilityIdentifier("labor-attendance-confirm")
                }
            }
            .navigationTitle("\(day.team) · \(Formatters.date.string(from: day.date))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
            .onAppear {
                guard !didSuggestProject else { return }
                didSuggestProject = true
                if assignment == .choose, let id = store.currentEntryProjectID { assignment = .project(id) }
            }
            .operationToast(notice: $notice)
            .sheet(item: $editing) { record in
                LaborRecordEditSheet(record: record, projects: store.projects) { updated in
                    guard isCurrent(record), store.updateLaborRecord(updated) else { return }
                    store.scheduleSave()
                    notice = .info(AppLocalization.string("已更新人工记录"))
                } onDelete: { target in
                    guard isCurrent(target) else { return }
                    deletion.deleteLabor([target.id], from: store, notice: $notice)
                }
            }
            .onDisappear { deletion.flushPendingCommit() }
        }
    }

    private func isCurrent(_ record: LaborRecord) -> Bool {
        guard store.canEditBusinessData, let current = store.laborRecords.first(where: { $0.id == record.id }),
              BusinessDraftStore.fingerprint(record) == BusinessDraftStore.fingerprint(current) else {
            notice = .info(AppLocalization.string("记录已变化，请重新打开核对。"))
            return false
        }
        return true
    }
}

extension LaborAttendanceMatrixSheet {
    func isWeekend(day: Int) -> Bool {
        var components = calendar.dateComponents([.year, .month], from: selectedMonth)
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        return calendar.isDateInWeekend(date)
    }

    func batchAttendanceStrip(summary: MonthAttendanceSummary, today: Int) -> some View {
        let missingCount = summary.missingTeams(on: today).count
        let yesterdayCount = yesterdayCopyableRecords(summary: summary).count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.tight) {
                Button {
                    if missingCount > 0 {
                        showMarkAllConfirm = true
                    } else {
                        notice = .info(AppLocalization.string("labor.attendance.batchNothingToAdd"))
                    }
                } label: {
                    Label(AppLocalization.string("labor.attendance.markAllToday"), systemImage: "checkmark.circle.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.appPrimaryAction)
                .controlSize(.small)
                .disabled(!store.canEditBusinessData)
                .accessibilityIdentifier("labor-attendance-mark-all-today")

                Button {
                    if yesterdayCount > 0 {
                        showCopyYesterdayConfirm = true
                    } else {
                        notice = .info(AppLocalization.string("labor.attendance.yesterdayEmpty"))
                    }
                } label: {
                    Label(AppLocalization.string("labor.attendance.copyYesterday"), systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.canEditBusinessData)
                .accessibilityIdentifier("labor-attendance-copy-yesterday")
            }
            .padding(.vertical, 2)
        }
    }

    func yesterdayCopyableRecords(summary: MonthAttendanceSummary) -> [LaborRecord] {
        summary.copyableYesterday(store.laborRecords, selectedProjectId: selectedProjectId, calendar: calendar, now: Date())
    }

    func markAllTeamsPresentToday(teams: [AttendanceTeam], summary: MonthAttendanceSummary) {
        guard store.canEditBusinessData, !teams.isEmpty else { return }
        let todayDate = BusinessDateValue.day(CalendarDay(date: Date()))
        guard InputValidator.validate(quickRate, kind: .laborRate, requirement: .optionalNonNegative).isValid else {
            notice = .info(AppLocalization.string("金额待核对"))
            return
        }
        let quickMoney = NumericInputSupport.money(quickRate)
        var added = 0
        for team in teams {
            let record = summary.newWorkday(for: team, date: todayDate, override: quickMoney)
            store.appendLaborRecord(record)
            added += 1
        }
        if added > 0 {
            store.scheduleSave()
            AppHaptics.success()
            notice = .info(String(format: AppLocalization.string("labor.attendance.batchAddedFormat"), Int64(added)))
        }
    }

    func copyYesterdayAttendance(records: [LaborRecord]) {
        guard store.canEditBusinessData, !records.isEmpty else { return }
        let todayDate = BusinessDateValue.day(CalendarDay(date: Date()))
        for source in records {
            let copied = LaborRecord(
                date: todayDate,
                workers: source.workers,
                hours: source.hours,
                workloadUnit: source.workloadUnit,
                unitRate: source.unitRate,
                workType: source.workType,
                teamName: source.teamName,
                isSettled: false,
                note: source.note,
                projectId: source.projectId
            )
            store.appendLaborRecord(copied)
        }
        store.scheduleSave()
        AppHaptics.success()
        notice = .info(String(format: AppLocalization.string("labor.attendance.batchAddedFormat"), Int64(records.count)))
    }
}

struct TeamAttendanceSettlementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store
    let team: AttendanceTeam
    let title: String
    let selectedMonth: Date
    let onSettled: (Int) -> Void

    private var monthRecords: [LaborRecord] {
        let calendar = Calendar.current
        return store.laborRecords.filter { record in
            guard AttendanceTeam.key(for: record) == team else { return false }
            guard let date = Formatters.parseDateOrDateTime(record.date) else { return false }
            return calendar.isDate(date, equalTo: selectedMonth, toGranularity: .month)
        }
        .sorted { $0.date.storageText > $1.date.storageText }
    }

    private var unsettledRecords: [LaborRecord] {
        monthRecords.filter { !$0.isSettled }
    }

    var body: some View {
        let records = monthRecords
        let unsettled = unsettledRecords
        NavigationStack {
            List {
                if !unsettled.isEmpty {
                    Section {
                        Button {
                            markAllSettled(unsettled)
                        } label: {
                            Label(
                                String(format: AppLocalization.string("labor.attendance.markAllSettled"), Int64(unsettled.count)),
                                systemImage: "checkmark.seal.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.appProminent(tint: .appSuccess))
                        .disabled(!store.canEditBusinessData || !LaborSettlementTotals(unsettled).isValid)
                        .accessibilityIdentifier("labor-team-mark-all-settled")
                    }
                }

                Section(String(format: AppLocalization.string("%lld 条"), Int64(records.count))) {
                    ForEach(records) { record in
                        HStack(alignment: .top, spacing: AppSpacing.tight) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(Formatters.displayDateText(record.date))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                Text("\(record.workers.wireText) × \(record.hours.wireText) \(record.workloadUnit.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer(minLength: AppSpacing.tight)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(LaborSettlementScope.displayMoney(ReportBuilder.laborNetPayable(record)))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                Text(AppLocalization.string(record.isSettled ? "已结清" : "未结"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(record.isSettled ? Color.appSuccess : Color.appWarning)
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(format: AppLocalization.string("labor.attendance.teamSheetTitle"), title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
    }

    private func markAllSettled(_ targets: [LaborRecord]) {
        guard store.canEditBusinessData, !targets.isEmpty, LaborSettlementTotals(targets).isValid else { return }
        var count = 0
        for record in targets {
            var updated = record
            updated.isSettled = true
            if store.updateLaborRecord(updated) {
                count += 1
            }
        }
        if count > 0 {
            store.scheduleSave()
            AppHaptics.success()
            onSettled(count)
            dismiss()
        }
    }
}
