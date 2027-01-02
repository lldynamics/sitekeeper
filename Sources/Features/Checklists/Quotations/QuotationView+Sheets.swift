import SwiftUI
import Foundation

extension QuotationView {
    func quoteForm(isEditing: Bool, canSave: Bool, validationMessages: [String]) -> some View {
        QuotationEditSheetView(
            isEditing: isEditing,
            canSaveQuoteForm: canSave,
            validationMessages: validationMessages,
            templates: store.templates,
            projects: store.projects,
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
            showQuoteDeleteConfirm: $showQuoteDeleteConfirm,
            onApplyTemplate: applyQuotationTemplate(_:),
            onCancel: { activeSheet = nil },
            onSave: saveItem,
            onDelete: {
                if let editingId {
                    deleteQuotesWithUndo(ids: [editingId])
                    activeSheet = nil
                }
            }
        )
        .disabled(isSavingQuote)
        .interactiveDismissDisabled(isSavingQuote)
        .alert(quoteEditError, isPresented: Binding(get: { !quoteEditError.isEmpty }, set: { if !$0 { quoteEditError = "" } })) {
            Button("OK") { quoteEditError = "" }
        }
    }

    var generateQuoteForm: some View {
        QuotationGenerateSheetView(
            projects: store.projects,
            generateProjectId: $generateProjectId,
            defaultMaterialPrice: $defaultMaterialPrice,
            materialPriceMode: $materialQuotePriceMode,
            defaultLaborRate: $defaultLaborRate,
            generateTax: $generateTax,
            generateDiscount: $generateDiscount,
            canGenerateQuoteForm: canGenerateQuoteForm,
            unconfirmedLaborCount: unconfirmedLaborQuoteCount,
            onCancel: { activeSheet = nil },
            onGenerate: {
                generateQuoteItems()
                activeSheet = nil
            }
        )
    }

    var quotationExportForm: some View {
        let rows = filtered
        let selected = exportScope?.items(in: rows) ?? []
        let summary = QuotationReferenceSummary(items: selected)
        let needsCustomer = quoteCustomerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let meta = quotationDocumentMeta()
        let projects = store.projects
        return QuotationExportSheetView(
            dataVersion: store.dataVersion,
            scope: Binding(get: { exportScope }, set: { selectExportScope($0) }),
            choices: QuotationExportScope.choices(rows),
            projects: store.projects,
            summary: summary,
            needsCustomer: needsCustomer,
            quoteCustomerName: $quoteCustomerName,
            quoteProjectAddress: $quoteProjectAddress,
            quoteSignerName: $quoteSignerName,
            companyName: $companyName,
            companyPhone: $companyPhone,
            companyAddress: $companyAddress,
            termsText: $quoteTermsTemplate,
            bankAccountInfo: $quoteBankAccountInfo,
            quoteValidityDays: quoteValidityDays,
            isCompanyProfileComplete: isCompanyProfileComplete,
            isPrimaryActionDisabled: summary.amounts == nil || needsCustomer || !isCompanyProfileComplete,
            onCancel: { activeSheet = nil },
            makePDF: { credit, logo in
                ReportBuilder.makeQuotationPDF(
                    title: AppLocalization.string("报价单"), items: selected, projects: projects,
                    meta: meta, includeCredit: credit, logo: logo
                )
            },
            onExport: { data in
                guard !selected.isEmpty, !data.isEmpty else { return }
                pendingQuotePDF = data
                activeSheet = nil
            }
        )
    }

    var contractWriteForm: some View {
        QuotationContractWriteSheetView(
            project: projectFilter.flatMap { id in store.projects.first(where: { $0.id == id }) },
            versions: projectFilter.map {
                QuotationContractWritePlanner.confirmedVersions(projectId: $0, quotes: store.quoteItems)
            } ?? [],
            selectedVersion: $contractWriteVersion,
            plan: contractWritePlan,
            refreshMessage: contractWriteRefreshMessage,
            onCancel: { activeSheet = nil },
            onSelectVersion: refreshContractWritePlan(versionName:),
            onConfirm: {
                guard !writingContract else { return }
                writingContract = true
                Task { @MainActor in
                    defer { writingContract = false }
                    if await applyContractWritePlan(versionName: contractWriteVersion) { activeSheet = nil }
                }
            }
        )
        .disabled(writingContract)
        .interactiveDismissDisabled(writingContract)
    }

    var csvImportForm: some View {
        QuotationCSVImportSheet(
            projects: store.projects,
            targetProjectId: projectFilter ?? store.currentEntryProjectID,
            onCancel: { activeSheet = nil },
            onImport: { items in
                guard store.canEditBusinessData else { return }
                store.mergeQuoteItemsByID(items)
                store.scheduleSave()
                activeSheet = nil
                operationNotice = .info(String(
                    format: AppLocalization.string("quote.csv.importedNoticeFormat"),
                    Int64(items.count)
                ))
            }
        )
    }
}
