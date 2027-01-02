import SwiftUI

enum ProjectCreateNumericField: Hashable {
    case contractAmount
    case paidAmount
    case materialCost
    case laborCost
}

struct ProjectCreateSheet: View {
    @Environment(DataStore.self) private var store
    @Binding var name: String
    @Binding var location: String
    @Binding var customerName: String
    @Binding var customerPhone: String
    @Binding var managerName: String
    @Binding var blueprint: ProjectBlueprintForm
    @Binding var contractAmount: String
    @Binding var paidAmount: String
    @Binding var materialCost: String
    @Binding var laborCost: String
    @Binding var paymentStatus: PaymentStatus
    @FocusState private var focusedField: ProjectCreateNumericField?
    let canCreate: Bool
    let onCancel: () -> Void
    let onCreate: () -> Void
    @State private var showsDetails = false
    @State private var recommendationStage: ProjectDocumentRecommendationStage = .preConstruction

    private var savedDocumentChecklistTemplates: [ProjectDocumentChecklistTemplate] {
        ProjectDocumentChecklistTemplate.customTemplates(from: store.templates)
    }

    private var moreSummary: String {
        let defaults = Set(ProjectDocumentRecommendationStage.preConstruction.recommendedCategories)
        let requiredDocumentCategories = blueprint.requiredDocumentCategories
        let key = requiredDocumentCategories == defaults ? "project.create.defaults" : "project.create.selection"
        return String(format: AppLocalization.string(key), Int64(requiredDocumentCategories.count))
    }

    private var hasAmountError: Bool {
        [contractAmount, paidAmount, materialCost, laborCost].contains {
            !InputValidator.validate($0, kind: .amount, requirement: .optionalNonNegative).isValid
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalization.string("工程信息")) {
                    TextField(AppLocalization.string("工程名称"), text: $name)
                        .accessibilityIdentifier("project-create-name")
                    TextField(AppLocalization.string("项目地址"), text: $location, axis: .vertical)
                        .lineLimit(2...4)
                    TextField(AppLocalization.string("负责人"), text: $managerName)
                }
                ProjectCloneSectionView(
                    projects: store.projects,
                    allProgressTasks: store.progressTasks,
                    allQuoteItems: store.quoteItems,
                    allMaterialItems: store.materialItems,
                    allContacts: store.projectContacts,
                    blueprint: $blueprint
                )
                Section {
                    Button {
                        focusedField = nil
                        AppKeyboard.dismiss()
                        withAnimation { showsDetails.toggle() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(AppLocalization.string("更多资料")).font(.headline)
                                Text(moreSummary).font(.caption).foregroundStyle(.secondary)
                                if blueprint.requiredDocumentCategories.isEmpty {
                                    Text(AppLocalization.string("请至少选择一类资料。")).foregroundStyle(Color.appRisk)
                                }
                                if hasAmountError {
                                    Text(AppLocalization.string("请检查合同与收款金额。")).foregroundStyle(Color.appRisk)
                                }
                            }
                            Spacer()
                            Image(systemName: showsDetails ? "chevron.up" : "chevron.down")
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("project-create-more")
                }
                if showsDetails {
                    additionalFields
                    ProjectDocumentChecklistTemplateSection(
                        selectedCategories: $blueprint.requiredDocumentCategories,
                        recommendationStage: $recommendationStage,
                        customTemplates: savedDocumentChecklistTemplates
                    )
                }
            }
            .accessibilityIdentifier("project-create-form")
            .onChange(of: blueprint.sourceProjectID.map { store.projectStore.projectsByID[$0] == nil }, initial: true) { _, missing in
                if missing == true { blueprint.selectSource(nil) }
            }
            .navigationTitle(AppLocalization.string("新建工程"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("创建"), action: onCreate)
                        .disabled(!canCreate)
                        .accessibilityIdentifier("project-create-submit")
                }
            }
            .appKeyboardNavigation(
                focus: $focusedField, fields: [.contractAmount, .paidAmount, .materialCost, .laborCost]
            )
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var additionalFields: some View {
        Section(AppLocalization.string("客户")) {
            TextField(AppLocalization.string("客户姓名/单位"), text: $customerName)
            TextField(AppLocalization.string("客户电话"), text: $customerPhone)
                .keyboardType(.phonePad)
        }
        Section(AppLocalization.string("工期")) {
            DatePicker(AppLocalization.string("开工日期"), selection: $blueprint.startDate, displayedComponents: .date)
            DatePicker(AppLocalization.string("预计完工"), selection: $blueprint.expectedEndDate, displayedComponents: .date)
        }
        Section(AppLocalization.string("合同与收款")) {
            LabeledContent(AppLocalization.string("合同金额")) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("0", text: $contractAmount.numericInput(.amount))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .contractAmount)
                        .accessibilityIdentifier("project-create-contract-amount")
                    NumericInputValidationHint(
                        validation: InputValidator.validate(
                            contractAmount,
                            kind: .amount,
                            requirement: .optionalNonNegative
                        )
                    )
                }
            }
            .id(ProjectCreateNumericField.contractAmount)
            LabeledContent(AppLocalization.string("已收款")) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("0", text: $paidAmount.numericInput(.amount))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .paidAmount)
                        .accessibilityIdentifier("project-create-paid-amount")
                    NumericInputValidationHint(
                        validation: InputValidator.validate(
                            paidAmount,
                            kind: .amount,
                            requirement: .optionalNonNegative
                        )
                    )
                }
            }
            .id(ProjectCreateNumericField.paidAmount)
            LabeledContent(AppLocalization.string("材料成本")) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("0", text: $materialCost.numericInput(.amount))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .materialCost)
                        .accessibilityIdentifier("project-create-material-cost")
                    NumericInputValidationHint(
                        validation: InputValidator.validate(
                            materialCost,
                            kind: .amount,
                            requirement: .optionalNonNegative
                        )
                    )
                }
            }
            .id(ProjectCreateNumericField.materialCost)
            LabeledContent(AppLocalization.string("人工成本")) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("0", text: $laborCost.numericInput(.amount))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .laborCost)
                        .accessibilityIdentifier("project-create-labor-cost")
                    NumericInputValidationHint(
                        validation: InputValidator.validate(
                            laborCost,
                            kind: .amount,
                            requirement: .optionalNonNegative
                        )
                    )
                }
            }
            .id(ProjectCreateNumericField.laborCost)
            Picker(AppLocalization.string("收款状态"), selection: $paymentStatus) {
                ForEach(PaymentStatus.allCases, id: \.self) { status in
                    Text(status.displayName).tag(status)
                }
            }
        }
    }
}

