import SwiftUI

struct QuickItemFields: View {
    @Binding var draft: QuickEntryDraft
    @Environment(DataStore.self) private var store
    @FocusState private var nameFocused: Bool

    var body: some View {
        Section {
            let title = AppLocalization.string(draft.kind == .material ? "材料名称" : "项目名称")
            TextField(title, text: $draft.name)
                .focused($nameFocused)
                .accessibilityIdentifier("quick-entry-name")
            requiredHint(draft.name, field: title)
            if draft.kind == .material && nameFocused { suggestions }
            QuickNumericField(title: AppLocalization.string("数量"), text: $draft.quantity, kind: .quantity)
                .accessibilityIdentifier("quick-entry-quantity")
            LabeledContent(AppLocalization.string("单位")) {
                TextField(AppLocalization.string("米 / 卷 / 个"), text: $draft.unit)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("quick-entry-unit")
            }
            requiredHint(draft.unit, field: AppLocalization.string("单位"))
            QuickNumericField(title: AppLocalization.string("单价"), text: $draft.unitPrice, kind: .amount,
                              required: draft.kind == .quote)
        }
        Section {
            if draft.kind == .material {
                TextField(AppLocalization.string("规格型号"), text: $draft.specification)
                TextField(AppLocalization.string("品牌"), text: $draft.brand)
                TextField(AppLocalization.string("供应商"), text: $draft.supplier)
                Picker(AppLocalization.string("采购状态"), selection: $draft.purchaseStatus) {
                    ForEach(MaterialPurchaseStatus.allCases, id: \.self) { status in
                        Text(status.displayName).tag(status)
                    }
                }
                OptionalProjectDatePicker(AppLocalization.string("进场日期"), value: $draft.arrivalDate)
            } else {
                TextField(AppLocalization.string("版本"), text: $draft.versionName)
                Picker(AppLocalization.string("状态"), selection: $draft.quoteStatus) {
                    ForEach(QuoteStatus.allCases, id: \.self) { status in
                        Text(status.displayName).tag(status)
                    }
                }
                OptionalProjectDatePicker(AppLocalization.string("客户确认日期"), value: $draft.confirmedDate)
                QuickNumericField(title: AppLocalization.string("转合同金额"), text: $draft.contractAmount, kind: .amount, required: false)
            }
        }
    }

    @ViewBuilder
    private func requiredHint(_ text: String, field: String) -> some View {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(String(format: AppLocalization.string("请输入%@"), field)).font(.caption).foregroundStyle(.appRisk)
        }
    }

    @ViewBuilder
    private var suggestions: some View {
        let query = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let prices = MaterialSheetLogicHelpers.priceSuggestions(keyword: query, entries: store.materialPriceEntries, limit: 3)
            let materials = MaterialSheetSuggestion.matches(
                query, custom: store.userMaterials, presets: MaterialLibrary.all, hiddenPresetKeys: store.hiddenPresetKeys
            ).prefix(4)
            ForEach(prices) { item in
                Button {
                    draft.selectMaterialPrice(item)
                    nameFocused = false
                } label: {
                    Label([item.name, item.specification, item.unit, item.supplier, AppPrivacyMask.displayMoney(item.referencePrice)]
                        .filter { !$0.isEmpty }.joined(separator: " · "), systemImage: "tag")
                }
            }
            ForEach(materials) { item in
                Button {
                    draft.selectCatalogMaterial(item)
                    nameFocused = false
                } label: {
                    Label([item.name, item.specification, item.unit].filter { !$0.isEmpty }.joined(separator: " · "),
                          systemImage: "shippingbox")
                }
            }
        }
    }
}

struct QuickLaborFields: View {
    @Binding var draft: QuickEntryDraft
    let teams: [String]
    let workTypes: [String]

    var body: some View {
        Section {
            DatePicker(AppLocalization.string("日期"), selection: $draft.date.daySelection, displayedComponents: .date)
            TextField(AppLocalization.string("班组（可选）"), text: $draft.team)
            presets(teams) { draft.team = $0 }
            Picker(AppLocalization.string("计量单位"), selection: $draft.workloadUnit) {
                Text(AppLocalization.string("工天")).tag(LaborWorkloadUnit.workday)
                Text(AppLocalization.string("工时")).tag(LaborWorkloadUnit.hour)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("quick-labor-unit")
            .onChange(of: draft.workloadUnit) { previous, unit in
                let memory = LaborRateMemory(projectID: draft.projectID, unit: unit)
                for index in draft.lines.indices {
                    var line = draft.lines[index]
                    line.switchRate(from: previous, to: unit, saved: memory.rate(for: line.workType))
                    draft.lines[index] = line
                }
            }
            Toggle(AppLocalization.string("已结算"), isOn: $draft.settled)
        }
        ForEach($draft.lines) { $line in
            Section {
                TextField(AppLocalization.string("工种"), text: $line.workType)
                    .onChange(of: line.workType) { old, new in
                        line.pendingUnitRates = nil
                        let memory = LaborRateMemory(projectID: draft.projectID, unit: draft.workloadUnit)
                        line.unitRate = memory.updatedRate(line.unitRate, from: old, to: new)
                    }
                presets(workTypes) { line.workType = $0 }
                let needsValues = line.hasContent || draft.filledLines.isEmpty
                QuickNumericField(title: AppLocalization.string("人数"), text: $line.workers, kind: .quantity, required: needsValues)
                QuickNumericField(title: AppLocalization.string(draft.workloadUnit == .hour ? "工时" : "出工天数"),
                                  text: $line.duration, kind: .days, required: needsValues)
                QuickNumericField(title: AppLocalization.string(draft.workloadUnit == .hour ? "工价（每工时）" : "元/天"),
                                  text: $line.unitRate, kind: .laborRate, required: false)
                TextField(AppLocalization.string("备注"), text: $line.note)
            } header: {
                HStack {
                    Text(String(format: AppLocalization.string("工种 %@"), "#\((draft.lines.firstIndex { $0.id == line.id } ?? 0) + 1)"))
                    Spacer()
                    if draft.lines.count > 1 {
                        Button(AppLocalization.string("删除"), role: .destructive) {
                            let id = line.id
                            draft.lines.removeAll { $0.id == id }
                        }
                    }
                }
            }
        }
        Button { draft.lines.append(QuickLaborLine()) } label: {
            Label(AppLocalization.string("添加工种"), systemImage: "plus.circle")
        }
    }

    @ViewBuilder
    private func presets(_ items: [String], select: @escaping (String) -> Void) -> some View {
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(items, id: \.self) { item in
                        Button(item) { select(item) }.buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

struct QuickNumericField: View {
    let title: String
    @Binding var text: String
    let kind: NumericInputKind
    var required = true

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                TextField("0", text: $text.numericInput(kind))
                    .formNumericKeyboard()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                let validation = InputValidator.validate(text, kind: kind, requirement: required ? .requiredNonNegative : .optionalNonNegative)
                if validation.error == .emptyRequired {
                    Text(String(format: AppLocalization.string("请输入%@"), title)).font(.caption2).foregroundStyle(.appRisk)
                } else {
                    NumericInputValidationHint(validation: validation)
                }
            }
        }
    }
}
