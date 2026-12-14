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

    var totalWorkdays: QuantityValue {
        filtered
            .filter { $0.workloadUnit == .workday }
            .reduce(.zero) { $0 + $1.totalWorkload }
    }

    var totalHours: QuantityValue {
        filtered
            .filter { $0.workloadUnit == .hour }
            .reduce(.zero) { $0 + $1.totalWorkload }
    }

    var unconfirmedUnitCount: Int {
        baseFiltered.filter { $0.workloadUnit == .legacyUnspecified }.count
    }

    var totalCost: MoneyValue {
        filtered.reduce(MoneyValue.zero) { $0 + ReportBuilder.laborLineTotal($1) }
    }

    var unsettledCost: MoneyValue {
        filtered.filter { !$0.isSettled }.reduce(MoneyValue.zero) { $0 + ReportBuilder.laborLineTotal($1) }
    }

    var settlementChipBinding: Binding<LaborSettlementChip> {
        Binding(
            get: { LaborSettlementChip(settlementFilter: settlementFilter) },
            set: { settlementFilter = $0.filterValue }
        )
    }

    var body: some View {
        List {
            Section(AppLocalization.string("范围")) {
                ProjectContextStrip(
                    title: AppLocalization.string("当前工程"),
                    projects: store.projects,
                    selectedProjectId: $projectFilter,
                    emptyText: AppLocalization.string("全部项目")
                )
                FilterChipBar(
                    options: LaborSettlementChip.allCases,
                    selection: settlementChipBinding,
                    title: { $0.title }
                )
                FilterChipBar(
                    options: LaborUnitFilterChip.allCases,
                    selection: $unitFilter,
                    title: { $0.title }
                )
                .accessibilityIdentifier("labor-unit-filter")
            }

            if unitFilter == .needsConfirmation, !filtered.isEmpty {
                Section(AppLocalization.string("批量确认计量单位")) {
                    Text(AppLocalization.string("仅更新当前筛选出的待确认记录；数值与金额保持不变。请选择这些历史记录原本使用的单位。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(AppLocalization.string("批量确认为工时")) {
                        requestBulkUnitConfirmation(.hour)
                    }
                    .accessibilityIdentifier("labor-bulk-confirm-hour")
                    Button(AppLocalization.string("批量确认为工天")) {
                        requestBulkUnitConfirmation(.workday)
                    }
                    .accessibilityIdentifier("labor-bulk-confirm-workday")
                }
            }

            if filtered.isEmpty {
                Section(AppLocalization.string("人工记录")) {
                    ContentUnavailableView(AppLocalization.string("暂无人工记录"), systemImage: "person.2", description: Text(AppLocalization.string("添加人工后可按工程统计工时与成本。")))
                    Button {
                        showAdd = true
                    } label: {
                        Label(AppLocalization.string("添加人工记录"), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.appProminent())
                }
            } else {
                Section(String(format: AppLocalization.string("人工记录 (%d)"), filtered.count)) {
                    ForEach(filtered) { r in
                        Button {
                            editingRecord = r
                        } label: {
                            laborRow(r)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { idx in
                        let ids = idx.map { filtered[$0].id }
                        deleteLaborRecordsWithUndo(ids: ids)
                    }
                }
            }

            if !filtered.isEmpty {
                Section {
                    VStack(spacing: 4) {
                        HStack {
                            Text(AppLocalization.string("记录数"))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: AppLocalization.string("%d 条"), filtered.count))
                                .monospacedDigit()
                        }
                        if !totalWorkdays.isZero {
                            HStack {
                                Text(AppLocalization.string("总工天"))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(totalWorkdays.decimal.formatted(.number.precision(.fractionLength(0...2)))) \(AppLocalization.string("工天"))")
                                    .monospacedDigit()
                            }
                        }
                        if !totalHours.isZero {
                            HStack {
                                Text(AppLocalization.string("总工时"))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(totalHours.decimal.formatted(.number.precision(.fractionLength(0...2)))) \(AppLocalization.string("工时"))")
                                    .monospacedDigit()
                            }
                        }
                        if unconfirmedUnitCount > 0 {
                            Button {
                                unitFilter = .needsConfirmation
                            } label: {
                                HStack {
                                    Text(AppLocalization.string("待确认单位"))
                                        .foregroundStyle(.appWarning)
                                    Spacer()
                                    Text(String(format: AppLocalization.string("%d 条"), unconfirmedUnitCount))
                                        .foregroundStyle(.appWarning)
                                        .monospacedDigit()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("labor-show-unconfirmed")
                        }
                        HStack {
                            Text(AppLocalization.string("合计人工费"))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(ReportBuilder.money(totalCost))
                                .foregroundStyle(Color.appFinance)
                                .monospacedDigit()
                        }
                        if unsettledCost > 0 {
                            HStack {
                                Text(AppLocalization.string("待结算金额"))
                                    .foregroundStyle(.appWarning)
                                Spacer()
                                Text(ReportBuilder.money(unsettledCost))
                                    .foregroundStyle(.appWarning)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: AppLocalization.string("按工种、班组或备注搜索"))
        .navigationTitle(AppLocalization.string("人工记录"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button { showExportConfig = true } label: {
                        Label(AppLocalization.string("导出人工记录"), systemImage: "square.and.arrow.up")
                    }
                    Button { showAdd = true } label: {
                        Label(AppLocalization.string("新增记录"), systemImage: "plus")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").visibleIconStyle()
                }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("更多操作"))
                Button { showAdd = true } label: {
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
                                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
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
                        Picker(AppLocalization.string("计量单位"), selection: $newWorkloadUnit) {
                            ForEach([LaborWorkloadUnit.workday, .hour], id: \.self) { unit in
                                Text(unit.displayName).tag(unit)
                            }
                        }
                        LabeledContent(newWorkloadUnit == .hour ? AppLocalization.string("工时") : AppLocalization.string("出工天数")) {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    TextField("0", text: $newDays.numericInput(.days))
                                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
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
                        LabeledContent(AppLocalization.string("工价")) {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    TextField("0", text: $newUnitRate.numericInput(.laborRate))
                                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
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
                        LabeledContent(AppLocalization.string("合计人工费")) {
                            Text(ReportBuilder.money(newLaborTotal))
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.appFinance)
                                .monospacedDigit()
                        }
                    } header: { Text(AppLocalization.string("人工明细")).font(.headline) }

                    Section {
                        Toggle(AppLocalization.string("已结算"), isOn: $newIsSettled)
                        Picker(AppLocalization.string("归属项目"), selection: $newProjectId) {
                            Text(AppLocalization.string("无归属")).tag(nil as UUID?)
                            ForEach(store.projects) { p in Text(p.name).tag(p.id as UUID?) }
                        }
                        TextField(AppLocalization.string("备注"), text: $newNote, axis: .vertical).lineLimit(2...4)
                    }
                }
                .keyboardBar {
                    KeyboardNavigationToolbar(
                        focusedField: focusedField,
                        currentField: currentField,
                        fields: [.workers, .hours, .unitRate]
                    )
                }
            }
        }
        .sheet(item: $editingRecord) { record in
            LaborRecordEditSheet(record: record, projects: store.projects) { updated in
                if store.updateLaborRecord(updated) {
                    store.scheduleSave()
                    operationNotice = .info(AppLocalization.string("已更新人工记录"))
                }
            } onDelete: { target in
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
        .sheet(isPresented: $showExportConfig) {
            laborExportSheet
        }
        .fileExporter(
            isPresented: $showExporter,
            document: ExportDocument(data: exportPayload?.data ?? Data()),
            contentType: exportPayload?.contentType ?? .commaSeparatedText,
            defaultFilename: exportPayload?.defaultFilename ?? AppLocalization.string("人工记录.csv")
        ) { result in
            switch result {
            case .success(let exportedURL):
                guard Self.isValidExportedFile(at: exportedURL) else {
                    AppHaptics.error()
                    operationNotice = .info(AppLocalization.string("导出文件为空或写入不完整，请重试。"))
                    return
                }
                AppHaptics.success()
                exportPayload = nil
            case .failure(let error):
                guard (error as NSError).code != NSUserCancelledError else { return }
                AppHaptics.error()
                operationNotice = .info(String(format: AppLocalization.string("导出失败：%@"), error.localizedDescription))
            }
        }
        .operationToast(notice: $operationNotice)
    }
}
