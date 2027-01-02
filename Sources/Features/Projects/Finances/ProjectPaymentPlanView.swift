import SwiftUI

struct ProjectPaymentPlanView: View {
    let projectID: UUID
    @Environment(DataStore.self) private var store
    @State private var editingPlan: PlanSelection?
    @State private var payment: PaymentSelection?
    @State private var paymentSheetVisible = false

    private var summaries: [PaymentPlanSummary] {
        guard let project = store.projects.first(where: { $0.id == projectID }) else { return [] }
        return ProjectPaymentMetrics.summaries(project: project, records: store.projectStore.projectFinancialRecords(for: projectID))
    }

    private var hasDuplicateIdentities: Bool {
        guard let project = store.projects.first(where: { $0.id == projectID }) else { return false }
        let planIDs = project.paymentPlans.map(\.id)
        let installmentIDs = project.paymentPlans.flatMap { $0.installments.map(\.id) }
        return Set(planIDs).count != planIDs.count || Set(installmentIDs).count != installmentIDs.count
    }

    var body: some View {
        List {
            if let project = store.projects.first(where: { $0.id == projectID }) {
                receivableSection(project)
                payableSection(project)
            }
            Section {
                Text(AppLocalization.string("计划金额不计入经营汇总，只有登记的正式收付才会计入。"))
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    editingPlan = PlanSelection(plan: ProjectPaymentPlan(title: "", direction: .income, counterparty: "", installments: []), expected: nil)
                } label: {
                    Label(AppLocalization.string("新增收付计划"), systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.appProminent())
                .accessibilityIdentifier("payment.plan.add")
            }
            ForEach(presentationRows(summaries, identity: { $0.id })) { row in
                planSection(row.value)
            }
        }
        .navigationTitle(AppLocalization.string("分期收付款"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingPlan) { selection in
            ProjectPaymentPlanEditor(projectID: projectID, plan: selection.plan, expected: selection.expected)
        }
        .sheet(item: $payment, onDismiss: { paymentSheetVisible = false }) { selection in
            ProjectInstallmentPaymentSheet(projectID: projectID, plan: selection.plan, installment: selection.installment)
                .onAppear { paymentSheetVisible = true }
        }
    }

    private func receivableSection(_ project: Project) -> some View {
        let records = store.projectStore.projectFinancialRecords(for: projectID)
        let context = store.projectStore.dayContext
        let schedule = ProjectReceivableScheduleSummary(project: project, records: records,
                                                        today: context.day, timeZone: context.calendar.timeZone)
        let paid = ProjectFinancialMetrics.paidAmount(project: project, records: records)
        let unpaid = project.contractAmount.isValid && paid.isValid
            ? ProjectFinancialMetrics.unpaidAmount(contractAmount: project.contractAmount, paidAmount: paid) : nil
        return Section(AppLocalization.string("business_scope_receivable_plans")) {
            LabeledContent(AppLocalization.string("business_scope_contract_unpaid"), value: optionalMoney(unpaid))
            switch schedule.state {
            case .ready:
                LabeledContent(AppLocalization.string("business_scope_due_plan")) {
                    Text(optionalMoney(schedule.dueUnpaidAmount)).monospacedDigit()
                }
                LabeledContent(AppLocalization.string("business_scope_due_today")) {
                    Text(optionalMoney(schedule.dueTodayUnpaidAmount)).monospacedDigit()
                }
                LabeledContent(AppLocalization.string("business_scope_overdue")) {
                    let hasOverdue = schedule.overdueUnpaidAmount?.isPositive == true
                    Text(optionalMoney(schedule.overdueUnpaidAmount))
                        .monospacedDigit()
                        .fontWeight(hasOverdue ? .semibold : .regular)
                        .foregroundStyle(hasOverdue ? Color.appRisk : .secondary)
                }
                LabeledContent(AppLocalization.string("business_scope_future_plan")) {
                    Text(optionalMoney(schedule.futureUnpaidAmount)).monospacedDigit()
                }
                LabeledContent(AppLocalization.string("business_scope_retention")) {
                    Text(optionalMoney(schedule.retentionUnpaidAmount)).monospacedDigit()
                }
            case .noActiveIncomePlan:
                Text(AppLocalization.string("business_scope_no_plan"))
            case .needsReview:
                Label(AppLocalization.string("business_scope_plan_review"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.appWarning)
                ForEach(reviewReasons(schedule), id: \.self) { reason in
                    Text(reviewReasonText(reason)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(AppLocalization.string("business_scope_plan_note"))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("payment.receivable-summary")
    }

    @ViewBuilder
    private func payableSection(_ project: Project) -> some View {
        let expenseSummaries = summaries.filter { $0.plan.direction == .expense && !$0.plan.isArchived }
        if !expenseSummaries.isEmpty {
            let today = store.projectStore.dayContext.day
            let zone = store.projectStore.dayContext.calendar.timeZone
            let buckets = computePayableBuckets(expenseSummaries, project: project, today: today, timeZone: zone)
            Section(AppLocalization.string("payment.payable.summaryTitle")) {
                if buckets.allValid {
                    LabeledContent(AppLocalization.string("payment.payable.due")) {
                        Text(optionalMoney(buckets.due)).monospacedDigit()
                    }
                    LabeledContent(AppLocalization.string("business_scope_due_today")) {
                        Text(optionalMoney(buckets.dueToday)).monospacedDigit()
                    }
                    LabeledContent(AppLocalization.string("business_scope_overdue")) {
                        Text(optionalMoney(buckets.overdue))
                            .monospacedDigit()
                            .fontWeight(buckets.overdue.isPositive ? .semibold : .regular)
                            .foregroundStyle(buckets.overdue.isPositive ? Color.appRisk : .secondary)
                    }
                    LabeledContent(AppLocalization.string("payment.payable.future")) {
                        Text(optionalMoney(buckets.future)).monospacedDigit()
                    }
                    if buckets.retention.isPositive {
                        LabeledContent(AppLocalization.string("business_scope_retention")) {
                            Text(optionalMoney(buckets.retention)).monospacedDigit()
                        }
                    }
                } else {
                    Label(AppLocalization.string("business_scope_plan_review"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.appWarning)
                }
            }
            .accessibilityIdentifier("payment.payable-summary")
        }
    }

    private func computePayableBuckets(
        _ plans: [PaymentPlanSummary], project: Project,
        today: CalendarDay,
        timeZone: TimeZone
    ) -> (allValid: Bool, due: MoneyValue, dueToday: MoneyValue, overdue: MoneyValue, future: MoneyValue, retention: MoneyValue) {
        var due = MoneyValue.zero
        var dueToday = MoneyValue.zero
        var overdue = MoneyValue.zero
        var future = MoneyValue.zero
        var retention = MoneyValue.zero
        var valid = !hasDuplicateIdentities && ProjectPaymentMetrics.hasValidPayableAllocations(
            project: project, records: store.projectStore.projectFinancialRecords(for: project.id)
        )
        for plan in plans {
            guard plan.isValid, !plan.overpaid.isPositive else {
                valid = false
                continue
            }
            for item in plan.installments {
                guard item.isValid, let day = item.installment.dueDate.calendarDay(in: timeZone) else {
                    valid = false
                    continue
                }
                if day <= today { due += item.remaining } else { future += item.remaining }
                if day == today { dueToday += item.remaining }
                if day < today { overdue += item.remaining }
                if item.installment.isRetention { retention += item.remaining }
            }
        }
        valid = valid && [due, dueToday, overdue, future, retention].allSatisfy(\.isValid)
        return (valid, due, dueToday, overdue, future, retention)
    }

    private func reviewReasons(_ summary: ProjectReceivableScheduleSummary) -> [ProjectReceivableScheduleSummary.ReviewReason] {
        let order: [ProjectReceivableScheduleSummary.ReviewReason] = [
            .multipleActiveIncomePlans, .duplicateIdentity, .invalidPlan, .overpaidPlan,
            .invalidAllocation, .invalidCollectionAmount, .unallocatedCollections, .historicalManualPaid
        ]
        return order.filter { summary.reviewReasons.contains($0) }
    }

    private func reviewReasonText(_ reason: ProjectReceivableScheduleSummary.ReviewReason) -> String {
        switch reason {
        case .multipleActiveIncomePlans: return AppLocalization.string("business_scope_review_multiple")
        case .duplicateIdentity: return AppLocalization.string("business_scope_review_duplicate")
        case .invalidPlan: return AppLocalization.string("business_scope_review_invalid_plan")
        case .overpaidPlan: return AppLocalization.string("business_scope_review_overpaid")
        case .invalidAllocation: return AppLocalization.string("business_scope_review_allocation")
        case .invalidCollectionAmount: return AppLocalization.string("business_scope_review_collection")
        case .unallocatedCollections: return AppLocalization.string("business_scope_review_unallocated")
        case .historicalManualPaid: return AppLocalization.string("business_scope_review_manual")
        }
    }

    private func optionalMoney(_ value: MoneyValue?) -> String {
        value.map { AppPrivacyMask.displayMoney($0) } ?? AppLocalization.string("cost_basis_unknown")
    }

    private func planValue(_ value: MoneyValue, valid: Bool) -> String {
        valid && value.isValid ? AppPrivacyMask.displayMoney(value) : AppLocalization.string("cost_basis_unknown")
    }

    /// A restored corrupt snapshot can contain duplicate IDs. Occurrence is
    /// scoped to each semantic ID, and editing remains disabled until reviewed.
    private func presentationRows<Value>(_ values: [Value], identity: (Value) -> UUID) -> [PresentationRow<Value>] {
        var occurrences: [UUID: Int] = [:]
        return values.map { value in
            let base = identity(value)
            let occurrence = occurrences[base, default: 0]
            occurrences[base] = occurrence + 1
            return PresentationRow(id: "\(base.uuidString)-\(occurrence)", value: value)
        }
    }

    private struct PresentationRow<Value>: Identifiable {
        let id: String
        let value: Value
    }

    private struct PaymentSelection: Identifiable {
        // Each presentation starts a new payment, even for the same installment.
        let id = UUID()
        let plan: ProjectPaymentPlan
        let installment: PaymentInstallmentSummary
    }

    private struct PlanSelection: Identifiable {
        var id: UUID { plan.id }
        let plan: ProjectPaymentPlan
        let expected: ProjectPaymentPlan?
    }
}

private extension ProjectPaymentPlanView {
    func planSection(_ summary: PaymentPlanSummary) -> some View {
        let valid = summary.isValid && !hasDuplicateIdentities
        let progress = planProgressRatio(paid: summary.paid, total: summary.total, valid: valid)
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                Button { editingPlan = PlanSelection(plan: summary.plan, expected: summary.plan) } label: {
                    HStack {
                        Label(summary.plan.title, systemImage: summary.plan.isArchived ? "archivebox" : "pencil")
                            .font(.body.weight(.semibold))
                        Spacer()
                        Text(summary.plan.direction.displayName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(summary.plan.direction == .income ? Color.appSuccess : Color.appWarning)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((summary.plan.direction == .income ? Color.appSuccess : Color.appWarning).opacity(0.12), in: Capsule())
                    }
                }
                .disabled(hasDuplicateIdentities)

                if let progress {
                    ProgressView(value: progress)
                        .tint(progress >= 1 ? Color.appSuccess : Color.appPrimaryAction)
                }

                HStack(spacing: 12) {
                    planStatColumn(title: summary.plan.direction.displayName, value: planValue(summary.total, valid: valid), tint: .primary)
                    planStatColumn(title: AppLocalization.string("已收付"), value: planValue(summary.paid, valid: valid), tint: .appSuccess)
                    planStatColumn(
                        title: AppLocalization.string("未结金额"),
                        value: planValue(summary.remaining, valid: valid),
                        tint: summary.remaining.isPositive ? .appWarning : .secondary
                    )
                }
            }
            .padding(.vertical, 2)

            if !summary.isValid || summary.overpaid.isPositive || hasDuplicateIdentities {
                Text(AppLocalization.string("金额或关联记录异常，请核对账目后再登记收付。"))
                    .font(.caption)
                    .foregroundStyle(Color.appRisk)
            }
            ForEach(presentationRows(summary.installments, identity: { $0.id })) { row in
                installmentRow(row.value, in: summary)
            }
        }
    }

    func installmentRow(_ installment: PaymentInstallmentSummary, in summary: PaymentPlanSummary) -> some View {
        let context = store.projectStore.dayContext
        let isOverdue = installment.remaining.isPositive
            && installment.installment.dueDate.calendarDay(in: context.calendar.timeZone).map { $0 < context.day } == true
        let valid = installment.isValid && !hasDuplicateIdentities
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(installment.installment.title).font(.headline)
                if installment.installment.isRetention {
                    Text(AppLocalization.string("质保金"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appDoc)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.appDocSurfaceSubtle, in: Capsule())
                }
                Spacer(minLength: 4)
                if isOverdue {
                    Text(AppLocalization.string("已逾期"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.appRisk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.appRisk.opacity(0.12), in: Capsule())
                }
            }
            Label(installment.installment.dueDate.storageText, systemImage: "calendar")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(isOverdue ? Color.appRisk : .secondary)
            HStack(spacing: 12) {
                planStatColumn(title: AppLocalization.string("已收付"), value: planValue(installment.paid, valid: valid), tint: .appSuccess)
                planStatColumn(
                    title: AppLocalization.string("未结金额"),
                    value: planValue(installment.remaining, valid: valid),
                    tint: installment.remaining.isPositive ? (isOverdue ? .appRisk : .appPrimaryAction) : .secondary
                )
            }
            installmentStatusAction(installment, in: summary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    func installmentStatusAction(_ installment: PaymentInstallmentSummary, in summary: PaymentPlanSummary) -> some View {
        if installment.remaining.isPositive, summary.isValid, !summary.overpaid.isPositive,
           !summary.plan.isArchived, !hasDuplicateIdentities {
            Button {
                guard payment == nil, !paymentSheetVisible else { return }
                AppHaptics.impact(.light)
                payment = PaymentSelection(plan: summary.plan, installment: installment)
            } label: {
                Label(AppLocalization.string("登记实际收付"), systemImage: "banknote")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .disabled(paymentSheetVisible)
            .accessibilityIdentifier("payment.installment.pay.\(installment.id)")
        } else if installment.isValid, installment.remaining.isZero, !hasDuplicateIdentities {
            Label(AppLocalization.string("已结清"), systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appSuccess)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.appSuccess.opacity(0.12), in: Capsule())
        }
    }

    func planStatColumn(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func planProgressRatio(paid: MoneyValue, total: MoneyValue, valid: Bool) -> Double? {
        guard valid, let totalDecimal = total.optionalDecimal, totalDecimal > 0,
              let paidDecimal = paid.optionalDecimal else { return nil }
        let ratio = NSDecimalNumber(decimal: paidDecimal).doubleValue / NSDecimalNumber(decimal: totalDecimal).doubleValue
        return min(max(ratio, 0), 1)
    }
}
