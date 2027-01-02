import SwiftUI
import UniformTypeIdentifiers

struct BookCounterpartyStatementSheet: View {
    private enum StatementFormat: String, CaseIterable, Identifiable {
        case pdf
        case xlsx

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .pdf: AppLocalization.string("counterparty.statement.formatPDF")
            case .xlsx: AppLocalization.string("export_format_xlsx")
            }
        }
    }

    let summary: BookCounterpartySummary
    let records: [ProjectFinancialRecord]
    let projectsByID: [UUID: String]
    let hasLinkedDocument: (ProjectFinancialRecord) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var limitByDateRange = false
    @State private var startDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var endDate = Date()
    @State private var selectedProjectID: UUID?
    @State private var format: StatementFormat = .pdf
    @State private var previewPDF: ShareablePDF?
    @State private var exportPayload: ExportPayload?
    @State private var showExporter = false
    @State private var errorMessage = ""

    private var availableProjects: [(id: UUID, name: String)] {
        let ids = Set(ProjectFinancialMetrics.businessRecords(records).map(\.projectId))
        return ids.map { ($0, projectsByID[$0] ?? AppLocalization.string("未知项目")) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var report: CounterpartyStatementReport {
        let rangeStart = limitByDateRange ? CalendarDay(date: min(startDate, endDate)) : nil
        let rangeEnd = limitByDateRange ? CalendarDay(date: max(startDate, endDate)) : nil
        return CounterpartyStatementReport.build(
            counterpartyName: summary.name,
            kindDisplayName: summary.kind.displayName,
            records: records,
            projectsByID: projectsByID,
            projectFilterID: selectedProjectID,
            startDay: rangeStart,
            endDay: rangeEnd,
            hasLinkedDocument: hasLinkedDocument
        )
    }

    var body: some View {
        let current = report
        let projects = availableProjects
        NavigationStack {
            Form {
                Section(AppLocalization.string("筛选范围")) {
                    LabeledContent(AppLocalization.string("往来单位"), value: summary.name)
                    if projects.count > 1 {
                        Picker(AppLocalization.string("项目"), selection: $selectedProjectID) {
                            Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                            ForEach(projects, id: \.id) { item in
                                Text(item.name).tag(Optional(item.id))
                            }
                        }
                    } else if !projects.isEmpty {
                        LabeledContent(AppLocalization.string("项目"), value: current.projectScopeLabel)
                    }
                    Toggle(AppLocalization.string("counterparty.statement.limitDateRange"), isOn: $limitByDateRange)
                    if limitByDateRange {
                        DatePicker(AppLocalization.string("从"), selection: $startDate, displayedComponents: .date)
                        DatePicker(AppLocalization.string("至"), selection: $endDate, displayedComponents: .date)
                    }
                    Picker(AppLocalization.string("格式"), selection: $format) {
                        ForEach(StatementFormat.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                }

                Section(AppLocalization.string("核心指标")) {
                    LabeledContent(AppLocalization.string("记录数"), value: "\(current.records.count)")
                        .monospacedDigit()
                    LabeledContent(AppLocalization.string("累计收入"), value: AppPrivacyMask.displayMoney(current.totalIncome))
                        .monospacedDigit()
                    LabeledContent(AppLocalization.string("累计支出"), value: AppPrivacyMask.displayMoney(current.totalExpense))
                        .monospacedDigit()
                    LabeledContent(AppLocalization.string("应收"), value: AppPrivacyMask.displayMoney(current.unsettledReceivable))
                        .monospacedDigit()
                    LabeledContent(AppLocalization.string("应付"), value: AppPrivacyMask.displayMoney(current.unsettledPayable))
                        .monospacedDigit()
                }

                Section {
                    Button {
                        exportStatement(current)
                    } label: {
                        Label(
                            format == .pdf
                                ? AppLocalization.string("counterparty.statement.previewPDF")
                                : AppLocalization.string("counterparty.statement.exportXLSX"),
                            systemImage: format == .pdf ? "doc.richtext" : "tablecells"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.appProminent())
                    .disabled(current.records.isEmpty)
                    .accessibilityIdentifier("counterparty.statement.exportAction")
                } footer: {
                    Text(AppLocalization.string("counterparty.statement.disclaimer"))
                }
            }
            .navigationTitle(AppLocalization.string("counterparty.statement.navTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
            .sheet(item: Binding(
                get: { previewPDF },
                set: { if $0 == nil { cleanupPreview() } }
            )) { item in
                AppPDFPreviewSheet(
                    url: item.url,
                    title: AppLocalization.string("counterparty.statement.pdfTitle"),
                    shareablePDF: item,
                    onClose: { cleanupPreview() }
                )
            }
            .fileExporter(
                isPresented: $showExporter,
                document: ExportDocument(data: exportPayload?.data ?? Data()),
                contentType: exportPayload?.contentType ?? ExportFormat.xlsxContentType,
                defaultFilename: exportPayload?.defaultFilename ?? AppLocalization.string("counterparty.statement.xlsxFilename")
            ) { result in
                exportPayload = nil
                if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
            .alert(AppLocalization.string("导出失败"), isPresented: Binding(
                get: { !errorMessage.isEmpty },
                set: { if !$0 { errorMessage = "" } }
            )) {
                Button(AppLocalization.string("知道了"), role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .onDisappear { cleanupPreview() }
        }
    }

    private func exportStatement(_ report: CounterpartyStatementReport) {
        switch format {
        case .pdf:
            let data = ReportBuilder.makeCounterpartyStatementPDF(report)
            do {
                let url = try ProjectReportPreviewFile.write(data, name: "Counterparty-Statement")
                AppReviewPrompter.shared.recordCompletedMilestone(.reportPrepared)
                previewPDF = ShareablePDF(url: url, data: data)
            } catch {
                errorMessage = error.localizedDescription
            }
        case .xlsx:
            do {
                let data = try ReportBuilder.makeCounterpartyStatementXLSXOrThrow(report)
                exportPayload = ExportPayload(
                    data: data,
                    contentType: ExportFormat.xlsxContentType,
                    defaultFilename: AppLocalization.string("counterparty.statement.xlsxFilename")
                )
                showExporter = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func cleanupPreview() {
        guard let url = previewPDF?.url else { return }
        previewPDF = nil
        ExportFileURLPreparer.cleanup(fileURL: url)
    }
}
