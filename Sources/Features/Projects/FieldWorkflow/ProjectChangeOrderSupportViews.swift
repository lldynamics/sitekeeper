import SwiftUI

struct ProjectChangeOrderInstallmentSheet: View {
    private enum TargetMode: Hashable {
        case existingPlan(UUID)
        case newPlan
    }

    let project: Project
    let order: ProjectChangeOrder
    let onCompleted: (String) -> Void

    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var targetMode: TargetMode
    @State private var newPlanTitle: String
    @State private var installmentTitle: String
    @State private var amountText: String
    @State private var dueDate: BusinessDateValue = .today()
    @State private var isRetention = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(project: Project, order: ProjectChangeOrder, onCompleted: @escaping (String) -> Void) {
        self.project = project
        self.order = order
        self.onCompleted = onCompleted
        let activeIncomePlan = project.paymentPlans.first { $0.direction == .income && !$0.isArchived }
        _targetMode = State(initialValue: activeIncomePlan.map { .existingPlan($0.id) } ?? .newPlan)
        _newPlanTitle = State(initialValue: "\(AppLocalization.string("changeOrder.payment.defaultPlanTitle")) · \(order.title)")
        _installmentTitle = State(initialValue: order.title)
        _amountText = State(initialValue: order.confirmedAmount.wireText)
    }

    private var activeIncomePlans: [ProjectPaymentPlan] {
        guard let latest = store.projects.first(where: { $0.id == project.id }) else { return [] }
        return latest.paymentPlans.filter { $0.direction == .income && !$0.isArchived }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalization.string("changeOrder.payment.targetSection")) {
                    Picker(AppLocalization.string("收付计划"), selection: $targetMode) {
                        ForEach(activeIncomePlans) { plan in
                            Text(plan.title).tag(TargetMode.existingPlan(plan.id))
                        }
                        Text(AppLocalization.string("changeOrder.payment.createNewPlan")).tag(TargetMode.newPlan)
                    }
                    if targetMode == .newPlan {
                        TextField(AppLocalization.string("计划名称"), text: $newPlanTitle)
                    }
                }

                Section(AppLocalization.string("changeOrder.payment.installmentSection")) {
                    TextField(AppLocalization.string("期次名称"), text: $installmentTitle)
                    TextField(AppLocalization.string("金额"), text: $amountText.numericInput(.amount))
                        .keyboardType(.decimalPad)
                    DatePicker(AppLocalization.string("到期日期"), selection: $dueDate.daySelection, displayedComponents: .date)
                    Toggle(AppLocalization.string("质保金"), isOn: $isRetention)
                }

