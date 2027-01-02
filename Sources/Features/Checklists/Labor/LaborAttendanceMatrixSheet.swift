import SwiftUI

struct LaborAttendanceMatrixSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) var store
    @State var selectedMonth: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State var selectedProjectId: UUID?
    @State private var quickTeamName = ""
    @State var quickRate = ""
    @State private var selectedDay: AttendanceDay?
    @State private var selectedTeamSummary: AttendanceTeam?
    @State var showMarkAllConfirm = false
    @State var showCopyYesterdayConfirm = false
    @State var notice: OperationToastNotice?
    @State private var showExportError = false
    @State var exportedPDF: ShareablePDF?
    @ScaledMetric(relativeTo: .caption) var matrixRowHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .caption2) var matrixHeaderHeight: CGFloat = 32

    init(initialProjectId: UUID? = nil) {
        _selectedProjectId = State(initialValue: initialProjectId)
    }

    var calendar: Calendar { Calendar.current }

    var daysInMonth: [Int] {
        guard let range = calendar.range(of: .day, in: .month, for: selectedMonth) else { return [] }
        return Array(range)
    }

    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    private func buildMonthSummary() -> MonthAttendanceSummary {
        MonthAttendanceSummary.build(
            store.laborRecords, calendar: calendar, selectedMonth: selectedMonth,
            selectedProjectId: selectedProjectId, quickTeamName: quickTeamName, quickProjectID: store.currentEntryProjectID
        )
    }

    var monthTitle: String {
        Self.monthTitleFormatter.string(from: selectedMonth)
    }

    private var monthRangeSection: some View {
        Section(AppLocalization.string("范围")) {
            HStack {
                Button {
                    selectedMonth = calendar.date(byAdding: .month, value: -1, to: selectedMonth) ?? selectedMonth
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppLocalization.string("labor.attendance.prevMonth"))
                Spacer()
                Text(monthTitle)
                    .font(.headline.monospacedDigit())
                Spacer()
                Button {
                    selectedMonth = calendar.date(byAdding: .month, value: 1, to: selectedMonth) ?? selectedMonth
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppLocalization.string("labor.attendance.nextMonth"))
            }
            .buttonStyle(.borderless)
            ProjectContextStrip(
                title: AppLocalization.string("当前工程"),
                projects: store.projects,
                selectedProjectId: $selectedProjectId,
                emptyText: AppLocalization.string("全部项目")
            )
        }
    }

    private var quickAddTeamSection: some View {
        Section(AppLocalization.string("labor.attendance.quickAddTeam")) {
            HStack {
                TextField(AppLocalization.string("labor.attendance.teamPlaceholder"), text: $quickTeamName)
                    .accessibilityIdentifier("labor-attendance-team")
                TextField(AppLocalization.string("元/天"), text: $quickRate.numericInput(.laborRate))
                    .keyboardType(.decimalPad)
                    .frame(width: 84)
                    .multilineTextAlignment(.trailing)
            }
            NumericInputValidationHint(validation: InputValidator.validate(
                quickRate, kind: .laborRate, requirement: .optionalNonNegative
            ))
        }
    }

    private func summarySection(summary: MonthAttendanceSummary) -> some View {
        Section(AppLocalization.string("labor.attendance.summaryTitle")) {
            ForEach(summary.teams, id: \.self) { team in
                teamSummaryRow(team: team, summary: summary)
            }
        }
    }

    var body: some View {
        let summary = buildMonthSummary()
        let today = calendar.isDate(selectedMonth, equalTo: Date(), toGranularity: .month)
            ? calendar.component(.day, from: Date()) : -1
        NavigationStack {
            List {
                monthRangeSection
                quickAddTeamSection

                if today > 0 {
                    Section { batchAttendanceStrip(summary: summary, today: today) }
                }
                if summary.teams.isEmpty {
                    Section {
                        ContentUnavailableView(
                            AppLocalization.string("labor.attendance.emptyTitle"),
                            systemImage: "calendar.badge.plus",
                            description: Text(AppLocalization.string("labor.attendance.emptyDesc"))
                        )
                    }
                } else {
                    Section(AppLocalization.string("labor.attendance.matrixTitle")) {
                        attendanceMatrixGrid(summary: summary, today: today)
                        attendanceMatrixLegend
                        Text(AppLocalization.string("labor.attendance.tapHint"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    summarySection(summary: summary)
                    if !summary.recordedDays.isEmpty, !summary.canExportSettlement {
                        Text(AppLocalization.string("cost_basis_incomplete")).foregroundStyle(Color.appWarning)
                    }
                }
            }
            .navigationTitle(AppLocalization.string("labor.attendance.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if let pdf = generateSettlementPDF(summary: summary) {
                            exportedPDF = pdf
                        } else {
                            showExportError = true
                        }
                    } label: {
                        Label(AppLocalization.string("labor.attendance.exportPDF"), systemImage: "doc.richtext")
                    }
                    .disabled(!summary.canExportSettlement)
                }
            }
            .sheet(item: $selectedDay) { selection in
                AttendanceDaySheet(day: selection) {
                    if selection.isNewTeam { quickTeamName = "" }
                    notice = .info(AppLocalization.string("已新增人工记录"))
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $selectedTeamSummary) { selection in
                TeamAttendanceSettlementSheet(
                    team: selection,
                    title: teamLabel(selection),
                    selectedMonth: selectedMonth
                ) { count in
                    notice = .info(String(format: AppLocalization.string("labor.attendance.settledBatchSuccess"), Int64(count)))
                }
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                AppLocalization.string("labor.attendance.markAllConfirmTitle"),
                isPresented: $showMarkAllConfirm,
                titleVisibility: .visible
            ) {
                let pending = summary.missingTeams(on: today)
                Button(AppLocalization.string("labor.attendance.markAllToday")) {
                    markAllTeamsPresentToday(teams: pending, summary: summary)
                }
                Button(AppLocalization.string("取消"), role: .cancel) {}
            } message: {
                let pending = summary.missingTeams(on: today)
                Text(String(format: AppLocalization.string("labor.attendance.markAllConfirmMessage"), Int64(pending.count)))
            }
            .confirmationDialog(
                AppLocalization.string("labor.attendance.copyYesterdayConfirmTitle"),
                isPresented: $showCopyYesterdayConfirm,
                titleVisibility: .visible
            ) {
                let records = yesterdayCopyableRecords(summary: summary)
                Button(AppLocalization.string("labor.attendance.copyYesterday")) {
                    copyYesterdayAttendance(records: records)
                }
                Button(AppLocalization.string("取消"), role: .cancel) {}
            } message: {
                let records = yesterdayCopyableRecords(summary: summary)
                Text(String(format: AppLocalization.string("labor.attendance.copyYesterdayConfirmMessage"), Int64(records.count)))
            }
            .operationToast(notice: $notice)
            .alert(AppLocalization.string("labor.attendance.exportPDF"), isPresented: $showExportError) {
                Button(AppLocalization.string("知道了"), role: .cancel) {}
            } message: {
                Text(AppLocalization.string("labor.attendance.exportFailed"))
            }
            .sheet(item: Binding(
                get: { exportedPDF },
                set: { newItem in
                    if newItem == nil {
                        cleanupExportedPDF()
                    }
                }
            )) { item in
                AppPDFPreviewSheet(
                    url: item.url,
                    title: AppLocalization.string("labor.attendance.exportPDF"),
                    shareablePDF: item,
                    onClose: { cleanupExportedPDF() }
                )
            }
            .onDisappear {
                cleanupExportedPDF()
            }
        }
    }
}

extension LaborAttendanceMatrixSheet {
    private func teamSummaryRow(team: AttendanceTeam, summary: MonthAttendanceSummary) -> some View {
        let deduction = summary.deductionAmount(for: team)
        let net = summary.netAmount(for: team)
        let unsettled = summary.unsettledAmount(for: team)
        let workloadLabel = workloadBreakdownText(
            workdays: summary.totalWorkdays(for: team),
            hours: summary.totalHours(for: team)
        )
        let subtitle = workloadLabel + pendingUnitText(summary.unconfirmed[team])
        return Button {
            selectedTeamSummary = team
        } label: {
            HStack(spacing: AppSpacing.tight) {
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(LaborSettlementScope.displayMoney(net))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                        if deduction.isPositive {
                            Text("\(AppLocalization.string("labor.advance.short")) -\(AppPrivacyMask.displayMoney(deduction))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if !unsettled.isZero {
                            Text(String(format: AppLocalization.string("labor.attendance.unsettledFormat"), LaborSettlementScope.displayMoney(unsettled)))
                                .font(.caption2)
                                .foregroundStyle(Color.appWarning)
                                .monospacedDigit()
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(teamLabel(team))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("labor-attendance-team-summary-\(summary.identifier(for: team))")
    }

    func workloadBreakdownText(workdays: Decimal, hours: Decimal) -> String {
        guard !workdays.isNaN, !hours.isNaN else { return AppLocalization.string("数量待核对") }
        var parts: [String] = []
        if workdays > 0 || hours <= 0 {
            parts.append("\(shortQty(workdays)) \(AppLocalization.string("工天"))")
        }
        if hours > 0 {
            parts.append("\(shortQty(hours)) \(AppLocalization.string("工时"))")
        }
        return parts.joined(separator: " · ")
    }

    func shortQty(_ value: Decimal) -> String {
        AttendanceDay.displayWorkload(value)
    }

    func pendingUnitText(_ count: Int?) -> String {
        guard let count else { return "" }
        return " · " + String(format: AppLocalization.string("labor_pending_units_count"), Int64(count))
    }

    func teamLabel(_ team: AttendanceTeam) -> String {
        guard selectedProjectId == nil else { return team.name }
        let project = team.projectID.flatMap { id in store.projects.first { $0.id == id }?.name }
        return team.name + " · " + (project ?? AppLocalization.string("未归属"))
    }

    func openDay(team: AttendanceTeam, day: Int, summary: MonthAttendanceSummary) {
        var components = calendar.dateComponents([.year, .month], from: selectedMonth)
        components.day = day
        guard let date = calendar.date(from: components) else { return }
        let isNewTeam = summary.recordedDays[team] == nil
        let rate = quickRate.isEmpty ? (summary.latestWorkdayRate(for: team)?.wireText ?? "") : quickRate
        selectedDay = AttendanceDay(team: team.name, date: date, filter: isNewTeam ? selectedProjectId : team.projectID,
                                    rate: rate, isNewTeam: isNewTeam)
    }
}
