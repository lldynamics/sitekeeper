import SwiftUI

extension LaborAttendanceMatrixSheet {
    func attendanceMatrixGrid(summary: MonthAttendanceSummary, today: Int) -> some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                Text(AppLocalization.string("labor.attendance.teamCol"))
                    .font(.caption2.weight(.semibold))
                    .frame(width: 82, height: matrixHeaderHeight, alignment: .leading)
                Divider()
                ForEach(summary.teams, id: \.self) { team in
                    Text(teamLabel(team))
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .frame(width: 82, height: matrixRowHeight, alignment: .leading)
                }
            }
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    dayHeader(today: today)
                    Divider()
                    ForEach(summary.teams, id: \.self) { team in
                        let label = teamLabel(team)
                        HStack(spacing: 6) {
                            ForEach(daysInMonth, id: \.self) { day in
                                attendanceCellButton(summary: summary, team: team, label: label, day: day, today: today)
                            }
                        }
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 8) {
                Text(AppLocalization.string("labor.attendance.totalCol"))
                    .font(.caption2.weight(.semibold))
                    .frame(width: 52, height: matrixHeaderHeight, alignment: .trailing)
                Divider()
                ForEach(summary.teams, id: \.self) { team in
                    Text(shortQty(summary.totalWorkdays(for: team)))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(width: 52, height: matrixRowHeight, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func dayHeader(today: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(daysInMonth, id: \.self) { day in
                let weekend = isWeekend(day: day)
                Text("\(day)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(day == today ? Color.appPrimaryAction : (weekend ? Color.appWarning : Color.secondary))
                    .frame(width: 44, height: matrixHeaderHeight)
                    .background(day == today ? Color.appPrimaryAction.opacity(0.14) : .clear, in: Capsule())
            }
        }
    }

    private func attendanceCellButton(
        summary: MonthAttendanceSummary,
        team: AttendanceTeam,
        label: String,
        day: Int,
        today: Int
    ) -> some View {
        let value = summary.workdays(for: team, day: day)
        let hours = summary.hours(for: team, day: day)
        let hasRecord = summary.recordedDays[team]?.contains(day) == true
        let weekend = isWeekend(day: day)
        let intensity: Double = value >= 3 ? 0.34 : (value >= 2 ? 0.24 : (value > 0 ? 0.14 : 0.08))
        let cellFill: Color = hasRecord
            ? Color.appSuccess.opacity(intensity)
            : (weekend ? Color.appEngineeringStroke.opacity(0.28) : Color(.tertiarySystemFill))
        let cellForeground: Color = hasRecord ? (value >= 2 ? Color.primary : Color.appSuccess) : Color.secondary
        let cellText = value.isNaN || hours.isNaN ? AppLocalization.string("待核对") : value > 0 ? shortQty(value) : (hasRecord ? "…" : "·")
        return Button {
            openDay(team: team, day: day, summary: summary)
        } label: {
            Text(cellText)
                .font(.caption.monospacedDigit().weight(hasRecord ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .foregroundStyle(cellForeground)
                .frame(width: 44, height: matrixRowHeight)
                .background(cellFill, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if day == today {
                        RoundedRectangle(cornerRadius: 8).stroke(Color.appPrimaryAction, lineWidth: 2)
                    } else if hasRecord && value > 0 {
                        RoundedRectangle(cornerRadius: 8).stroke(Color.appSuccess.opacity(intensity + 0.12), lineWidth: 0.75)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(cellAccessibilityLabel(team: label, day: day, workdays: value, hours: hours, hasRecord: hasRecord))
        .accessibilityIdentifier("labor-attendance-\(summary.identifier(for: team))-\(day)")
    }

    private func cellAccessibilityLabel(
        team: String,
        day: Int,
        workdays: Decimal,
        hours: Decimal,
        hasRecord: Bool
    ) -> String {
        let prefix = "\(team) \(monthTitle)-\(day)"
        guard !workdays.isNaN, !hours.isNaN else { return prefix + " " + AppLocalization.string("数量待核对") }
        var parts: [String] = []
        if workdays > 0 {
            parts.append("\(shortQty(workdays)) \(AppLocalization.string("工天"))")
        }
        if hours > 0 {
            parts.append("\(shortQty(hours)) \(AppLocalization.string("工时"))")
        }
        if !parts.isEmpty {
            return "\(prefix) \(parts.joined(separator: " · "))"
        }
        if hasRecord {
            return "\(prefix) \(AppLocalization.string("labor.attendance.legend.other"))"
        }
        return "\(prefix) \(AppLocalization.string("labor.attendance.legend.none"))"
    }

    var attendanceMatrixLegend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(Color.appSuccess.opacity(0.14)).frame(width: 12, height: 12)
                Text(AppLocalization.string("labor.attendance.legend.workday"))
            }
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(Color.appSuccess.opacity(0.34)).frame(width: 12, height: 12)
                Text("3+")
            }
            HStack(spacing: 4) {
                Text("…").fontWeight(.semibold).foregroundStyle(Color.appSuccess)
                Text(AppLocalization.string("labor.attendance.legend.other"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
