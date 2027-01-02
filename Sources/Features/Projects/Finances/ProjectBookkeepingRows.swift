import SwiftUI

struct BookCounterpartySummaryRow: View {
    let summary: BookCounterpartySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: AppSpacing.tight) {
                Text(summary.name)
                    .font(.callout.weight(.medium))
                Text(summary.kind.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(summary.kind.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(summary.kind.tint.opacity(0.14), in: Capsule())
                Spacer()
                Text(String(format: AppLocalization.string("净额 %@"), AppPrivacyMask.displayMoney(summary.netOutstandingAmount)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(summary.netOutstandingAmount >= 0 ? Color.appSuccess : Color.appRisk)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.tight) {
                    counterpartyBalanceSummary
                    counterpartyRiskBadges
                }
                VStack(alignment: .leading, spacing: 4) {
                    counterpartyBalanceSummary
                    counterpartyRiskBadges
                }
            }
            .font(.caption2)
            HStack(spacing: AppSpacing.tight) {
                Text(String(format: AppLocalization.string("累计收入 %@"), AppPrivacyMask.displayMoney(summary.incomeAmount)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(String(format: AppLocalization.string("累计支出 %@"), AppPrivacyMask.displayMoney(summary.expenseAmount)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption2)
            BookCounterpartyMatchStrip(match: summary.match, interactive: false)
        }
    }

    private var counterpartyBalanceSummary: some View {
        HStack(spacing: AppSpacing.tight) {
            Text(String(format: AppLocalization.string("应收 %@"), AppPrivacyMask.displayMoney(summary.receivableAmount)))
                .monospacedDigit()
                .foregroundStyle(Color.appSuccess)
            Text(String(format: AppLocalization.string("应付 %@"), AppPrivacyMask.displayMoney(summary.payableAmount)))
                .monospacedDigit()
                .foregroundStyle(Color.appRisk)
        }
    }

    @ViewBuilder
    private var counterpartyRiskBadges: some View {
        if summary.unsettledCount > 0 || summary.missingReceiptCount > 0 {
            HStack(spacing: 6) {
                if summary.unsettledCount > 0 {
                    Text(String(format: AppLocalization.string("未结清 %lld 笔"), Int64(summary.unsettledCount)))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(Color.appWarning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.appWarning.opacity(0.12), in: Capsule())
                }
                if summary.missingReceiptCount > 0 {
                    Text(String(format: AppLocalization.string("缺票 %lld 笔"), Int64(summary.missingReceiptCount)))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(Color.appFinance)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.appFinance.opacity(0.12), in: Capsule())
                }
            }
        }
    }
}

struct ProjectFinancialLedgerRow: View {
    let record: ProjectFinancialRecord
    let linkedAttachmentCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.tight) { details }
                VStack(alignment: .leading, spacing: 4) { details }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if !record.note.isEmpty {
                Text(record.note).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var heading: some View {
        let date = Formatters.displayDateText(record.date)
        let amount = Text("\(record.direction.displayName) \(AppPrivacyMask.displayMoney(record.amount))")
            .font(.callout.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(record.isIncomeDirection ? Color.appSuccess : .appRisk)

        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(date).font(.callout.weight(.medium)).monospacedDigit()
                categoryAndStatus
                Spacer()
                amount
            }
            VStack(alignment: .leading, spacing: 4) {
                // Keep the day and the clock intact when the full timestamp cannot fit.
                ViewThatFits(in: .horizontal) {
                    Text(date)
                    Text(date.replacingOccurrences(of: " ", with: "\n"))
                        .accessibilityLabel(date)
                }
                .font(.callout.weight(.medium))
                .monospacedDigit()
                categoryAndStatus
                amount
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var categoryAndStatus: some View {
        let statusTint: Color = record.normalizedStatus == .draft ? .appWarning : .secondary
        return HStack(spacing: 6) {
            Text(record.category.displayName)
                .foregroundStyle(.secondary)
            Text(record.normalizedStatus.displayName)
                .foregroundStyle(statusTint)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(record.normalizedStatus == .draft ? Color.appWarning.opacity(0.14) : Color(uiColor: .tertiarySystemFill))
                )
        }
        .font(.caption2.weight(.semibold))
    }

    @ViewBuilder
    private var details: some View {
        if !record.counterparty.isEmpty { Text(record.counterparty) }
        if !record.invoiceNumber.isEmpty {
            Text(String(format: AppLocalization.string("票号 %@"), record.invoiceNumber))
                .monospacedDigit()
        }
        if linkedAttachmentCount > 0 {
            Label(
                String(format: AppLocalization.string("已附票据%lld"), Int64(linkedAttachmentCount)),
                systemImage: "paperclip"
            )
            .foregroundStyle(Color.appDoc)
        }
    }
}

struct BookCounterpartyMatchStrip: View {
    let match: BookCounterpartyMatch
    var interactive = true

    @ViewBuilder
    var body: some View {
        if !match.isEmpty {
            HStack(spacing: AppSpacing.tight) {
                if let supplier = match.supplier {
                    Label(supplier.name, systemImage: "building.2.fill")
                        .foregroundStyle(Color.appWarning)
                }
                if let contact = match.contact {
                    let title = contact.company.isEmpty ? contact.name : "\(contact.company) · \(contact.name)"
                    let label = Label(title, systemImage: "person.crop.circle.fill").foregroundStyle(Color.appDoc)
                    if interactive {
                        NavigationLink {
                            ProjectContactDatabaseView(focusedContactId: contact.id)
                        } label: { label }
                        .buttonStyle(.plain)
                    } else {
                        label
                    }
                }
            }
            .font(.caption2)
        }
    }
}