struct ProjectDocumentChecklistTemplateSection: View {
    @Binding var selectedCategories: Set<ProjectDocumentCategory>
    @Binding var recommendationStage: ProjectDocumentRecommendationStage
    let customTemplates: [ProjectDocumentChecklistTemplate]

    private var recommendedCategories: [ProjectDocumentCategory] {
        ProjectDocumentCategory.recommendedConstructionArchiveRequirements(for: recommendationStage)
    }

    var body: some View {
        Section(AppLocalization.string("资料清单模板")) {
            LabeledContent(
                AppLocalization.string("当前清单"),
                value: String(format: AppLocalization.string("%lld 类"), Int64(selectedCategories.count))
            )
            templateMenu

            Picker(AppLocalization.string("推荐阶段"), selection: $recommendationStage) {
                ForEach(ProjectDocumentRecommendationStage.allCases, id: \.self) { stage in
                    Text(stage.displayName).tag(stage)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 4) {
                Label(
                    String(format: AppLocalization.string("%@推荐"), recommendationStage.displayName),
                    systemImage: "wand.and.stars"
                )
                .font(.caption.weight(.semibold))
                Text(recommendationStage.detailText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(recommendationStage.recommendedCategoryText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button {
                selectedCategories = Set(recommendedCategories)
            } label: {
                Label(AppLocalization.string("套用本阶段推荐"), systemImage: "checklist.checked")
            }

            ForEach(ProjectDocumentCategory.defaultConstructionArchiveRequirements, id: \.self) { category in
                Toggle(isOn: binding(for: category)) {
                    Text(category.displayName)
                }
            }
        }
    }

    private var templateMenu: some View {
        Menu {
            Section(AppLocalization.string("项目类型")) {
                ForEach(ProjectDocumentChecklistTemplate.builtInPresets) { template in
                    Button {
                        applyTemplate(template)
                    } label: {
                        Text(template.name)
                    }
                }
            }
            if !customTemplates.isEmpty {
                Section(AppLocalization.string("我的模板")) {
                    ForEach(customTemplates) { template in
                        Button {
                            applyTemplate(template)
                        } label: {
                            Text(template.name)
                        }
                    }
                }
            }
        } label: {
            Label(AppLocalization.string("套用项目类型模板"), systemImage: "square.stack.3d.up.fill")
        }
    }

    private func applyTemplate(_ template: ProjectDocumentChecklistTemplate) {
        selectedCategories = Set(ProjectDocumentCategory.normalizedConstructionArchiveRequirements(template.categories))
    }

    private func binding(for category: ProjectDocumentCategory) -> Binding<Bool> {
        Binding(
            get: {
                selectedCategories.contains(category)
            },
            set: { isEnabled in
                if isEnabled {
                    selectedCategories.insert(category)
                } else if selectedCategories.count > 1 {
                    selectedCategories.remove(category)
                }
            }
        )
    }
}
