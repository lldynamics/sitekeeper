import SwiftUI
import UniformTypeIdentifiers

struct QuotationCSVImportSheet: View {
    @Environment(DataStore.self) private var store
    @State private var preview = QuotationSpreadsheetImportPreview.empty
    @State private var revision = UUID()
    @State private var selectedFile: URL?
    let projects: [Project]
    @State var targetProjectId: UUID?
    @State private var versionName = "V1"
    @State private var status: QuoteStatus = .draft
    @State private var rawText = ""
    @State private var showFileImporter = false
    @State private var importError = ""
    let onCancel: () -> Void
    let onImport: ([QuoteItem]) -> Void

    private func replaceSource(_ text: String, file: URL? = nil) {
        revision = UUID()
        selectedFile = file
        importError = ""
        rawText = text
        preview = .empty
    }

    private func refreshPreview() async {
        let token = revision
        let text = rawText
        let file = selectedFile
        guard file != nil || !text.isEmpty else { return }
        do {
            if file == nil { try await Task.sleep(for: .milliseconds(300)) }
            let worker = Task.detached(priority: .userInitiated) {
                let input = try file.map { try QuotationSpreadsheetImporter.readText(from: $0) } ?? text
                return (input, QuotationSpreadsheetImporter.parse(input))
            }
            let (input, result) = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, token == revision else { return }
            selectedFile = nil
            if file != nil { rawText = input }
            preview = result
            importError = result.error ?? ""
        } catch {
            guard !Task.isCancelled, token == revision else { return }
            selectedFile = nil
            importError = (error as? CocoaError)?.code == .fileReadInapplicableStringEncoding
                ? AppLocalization.string("quote.csv.error.unreadableEncoding")
                : error.localizedDescription
        }
    }

    var body: some View {
        AppBusinessEditForm(
            title: AppLocalization.string("quote.csv.title"),
            primaryActionTitle: String(
                format: AppLocalization.string("quote.csv.importButtonFormat"),
                Int64(preview.validRows.count)
            ),
            isPrimaryActionDisabled: !store.canEditBusinessData || preview.validRows.isEmpty,
            onCancel: onCancel,
            onPrimaryAction: performImport
        ) {
            Form {
                targetSection
                sourceSection
                if selectedFile != nil {
                    ProgressView()
                } else if !rawText.isEmpty {
                    previewSection
                }
            }
        }
        .task(id: revision) { await refreshPreview() }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleFileSelection(result)
        }
    }

    private var targetSection: some View {
        Section(AppLocalization.string("quote.csv.targetSection")) {
            Picker(AppLocalization.string("选择工程"), selection: $targetProjectId) {
                Text(AppLocalization.string("无归属")).tag(nil as UUID?)
                ForEach(projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
            TextField(AppLocalization.string("版本（如 V1）"), text: $versionName)
            Picker(AppLocalization.string("状态"), selection: $status) {
                ForEach(QuoteStatus.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
        }
    }

    private var sourceSection: some View {
        Section(AppLocalization.string("quote.csv.sourceSection")) {
            Button {
                showFileImporter = true
            } label: {
                Label(AppLocalization.string("quote.csv.pickFile"), systemImage: "doc.badge.plus")
            }
            Button {
                replaceSource(QuotationSpreadsheetImporter.sampleCSVTemplate)
            } label: {
                Label(AppLocalization.string("quote.csv.fillSample"), systemImage: "text.badge.plus")
            }
            TextEditor(text: Binding(get: { rawText }, set: { replaceSource($0) }))
                .frame(minHeight: 130)
                .font(.caption.monospaced())
            if !importError.isEmpty {
                Text(importError)
                    .font(.footnote)
                    .foregroundStyle(Color.appRisk)
            }
            Text(AppLocalization.string("quote.csv.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var previewSection: some View {
        Section(AppLocalization.string("quote.csv.previewSection")) {
            LabeledContent(
                AppLocalization.string("quote.csv.validCount"),
                value: String(format: AppLocalization.string("%lld 项"), Int64(preview.validRows.count))
            )
            .monospacedDigit()
            if !preview.skippedRows.isEmpty {
                LabeledContent(
                    AppLocalization.string("quote.csv.skippedCount"),
                    value: String(format: AppLocalization.string("%lld 项"), Int64(preview.skippedRows.count))
                )
                .monospacedDigit()
                .foregroundStyle(Color.appWarning)
            }
            ForEach(preview.validRows.prefix(12)) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if !row.sectionName.isEmpty {
                            Text("[\(row.sectionName)]")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.appPrimaryAction)
                        }
                        Text(row.name)
                            .font(.subheadline.weight(.medium))
                    }
                    Text("\(row.quantity.wireText) \(row.unit) × \(row.unitPrice.isEmpty ? AppLocalization.string("待补价") : AppPrivacyMask.displayMoney(row.unitPrice))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if preview.validRows.count > 12 {
                Text(String(
                    format: AppLocalization.string("quote.csv.moreRowsFormat"),
                    Int64(preview.validRows.count - 12)
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            ForEach(preview.skippedRows.prefix(6)) { skipped in
                Text(String(
                    format: AppLocalization.string("quote.csv.skippedRowFormat"),
                    Int64(skipped.rowNumber),
                    skipped.reason
                ))
                .font(.caption)
                .foregroundStyle(Color.appWarning)
            }
        }
    }

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            replaceSource("", file: url)
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                importError = error.localizedDescription
            }
        }
    }

    private func performImport() {
        guard store.canEditBusinessData, targetProjectId.map({ id in store.projects.contains { $0.id == id } }) ?? true else {
            importError = AppLocalization.string("保存失败")
            return
        }
        let items = QuotationSpreadsheetImporter.makeQuoteItems(
            from: preview.validRows,
            projectId: targetProjectId,
            versionName: versionName,
            status: status
        )
        guard !items.isEmpty else { return }
        onImport(items)
    }
}