                Section {
                    Text(AppLocalization.string("changeOrder.payment.disclaimer"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Color.appRisk)
                    }
                }
            }
            .disabled(isSaving)
            .navigationTitle(AppLocalization.string("changeOrder.payment.sheetTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { Task { await save() } }
                        .disabled(isSaving)
                        .accessibilityIdentifier("changeOrder.payment.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let amount = MoneyValue(storage: DecimalFieldStorage(text: amountText))
        let cleanTitle = installmentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, amount.isPositive else {
            errorMessage = AppLocalization.string("changeOrder.payment.invalidInput")
            return
        }
        let installment = ProjectPaymentInstallment(
            title: cleanTitle,
            dueDate: dueDate,
            amount: amount,
            isRetention: isRetention
        )
        do {
            switch targetMode {
            case .existingPlan(let planID):
                guard let latestProject = store.projects.first(where: { $0.id == project.id }),
                      var plan = latestProject.paymentPlans.first(where: { $0.id == planID }) else {
                    throw BusinessWorkflowError.missingSource
                }
                let expected = plan
                plan.installments.append(installment)
                try await ProjectPaymentService.savePlan(plan, projectID: project.id, expected: expected, store: store)
            case .newPlan:
                let planTitle = newPlanTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !planTitle.isEmpty else {
                    errorMessage = AppLocalization.string("changeOrder.payment.invalidInput")
                    return
                }
                let plan = ProjectPaymentPlan(
                    title: planTitle,
                    direction: .income,
                    counterparty: project.customerName,
                    installments: [installment]
                )
                try await ProjectPaymentService.savePlan(plan, projectID: project.id, expected: nil, store: store)
            }
            onCompleted(AppLocalization.string("changeOrder.payment.addedNotice"))
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ProjectChangeOrderEditor: View {
    let projectID: UUID
    let expected: ProjectChangeOrder?
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var order: ProjectChangeOrder
    @State private var proposedAmount: String
    @State private var confirmedAmount: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(projectID: UUID, order: ProjectChangeOrder, expected: ProjectChangeOrder?) {
        self.projectID = projectID
        self.expected = expected
        _order = State(initialValue: order)
        _proposedAmount = State(initialValue: order.proposedAmount.wireText)
        _confirmedAmount = State(initialValue: order.confirmedAmount.wireText)
    }

    private var documents: [ProjectDocument] { store.projectDocuments.filter { $0.projectId == projectID } }
    private var missingIDs: [UUID] { order.documentIDs.filter { id in !documents.contains { $0.id == id } } }

    var body: some View {
        NavigationStack {
            Form {
                contentSection
                confirmationSection
                documentsSection
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(Color.appRisk) } }
            }
            .disabled(isSaving)
            .navigationTitle(AppLocalization.string("增项记录"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { Task { await save() } }.disabled(isSaving)
                        .accessibilityIdentifier("changeOrder.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var contentSection: some View {
        Section(AppLocalization.string("增项内容")) {
            Picker(AppLocalization.string("changeOrder.field.kind"), selection: $order.kind) {
                ForEach(ProjectChangeOrder.Kind.allCases, id: \.self) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("changeOrder.kind")
            TextField(AppLocalization.string("增项标题"), text: $order.title, axis: .vertical).lineLimit(1...4)
                .accessibilityIdentifier("changeOrder.title")
            TextField(AppLocalization.string("增项说明"), text: $order.detail, axis: .vertical).lineLimit(3...8)
            TextField(AppLocalization.string("提出人"), text: $order.requester, axis: .vertical).lineLimit(1...3)
            LabeledContent(AppLocalization.string("记录日期"), value: Formatters.displayDateText(order.createdAt))
            TextField(AppLocalization.string("申报金额"), text: $proposedAmount).keyboardType(.decimalPad)
        }
    }

    private var confirmationSection: some View {
        Section {
            Picker(AppLocalization.string("确认状态"), selection: $order.confirmationState) {
                ForEach(ProjectChangeOrder.ConfirmationState.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            if order.confirmationState == .confirmed {
                TextField(AppLocalization.string("确认金额"), text: $confirmedAmount).keyboardType(.decimalPad)
                TextField(AppLocalization.string("确认记录人"), text: $order.confirmedBy, axis: .vertical).lineLimit(1...3)
                if let date = order.confirmedAt {
                    LabeledContent(AppLocalization.string("确认记录日期"), value: Formatters.displayDateText(date))
                } else {
                    Text(AppLocalization.string("确认记录日期将在保存时记录。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            TextField(AppLocalization.string("确认备注"), text: $order.confirmationNote, axis: .vertical).lineLimit(2...6)
            Text(AppLocalization.string("增项独立记录，不计入合同金额、经营汇总或结算。确认仅为本机记录，不代表甲方签章。"))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: { Text(AppLocalization.string("增项确认")) }
    }

    private var documentsSection: some View {
        Section {
            Text(AppLocalization.string("仅引用本项目已有资料；不会复制附件，也不会申请照片权限。"))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(documents) { document in
                Toggle(isOn: Binding(
                    get: { order.documentIDs.contains(document.id) },
                    set: { selected in
                        order.documentIDs.removeAll { $0 == document.id }
                        if selected { order.documentIDs.append(document.id) }
                    }
                )) {
                    Text(document.title).fixedSize(horizontal: false, vertical: true)
                }
            }
            if documents.isEmpty { Text(AppLocalization.string("本项目暂无可关联资料")) }
            ForEach(missingIDs, id: \.self) { id in
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppLocalization.string("关联资料已失效，请移除引用后重新选择。"))
                        .foregroundStyle(Color.appRisk)
                    Text(id.uuidString).font(.caption).foregroundStyle(.secondary)
                    Button(AppLocalization.string("移除失效引用")) { order.documentIDs.removeAll { $0 == id } }
                }
            }
        } header: { Text(AppLocalization.string("关联项目资料")) }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        var value = order
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.proposedAmount = MoneyValue(storage: DecimalFieldStorage(text: proposedAmount))
        value.confirmedAmount = MoneyValue(storage: DecimalFieldStorage(text: confirmedAmount))
        if value.confirmationState == .confirmed {
            value.confirmedBy = value.confirmedBy.trimmingCharacters(in: .whitespacesAndNewlines)
            if expected?.confirmationState != .confirmed || value.confirmedAt == nil { value.confirmedAt = .now() }
        } else {
            value.confirmedAmount = .empty
            value.confirmedBy = ""
            value.confirmedAt = nil
        }
        do {
            try value.validate(projectID: projectID, documents: documents)
            try await store.saveProjectChangeOrder(value, projectID: projectID, expected: expected)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
