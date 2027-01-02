import SwiftUI

extension LaborRecordView {
    // MARK: - 工种选择（带工价记忆）

    @ViewBuilder
    var workTypePickerSection: some View {
        if !savedWorkTypes.isEmpty {
            LabeledContent(AppLocalization.string("工种")) {
                HStack(spacing: 8) {
                    TextField(AppLocalization.string("工种（例如电工）"), text: Binding(get: { newWorkType }, set: { selectWorkType($0) }))
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("labor-work-type-input")
                    Menu {
                        ForEach(savedWorkTypes, id: \.self) { type in
                            Button(type) {
                                selectWorkType(type)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel(AppLocalization.string("选择工种"))
                }
            }
        } else {
            TextField(AppLocalization.string("工种（例如电工）"), text: Binding(get: { newWorkType }, set: { selectWorkType($0) }))
                .accessibilityIdentifier("labor-work-type-input")
        }
    }

    // MARK: - 班组选择

    @ViewBuilder
    var teamPickerSection: some View {
        if !savedTeams.isEmpty {
            LabeledContent(AppLocalization.string("班组")) {
                HStack(spacing: 8) {
                    TextField(AppLocalization.string("班组（例如A组）"), text: $newTeamName)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("labor-team-input")
                    Menu {
                        ForEach(savedTeams, id: \.self) { team in
                            Button(team) { newTeamName = team }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel(AppLocalization.string("选择班组"))
                }
            }
        } else {
            TextField(AppLocalization.string("班组（例如A组）"), text: $newTeamName)
                .accessibilityIdentifier("labor-team-input")
        }
    }

    func openNewLaborRecord() {
        if [newWorkers, newDays, newTeamName, newWorkType, newUnitRate, newAdvanceDeduction, newNote].allSatisfy({ $0.isEmpty }),
           !newIsSettled, pendingUnitRates.values.allSatisfy({ $0.isEmpty }) {
            newProjectId = projectFilter ?? store.currentEntryProjectID
        }
        showAdd = true
    }

    private func selectWorkType(_ type: String) {
        cacheRate(project: newProjectId, trade: newWorkType, unit: newWorkloadUnit)
        newWorkType = type
        refreshRate()
    }

    static func rateKey(project: UUID?, trade: String, unit: LaborWorkloadUnit) -> String {
        "\(project?.uuidString ?? "-")|\(unit.rawValue)|\(trade.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    func cacheRate(project: UUID?, trade: String, unit: LaborWorkloadUnit) {
        pendingUnitRates[Self.rateKey(project: project, trade: trade, unit: unit)] = newUnitRate
    }

    func refreshRate() {
        let key = Self.rateKey(project: newProjectId, trade: newWorkType, unit: newWorkloadUnit)
        newUnitRate = pendingUnitRates[key] ?? LaborRateMemory(projectID: newProjectId, unit: newWorkloadUnit).rate(for: newWorkType) ?? ""
    }

    private func saveTeamName(_ name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !savedTeams.contains(cleaned) else { return }
        var teams = savedTeams
        teams.append(cleaned)
        savedTeamsRaw = Self.encodeSavedList(teams)
    }

    private func saveWorkType(_ type: String) {
        let cleaned = type.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !savedWorkTypes.contains(cleaned) else { return }
        var types = savedWorkTypes
        types.append(cleaned)
        savedWorkTypesRaw = Self.encodeSavedList(types)
    }

    func laborRow(_ r: LaborRecord) -> some View {
        let projectText = r.projectId.flatMap { id in store.projects.first(where: { $0.id == id })?.name } ?? AppLocalization.string("未归属")
        let workersText = r.workers.isEmpty ? "" : String(format: AppLocalization.string("%@人"), r.workers.wireText)
        let workloadText = r.hours.isEmpty ? "" : "\(r.hours)\(r.workloadUnit.displayName)"
        let meta = [r.workType, r.teamName, workersText, workloadText, r.date.storageText].filter { !$0.isEmpty }.joined(separator: " · ")
        let deduction = ReportBuilder.laborAdvanceDeduction(r)
        let hasLinkedFinance = r.linkedFinancialRecordID.map { id in
            store.projectFinancialRecords.contains { $0.id == id }
        } == true
        return HStack(alignment: .top, spacing: AppSpacing.normal) {
            RoundedRectangle(cornerRadius: 2)
                .fill(r.isSettled ? Color.appSuccess : Color.appFinance)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: AppSpacing.tight * 0.625) {
                HStack {
                    Text(projectText)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: AppSpacing.tight)
                    Text(LaborSettlementScope.displayMoney(LaborSettlementScope.amount(r)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.appFinance)
                        .monospacedDigit()
                }
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if deduction.isPositive || !deduction.isValid || hasLinkedFinance {
                    HStack(spacing: 8) {
                        if deduction.isPositive || !deduction.isValid {
                            Text("\(AppLocalization.string("labor.advance.short")) -\(LaborSettlementScope.displayMoney(deduction)) · \(AppLocalization.string("labor.netPayable.short")) \(LaborSettlementScope.displayMoney(ReportBuilder.laborNetPayable(r)))")
                                .foregroundStyle(Color.appWarning)
                        }
                        if hasLinkedFinance {
                            Label(AppLocalization.string("labor.settleFinance.linkedTag"), systemImage: "checkmark.seal")
                                .foregroundStyle(Color.appSuccess)
                        }
                    }
                    .font(.caption2)
                }
                if !r.note.isEmpty {
                    Text(r.note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    func save() {
        guard canSave else { return }
        store.appendLaborRecord(LaborRecord(
            date: .day(CalendarDay(date: newDate)),
            workers: NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(newWorkers, kind: .quantity)),
            hours: NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(newDays, kind: .days)),
            workloadUnit: newWorkloadUnit,
            unitRate: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newUnitRate, kind: .laborRate)),
            workType: newWorkType,
            teamName: newTeamName,
            isSettled: newIsSettled,
            note: newNote,
            projectId: newProjectId,
            advanceDeduction: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newAdvanceDeduction, kind: .amount))
        ))
        saveTeamName(newTeamName)
        saveWorkType(newWorkType)
        if !newWorkType.isEmpty && !newUnitRate.isEmpty {
            LaborRateMemory(projectID: newProjectId, unit: newWorkloadUnit).save(workType: newWorkType, rate: newUnitRate)
        }
        store.scheduleSave()
        operationNotice = .info(AppLocalization.string("已新增人工记录"))
        newWorkers = ""
        newDays = ""
        pendingUnitRates = [:]
        newWorkloadUnit = .workday
        newUnitRate = ""
        newAdvanceDeduction = ""
        newWorkType = ""
        newTeamName = ""
        newIsSettled = false
        newNote = ""
        newProjectId = nil
    }

    var canSave: Bool {
        store.canEditBusinessData &&
        InputValidator.validate(newWorkers, kind: .quantity, requirement: .requiredNonNegative).isValid &&
        InputValidator.validate(newDays, kind: .days, requirement: .requiredNonNegative).isValid &&
        InputValidator.validate(newUnitRate, kind: .laborRate, requirement: .optionalNonNegative).isValid &&
        InputValidator.validate(newAdvanceDeduction, kind: .amount, requirement: .optionalNonNegative).isValid
    }

    var newLaborTotal: MoneyValue {
        let totalDays = NumericInputSupport.quantity(newDays)
        let workers = NumericInputSupport.quantity(newWorkers)
        let totalWorkDays = workers * totalDays
        let rate = NumericInputSupport.money(newUnitRate)
        guard rate.isValid, workers.isValid, totalDays.isValid else { return MoneyValue(.nan) }
        return totalWorkDays * rate
    }

    var newLaborNetPayable: MoneyValue {
        let gross = newLaborTotal
        let deduction = NumericInputSupport.money(newAdvanceDeduction)
        guard gross.isValid, deduction.isEmpty || deduction.isValid,
              let g = gross.optionalDecimal else { return MoneyValue(.nan) }
        let d = deduction.isEmpty ? .zero : (deduction.optionalDecimal ?? .zero)
        return MoneyValue(DecimalMath.subtract(g, d))
    }

    @ViewBuilder
    func addAdvanceDeductionRow(focusedField: FocusState<LaborFormField?>.Binding) -> some View {
        LabeledContent(AppLocalization.string("labor.advance.column")) {
            VStack(alignment: .trailing, spacing: 2) {
                TextField("0", text: $newAdvanceDeduction.numericInput(.amount))
                    .formNumericKeyboard().multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("labor-advance-input")
                    .focused(focusedField, equals: .advanceDeduction)
                    .frame(minWidth: 88, alignment: .trailing)
                NumericInputValidationHint(
                    validation: InputValidator.validate(
                        newAdvanceDeduction,
                        kind: .amount,
                        requirement: .optionalNonNegative
                    )
                )
            }
        }
        .id(LaborFormField.advanceDeduction)
        if !newAdvanceDeduction.isEmpty {
            LabeledContent(AppLocalization.string("labor.netPayable.column")) {
                Text(AppPrivacyMask.displayMoney(newLaborNetPayable))
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.appSuccess)
                    .monospacedDigit()
            }
        }
    }

    func isCurrentLaborRecord(_ record: LaborRecord) -> Bool {
        guard store.canEditBusinessData, let current = store.laborRecords.first(where: { $0.id == record.id }),
              current.matchesSettlementSnapshot(record) else {
            operationNotice = .info(AppLocalization.string("记录已变化，请重新打开核对。"))
            return false
        }
        return true
    }

    func deleteLaborRecordsWithUndo(ids: [UUID]) {
        guard store.canEditBusinessData else { return }
        undoableDeletion.deleteLabor(ids, from: store, notice: $operationNotice)
    }

    func flushPendingLaborDeletionIfNeeded() {
        undoableDeletion.flushPendingCommit()
    }
}

extension UndoableDeletionCoordinator {
    func deleteLabor(_ ids: [UUID], from store: DataStore, notice: Binding<OperationToastNotice?>) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }

        let targets = store.laborRecords.filter { idSet.contains($0.id) }
        guard !targets.isEmpty else { return }
        let deletion = store.removeLaborRecords(
            ids: idSet,
            audit: DataStoreDeletionAuditContext(
                summary: AppLocalization.string("删除人工记录"),
                detail: targets.map { [$0.teamName, $0.workType].filter { !$0.isEmpty }.joined(separator: " / ") }.joined(separator: "、"),
                source: "LaborRecordView"
            )
        )
        guard !deletion.isEmpty else { return }

        queue(
            notice: notice,
            message: String(format: AppLocalization.string("已删除 %lld 条人工记录"), Int64(deletion.deletedCount)),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.restoreLaborRecords(from: deletion)
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }
}

/// Old per-project prices have no unit. Preserve them but never infer a daily/hourly rate.
struct LaborRateMemory {
    let projectID: UUID?
    let unit: LaborWorkloadUnit
    var preferences = UserPreferencesStore.shared

    private var key: String {
        UserPreferenceKeys.laborRatePrefix + (projectID?.uuidString ?? "_global") + "." + unit.rawValue
    }

    private var rates: [String: String] {
        let data = Data(preferences.string(key).utf8)
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func updatedRate(_ current: String, from old: String, to new: String) -> String {
        guard current.isEmpty || current == rate(for: old) else { return current }
        return rate(for: new) ?? ""
    }

    func rate(for workType: String) -> String? {
        guard unit != .legacyUnspecified else { return nil }
        return rates[workType.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    func save(workType: String, rate: String) {
        let name = workType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard unit != .legacyUnspecified, !name.isEmpty,
              InputValidator.validate(rate, kind: .laborRate, requirement: .requiredNonNegative).isValid else { return }
        var values = rates
        values[name] = NumericInputSupport.normalizedStorageText(rate, kind: .laborRate)
        if let data = try? JSONEncoder().encode(values) {
            preferences.set(String(decoding: data, as: UTF8.self), for: key)
        }
    }
}
