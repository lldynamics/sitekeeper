import SwiftUI

struct IncomingFileArchiveSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let file: StagedIncomingFile
    let onCompleted: (String) -> Void

    @State private var target: IncomingArchiveTarget
    @State private var selectedProjectId: UUID?
    @State private var titleText: String
    @State private var documentCategory: ProjectDocumentCategory = .constructionRecord
    @State private var noteText = ""
    @State private var amountText = ""
    @State private var dateText = CalendarDay(date: Date()).storageText
    @State private var counterpartyText = ""
    @State private var invoiceNumberText = ""
    private struct DuplicateConfirmation: Identifiable {
        let id = UUID()
        let request: IncomingExternalFileService.Request
        let warnings: [ProjectFinancialDuplicateWarning]
    }

    @State private var saving = false
    @State private var pendingSaveEpoch: UInt64?
    @State private var pendingDuplicate: DuplicateConfirmation?
    @State private var isRunningOCR = false
    @State private var ocrStatusNote: String?
    @State private var errorMessage: String?

    init(file: StagedIncomingFile, initialProjectId: UUID?, onCompleted: @escaping (String) -> Void) {
        self.file = file
        self.onCompleted = onCompleted
        _target = State(initialValue: file.kind.defaultTarget)
        _selectedProjectId = State(initialValue: initialProjectId)
        _titleText = State(initialValue: file.suggestedTitle)
    }

    private var needsProject: Bool {
        target != .quickNote
    }

    private var expense: ProjectFinancialRecord? {
        guard target == .receiptOCR, let selectedProjectId else { return nil }
        return IncomingExternalFileService.receipt(projectID: selectedProjectId, amount: amountText, date: dateText,
            party: counterpartyText, invoice: invoiceNumberText, note: noteText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var canConfirm: Bool {
        if pendingSaveEpoch != nil { return !saving }
        if needsProject && selectedProjectId == nil { return false }
        if target == .receiptOCR && (expense == nil || isRunningOCR) { return false }
        return !saving && store.canEditBusinessData
    }

    var body: some View {
        AppBusinessFormSheet(
            title: AppLocalization.string("incoming_archive_sheet_title"),
            cancelTitle: pendingSaveEpoch == nil ? AppLocalization.string("取消") : AppLocalization.string("关闭"),
            primaryActionTitle: pendingSaveEpoch == nil ? AppLocalization.string("incoming_archive_confirm_action") : AppLocalization.string("重试"),
            isPrimaryActionDisabled: !canConfirm,
            onCancel: { dismiss() },
            onPrimaryAction: performArchive
        ) {
            Section(AppLocalization.string("incoming_archive_file_section")) {
                LabeledContent(AppLocalization.string("文件名"), value: file.originalFileName)
                LabeledContent(
                    AppLocalization.string("incoming_archive_file_size"),
                    value: QuickNoteAttachmentStorage.formattedFileSize(file.byteSize)
                )
            }

            Section(AppLocalization.string("incoming_archive_dest_section")) {
                Picker(AppLocalization.string("incoming_archive_dest_picker"), selection: $target) {
                    ForEach(file.kind.supportedTargets) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker(AppLocalization.string("所属项目"), selection: $selectedProjectId) {
                    if !needsProject {
                        Text(AppLocalization.string("incoming_archive_unassigned_project")).tag(nil as UUID?)
                    } else {
                        Text(AppLocalization.string("选择项目")).tag(nil as UUID?)
                    }
                    ForEach(store.projects) { project in
                        Text(project.name).tag(project.id as UUID?)
                    }
                }

                TextField(AppLocalization.string("标题"), text: $titleText)
                if target == .projectDocument {
                    Picker(AppLocalization.string("分类"), selection: $documentCategory) {
                        ForEach(ProjectDocumentCategory.allCases, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                }
            }
            .disabled(pendingSaveEpoch != nil)

            if target == .receiptOCR {
                Section(AppLocalization.string("incoming_archive_ocr_section")) {
                    if isRunningOCR {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(AppLocalization.string("incoming_archive_ocr_running"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let ocrStatusNote {
                        Text(ocrStatusNote).font(.caption).foregroundStyle(.secondary)
                    }
                    TextField(AppLocalization.string("金额"), text: $amountText.numericInput(.amount))
                        .formNumericKeyboard()
                    TextField(AppLocalization.string("日期"), text: $dateText)
                    TextField(AppLocalization.string("往来单位"), text: $counterpartyText)
                    TextField(AppLocalization.string("票号"), text: $invoiceNumberText)
                    if !isRunningOCR, selectedProjectId != nil, expense == nil {
                        Text(AppLocalization.string("请填写大于零的金额和有效日期（年-月-日）。")).foregroundStyle(.secondary)
                    }
                }
                .disabled(pendingSaveEpoch != nil)
            }

            Section(AppLocalization.string("备注")) {
                TextField(AppLocalization.string("备注"), text: $noteText, axis: .vertical)
                    .lineLimit(2...4)
            }
            .disabled(pendingSaveEpoch != nil)

            if let errorMessage {
                Section {
                    Text(errorMessage).font(.caption).foregroundStyle(Color.appRisk)
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .overlay { if saving { ProgressView() } }
        .alert(item: $pendingDuplicate) { confirmation in
            Alert(title: Text(AppLocalization.string("可能重复票据")),
                  message: Text(ProjectFinancialReceiptOCRSupport.duplicateConfirmationMessage(from: confirmation.warnings)),
                  primaryButton: .cancel(Text(AppLocalization.string("返回检查"))),
                  secondaryButton: .default(Text(AppLocalization.string("仍然保存"))) {
                      commit(confirmation.request, approved: Set(confirmation.warnings.map(\.id)))
                  })
        }
        .onAppear {
            if selectedProjectId == nil {
                selectedProjectId = store.currentEntryProjectID ?? store.projects.first?.id
            }
        }
        .task(id: target) { await runOCRIfNeeded() }
    }

    private func runOCRIfNeeded() async {
        guard !Task.isCancelled else { return }
        isRunningOCR = false
        guard target == .receiptOCR, pendingSaveEpoch == nil, amountText.isEmpty, invoiceNumberText.isEmpty else { return }
        isRunningOCR = true
        defer { if !Task.isCancelled { isRunningOCR = false } }
        ocrStatusNote = nil
        let originalDate = dateText
        do {
            let result = try await ReceiptOCRService.recognize(from: file.stagedURL)
            guard !Task.isCancelled, target == .receiptOCR else { return }
            if amountText.isEmpty, let amt = result.amount, !amt.isEmpty { amountText = amt }
            if dateText == originalDate, let dt = result.date, !dt.isEmpty { dateText = dt }
            if counterpartyText.isEmpty, let cp = result.counterparty, !cp.isEmpty { counterpartyText = cp }
            if invoiceNumberText.isEmpty, let inv = result.invoiceNumber, !inv.isEmpty { invoiceNumberText = inv }
            ocrStatusNote = result.qrInvoicePayload != nil
                ? AppLocalization.string("incoming_archive_ocr_qr_hit")
                : AppLocalization.string("incoming_archive_ocr_done")
        } catch {
            guard !Task.isCancelled, target == .receiptOCR else { return }
            ocrStatusNote = AppLocalization.string("incoming_archive_ocr_manual_hint")
        }
    }

    private func performArchive() {
        guard canConfirm else { return }
        if pendingSaveEpoch != nil {
            commit(nil, approved: [])
            return
        }
        let request = IncomingExternalFileService.Request(
            target: target, projectID: selectedProjectId, title: titleText.trimmingCharacters(in: .whitespacesAndNewlines),
            category: documentCategory, note: noteText.trimmingCharacters(in: .whitespacesAndNewlines), expense: expense
        )
        let warnings = request.warnings(in: store.projectFinancialRecords)
        if warnings.isEmpty {
            commit(request, approved: [])
        } else {
            pendingDuplicate = DuplicateConfirmation(request: request, warnings: warnings)
        }
    }

    private func commit(_ request: IncomingExternalFileService.Request?, approved: Set<UUID>) {
        guard !saving else { return }
        errorMessage = nil
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                if let request, pendingSaveEpoch == nil {
                    try await IncomingExternalFileService.archive(file, request: request, approvedDuplicates: approved, store: store)
                    pendingSaveEpoch = store.persistenceEpoch
                }
                // Once applied, retry persistence only. Never insert the same receipt twice.
                guard pendingSaveEpoch == store.persistenceEpoch else {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("数据已变化，请重新核对归档信息。"))
                }
                try await store.flushSaveOrThrow()
                guard pendingSaveEpoch == store.persistenceEpoch else {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("数据已变化，请重新核对归档信息。"))
                }
                dismiss()
                onCompleted(AppLocalization.string("incoming_archive_success"))
            } catch {
                errorMessage = String(format: AppLocalization.string("保存本地数据失败：%@"), error.localizedDescription)
            }
        }
    }
}
