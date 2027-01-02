import SwiftUI

extension LaborRecordView {
    var baseFiltered: [LaborRecord] {
        var records = store.laborRecords
        if let sf = settlementFilter {
            records = records.filter { $0.isSettled == sf }
        }
        records = records.filter { projectFilter == nil || $0.projectId == projectFilter }
        return SearchMatcher.filter(records, keyword: searchText)
    }

    var filtered: [LaborRecord] {
        baseFiltered.filter { unitFilter.matches($0) }
    }

    var savedTeams: [String] {
        Self.decodeSavedList(savedTeamsRaw)
    }

    var savedWorkTypes: [String] {
        Self.decodeSavedList(savedWorkTypesRaw)
    }

    static func decodeSavedList(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            return decoded.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func encodeSavedList(_ items: [String]) -> String {
        guard let data = try? JSONEncoder().encode(items),
              let text = String(data: data, encoding: .utf8) else {
            return items.joined(separator: ",")
        }
        return text
    }

    var totalWorkdays: QuantityValue { LaborSettlementTotals(filtered).workdays }
    var totalHours: QuantityValue { LaborSettlementTotals(filtered).hours }
    var unconfirmedUnitCount: Int { baseFiltered.filter { $0.workloadUnit == .legacyUnspecified }.count }
    var totalCost: MoneyValue { LaborSettlementScope.total(filtered) }
    var unsettledCost: MoneyValue { LaborSettlementScope.netTotal(filtered.filter { !$0.isSettled }) }

    var settlementChipBinding: Binding<LaborSettlementChip> {
        Binding(
            get: { LaborSettlementChip(settlementFilter: settlementFilter) },
            set: { settlementFilter = $0.filterValue }
        )
    }

    var body: some View {
        let baseRecords = baseFiltered
        let visibleRecords = baseRecords.filter { unitFilter.matches($0) }
        let totals = LaborSettlementTotals(visibleRecords)
        let unconfirmedCount = baseRecords.reduce(0) { $0 + ($1.workloadUnit == .legacyUnspecified ? 1 : 0) }
        return List {
            Section(AppLocalization.string("范围")) {
                ProjectContextStrip(title: AppLocalization.string("当前工程"), projects: store.projects, selectedProjectId: $projectFilter, emptyText: AppLocalization.string("全部项目"))
                FilterChipBar(options: LaborSettlementChip.allCases, selection: settlementChipBinding, title: { $0.title })
                FilterChipBar(options: LaborUnitFilterChip.allCases, selection: $unitFilter, title: { $0.title })
                    .accessibilityIdentifier("labor-unit-filter")
                Button { showAttendanceMatrix = true } label: {
                    Label(AppLocalization.string("labor.attendance.open"), systemImage: "calendar.day.timeline.leading")
                }
                .accessibilityIdentifier("labor-attendance-matrix-button")
            }

            if unitFilter == .needsConfirmation, !visibleRecords.isEmpty {
                Section(AppLocalization.string("批量确认计量单位")) {
                    Text(AppLocalization.string("仅更新当前筛选出的待确认记录；数值与金额保持不变。请选择这些历史记录原本使用的单位。"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(AppLocalization.string("批量确认为工时")) { requestBulkUnitConfirmation(.hour) }
                        .accessibilityIdentifier("labor-bulk-confirm-hour")
                    Button(AppLocalization.string("批量确认为工天")) { requestBulkUnitConfirmation(.workday) }
                        .accessibilityIdentifier("labor-bulk-confirm-workday")
                }
            }

            if visibleRecords.isEmpty {
                Section(AppLocalization.string("人工记录")) {
                    ContentUnavailableView {
                        Label(AppLocalization.string("暂无人工记录"), systemImage: "person.2")
                    } description: {
                        Text(AppLocalization.string("添加人工后可按工程统计工时与成本。"))
                    } actions: {
                        Button(action: openNewLaborRecord) {
                            Label(AppLocalization.string("添加人工记录"), systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.appProminent())
                    }
                }
            } else {
                Section(String(format: AppLocalization.string("人工记录 (%lld)"), Int64(visibleRecords.count))) {
                    ForEach(visibleRecords) { r in
                        Button { editingRecord = r } label: { laborRow(r) }.buttonStyle(.plain)
                    }
                    .onDelete { idx in deleteLaborRecordsWithUndo(ids: idx.map { visibleRecords[$0].id }) }
                }
            }

            if !visibleRecords.isEmpty {
                Section {
                    VStack(spacing: 4) {
                        HStack {
                            Text(AppLocalization.string("记录数")).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: AppLocalization.string("%lld 条"), Int64(visibleRecords.count))).monospacedDigit()
                        }
                        if !totals.workdays.isZero {
                            HStack {
                                Text(AppLocalization.string("总工天")).foregroundStyle(.secondary)
                                Spacer()
                                Text(LaborSettlementTotals.workloadText(totals.workdays, unit: AppLocalization.string("工天"))).monospacedDigit()
                            }
                        }
                        if !totals.hours.isZero {
                            HStack {
                                Text(AppLocalization.string("总工时")).foregroundStyle(.secondary)
                                Spacer()
                                Text(LaborSettlementTotals.workloadText(totals.hours, unit: AppLocalization.string("工时"))).monospacedDigit()
                            }
                        }
                        if unconfirmedCount > 0 {
                            Button { unitFilter = .needsConfirmation } label: {
                                HStack {
                                    Text(AppLocalization.string("待确认单位")).foregroundStyle(.appWarning)
                                    Spacer()
                                    Text(String(format: AppLocalization.string("%lld 条"), Int64(unconfirmedCount))).foregroundStyle(.appWarning).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("labor-show-unconfirmed")
                        }
                        HStack {
                            Text(AppLocalization.string("合计人工费")).foregroundStyle(.secondary)
                            Spacer()
                            Text(LaborSettlementScope.displayMoney(totals.total)).foregroundStyle(Color.appFinance).monospacedDigit()
                        }
                        if totals.deduction.isPositive || !totals.deduction.isValid {
                            HStack {
                                Text(AppLocalization.string("labor.advance.column")).foregroundStyle(.secondary)
                                Spacer()
                                Text("-\(LaborSettlementScope.displayMoney(totals.deduction))").foregroundStyle(Color.appWarning).monospacedDigit()
                            }
                            HStack {
                                Text(AppLocalization.string("labor.netPayable.column")).foregroundStyle(.secondary)
                                Spacer()
                                Text(LaborSettlementScope.displayMoney(totals.net)).foregroundStyle(Color.appSuccess).monospacedDigit()
                            }
                        }
                        if !totals.unsettled.isZero {
                            HStack {
                                Text(AppLocalization.string("待结算金额")).foregroundStyle(.appWarning)
                                Spacer()
                                Text(LaborSettlementScope.displayMoney(totals.unsettled)).foregroundStyle(.appWarning).monospacedDigit()
                            }
                        }
                    }
                    Button { showSettlementFinanceSheet = true } label: {
                        Label(AppLocalization.string("labor.settleFinance.open"), systemImage: "checkmark.seal.text.page")
                    }
                    .disabled(!store.canEditBusinessData || store.projects.isEmpty)
                    .accessibilityIdentifier("labor-settle-finance-button")
                }
            }
        }
        .searchable(text: $searchText, prompt: AppLocalization.string("按工种、班组或备注搜索"))
        .navigationTitle(AppLocalization.string("人工记录"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button { showSettlementFinanceSheet = true } label: {
                        Label(AppLocalization.string("labor.settleFinance.open"), systemImage: "checkmark.seal.text.page")
                    }
                    .disabled(!store.canEditBusinessData || store.projects.isEmpty)
                    Button { openLaborExport() } label: {
                        Label(AppLocalization.string("导出人工记录"), systemImage: "square.and.arrow.up")
                    }
                    Button { openNewLaborRecord() } label: {
                        Label(AppLocalization.string("新增记录"), systemImage: "plus")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").visibleIconStyle()
                }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("更多操作"))
                Button { openNewLaborRecord() } label: {
                    Image(systemName: "plus").visibleIconStyle()
                }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("新增人工记录"))
                .accessibilityIdentifier("labor-add-record")
            }
        }
        .sheet(isPresented: $showAdd) {
            KeyboardFocusScope(LaborFormField.self) { focusedField, currentField in
                AppBusinessFormSheet(
                    title: AppLocalization.string("添加记录"),
                    isPrimaryActionDisabled: !canSave,
                    onCancel: { showAdd = false },
                    onPrimaryAction: {
                        save()
                        showAdd = false
                    }
                ) {
                    Section {
                        DatePicker(AppLocalization.string("日期"), selection: $newDate, displayedComponents: .date)

                        workTypePickerSection

                        teamPickerSection

                        LabeledContent(AppLocalization.string("人数")) {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    TextField("0", text: $newWorkers.numericInput(.quantity))
                                        .formNumericKeyboard(.numberPad).multilineTextAlignment(.trailing)
                                        .accessibilityIdentifier("labor-workers-input")
                                        .focused(focusedField, equals: .workers)
                                        .frame(minWidth: 72, alignment: .trailing)
                                    Text(AppLocalization.string("人")).font(.subheadline).foregroundStyle(.secondary)
                                }
                                NumericInputValidationHint(
                                    validation: InputValidator.validate(
                                        newWorkers,
                                        kind: .quantity,
                                        requirement: .requiredNonNegative
                                    )
                                )
                            }
                        }
                        .id(LaborFormField.workers)
                        Picker(AppLocalization.string("计量单位"), selection: $newWorkloadUnit) {
                            ForEach([LaborWorkloadUnit.workday, .hour], id: \.self) { unit in
                                Text(unit.displayName).tag(unit)
                            }
                        }
                        .onChange(of: newWorkloadUnit) { previous, current in
                            guard showAdd else { return }
                            cacheRate(project: newProjectId, trade: newWorkType, unit: previous)
                            refreshRate()
                        }
                        LabeledContent(newWorkloadUnit == .hour ? AppLocalization.string("工时") : AppLocalization.string("出工天数")) {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    TextField("0", text: $newDays.numericInput(.days))
                                        .formNumericKeyboard().multilineTextAlignment(.trailing)
                                        .accessibilityIdentifier("labor-duration-input")
                                        .focused(focusedField, equals: .hours)
                                        .frame(minWidth: 72, alignment: .trailing)
                                    Text(newWorkloadUnit.displayName).font(.subheadline).foregroundStyle(.secondary)
                                }
                                NumericInputValidationHint(
                                    validation: InputValidator.validate(
                                        newDays,
                                        kind: .days,
                                        requirement: .requiredNonNegative
                                    )
                                )
                            }
                        }
                        .id(LaborFormField.hours)
                        LabeledContent(AppLocalization.string("工价")) {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    TextField("0", text: $newUnitRate.numericInput(.laborRate))
                                        .formNumericKeyboard().multilineTextAlignment(.trailing)
                                        .accessibilityIdentifier("labor-rate-input")
                                        .focused(focusedField, equals: .unitRate)
                                        .frame(minWidth: 88, alignment: .trailing)
                                    Text(newWorkloadUnit == .hour ? AppLocalization.string("工价（每工时）") : AppLocalization.string("元/天")).font(.subheadline).foregroundStyle(.secondary)
                                }
                                NumericInputValidationHint(
                                    validation: InputValidator.validate(
                                        newUnitRate,
                                        kind: .laborRate,
                                        requirement: .optionalNonNegative
                                    )
                                )
                            }
                        }
                        .id(LaborFormField.unitRate)
                        LabeledContent(AppLocalization.string("合计人工费")) {
                            Text(AppPrivacyMask.displayMoney(newLaborTotal))
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.appFinance)
                                .monospacedDigit()
                        }
                        addAdvanceDeductionRow(focusedField: focusedField)
                    } header: { Text(AppLocalization.string("人工明细")).font(.headline) }

                    Section {
                        Toggle(AppLocalization.string("已结算"), isOn: $newIsSettled)
                        Picker(AppLocalization.string("归属项目"), selection: $newProjectId) {
                            Text(AppLocalization.string("无归属")).tag(nil as UUID?)
                            ForEach(store.projects) { p in Text(p.name).tag(p.id as UUID?) }
                        }
                        .onChange(of: newProjectId) { previous, _ in
                            pendingUnitRates = [:]
                            cacheRate(project: previous, trade: newWorkType, unit: newWorkloadUnit)
                            refreshRate()
                        }
                        TextField(AppLocalization.string("备注"), text: $newNote, axis: .vertical).lineLimit(2...4)
                    }
                }
                .keyboardBar { proxy in
                    KeyboardNavigationToolbar(
                        focusedField: focusedField,
                        currentField: currentField,
                        fields: [.workers, .hours, .unitRate, .advanceDeduction], scrollProxy: proxy
                    )
                }
            }
        }
        .sheet(item: $editingRecord) { record in
            LaborRecordEditSheet(record: record, projects: store.projects) { updated in
                guard isCurrentLaborRecord(record) else { return }
                if store.updateLaborRecord(updated) {
                    store.scheduleSave()
                    operationNotice = .info(AppLocalization.string("已更新人工记录"))
                }
            } onDelete: { target in
                guard isCurrentLaborRecord(target) else { return }
                deleteLaborRecordsWithUndo(ids: [target.id])
            }
        }
        .alert(AppLocalization.string("确认批量设置人工单位？"), isPresented: $showBulkUnitConfirmation) {
            Button(AppLocalization.string("取消"), role: .cancel) {
                clearPendingBulkUnitConfirmation()
            }
            Button(AppLocalization.string("确认设置")) {
                applyBulkUnitConfirmation()
            }
            .accessibilityIdentifier("labor-bulk-confirm-apply")
        } message: {
            Text(bulkUnitConfirmationMessage)
        }
        .onAppear(perform: openFocusedLaborIfNeeded)
        .onDisappear {
            flushPendingLaborDeletionIfNeeded()
        }
        .sheet(isPresented: $showExportConfig, onDismiss: finishLaborExportConfiguration) {
            laborExportSheet
        }
        .sheet(isPresented: $showAttendanceMatrix) {
            LaborAttendanceMatrixSheet(initialProjectId: projectFilter)
        }
        .sheet(isPresented: $showSettlementFinanceSheet) {
            LaborSettlementFinanceSheet(initialProjectID: projectFilter) { message in
                operationNotice = .info(message)
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: ExportDocument(data: exportPayload?.data ?? Data()),
            contentType: exportPayload?.contentType ?? .commaSeparatedText,
            defaultFilename: exportPayload?.defaultFilename ?? AppLocalization.string("人工记录.csv")
        ) { result in
            defer { exportPayload = nil }
            switch result {
            case .success(let exportedURL):
                guard Self.isValidExportedFile(at: exportedURL) else {
                    AppHaptics.error()
                    operationNotice = .info(AppLocalization.string("导出文件为空或写入不完整，请重试。"))
                    return
                }
                AppHaptics.success()
            case .failure(let error):
                guard (error as NSError).code != NSUserCancelledError else { return }
                AppHaptics.error()
                operationNotice = .info(String(format: AppLocalization.string("导出失败：%@"), error.localizedDescription))
            }
        }
        .operationToast(notice: $operationNotice)
    }
}
