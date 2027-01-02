import SwiftUI
import Foundation
import UniformTypeIdentifiers

struct ExportView: View {
    struct FilteredExportResult: Sendable {
        let snapshot: BackupSnapshot
        let invalidDateCount: Int
        let filter: ExportSnapshotFilter
        let audit: [OperationAuditEntry]
    }

    @State var auditRevision = UUID()
    @State var cachedPreview: FilteredExportResult?

    @Environment(DataStore.self) var store
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @State var exportFormat: ExportFormat = .csv
    @State var includeMaterials = true
    @State var includeQuotes = true
    @State var includeLabor = true
    @State var includeDailyLogs = true
    @State var includeProgress = true
    @State var includeTodos = true
    @State var includeProjectFinance = true
    @State var includeProjectDocuments = true
    @State var includeProjectContacts = true
    @State var includeProjectDrawings = true
    @State var includeWarehouseMovements = true
    @State var includeQuickNotes = true
    @State var includeProjectOverview = false
    @State var includeOperationAuditLogs = false
    @State var filterProjectId: UUID?
    @State var enableDateFilter = false
    @State var filterStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State var filterEnd = Date()
    @State var payload: ExportPayload?
    @State var exportBuildTask: Task<Void, Never>?
    @State var showExporter = false
    @State var showExportErrorAlert = false
    @State var exportErrorMessage = ""
    @AppStorage(UserPreferenceKeys.exportCurrencyDisplayMode) var currencyDisplayModeRaw = ExportCurrencyDisplayMode.defaultMode.rawValue
    let showsNavigationTitle: Bool
    let bottomContentInset: CGFloat
    let onMobileScrollOffsetChange: ((CGFloat) -> Void)?

    init(
        showsNavigationTitle: Bool = true,
        bottomContentInset: CGFloat = 0,
        onMobileScrollOffsetChange: ((CGFloat) -> Void)? = nil
    ) {
        self.showsNavigationTitle = showsNavigationTitle
        self.bottomContentInset = bottomContentInset
        self.onMobileScrollOffsetChange = onMobileScrollOffsetChange
    }

    func setAllExportModules(enabled: Bool) {
        AppHaptics.impact(.light)
        if exportFormat == .xlsx { includeProjectOverview = enabled }
        includeMaterials = enabled
        includeQuotes = enabled
        includeLabor = enabled
        includeDailyLogs = enabled
        includeProgress = enabled
        includeTodos = enabled
        includeProjectFinance = enabled
        includeProjectDocuments = enabled
        includeProjectContacts = enabled
        includeProjectDrawings = enabled
        includeWarehouseMovements = enabled
        includeQuickNotes = enabled
        if !enabled { includeOperationAuditLogs = false }
    }
}

enum ExportFormat: String, CaseIterable {
    case xlsx
    case csv
    case pdf
    case html

    var displayName: String {
        switch self {
        case .xlsx: AppLocalization.string("export_format_xlsx")
        case .csv: AppLocalization.string("CSV（可用 Excel 打开）")
        case .pdf: "PDF"
        case .html: AppLocalization.string("HTML 网页")
        }
    }

    static let xlsxContentType: UTType = UTType(filenameExtension: "xlsx") ?? .data
}

struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .plainText, .commaSeparatedText, .pdf, .html, .zipArchive, .jpeg, .png, ExportFormat.xlsxContentType] }
    var data: Data
    var sourceFileURL: URL?

    init(data: Data, sourceFileURL: URL? = nil) {
        self.data = data
        self.sourceFileURL = sourceFileURL
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        sourceFileURL = nil
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        if let sourceFileURL,
           FileManager.default.fileExists(atPath: sourceFileURL.path) {
            return try FileWrapper(url: sourceFileURL, options: .immediate)
        }
        return FileWrapper(regularFileWithContents: data)
    }
}

extension ExportView {
    @ViewBuilder var exportPreviewRows: some View {
        if let previewResult {
            previewRows(previewResult)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private func activityRows(_ snapshot: BackupSnapshot) -> some View {
        if includeMaterials { LabeledContent(AppLocalization.string("材料条数"), value: "\(snapshot.materialItems.count)") }
        if includeQuotes { LabeledContent(AppLocalization.string("报价条数"), value: "\(snapshot.quoteItems.count)") }
        if includeLabor { LabeledContent(AppLocalization.string("人工条数"), value: "\(snapshot.laborRecords.count)") }
        if includeDailyLogs { LabeledContent(AppLocalization.string("日志条数"), value: "\(snapshot.dailyLogs.count)") }
        if includeProgress { LabeledContent(AppLocalization.string("进度条数"), value: "\(snapshot.progressTasks.count)") }
        if includeTodos { LabeledContent(AppLocalization.string("待办条数"), value: "\(snapshot.siteTodos.count)") }
    }

    @ViewBuilder private func projectRows(_ snapshot: BackupSnapshot) -> some View {
        if includeProjectFinance { LabeledContent(AppLocalization.string("财务条数"), value: "\(snapshot.projectFinancialRecords.count)") }
        if includeProjectDocuments { LabeledContent(AppLocalization.string("票据条数"), value: "\(snapshot.projectDocuments.count)") }
        if includeProjectContacts { LabeledContent(AppLocalization.string("联系人数"), value: "\(snapshot.projectContacts.count)") }
        if includeProjectDrawings { LabeledContent(AppLocalization.string("图纸条数"), value: "\(snapshot.projectDrawings.count)") }
        if includeWarehouseMovements { LabeledContent(AppLocalization.string("仓库流水条数"), value: "\(snapshot.projectWarehouseMovements.count)") }
        if includeQuickNotes { LabeledContent(AppLocalization.string("随手记条数"), value: "\(snapshot.quickNotes.count)") }
    }

    private func previewRows(_ previewResult: FilteredExportResult) -> some View {
        let snapshot = previewResult.snapshot
        return Group {
            if options.exportsProjectOverview {
                LabeledContent(AppLocalization.string("项目概况（含客户、地址和合同金额）"), value: "\(snapshot.projects.count)")
            }
            activityRows(snapshot)
            projectRows(snapshot)
            if effectiveIncludeOperationAuditLogs {
                LabeledContent(AppLocalization.string("审计日志条数"), value: "\(previewResult.audit.count)")
            }
            if enableDateFilter { LabeledContent(AppLocalization.string("日期格式异常"), value: "\(previewResult.invalidDateCount)") }
            LabeledContent(AppLocalization.string("文件名"), value: previewFilename)
            if enableDateFilter, previewResult.invalidDateCount > 0 {
                Text(
                    String(
                        format: AppLocalization.string("有 %lld 条记录日期格式异常，已按\"不命中日期筛选\"处理。"),
                        Int64(previewResult.invalidDateCount)
                    )
                )
                .font(.caption2)
                .foregroundStyle(.appWarning)
            }
        }
        .monospacedDigit()
    }
}
