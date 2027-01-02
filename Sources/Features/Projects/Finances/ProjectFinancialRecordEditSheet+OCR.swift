import SwiftUI

extension ProjectFinancialRecordEditSheet {
    var receiptControls: some View {
        ReceiptImportControls(drafts: draftStore, key: draftKey, receipt: $receipt,
                              recognizing: $isRecognizingReceipt, task: $ocrTask, activeToken: $activeOCRToken) { item in
            var next = formDraft
            next.receipt = item
            next.scanAfterSave = false
            try draftStore.save(next, key: draftKey)
            receipt = item
            ocrPreview = nil
        } didRecognize: { parsed in
            applyOCRResult(parsed)
            ocrPreview = parsed
        } onFailure: { message in
            ocrErrorMessage = message
            showOCRError = true
            AppHaptics.error()
        }
    }

    @MainActor
    func startOCRFromLinkedDocuments() {
        let candidates = linkedOCRCandidates
        guard !candidates.isEmpty else {
            ocrErrorMessage = AppLocalization.string("已关联票据暂不支持识别，请使用图片或 PDF。")
            showOCRError = true
            AppHaptics.warning()
            return
        }
        ocrTask?.cancel()
        let token = UUID()
        activeOCRToken = token
        isRecognizingReceipt = true
        ocrTask = Task { @MainActor in
            defer {
                if activeOCRToken == token {
                    isRecognizingReceipt = false
                    ocrTask = nil
                }
            }
            await recognizeLinkedDocuments(candidates, token: token)
        }
    }

    @MainActor
    private func recognizeLinkedDocuments(_ candidates: [ProjectDocument], token: UUID) async {
        var firstFailureMessage: String?
        for document in candidates {
            if Task.isCancelled || activeOCRToken != token { return }
            let url = ProjectDocumentStorage.fileURL(for: document.fileName)
            do {
                let parsed = try await ReceiptOCRService.recognize(from: url)
                guard !Task.isCancelled, activeOCRToken == token else { return }
                applyOCRResult(parsed)
                ocrPreview = parsed
                AppHaptics.success()
                return
            } catch is CancellationError {
                return
            } catch {
                guard activeOCRToken == token, !Task.isCancelled else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                StorageIssueLog.recordEvent(
                    "project_finance.linked_receipt_ocr_failed",
                    category: .fileStorage,
                    details: [
                        "source": "ProjectFinancialRecordEditSheet.startOCRFromLinkedDocuments",
                        "code": String((error as NSError).code)
                    ]
                )
                if firstFailureMessage == nil {
                    firstFailureMessage = message
                }
            }
        }
        guard activeOCRToken == token, !Task.isCancelled else { return }
        if let firstFailureMessage {
            ocrErrorMessage = String(
                format: AppLocalization.string("已尝试 %lld 份关联票据，仍未提取到可回填字段（%@）。"),
                Int64(candidates.count),
                firstFailureMessage
            )
        } else {
            ocrErrorMessage = String(
                format: AppLocalization.string("已尝试 %lld 份关联票据，仍未提取到可回填字段。"),
                Int64(candidates.count)
            )
        }
        showOCRError = true
        AppHaptics.error()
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
}
