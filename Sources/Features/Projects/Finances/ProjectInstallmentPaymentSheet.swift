import SwiftUI

struct ProjectInstallmentPaymentSheet: View {
    let projectID: UUID
    let plan: ProjectPaymentPlan
    let installment: PaymentInstallmentSummary
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var recordID = UUID()
    @State private var amount: String
    @State private var date = Date()
    @State private var invoiceNumber = ""
    @State private var note = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(projectID: UUID, plan: ProjectPaymentPlan, installment: PaymentInstallmentSummary) {
        self.projectID = projectID
        self.plan = plan
        self.installment = installment
        _amount = State(initialValue: installment.remaining.wireText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(installment.installment.title) {
                    LabeledContent(AppLocalization.string("未结金额")) {
                        Text(AppPrivacyMask.displayMoney(installment.remaining)).monospacedDigit()
                    }
                    TextField(AppLocalization.string("本次金额"), text: $amount)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .accessibilityIdentifier("payment.actual.amount")
                    DatePicker(AppLocalization.string("实际收付日期"), selection: $date, displayedComponents: .date)
                    TextField(AppLocalization.string("票据编号"), text: $invoiceNumber)
                    TextField(AppLocalization.string("备注"), text: $note, axis: .vertical)
                }
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(Color.appRisk) } }
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar { AppKeyboard.dismiss() }
            }
            .disabled(isSaving)
            .navigationTitle(AppLocalization.string("登记实际收付"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存"), action: save).disabled(isSaving)
                        .accessibilityIdentifier("payment.actual.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() {
        guard !isSaving else { return }
        let validation = NumericInputSupport.validateCurrency(amount)
        guard validation.isValid, let payment = validation.decimalValue else {
            errorMessage = validation.errorMessage
            return
        }
        isSaving = true
        errorMessage = nil
        let record = ProjectFinancialRecord(id: recordID, projectId: projectID, date: .instant(date), direction: plan.direction,
            category: plan.direction == .income ? .collection : .receipt, amount: MoneyValue(payment),
            counterparty: plan.counterparty, invoiceNumber: invoiceNumber, status: .active, note: note,
            paymentAllocation: ProjectPaymentAllocation(planID: plan.id, installmentID: installment.id))
        Task { @MainActor in
            do {
                try await ProjectPaymentService.recordPayment(record, store: store)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }
}
