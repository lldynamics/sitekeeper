import SwiftUI

extension ProjectFinancialRecordAddSheet {
    var receiptControls: some View {
        ReceiptImportControls(drafts: draftStore, key: draftKey, receipt: $receipt,
                              recognizing: $isRecognizingReceipt, task: $ocrTask, activeToken: $activeOCRToken) { item in
            var next = formDraft
            next.receipt = item
            next.scanAfterSave = false
            try draftStore.save(next, key: draftKey)
            receipt = item
            ocrPreview = nil
            scanAfterSave = false
            selectedOCRLineItemIDs = []
            ocrLineImportFeedback = ""
        } didRecognize: { parsed in
            applyOCRResult(parsed)
            ocrPreview = parsed
            selectedOCRLineItemIDs = Set(parsed.lineItems.map(\.id))
            ocrLineImportFeedback = ""
        } onFailure: { message in
            ocrErrorMessage = message
            showOCRError = true
            AppHaptics.error()
        }
    }

    @MainActor
    func applyOCRResult(_ result: ReceiptOCRResult) {
        if amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if result.amountCandidates.isEmpty,
               let amountText = result.amount,
               !amountText.isEmpty {
                amount = NumericInputSupport.sanitize(amountText, kind: .amount)
            } else if result.amountCandidates.count == 1,
                      let candidateAmount = result.amountCandidates.first?.amount,
                      !candidateAmount.isEmpty {
                amount = NumericInputSupport.sanitize(candidateAmount, kind: .amount)
            }
        }
        if let party = result.counterparty, !party.isEmpty {
            counterparty = party
        }
        if let number = result.invoiceNumber, !number.isEmpty {
            invoiceNumber = number
        }
        if let dateText = result.date,
           let recognizedDate = Formatters.date.date(from: dateText) {
            date = ProjectFinancialReceiptOCRSupport.mergeDate(recognizedDate, keepingTimeOf: date)
        }
    }

    @MainActor
    func applyOCRAmountCandidate(_ candidate: ReceiptOCRAmountCandidate) {
        amount = NumericInputSupport.sanitize(candidate.amount, kind: .amount)
        AppHaptics.success()
    }

    func ocrLineItemSubtitle(_ item: ReceiptOCRLineItem) -> String {
        var text = "\(item.quantity) \(item.unit)"
        if let price = item.unitPrice, !price.isEmpty {
            let symbol = ExportCurrencyDisplayMode.preferred.currencySymbol
            text += " · \(AppPrivacyMask.displayMoney("\(symbol)\(price)"))"
        }
        return text
    }

    @MainActor
    func importSelectedOCRLineItemsToMaterialSheet() {
        guard let ocrPreview else { return }
        let chosen = ocrPreview.lineItems.filter { selectedOCRLineItemIDs.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let projectName = store.projects.first(where: { $0.id == projectId })?.name ?? ""
        let now = Formatters.now()
        let draftItems = chosen.map { item in
            MaterialSheetDraftItem(
                name: item.name,
                unit: item.unit,
                quantity: NumericInputSupport.quantity(item.quantity),
                unitPrice: NumericInputSupport.money(item.unitPrice ?? ""),
                supplier: counterparty,
                note: item.sourceLine
            )
        }
        let draft = MaterialSheetDraft(
            title: String(format: AppLocalization.string("finance.ocr.lineItems.draftTitle"), Formatters.date.string(from: Date())),
            projectId: projectId,
            exportProjectName: projectName,
            items: draftItems,
            createdAt: BusinessDateValue(legacyText: now),
            updatedAt: BusinessDateValue(legacyText: now)
        )
        store.insertMaterialSheetDraftAtTop(draft)
        store.scheduleSave()
        ocrLineImportFeedback = String(format: AppLocalization.string("finance.ocr.lineItems.imported"), Int64(draftItems.count))
        AppHaptics.success()
    }
}
