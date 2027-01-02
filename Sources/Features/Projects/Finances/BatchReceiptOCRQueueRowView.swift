import SwiftUI

struct BatchReceiptOCRQueueRowView: View {
    @Binding var item: BatchReceiptQueueItem
    let warnings: [ProjectFinancialDuplicateWarning]
    let onRetryOCR: () -> Void
    let onRemove: () -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            headerRow
            if !warnings.isEmpty, item.status != .saved {
                Label(
                    String(
                        format: AppLocalization.string("finance.batchOCR.duplicateWarningFormat"),
                        Int64(warnings.count)
                    ),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appWarning)
            }
            if item.status == .failed, !item.errorMessage.isEmpty {
                Text(item.errorMessage)
                    .font(.caption)
                    .foregroundStyle(Color.appRisk)
            }
            if !item.amountCandidates.isEmpty, item.status != .saved, !item.parsedAmount.isPositive {
                ReceiptOCRAmountCandidatesView(candidates: item.amountCandidates) { candidate in
                    item.amountText = candidate.amount
                    item.status = .ready
                }
            }
            if isExpanded, item.status != .saved {
                Divider()
                editorFields
            }
        }
        .padding(.vertical, 4)
    }

    private var headerRow: some View {
        HStack(alignment: .top, spacing: AppSpacing.compact) {
            Button {
                guard item.status != .saved else { return }
                item.isSelectedForPosting.toggle()
            } label: {
                Image(systemName: checkboxIcon)
                    .foregroundStyle(checkboxColor)
            }
            .buttonStyle(.plain)
            .disabled(item.status == .saved)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.displayLabel)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    statusBadge
                }
                HStack(spacing: 6) {
                    Text(item.parsedAmount.isPositive
                         ? AppPrivacyMask.displayMoney(item.parsedAmount)
                         : AppLocalization.string("finance.batchOCR.amountPending"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.parsedAmount.isPositive ? Color.appPrimaryAction : Color.appWarning)
                    if !item.counterparty.isEmpty {
                        Text("· \(item.counterparty)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("· \(Formatters.displayDateText(item.date))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if item.status != .saved {
                Button {
                    withAnimation { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up.circle" : "pencil.circle")
                        .foregroundStyle(Color.appPrimaryAction)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var editorFields: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if !item.amountCandidates.isEmpty {
                ReceiptOCRAmountCandidatesView(candidates: item.amountCandidates) { candidate in
                    item.amountText = candidate.amount
                    item.status = .ready
                }
            }
            Picker(AppLocalization.string("收支方向"), selection: $item.direction) {
                ForEach(ProjectFinancialDirection.allCases, id: \.self) { dir in
                    Text(dir.displayName).tag(dir)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: item.direction) { _, newDir in
                item.category = ProjectFinancialCategory.normalized(item.category, for: newDir)
            }

            Picker(AppLocalization.string("分类"), selection: $item.category) {
                ForEach(ProjectFinancialCategory.allowed(for: item.direction), id: \.self) { cat in
                    Text(cat.displayName).tag(cat)
                }
            }

            LabeledContent(AppLocalization.string("金额")) {
                TextField("0", text: $item.amountText.numericInput(.amount))
                    .formNumericKeyboard()
                    .multilineTextAlignment(.trailing)
                    .onChange(of: item.amountText) { _, _ in
                        if item.status == .needsReview || item.status == .ready {
                            item.status = item.parsedAmount.isPositive ? .ready : .needsReview
                        }
                    }
            }
            LabeledContent(AppLocalization.string("往来单位")) {
                TextField(AppLocalization.string("可选"), text: $item.counterparty)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent(AppLocalization.string("发票/票据号")) {
                TextField(AppLocalization.string("可选"), text: $item.invoiceNumber)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent(AppLocalization.string("备注")) {
                TextField(AppLocalization.string("可选"), text: $item.note)
                    .multilineTextAlignment(.trailing)
            }
            Toggle(AppLocalization.string("finance.batchOCR.archiveOriginal"), isOn: $item.archiveOriginal)
                .font(.caption)

            HStack {
                Button(AppLocalization.string("finance.batchOCR.retryOCR"), action: onRetryOCR)
                    .font(.caption)
                Spacer()
                Button(AppLocalization.string("移除"), role: .destructive, action: onRemove)
                    .font(.caption)
            }
        }
    }

    private var checkboxIcon: String {
        if item.status == .saved { return "checkmark.seal.fill" }
        return item.isSelectedForPosting ? "checkmark.circle.fill" : "circle"
    }

    private var checkboxColor: Color {
        if item.status == .saved { return Color.appSuccess }
        return item.isSelectedForPosting ? Color.appPrimaryAction : .secondary
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .queued:
            StatusChip(text: AppLocalization.string("finance.batchOCR.status.queued"), tone: .neutral, compact: true)
        case .recognizing:
            ProgressView().controlSize(.mini)
        case .ready:
            StatusChip(text: AppLocalization.string("finance.batchOCR.status.ready"), tone: .success, compact: true)
        case .needsReview:
            StatusChip(text: AppLocalization.string("finance.batchOCR.status.needsReview"), tone: .warning, compact: true)
        case .failed:
            StatusChip(text: AppLocalization.string("finance.batchOCR.status.failed"), tone: .risk, compact: true)
        case .saved:
            StatusChip(text: AppLocalization.string("finance.batchOCR.status.saved"), tone: .success, compact: true)
        }
    }
}
