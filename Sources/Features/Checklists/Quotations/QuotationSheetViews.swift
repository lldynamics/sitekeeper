import SwiftUI
import PhotosUI

struct QuotationEditSheetView: View {
    let isEditing: Bool
    let canSaveQuoteForm: Bool
    let validationMessages: [String]
    let templates: [ProjectTemplate]
    let projects: [Project]
    @Binding var formName: String
    @Binding var formSectionName: String
    @Binding var formUnit: String
    @Binding var formPrice: String
    @Binding var formQty: String
    @Binding var formNotes: String
    @Binding var formTax: String
    @Binding var formDiscount: String
    @Binding var formVersionName: String
    @Binding var formStatus: QuoteStatus
    @Binding var formCustomerConfirmedDate: BusinessDateValue
    @Binding var formContractAmount: String
    @Binding var formProjectId: UUID?
    @Binding var showQuoteDeleteConfirm: Bool
    let onApplyTemplate: (ProjectTemplate) -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void

    var body: some View {
        AppBusinessEditForm(
            title: isEditing ? AppLocalization.string("编辑报价") : AppLocalization.string("添加报价"),
            isPrimaryActionDisabled: !canSaveQuoteForm,
            onCancel: onCancel,
            onPrimaryAction: onSave
        ) {
            QuotationEditFormSections(
                templates: templates,
                projects: projects,
                isEditing: isEditing,
                validationMessages: validationMessages,
                formName: $formName,
                formSectionName: $formSectionName,
                formUnit: $formUnit,
                formPrice: $formPrice,
                formQty: $formQty,
                formNotes: $formNotes,
                formTax: $formTax,
                formDiscount: $formDiscount,
                formVersionName: $formVersionName,
                formStatus: $formStatus,
                formCustomerConfirmedDate: $formCustomerConfirmedDate,
                formContractAmount: $formContractAmount,
                formProjectId: $formProjectId,
                onApplyTemplate: onApplyTemplate,
                onRequestDelete: {
                    showQuoteDeleteConfirm = true
                }
            )
        }
        .alert(AppLocalization.string("删除这条报价？"), isPresented: $showQuoteDeleteConfirm) {
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("删除"), role: .destructive) {
                onDelete()
            }
        } message: {
            Text(AppLocalization.string("删除后可在短时间内撤销。"))
        }
    }
}

struct QuotationGenerateSheetView: View {
    let projects: [Project]
    @Binding var generateProjectId: UUID?
    @Binding var defaultMaterialPrice: String
    @Binding var materialPriceMode: MaterialQuotePriceMode?
    @Binding var defaultLaborRate: String
    @Binding var generateTax: String
    @Binding var generateDiscount: String
    let canGenerateQuoteForm: Bool
    let unconfirmedLaborCount: Int
    let onCancel: () -> Void
    let onGenerate: () -> Void

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("生成报价"),
            primaryActionTitle: AppLocalization.string("生成报价"),
            isPrimaryActionDisabled: !canGenerateQuoteForm,
            onCancel: onCancel,
            onPrimaryAction: onGenerate
        ) {
            QuotationGenerateFormSections(
                projects: projects,
                generateProjectId: $generateProjectId,
                defaultMaterialPrice: $defaultMaterialPrice,
                materialPriceMode: $materialPriceMode,
                defaultLaborRate: $defaultLaborRate,
                generateTax: $generateTax,
                generateDiscount: $generateDiscount,
                unconfirmedLaborCount: unconfirmedLaborCount
            )
        }
    }
}

