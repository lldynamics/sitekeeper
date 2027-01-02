import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ReceiptOCRAmountCandidatesView: View {
    let candidates: [ReceiptOCRAmountCandidate]
    let onApply: (ReceiptOCRAmountCandidate) -> Void

    var body: some View {
        if !candidates.isEmpty {
            let promptKey = candidates.count == 1
                ? "finance.ocr.amountCandidates.singular"
                : "识别到 %lld 个金额候选，请点选确认："
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: AppLocalization.string(promptKey), Int64(candidates.count)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(candidates) { candidate in
                    HStack(alignment: .top, spacing: 6) {
                        Button {
                            onApply(candidate)
                        } label: {
                            Text(String(format: AppLocalization.string("回填金额：%@"), candidate.amount))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.appOnPrimaryAction)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.appPrimaryAction)
                        Text(
                            String(
                                format: AppLocalization.string("置信度：%lld%%"),
                                Int64(candidate.confidencePercent)
                            )
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Text(candidate.sourceLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

struct ProjectFinancialDuplicateWarningsSection: View {
    let warnings: [ProjectFinancialDuplicateWarning]

    var body: some View {
        Section(AppLocalization.string("重复票据风险")) {
            Text(AppLocalization.string("检测到当前票据可能已经入账，请确认后再保存。"))
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(warnings.prefix(3)) { warning in
                VStack(alignment: .leading, spacing: 4) {
                    Label(warning.reasonText, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appWarning)
                    Text(
                        String(
                            format: AppLocalization.string("已有账目：%@"),
                            ProjectFinancialReceiptOCRSupport.duplicateRecordSummary(warning.record, masked: AppPrivacyMask.isEnabledForDisplay)
                        )
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    if !warning.record.invoiceNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(String(format: AppLocalization.string("票号 %@"), warning.record.invoiceNumber))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

enum ProjectFinancialReceiptOCRSupport {
    static let allowedImportTypes: [UTType] = [.image, .pdf]

    static func ocrCandidates(from documents: [ProjectDocument]) -> [ProjectDocument] {
        documents
            .filter { isRecognizableDocument($0) }
            .sorted { lhs, rhs in
                let left = Formatters.parseDateOrDateTime(lhs.createdAt) ?? .distantPast
                let right = Formatters.parseDateOrDateTime(rhs.createdAt) ?? .distantPast
                return left > right
            }
    }

    static func summaryLines(from result: ReceiptOCRResult) -> [String] {
        var lines: [String] = []
        if let amount = result.amount, !amount.isEmpty {
            lines.append(String(format: AppLocalization.string("金额：%@"), amount))
        }
        if let date = result.date, !date.isEmpty {
            lines.append(String(format: AppLocalization.string("日期：%@"), date))
        }
        if let counterparty = result.counterparty, !counterparty.isEmpty {
            lines.append(String(format: AppLocalization.string("单位：%@"), counterparty))
        }
        if let invoice = result.invoiceNumber, !invoice.isEmpty {
            lines.append(String(format: AppLocalization.string("票号：%@"), invoice))
        }
        if let scanned = result.scannedPDFPageCount,
           let total = result.totalPDFPageCount,
           total > scanned {
            lines.append(
                String(
                    format: AppLocalization.string("finance.ocr.pdfTruncated"),
                    Int64(total),
                    Int64(scanned)
                )
            )
        }
        if lines.isEmpty {
            lines.append(AppLocalization.string("未提取到结构化字段，可手动补录。"))
        }
        return lines
    }

    static func duplicateRecordSummary(_ record: ProjectFinancialRecord, masked: Bool? = nil) -> String {
        let dateText = ProjectFinancialDuplicateDetector.normalizedDay(from: record.date) ?? record.date.storageText
        var parts = [
            dateText,
            record.normalizedDirection.displayName,
            AppPrivacyMask.money(record.amount, masked: masked)
        ]
        let party = record.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        if !party.isEmpty {
            parts.append(party)
        }
        return parts.joined(separator: " · ")
    }

    @MainActor
    static func duplicateConfirmationMessage(from warnings: [ProjectFinancialDuplicateWarning]) -> String {
        guard let first = warnings.first else { return "" }
        return String(
            format: AppLocalization.string("%lld 条现有账目可能重复：%@"),
            Int64(warnings.count),
            duplicateRecordSummary(first.record, masked: AppPrivacyMask.isEnabledForDisplay)
        )
    }

    static func mergeDate(_ recognizedDay: Date, keepingTimeOf reference: BusinessDateValue) -> BusinessDateValue {
        let calendar = Calendar.current
        var dayComponents = calendar.dateComponents([.year, .month, .day], from: recognizedDay)
        let timeComponents = calendar.dateComponents([.hour, .minute], from: reference.date() ?? recognizedDay)
        dayComponents.hour = timeComponents.hour
        dayComponents.minute = timeComponents.minute
        return .instant(calendar.date(from: dayComponents) ?? recognizedDay)
    }

    private static func isRecognizableDocument(_ document: ProjectDocument) -> Bool {
        let ext = normalizedExtension(for: document)
        if ext == "pdf" { return true }
        guard !ext.isEmpty,
              let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }

    private static func normalizedExtension(for document: ProjectDocument) -> String {
        let fileType = document.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !fileType.isEmpty { return fileType }
        return URL(fileURLWithPath: document.fileName).pathExtension.lowercased()
    }
}

struct ReceiptImportControls: View {
    let drafts: BusinessDraftStore
    let key: BusinessDraftStore.Key
    @Binding var receipt: DraftReceipt?
    @Binding var recognizing: Bool
    @Binding var task: Task<Void, Never>?
    @Binding var activeToken: UUID?
    let updateOriginal: (DraftReceipt?) throws -> Void
    let didRecognize: (ReceiptOCRResult) -> Void
    let onFailure: (String) -> Void
    @State private var showImporter = false
    @State private var showScanner = false
    @State private var confirmRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let original = receipt {
                Label(String(format: AppLocalization.string("finance.ocr.originalSummary"),
                             original.fileType.uppercased(), Int64(original.pageCount)),
                      systemImage: AppSymbol.receiptOriginal)
                Toggle(AppLocalization.string("保存时自动作为票据原件归档并关联"),
                       isOn: Binding(get: { receipt?.archive ?? false }, set: { receipt?.archive = $0 }))
                    .accessibilityIdentifier("finance-ocr-archive")
                if !original.archive {
                    Text(AppLocalization.string("仅回填表单，保存后清除本次暂存的原件。")).font(.caption).foregroundStyle(.secondary)
                }
                Button(AppLocalization.string("重新识别原件")) { recognize(nil) }
                Button(AppLocalization.string("移除暂存原件"), role: .destructive) { confirmRemoval = true }
                    .confirmationDialog(AppLocalization.string("移除暂存原件？已填写的内容会保留。"),
                                        isPresented: $confirmRemoval, titleVisibility: .visible) {
                        Button(AppLocalization.string("移除暂存原件"), role: .destructive) {
                            do {
                                try updateOriginal(nil)
                                drafts.discardReceipt(original, key: key)
                            } catch { onFailure(error.localizedDescription) }
                        }
                    }
            } else {
                if VNDocumentCameraViewController.isSupported {
                    Button { showScanner = true } label: {
                        Label(AppLocalization.string("finance.ocr.scanCamera"), systemImage: "doc.viewfinder.fill")
                    }
                    .accessibilityIdentifier("finance-ocr-scan-camera")
                }
                Button { showImporter = true } label: {
                    Label(AppLocalization.string("从图片/PDF识别金额、日期、单位"), systemImage: "text.viewfinder")
                }
                .accessibilityIdentifier("finance-ocr-import")
            }
        }
        .buttonStyle(.borderless)
        .disabled(recognizing)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: ProjectFinancialReceiptOCRSupport.allowedImportTypes) { result in
            switch result {
            case .success(let url): recognize(.file(url))
            case .failure(let error): onFailure(String(format: AppLocalization.string("打开票据失败：%@"), error.localizedDescription))
            }
        }
        .sheet(isPresented: $showScanner) {
            DocumentScannerView(onSave: { data, _ in
                showScanner = false
                recognize(.scan(data))
            }, onError: { message in
                showScanner = false
                onFailure(message)
            }, onCancel: { showScanner = false })
        }
    }

    private func recognize(_ source: DraftReceipt.Source?) {
        guard !recognizing else { return }
        task?.cancel()
        let token = UUID()
        activeToken = token
        recognizing = true
        task = Task { @MainActor in
            defer {
                if activeToken == token {
                    recognizing = false
                    task = nil
                }
            }
            do {
                let original: DraftReceipt
                if let source {
                    original = try await drafts.stageReceipt(source, key: key)
                    do {
                        guard !Task.isCancelled, activeToken == token else { throw CancellationError() }
                        try updateOriginal(original)
                    } catch {
                        drafts.discardReceipt(original, key: key)
                        throw error
                    }
                } else if let receipt {
                    original = receipt
                } else { return }
                let url = try drafts.receiptURL(original, key: key)
                let parsed = try await ReceiptOCRService.recognize(from: url)
                guard activeToken == token, !Task.isCancelled else { return }
                didRecognize(parsed)
                AppHaptics.success()
            } catch is CancellationError {
                return
            } catch {
                guard activeToken == token, !Task.isCancelled else { return }
                StorageIssueLog.recordEvent("project_finance.receipt_ocr_failed", category: .fileStorage,
                    details: ["source": "ReceiptImportControls", "code": String((error as NSError).code)])
                onFailure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

struct FinancialReceiptReference: View {
    let receipt: DraftReceipt?
    let drafts: BusinessDraftStore
    let key: BusinessDraftStore.Key
    let linked: [ProjectDocument]
    @State private var selectedDocumentID: UUID?
    @State private var image: UIImage?
    @State private var url: URL?

    var body: some View {
        VStack {
            if receipt == nil, linked.count > 1 {
                Picker(AppLocalization.string("票据"), selection: Binding(
                    get: { selectedDocumentID ?? linked.first?.id }, set: { selectedDocumentID = $0 }
                )) {
                    ForEach(linked) { document in Text(document.title).tag(Optional(document.id)) }
                }
            }
            if let url, url.pathExtension.lowercased() == "pdf" {
                AppPDFDocumentView(url: url)
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Text(AppLocalization.string("review.noReceipt")).foregroundStyle(.secondary).padding()
            }
        }
        .task(id: [receipt?.id.uuidString ?? "", linked.map { $0.id.uuidString + $0.fileName }.joined(), selectedDocumentID?.uuidString ?? ""]) {
            image = nil
            url = nil
            let original: URL?
            if let receipt {
                original = try? drafts.receiptURL(receipt, key: key)
            } else if let document = linked.first(where: { $0.id == selectedDocumentID }) ?? linked.first {
                if selectedDocumentID != nil && selectedDocumentID != document.id { selectedDocumentID = nil }
                original = ProjectDocumentStorage.fileURL(for: document.fileName)
            } else {
                selectedDocumentID = nil
                return
            }
            guard let original else { return }
            url = original
            guard original.pathExtension.lowercased() != "pdf" else { return }
            let pixels = await Task.detached(priority: .utility) {
                ThumbnailImageDecoder.decode(at: original, maxPixelSize: 1800)
            }.value
            if !Task.isCancelled, let pixels { image = UIImage(cgImage: pixels.image) }
        }
    }
}
