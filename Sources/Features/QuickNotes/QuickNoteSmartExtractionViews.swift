import SwiftUI

struct QuickNoteSmartSuggestionSection: View {
    let result: QuickNoteSmartParseResult
    let projects: [Project]
    let currentProjectID: UUID?
    let onBindProject: (UUID) -> Void
    let onApplyFinancial: (QuickNoteParsedFinancial) -> Void
    let onApplyTodo: (QuickNoteParsedTodo) -> Void
    let onApplyMaterials: ([QuickNoteParsedMaterial]) -> Void

    var body: some View {
        if result.hasAnySuggestion {
            Section(AppLocalization.string("quick_note.smart.sectionTitle")) {
                if currentProjectID == nil,
                   let suggestedID = result.suggestedProjectID,
                   let project = projects.first(where: { $0.id == suggestedID }) {
                    Button {
                        onBindProject(project.id)
                    } label: {
                        Label(
                            String(format: AppLocalization.string("quick_note.smart.bindProjectFormat"), project.name),
                            systemImage: "folder.badge.plus"
                        )
                    }
                    .accessibilityIdentifier("quick-note-smart-bind-project")
                }

                if let finance = result.financial {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(AppLocalization.string("quick_note.smart.financialTitle"), systemImage: AppSymbol.receiptFilled)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(AppPrivacyMask.displayMoney(NumericInputSupport.money(finance.amountText)))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(finance.direction == .income ? Color.appSuccess : Color.appRisk)
                        }
                        Text([
                            finance.direction.displayName,
                            finance.category.displayName,
                            finance.counterparty,
                            Formatters.date.string(from: finance.date)
                        ].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            onApplyFinancial(finance)
                        } label: {
                            Label(AppLocalization.string("quick_note.smart.createFinancial"), systemImage: "arrow.right.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentProjectID == nil)
                        .accessibilityIdentifier("quick-note-smart-create-finance")
                    }
                    .padding(.vertical, 2)
                }

                if let todo = result.todo {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(AppLocalization.string("quick_note.smart.todoTitle"), systemImage: "checklist")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            StatusChip(text: todo.priority.displayName, tone: todo.priority == .high ? .risk : .warning, compact: true)
                        }
                        Text(todo.title)
                            .font(.caption)
                            .lineLimit(2)
                        Text([
                            todo.issueType.displayName,
                            todo.owner,
                            Formatters.date.string(from: todo.dueDate)
                        ].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            onApplyTodo(todo)
                        } label: {
                            Label(AppLocalization.string("quick_note.smart.createTodo"), systemImage: "arrow.right.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentProjectID == nil)
                        .accessibilityIdentifier("quick-note-smart-create-todo")
                    }
                    .padding(.vertical, 2)
                }

                if !result.materials.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            String(format: AppLocalization.string("quick_note.smart.materialsTitleFormat"), Int64(result.materials.count)),
                            systemImage: "shippingbox.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        ForEach(result.materials.prefix(4)) { item in
                            Text("· \(item.name) \(item.quantityText)\(item.unit) (\(item.purchaseStatus.displayName))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            onApplyMaterials(result.materials)
                        } label: {
                            Label(AppLocalization.string("quick_note.smart.createMaterials"), systemImage: "arrow.right.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentProjectID == nil)
                        .accessibilityIdentifier("quick-note-smart-create-materials")
                    }
                    .padding(.vertical, 2)
                }

                Text(AppLocalization.string("quick_note.smart.offlineHint"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct QuickNoteMaterialConversionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let projectId: UUID
    @State var drafts: [QuickNoteParsedMaterial]
    @State private var isSaving = false
    @State private var saveError: String?
    let onCommit: @MainActor ([MaterialItem]) async throws -> Void

    private var canSave: Bool {
        !drafts.isEmpty && drafts.allSatisfy { item in
            !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && InputValidator.validate(item.quantityText, kind: .quantity, requirement: .requiredPositive).isValid
                && InputValidator.validate(item.unitPriceText, kind: .amount, requirement: .optionalNonNegative).isValid
        }
    }

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("quick_note.smart.materialSheetTitle"),
            primaryActionTitle: String(
                format: AppLocalization.string("quick_note.smart.materialImportCountFormat"),
                Int64(drafts.count)
            ),
            isPrimaryActionDisabled: isSaving || !canSave,
            onCancel: { if !isSaving { dismiss() } },
            onPrimaryAction: saveMaterials
        ) {
            Form {
                if let saveError { Text(saveError).foregroundStyle(Color.appRisk) }
                ForEach($drafts) { $item in
                    Section {
                        TextField(AppLocalization.string("材料名称"), text: $item.name)
                        HStack {
                            TextField(AppLocalization.string("数量"), text: $item.quantityText.numericInput(.quantity))
                                .formNumericKeyboard()
                            TextField(AppLocalization.string("单位"), text: $item.unit)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent(AppLocalization.string("单价")) {
                            TextField(AppLocalization.string("可选"), text: $item.unitPriceText.numericInput(.amount))
                                .formNumericKeyboard()
                                .multilineTextAlignment(.trailing)
                        }
                        Picker(AppLocalization.string("采购状态"), selection: $item.purchaseStatus) {
                            ForEach(MaterialPurchaseStatus.allCases, id: \.self) { status in
                                Text(status.displayName).tag(status)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    drafts.remove(atOffsets: offsets)
                }
            }
            .disabled(isSaving)
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func saveMaterials() {
        let items = drafts.map { draft in
            let arrival: BusinessDateValue = draft.purchaseStatus == .arrived ? .day(CalendarDay(date: Date())) : .empty
            return MaterialItem(
                name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                quantity: NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(draft.quantityText, kind: .quantity)),
                unit: draft.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalization.string("项") : draft.unit,
                unitPrice: draft.unitPriceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? .empty
                    : NumericInputSupport.money(NumericInputSupport.normalizedStorageText(draft.unitPriceText, kind: .amount)),
                purchaseStatus: draft.purchaseStatus,
                arrivalDate: arrival,
                projectId: projectId
            )
        }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await onCommit(items)
                dismiss()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}