struct QuotationContractWriteSheetView: View {
    let project: Project?
    let versions: [String]
    @Binding var selectedVersion: String
    let plan: QuotationContractWritePlan?
    let refreshMessage: String
    let onCancel: () -> Void
    let onSelectVersion: (String) -> Void
    let onConfirm: () -> Void

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("确认写入合同"),
            primaryActionTitle: AppLocalization.string("确认覆盖合同金额"),
            isPrimaryActionDisabled: plan?.canApply != true,
            onCancel: onCancel,
            onPrimaryAction: onConfirm
        ) {
            Form {
                if let project {
                    Section(AppLocalization.string("写入范围")) {
                        LabeledContent(AppLocalization.string("工程"), value: project.name)
                        Picker(AppLocalization.string("报价版本"), selection: $selectedVersion) {
                            ForEach(versions, id: \.self) { version in
                                Text(version).tag(version)
                            }
                        }
                        .accessibilityIdentifier("quotation-contract-version-picker")
                        .onChange(of: selectedVersion) { _, version in
                            onSelectVersion(version)
                        }
                        LabeledContent(AppLocalization.string("报价状态"), value: QuoteStatus.confirmed.displayName)
                        if let plan {
                            LabeledContent(
                                AppLocalization.string("纳入报价"),
                                value: String(format: AppLocalization.string("%lld 项"), Int64(plan.itemCount))
                            )
                            Text(String(
                                format: AppLocalization.string("已选择：%@"),
                                plan.itemNames.joined(separator: AppLocalization.string("、"))
                            ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                    }
                    Section(AppLocalization.string("金额预览")) {
                        LabeledContent(
                            AppLocalization.string("原合同金额"),
                            value: AppPrivacyMask.displayMoney(plan?.oldAmount ?? project.contractAmount)
                        )
                        LabeledContent(
                            AppLocalization.string("新合同金额"),
                            value: AppPrivacyMask.displayMoney(plan?.newAmount ?? 0)
                        )
                        Text(AppLocalization.string("逐项优先采用转合同金额；未填写时采用含税折后报价金额。搜索条件不会影响本次写入。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let plan, plan.incompleteItemCount > 0 {
                            Text(String(
                                format: AppLocalization.string("有 %lld 项缺少有效的转合同金额或计价信息，请先补齐金额、单价、数量和费率。"),
                                Int64(plan.incompleteItemCount)
                            ))
                            .font(.footnote)
                            .foregroundStyle(Color.appRisk)
                        }
                        if !refreshMessage.isEmpty {
                            Text(refreshMessage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.appWarning)
                        }
                    }
                } else {
                    ContentUnavailableView(AppLocalization.string("未找到工程"), systemImage: "exclamationmark.triangle")
                }
            }
        }
        .accessibilityIdentifier("quotation-contract-confirm-sheet")
    }
}

struct QuotationExportSheetView: View {
    let dataVersion: UUID
    @State private var renderTask: Task<Void, Never>?
    @Binding var scope: QuotationExportScope?
    let choices: [QuotationExportScope]
    let projects: [Project]
    let summary: QuotationReferenceSummary
    let needsCustomer: Bool
    @AppStorage(UserPreferenceKeys.companyLogoData) private var savedLogoData = Data()
    @State private var includeCredit = ReportBuilder.isPDFBrandingFooterEnabled
    @State private var logoSelection: PhotosPickerItem?
    @State private var logo: UIImage?
    @State private var logoError = false
    @State private var didLoadDefaultLogo = false
    @State private var preview: ShareablePDF?
    @State private var previewError = false
    @Binding var quoteCustomerName: String
    @Binding var quoteProjectAddress: String
    @Binding var quoteSignerName: String
    @Binding var companyName: String
    @Binding var companyPhone: String
    @Binding var companyAddress: String
    @Binding var termsText: String
    @Binding var bankAccountInfo: String
    let quoteValidityDays: Int
    let isCompanyProfileComplete: Bool
    let isPrimaryActionDisabled: Bool
    let onCancel: () -> Void
    let makePDF: @Sendable (Bool, UIImage?) -> Data
    let onExport: (Data) -> Void

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("导出报价单"),
            primaryActionTitle: AppLocalization.string("导出 PDF"),
            isPrimaryActionDisabled: isPrimaryActionDisabled || logoSelection != nil || renderTask != nil,
            onCancel: onCancel,
            onPrimaryAction: { render(share: false) }
        ) {
            QuotationExportFormSections(
                quoteCustomerName: $quoteCustomerName,
                quoteProjectAddress: $quoteProjectAddress,
                quoteSignerName: $quoteSignerName,
                companyName: $companyName,
                companyPhone: $companyPhone,
                companyAddress: $companyAddress,
                termsText: $termsText,
                bankAccountInfo: $bankAccountInfo,
                quoteValidityDays: quoteValidityDays,
                isCompanyProfileComplete: isCompanyProfileComplete,
                options: {
                    scopeSection
                    exportOptions
                }
            )
            .padReview(AppLocalization.string("报价单"), referenceTitle: AppLocalization.string("review.quote")) {
                livePreview
            }
        }
        .reviewSheetSizing()
        .onAppear {
            if !didLoadDefaultLogo {
                didLoadDefaultLogo = true
                if logo == nil, !savedLogoData.isEmpty {
                    logo = UIImage(data: savedLogoData)
                }
            }
        }
        .onDisappear { renderTask?.cancel() }
        .task(id: logoSelection) {
            guard let selection = logoSelection else { return }
            let image = await ImageDownsampleService.pickerImage(selection)
            guard !Task.isCancelled, selection == logoSelection else { return }
            logo = image
            logoError = image == nil
            logoSelection = nil
        }
        .sheet(item: $preview) { pdf in
            AppPDFPreviewSheet(
                url: pdf.url,
                title: AppLocalization.string("报价单"),
                shareablePDF: pdf,
                onClose: { preview = nil }
            )
            .onDisappear { ExportFileURLPreparer.cleanup(fileURL: pdf.url) }
        }
    }

    private var scopeSection: some View {
        Section {
            Picker(AppLocalization.string("quote.scope"), selection: $scope) {
                Text(AppLocalization.string("quote.pickScope")).tag(QuotationExportScope?.none)
                ForEach(choices, id: \.self) { option in
                    Text(option.label(projects)).tag(Optional(option))
                }
            }
            .accessibilityIdentifier("quotation-export-scope")
            if let amounts = summary.amounts {
                Text(String(format: AppLocalization.string("quote.scopeSummary"),
                            Int64(summary.itemCount), AppPrivacyMask.displayMoney(amounts.total)))
                if needsCustomer { Text(AppLocalization.string("quote.customerRequired")).foregroundStyle(.secondary) }
            } else if scope != nil {
                Text(AppLocalization.string("金额待核对")).foregroundStyle(Color.appWarning)
            }
        }
    }

    @State private var renderedPDF: Data?

    private var livePreview: some View {
        let masked = AppPrivacyMask.isEnabledForDisplay
        let key = [dataVersion.uuidString, String(describing: scope), scope?.label(projects) ?? "", quoteCustomerName, quoteProjectAddress, quoteSignerName,
                   companyName, companyPhone, companyAddress, termsText, bankAccountInfo, String(includeCredit), String(masked),
                   String(describing: logo.map(ObjectIdentifier.init)), String(summary.itemCount),
                   summary.amounts?.total.wireText ?? ""]
        return Group {
            if masked {
                Text(AppPrivacyMask.placeholder)
            } else if let renderedPDF {
                ReviewPDFDataView(data: renderedPDF)
            } else {
                Text(AppLocalization.string("review.hint")).foregroundStyle(.secondary).padding()
            }
        }
        .task(id: key) {
            renderedPDF = nil
            guard !masked, summary.amounts != nil else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            let build = makePDF
            let credit = includeCredit
            let image = logo
            let data = try? await FileIOTaskRunner.run { build(credit, image) }
            guard !Task.isCancelled else { return }
            renderedPDF = data
        }
    }

    private func render(share: Bool) {
        guard renderTask == nil, !isPrimaryActionDisabled, summary.itemCount > 0 else { return }
        let build = makePDF
        let credit = includeCredit
        let image = logo
        renderTask = Task { @MainActor in
            defer { renderTask = nil }
            do {
                let data = try await FileIOTaskRunner.run { build(credit, image) }
                try Task.checkCancellation()
                guard !data.isEmpty else { previewError = true
                    return }
                if share {
                    let url = try ProjectReportPreviewFile.write(data, name: "Quote")
                    preview = ShareablePDF(url: url, data: data)
                } else {
                    onExport(data)
                }
                previewError = false
            } catch {
                if !Task.isCancelled { previewError = true }
            }
        }
    }

    private static func encodedLogoData(from image: UIImage) -> Data? {
        let maxSide: CGFloat = 480
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(size.width, size.height))
        let targetSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        if let png = resized.pngData(), png.count <= 262_144 {
            return png
        }
        return resized.jpegData(compressionQuality: 0.85)
    }

    private var hasSavedDefaultLogo: Bool {
        !savedLogoData.isEmpty
    }

    private var exportOptions: some View {
        Section {
            PhotosPicker(selection: $logoSelection, matching: .images) {
                Label(AppLocalization.string("quote.logo"), systemImage: "photo")
            }
            if logoSelection != nil { ProgressView() }
            if let logo {
                HStack(spacing: 12) {
                    Image(uiImage: logo).resizable().scaledToFit().frame(width: 80, height: 44)
                    Spacer()
                    Button(AppLocalization.string("quote.saveDefaultLogo")) {
                        if let data = Self.encodedLogoData(from: logo) {
                            savedLogoData = data
                            logoError = false
                        } else {
                            logoError = true
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.semibold))
                    Button(AppLocalization.string("quote.removeLogo")) { self.logo = nil }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if hasSavedDefaultLogo {
                Button(AppLocalization.string("quote.clearDefaultLogo"), role: .destructive) {
                    savedLogoData = Data()
                }
                .font(.caption)
            }
            if logoError { Text(AppLocalization.string("quote.logoError")).foregroundStyle(Color.appRisk) }
            Toggle(AppLocalization.string("quote.credit.toggle"), isOn: $includeCredit)
                .accessibilityIdentifier("quote-credit")
            Button {
                render(share: true)
            } label: {
                Label(AppLocalization.string("quote.preview"), systemImage: "doc.text.magnifyingglass")
            }
            .disabled(isPrimaryActionDisabled || logoSelection != nil || renderTask != nil)
            .accessibilityIdentifier("quote-preview-share")
            if previewError { Text(AppLocalization.string("报表文件写入失败，请重试。")).foregroundStyle(Color.appRisk) }
        } footer: {
            Text(AppLocalization.string("quote.options.hint"))
        }
    }
}
