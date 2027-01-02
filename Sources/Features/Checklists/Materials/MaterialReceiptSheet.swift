import SwiftUI

struct MaterialReceiptSheet: View {
    let material: MaterialItem
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var receiptID = UUID()
    @State private var quantity = ""
    @State private var unitPrice = ""
    @State private var date = Date()
    @State private var handler = ""
    @State private var note = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(material.name) {
                    let progress = MaterialWarehouseWorkflow.progress(material: material, movements: store.projectWarehouseMovements)
                    LabeledContent(AppLocalization.string("计划数量"), value: quantityText(progress.planned)).monospacedDigit()
                    LabeledContent(AppLocalization.string("material_follow_up_received"), value: quantityText(progress.received)).monospacedDigit()
                    LabeledContent(AppLocalization.string("待到货"), value: quantityText(progress.remaining)).monospacedDigit()
                    if let reason = progress.reviewReason {
                        Label(reason.displayName, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.appWarning)
                    }
                    Text(AppLocalization.string("到货生成入库记录，计划数量保持不变。可在入库详情中生成记账草稿。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(AppLocalization.string("本次到货")) {
                    TextField(AppLocalization.string("到货数量"), text: $quantity)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .accessibilityIdentifier("material.receipt.quantity")
                    TextField(AppLocalization.string("单价"), text: $unitPrice)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                    DatePicker(AppLocalization.string("日期"), selection: $date, displayedComponents: .date)
                    TextField(AppLocalization.string("经手人"), text: $handler)
                    TextField(AppLocalization.string("备注"), text: $note, axis: .vertical)
                }
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(Color.appRisk) } }
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar { AppKeyboard.dismiss() }
            }
            .navigationTitle(AppLocalization.string("到货入库"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { Task { await save() } }
                        .disabled(isSaving || !QuantityValue(storage: DecimalFieldStorage(text: quantity)).isPositive)
                        .accessibilityIdentifier("material.receipt.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
            .onAppear { if unitPrice.isEmpty { unitPrice = material.unitPrice.wireText } }
        }
    }

    private func quantityText(_ value: QuantityValue) -> String {
        guard value.isValid, !value.isNegative else { return AppLocalization.string("material_follow_up_quantity_review") }
        return [value.wireText, material.unit].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await MaterialWarehouseWorkflow.receive(MaterialReceiptRequest(id: receiptID, materialID: material.id,
                expectedMaterial: BusinessDraftStore.fingerprint(material), quantity: QuantityValue(storage: DecimalFieldStorage(text: quantity)), unitPrice: MoneyValue(storage: DecimalFieldStorage(text: unitPrice)),
                date: .instant(date), handler: handler, note: note), store: store)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
