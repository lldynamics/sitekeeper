import SwiftUI

struct ProjectChangeOrdersView: View {
    private let projectID: UUID
    @Environment(DataStore.self) private var store
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    @State private var editing: ChangeOrderSelection?
    @State private var preview: ChangeOrderPreview?
    @State private var previewPDF: ShareablePDF?
    @State private var paymentLinkOrder: ProjectChangeOrder?
    @State private var busyOrderID: UUID?
    @State private var notice: OperationToastNotice?
    @State private var errorMessage = ""

    init(project: Project) { projectID = project.id }

    private var currentProject: Project? { store.projects.first { $0.id == projectID } }
    private var documents: [ProjectDocument] { store.projectDocuments.filter { $0.projectId == projectID } }

    var body: some View {
        List {
            Section {
                Text(AppLocalization.string("增项独立记录，不计入合同金额、经营汇总或结算。确认仅为本机记录，不代表甲方签章。"))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(AppLocalization.string("新增增项"), systemImage: "plus.circle") {
                    editing = ChangeOrderSelection(order: ProjectChangeOrder(title: ""), expected: nil)
                }
                .disabled(currentProject == nil)
                .accessibilityIdentifier("changeOrder.add")
            }
            if let project = currentProject {
                changeOrderReferenceSummarySection(project: project)
                if project.changeOrders.isEmpty {
                    Text(AppLocalization.string("暂无增项记录")).foregroundStyle(.secondary)
                }
                ForEach(project.changeOrders) { order in
                    changeOrderSection(order, project: project)
                }
            } else {
                Text(AppLocalization.string("项目不存在")).foregroundStyle(Color.appRisk)
            }
        }
        .navigationTitle(AppLocalization.string("增项记录"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { selection in
            ProjectChangeOrderEditor(projectID: projectID, order: selection.order, expected: selection.expected)
        }
        .sheet(item: $paymentLinkOrder) { order in
            if let project = currentProject {
                ProjectChangeOrderInstallmentSheet(project: project, order: order) { message in
                    notice = .info(message)
                }
            }
        }
        .sheet(item: Binding(
            get: { previewPDF },
            set: { if $0 == nil { cleanupPDF() } }
        )) { item in
            AppPDFPreviewSheet(
                url: item.url,
                title: AppLocalization.string("changeOrder.pdf.title"),
                shareablePDF: item,
                onClose: { cleanupPDF() }
            )
        }
        .sheet(item: $preview) { selection in
            NavigationStack {
                ScrollView {
                    Text(selection.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle(AppLocalization.string("增项确认单"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppLocalization.string("关闭")) { preview = nil }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: selection.text) {
                            Label(AppLocalization.string("分享确认单"), systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
        .alert(AppLocalization.string("操作失败"), isPresented: Binding(
            get: { !errorMessage.isEmpty },
            set: { if !$0 { errorMessage = "" } }
        )) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        .operationToast(notice: $notice)
        .onDisappear { cleanupPDF() }
    }

    private func changeOrderSection(_ order: ProjectChangeOrder, project: Project) -> some View {
        Section {
            Button {
                editing = ChangeOrderSelection(order: order, expected: order)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(order.title).font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Text(order.kind.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(order.kind == .addition ? Color.appWarning : Color.appPrimaryAction)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                (order.kind == .addition ? Color.appWarning : Color.appPrimaryAction).opacity(0.14),
                                in: Capsule()
                            )
                    }
                    Text(order.confirmationState.displayName).font(.subheadline).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            LabeledContent(AppLocalization.string("申报金额"), value: signedAmountText(order.proposedAmount, kind: order.kind))
            if order.confirmationState == .confirmed {
                LabeledContent(AppLocalization.string("确认金额"), value: signedAmountText(order.confirmedAmount, kind: order.kind))
            }
            if order.documentIDs.contains(where: { id in !documents.contains { $0.id == id } }) {
                Text(AppLocalization.string("部分关联资料已失效，请编辑后重新选择。"))
                    .font(.footnote).foregroundStyle(Color.appRisk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            changeOrderActionButtons(order, project: project)
        }
    }

    @ViewBuilder
    private func changeOrderActionButtons(_ order: ProjectChangeOrder, project: Project) -> some View {
        HStack(spacing: AppSpacing.tight) {
            Button {
                openPDFPreview(order: order, project: project)
            } label: {
                Label(AppLocalization.string("changeOrder.action.previewPDF"), systemImage: "doc.richtext")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busyOrderID != nil)
            .accessibilityIdentifier("changeOrder.pdf.\(order.id)")

            if order.kind == .addition, order.isValidConfirmation, order.confirmedAmount.isPositive {
                Button {
                    paymentLinkOrder = order
                } label: {
                    Label(AppLocalization.string("changeOrder.action.addToPaymentPlan"), systemImage: "calendar.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(Color.appPrimaryAction)
                .controlSize(.small)
                .disabled(!store.canEditBusinessData)
                .accessibilityIdentifier("changeOrder.payment.\(order.id)")
            }

            Spacer(minLength: 0)
            changeOrderOverflowMenu(order, project: project)
        }
        .padding(.vertical, 2)
    }

    private func changeOrderOverflowMenu(_ order: ProjectChangeOrder, project: Project) -> some View {
        Menu {
            Button {
                Task { await archivePDF(order: order, project: project) }
            } label: {
                Label(AppLocalization.string("changeOrder.action.archivePDF"), systemImage: "folder.badge.plus")
            }
            .disabled(!store.canEditBusinessData || busyOrderID != nil)

            Button {
                guard let latest = currentProject,
                      let value = latest.changeOrders.first(where: { $0.id == order.id }) else { return }
                preview = ChangeOrderPreview(text: ReportBuilder.changeOrderConfirmationText(
                    project: latest, order: value, documents: documents
                ))
            } label: {
                Label(AppLocalization.string("预览增项确认单"), systemImage: "doc.text")
            }
            .accessibilityIdentifier("changeOrder.preview.\(order.id)")
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.appPrimaryAction)
                .frame(minWidth: 44, minHeight: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("更多操作"))
    }

    static func referenceAmount(contract: MoneyValue, confirmed: MoneyValue) -> MoneyValue {
        contract.isEmpty ? .empty : contract + confirmed
    }

    private func changeOrderReferenceSummarySection(project: Project) -> some View {
        let totals = ProjectChangeOrder.netReferenceTotal(contract: project.contractAmount, orders: project.changeOrders)
        return Section(AppLocalization.string("changeOrder.referenceSummary.title")) {
            LabeledContent(
                AppLocalization.string("changeOrder.referenceSummary.contract"),
                value: amountText(project.contractAmount)
            )
            .monospacedDigit()
            LabeledContent(
                AppLocalization.string("changeOrder.referenceSummary.confirmed"),
                value: signedMoneyDisplay(totals.confirmedAdditions, prefix: "+")
            )
            .monospacedDigit()
            if totals.confirmedDeductions > 0 || !totals.confirmedDeductions.isValid {
                LabeledContent(
                    AppLocalization.string("changeOrder.referenceSummary.confirmedDeduction"),
                    value: signedMoneyDisplay(totals.confirmedDeductions, prefix: "-")
                )
                .monospacedDigit()
            }
            if totals.pendingAdditions > 0 || !totals.pendingAdditions.isValid {
                LabeledContent(
                    AppLocalization.string("changeOrder.referenceSummary.pending"),
                    value: signedMoneyDisplay(totals.pendingAdditions, prefix: "+")
                )
                .monospacedDigit()
            }
            if totals.pendingDeductions > 0 || !totals.pendingDeductions.isValid {
                LabeledContent(
                    AppLocalization.string("changeOrder.referenceSummary.pendingDeduction"),
                    value: signedMoneyDisplay(totals.pendingDeductions, prefix: "-")
                )
                .monospacedDigit()
            }
            LabeledContent(
                AppLocalization.string("changeOrder.referenceSummary.estimated"),
                value: decimalDisplay(totals.estimatedContract, isEmptyContract: project.contractAmount.isEmpty)
            )
            .fontWeight(.semibold)
            .monospacedDigit()
        }
    }

    private struct ChangeOrderSelection: Identifiable {
        var id: UUID { order.id }
        let order: ProjectChangeOrder
        let expected: ProjectChangeOrder?
    }
    private struct ChangeOrderPreview: Identifiable {
        let id = UUID()
        let text: String
    }
}

private extension ProjectChangeOrdersView {
    func openPDFPreview(order: ProjectChangeOrder, project: Project) {
        let data = ReportBuilder.makeChangeOrderPDF(project: project, order: order, documents: documents)
        do {
            let url = try ProjectReportPreviewFile.write(data, name: "ChangeOrder")
            AppReviewPrompter.shared.recordCompletedMilestone(.reportPrepared)
            previewPDF = ShareablePDF(url: url, data: data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func archivePDF(order: ProjectChangeOrder, project: Project) async {
        busyOrderID = order.id
        defer { busyOrderID = nil }
        let data = ReportBuilder.makeChangeOrderPDF(project: project, order: order, documents: documents)
        do {
            let title = "\(order.kind.displayName) · \(order.title)"
            try await store.archiveGeneratedPDFDocument(
                pdfData: data,
                projectID: project.id,
                source: .changeOrder(order),
                title: title,
                category: .constructionManagement,
                responsiblePerson: order.confirmedBy.isEmpty ? order.requester : order.confirmedBy,
                formedAt: order.confirmedAt ?? order.createdAt,
                note: order.detail
            )
            notice = .info(AppLocalization.string("changeOrder.notice.archived"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cleanupPDF() {
        guard let url = previewPDF?.url else { return }
        previewPDF = nil
        ExportFileURLPreparer.cleanup(fileURL: url)
    }

    private func amountText(_ amount: MoneyValue) -> String {
        amount.isEmpty ? AppLocalization.string("未填写") : AppPrivacyMask.displayMoney(amount, masked: privacyMaskAmountsEnabled)
    }

    private func signedAmountText(_ amount: MoneyValue, kind: ProjectChangeOrder.Kind) -> String {
        guard !amount.isEmpty else { return AppLocalization.string("未填写") }
        let formatted = AppPrivacyMask.displayMoney(amount, masked: privacyMaskAmountsEnabled)
        return privacyMaskAmountsEnabled ? formatted : "\(kind.signPrefix)\(formatted)"
    }

    private func signedMoneyDisplay(_ amount: MoneyValue, prefix: String) -> String {
        if privacyMaskAmountsEnabled { return AppPrivacyMask.placeholder }
        guard amount.isValid else { return AppLocalization.string("cost_basis_unknown") }
        return "\(prefix)\(ReportBuilder.money(amount))"
    }

    private func decimalDisplay(_ amount: Decimal?, isEmptyContract: Bool) -> String {
        if isEmptyContract { return AppLocalization.string("未填写") }
        if privacyMaskAmountsEnabled { return AppPrivacyMask.placeholder }
        guard let amount else { return AppLocalization.string("cost_basis_unknown") }
        let sign = amount < .zero ? "-" : ""
        let absVal = amount < .zero ? -amount : amount
        return "\(sign)\(ReportBuilder.money(MoneyValue(absVal)))"
    }
}
