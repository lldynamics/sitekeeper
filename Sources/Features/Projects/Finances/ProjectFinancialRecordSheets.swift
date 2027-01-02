import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ProjectFinancialRecordAddSheet: View {
    @Environment(\.dismiss) var dismiss
    @Environment(DataStore.self) var store
    @Environment(\.scenePhase) var scenePhase
    @State var draftLoaded = false
    @State var draftCompleted = false
    @State var draftError: String?
    @State var isSaving = false
    @State var showDiscardDraft = false
    @State var pendingRestoration: FinancialFormDraft?
    @State var draftRecordID = UUID()
    let projectId: UUID
    let preset: ProjectFinancialRecord?
    let recentRecords: [ProjectFinancialRecord]
    let onSave: (ProjectFinancialRecord, Bool) -> Void

    @State var date = BusinessDateValue.now()
    @State var direction: ProjectFinancialDirection = .expense
    @State var category: ProjectFinancialCategory = ProjectFinancialDirection.expense.defaultCategory
    @State var amount = ""
    @State var counterparty = ""
    @State var invoiceNumber = ""
    @State var status: ProjectFinancialStatus = .active
    @State var hasDueDate = false
    @State var dueDate = BusinessDateValue.day(CalendarDay(date: Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()))
    @State var reminderStatus: ProjectFinancialReminderStatus = .pending
    @State var note = ""
    @State var scanAfterSave = false
    @State var receipt: DraftReceipt?
    @State var isRecognizingReceipt = false
    @State var ocrPreview: ReceiptOCRResult?
    @State var selectedOCRLineItemIDs: Set<String> = []
    @State var ocrLineImportFeedback = ""
    @State var ocrErrorMessage = ""
    @State var showOCRError = false
    @State var ocrTask: Task<Void, Never>?
    @State var activeOCRToken: UUID?
    @State var pendingDuplicateWarnings: [ProjectFinancialDuplicateWarning] = []
    @State var pendingDuplicateRecord: ProjectFinancialRecord?
    @State var showDuplicateConfirm = false
    @FocusState var isInputFocused: Bool

    init(
        projectId: UUID,
        preset: ProjectFinancialRecord? = nil,
        recentRecords: [ProjectFinancialRecord] = [],
        onSave: @escaping (ProjectFinancialRecord, Bool) -> Void
    ) {
        self.projectId = projectId
        self.preset = preset
        self.recentRecords = recentRecords
        self.onSave = onSave
    }

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("项目记账"),
            isPrimaryActionDisabled: store.projectFinancialRecords.contains(where: { $0.id == draftRecordID }) || isSaving || isRecognizingReceipt || !draftLoaded || pendingRestoration != nil || !NumericInputSupport.validateCurrency(amount).isValid,
            onCancel: { persistDraft()
            if draftError == nil || !draftLoaded { dismiss() } },
            onPrimaryAction: {
                isInputFocused = false
                saveWithDuplicateCheck()
            }
        ) {
            Form {
                if pendingRestoration != nil || draftError != nil {
                    draftSection
                }
                if !duplicateWarnings.isEmpty {
                    ProjectFinancialDuplicateWarningsSection(warnings: duplicateWarnings)
                }
                ProjectFinancialEntrySections(
                    date: $date, direction: $direction, category: $category, amount: $amount,
                    counterparty: $counterparty, invoiceNumber: $invoiceNumber, status: $status, note: $note,
                    hasDueDate: $hasDueDate, dueDate: $dueDate, reminderStatus: $reminderStatus,
                    focused: $isInputFocused
                )
                Section(AppLocalization.string("智能录入（票据 OCR）")) {
                    receiptControls.disabled(!draftLoaded || pendingRestoration != nil)
                    if isRecognizingReceipt {
                        ProgressView(AppLocalization.string("识别中…"))
                            .font(.caption)
                    }

                    if let ocrPreview {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AppLocalization.string("识别结果"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(ProjectFinancialReceiptOCRSupport.summaryLines(from: ocrPreview), id: \.self) { line in
                                Text(line)
                                    .font(.caption2)
                            }
                            ReceiptOCRAmountCandidatesView(candidates: ocrPreview.amountCandidates) { candidate in
                                applyOCRAmountCandidate(candidate)
                            }
                            if !ocrPreview.lineItems.isEmpty {
                                Divider().padding(.vertical, 2)
                                Text(AppLocalization.string("finance.ocr.lineItems.title"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(ocrPreview.lineItems) { item in
                                    Button {
                                        if selectedOCRLineItemIDs.contains(item.id) {
                                            selectedOCRLineItemIDs.remove(item.id)
                                        } else {
                                            selectedOCRLineItemIDs.insert(item.id)
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: selectedOCRLineItemIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(selectedOCRLineItemIDs.contains(item.id) ? Color.appPrimaryAction : .secondary)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(item.name)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                Text(ocrLineItemSubtitle(item))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button {
                                    importSelectedOCRLineItemsToMaterialSheet()
                                } label: {
                                    Label(AppLocalization.string("finance.ocr.lineItems.importToMaterialSheet"), systemImage: "shippingbox.and.arrow.backward")
                                        .foregroundStyle(selectedOCRLineItemIDs.isEmpty ? Color.secondary : Color.appOnPrimaryAction)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.appPrimaryAction)
                                .controlSize(.small)
                                .disabled(selectedOCRLineItemIDs.isEmpty)
                            }
                            if !ocrLineImportFeedback.isEmpty {
                                Text(ocrLineImportFeedback)
                                    .font(.caption2)
                                    .foregroundStyle(Color.appSuccess)
                            }
                        }
                    }
                }
                if !recentRecords.isEmpty {
                    Section(AppLocalization.string("快速录入")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.tight) {
                                if let lastRecord = recentRecords.first {
                                    Button(AppLocalization.string("套用上一笔")) { apply(record: lastRecord) }
                                }
                                if let lastIncome = recentRecords.first(where: { $0.normalizedDirection == .income }) {
                                    Button(AppLocalization.string("套用最近收入")) { apply(record: lastIncome) }
                                }
                                if let lastExpense = recentRecords.first(where: { $0.normalizedDirection == .expense }) {
                                    Button(AppLocalization.string("套用最近支出")) { apply(record: lastExpense) }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                if receipt == nil {
                    Section(AppLocalization.string("附件")) {
                        Toggle(AppLocalization.string("保存后立即扫描票据（可选）"), isOn: $scanAfterSave)
                    }
                }
                if pendingRestoration == nil && draftError == nil {
                    draftSection
                }
            }
            .padReview(AppLocalization.string("项目记账"), referenceTitle: AppLocalization.string("review.original"),
                       hasReference: receipt != nil) {
                FinancialReceiptReference(receipt: receipt, drafts: draftStore, key: draftKey, linked: [])
            }
            .onChange(of: direction) { _, newDirection in
                category = ProjectFinancialCategory.normalized(category, for: newDirection)
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar {
                    isInputFocused = false
                }
            }
        }
            .reviewSheetSizing()
            .onAppear { loadDraft() }
            .alert(AppLocalization.string("票据识别失败"), isPresented: $showOCRError) {
                Button(AppLocalization.string("知道了"), role: .cancel) {}
            } message: {
                Text(ocrErrorMessage)
            }
            .alert(AppLocalization.string("可能重复票据"), isPresented: $showDuplicateConfirm) {
                Button(AppLocalization.string("返回检查"), role: .cancel) {}
                Button(AppLocalization.string("仍然保存")) {
                    if let pendingDuplicateRecord {
                        commitSave(pendingDuplicateRecord)
                    }
                }
            } message: {
                Text(ProjectFinancialReceiptOCRSupport.duplicateConfirmationMessage(from: pendingDuplicateWarnings))
            }
        .onChange(of: formDraft) { _, _ in persistDraft(background: true) }
        .onChange(of: scenePhase) { _, phase in if phase != .active { persistDraft() } }
        .disabled(isSaving || isRecognizingReceipt)
        .interactiveDismissDisabled(isSaving || isRecognizingReceipt || draftError != nil)
        .confirmationDialog(AppLocalization.string("丢弃草稿？"), isPresented: $showDiscardDraft, titleVisibility: .visible) {
            Button(AppLocalization.string("丢弃草稿"), role: .destructive) {
                do {
                    try draftStore.discard(key: draftKey)
                    draftCompleted = true
                    dismiss()
                } catch { draftError = error.localizedDescription }
            }
        }
            .onDisappear {
                persistDraft()
                ocrTask?.cancel()
            }
    }
}

extension ProjectFinancialRecordAddSheet {
    var draftRecord: ProjectFinancialRecord {
        ProjectFinancialRecord(
            id: draftRecordID,
            projectId: projectId,
            date: date,
            direction: direction,
            category: category,
            amount: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(amount, kind: .amount)),
            counterparty: counterparty,
            invoiceNumber: invoiceNumber,
            status: status,
            dueDate: hasDueDate ? dueDate : .empty,
            reminderStatus: hasDueDate ? reminderStatus : .none,
            note: note
        )
    }

    var duplicateWarnings: [ProjectFinancialDuplicateWarning] {
        ProjectFinancialDuplicateDetector.warnings(for: draftRecord, in: recentRecords)
    }

    func apply(record: ProjectFinancialRecord) {
        // 新增账目时日期时间始终保持当前时间，套用仅复制业务字段
        date = .now()
        direction = record.normalizedDirection
        category = record.normalizedCategory
        amount = record.amount.wireText
        counterparty = record.counterparty
        invoiceNumber = record.invoiceNumber
        status = .active
        if !record.dueDate.isEmpty, record.normalizedReminderStatus != .none {
            hasDueDate = true
            dueDate = record.dueDate
            reminderStatus = record.normalizedReminderStatus
        }
        note = record.note
    }

    private func saveWithDuplicateCheck() {
        let record = draftRecord
        let warnings = ProjectFinancialDuplicateDetector.warnings(for: record, in: recentRecords)
        guard warnings.isEmpty else {
            pendingDuplicateRecord = record
            pendingDuplicateWarnings = warnings
            showDuplicateConfirm = true
            AppHaptics.warning()
            return
        }
        commitSave(record)
    }

    private func commitSave(_ record: ProjectFinancialRecord) {
        guard !isSaving, !isRecognizingReceipt, draftLoaded, pendingRestoration == nil,
              NumericInputSupport.validateCurrency(amount).isValid,
              !store.projectFinancialRecords.contains(where: { $0.id == draftRecordID }) else { return }
        persistDraft()
        guard draftError == nil else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                if let receipt, receipt.archive {
                    _ = try await draftStore.commitWithReceipt(record, original: receipt, in: store)
                } else {
                    try await draftStore.commitNewFinancialRecord(record, in: store)
                }
                draftCompleted = true
                if let saved = store.projectFinancialRecords.first(where: { $0.id == record.id }) {
                    onSave(saved, receipt == nil && scanAfterSave)
                }
                dismiss()
            } catch {
                draftError = String(format: AppLocalization.string("保存失败，草稿已保留：%@"), error.localizedDescription)
            }
        }
    }
}
