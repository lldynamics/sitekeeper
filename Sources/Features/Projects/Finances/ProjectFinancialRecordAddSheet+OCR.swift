import SwiftUI

extension ProjectFinancialRecordAddSheet {
    @MainActor
    func handleOCRImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let hasSecurityAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasSecurityAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let size = QuickNoteAttachmentStorage.fileSize(at: url)
            if size > ImportLimitPolicy.maxImportBytes {
                ocrErrorMessage = ImportLimitPolicy.fileTooLargeMessage(fileName: url.lastPathComponent, size: size)
                showOCRError = true
                AppHaptics.warning()
                return
            }
            startOCR(for: url)
        case .failure(let error):
            ocrErrorMessage = String(format: AppLocalization.string("打开票据失败：%@"), error.localizedDescription)
            showOCRError = true
            AppHaptics.error()
        }
    }

    @MainActor
    func startOCR(for url: URL) {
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
            do {
                let parsed = try await ReceiptOCRService.recognize(from: url)
                guard activeOCRToken == token, !Task.isCancelled else { return }
                applyOCRResult(parsed)
                ocrPreview = parsed
                AppHaptics.success()
            } catch is CancellationError {
                return
            } catch {
                guard activeOCRToken == token else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                StorageIssueLog.recordEvent(
                    "project_finance.receipt_ocr_failed",
                    category: .fileStorage,
                    details: [
                        "source": "ProjectFinancialRecordCreateSheet.startOCR",
                        "file_name": url.lastPathComponent
                    ],
                    error: error
                )
                ocrErrorMessage = message
                showOCRError = true
                AppHaptics.error()
            }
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
        } else if result.amountCandidates.isEmpty,
                  let amountText = result.amount,
                  !amountText.isEmpty {
            amount = NumericInputSupport.sanitize(amountText, kind: .amount)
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
