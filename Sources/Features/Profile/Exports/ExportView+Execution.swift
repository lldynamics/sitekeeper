import UniformTypeIdentifiers
import Foundation

extension ExportView {
    var currencyDisplayMode: ExportCurrencyDisplayMode {
        StringEnumFallback.value(currencyDisplayModeRaw, default: ExportCurrencyDisplayMode.defaultMode)
    }

    var hasSelectedContent: Bool {
        enabledExportModuleCount > 0
    }

    var effectiveIncludeOperationAuditLogs: Bool {
        includeOperationAuditLogs && filterProjectId == nil
    }

    var options: ExportContentOptions {
        ExportContentOptions(
            includeMaterials: includeMaterials,
            includeQuotes: includeQuotes,
            includeLabor: includeLabor,
            includeDailyLogs: includeDailyLogs,
            includeProgress: includeProgress,
            includeTodos: includeTodos,
            includeProjectFinance: includeProjectFinance,
            includeProjectDocuments: includeProjectDocuments,
            includeProjectContacts: includeProjectContacts,
            includeProjectDrawings: includeProjectDrawings,
            includeWarehouseMovements: includeWarehouseMovements,
            includeQuickNotes: includeQuickNotes,
            includeProjectOverview: exportFormat == .xlsx && includeProjectOverview,
            includeOperationAuditLogs: includeOperationAuditLogs,
            operationAuditEntries: previewResult?.audit ?? [],
            currencyDisplayMode: currencyDisplayMode
        ).scoped(to: filterProjectId)
    }

    func buildExport() {
        guard hasSelectedContent else {
            presentExportError(AppLocalization.string("请至少选择一项导出内容。"))
            return
        }
        guard exportBuildTask == nil, let snapshot = previewResult?.snapshot else { return }
        let options = self.options
        let exportFormat = self.exportFormat
        let filename = previewFilename
        exportBuildTask = Task { @MainActor in
            defer { if !Task.isCancelled { exportBuildTask = nil } }
            do {
                let (data, type) = try await FileIOTaskRunner.run(priority: .userInitiated) { () -> (Data, UTType) in
                    switch exportFormat {
                    case .xlsx:
                        return (try ReportBuilder.makeXLSXOrThrow(snapshot: snapshot, options: options), ExportFormat.xlsxContentType)
                    case .csv:
                        return (ReportBuilder.makeCSV(snapshot: snapshot, options: options), .commaSeparatedText)
                    case .pdf:
                        return (ReportBuilder.makePDF(snapshot: snapshot, options: options), .pdf)
                    case .html:
                        return (ReportBuilder.makeHTMLReport(snapshot: snapshot, options: options), .html)
                    }
                }
                try Task.checkCancellation()
                guard !data.isEmpty else {
                    presentExportError(AppLocalization.string("导出内容为空，未生成有效文件。请调整导出范围后重试。"))
                    return
                }
                payload = ExportPayload(data: data, contentType: type, defaultFilename: filename)
                AppHaptics.impact(.light)
                showExporter = true
            } catch {
                guard !Task.isCancelled else { return }
                presentExportError(error.localizedDescription)
            }
        }
    }

    var previewFilename: String {
        let suffix: String = switch exportFormat {
        case .xlsx: ".xlsx"
        case .csv: ".csv"
        case .pdf: ".pdf"
        case .html: ".html"
        }
        if let projectId = filterProjectId,
           let name = store.projects.first(where: { $0.id == projectId })?.name {
            let safeName = ExportFileURLPreparer.sanitizedFileName(name, fallbackExtension: "").replacingOccurrences(of: " ", with: "_")
            return "\(AppBrand.exportFilePrefix)_\(safeName)_\(AppLocalization.string("导出"))\(suffix)"
        }
        return "\(AppBrand.exportFilePrefix)_\(AppLocalization.string("导出"))\(suffix)"
    }

    var snapshotFilter: ExportSnapshotFilter {
        ExportSnapshotFilter(
            version: store.dataVersion, projectID: filterProjectId, enableDateFilter: enableDateFilter,
            filterStart: filterStart, filterEnd: filterEnd, calendar: .current,
            auditRevision: effectiveIncludeOperationAuditLogs ? auditRevision : nil
        )
    }

    func refreshPreview() async {
        let filter = snapshotFilter
        let snapshot = store.makeSnapshot(includePhotoFiles: false)
        let result = await Task.detached(priority: .userInitiated) {
            filter.apply(to: snapshot)
        }.cancellationLinkedValue
        guard !Task.isCancelled, filter == snapshotFilter else { return }
        cachedPreview = result
    }

    nonisolated static func auditEntries(
        _ entries: [OperationAuditEntry],
        enableDateFilter: Bool,
        start: Date,
        end: Date,
        calendar: Calendar = .current
    ) -> [OperationAuditEntry] {
        guard enableDateFilter else { return entries }
        let lower = calendar.startOfDay(for: min(start, end))
        let endStart = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: endStart) ?? endStart
        return entries.filter { entry in
            let timestamp = Date(timeIntervalSince1970: entry.timestamp)
            return timestamp >= lower && timestamp < upper
        }
    }

    func presentExportError(_ message: String) {
        exportErrorMessage = message
        showExportErrorAlert = true
        AppHaptics.error()
    }

    func formatDataSafetyDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Stored instants (legacy zone-less UTC, `...Z`, ISO 8601) must use the shared parser;
    /// a local day formatter is only for calendar-day fields. Returns nil for unreadable text.
    nonisolated static func isDate(
        _ dateValue: BusinessDateValue,
        within start: Date,
        _ end: Date,
        calendar: Calendar = .current
    ) -> Bool? {
        guard let date = dateValue.date(in: calendar.timeZone) else { return nil }
        let lower = calendar.startOfDay(for: min(start, end))
        let upperStart = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperStart) ?? upperStart
        return date >= lower && date < upper
    }
}

struct ExportSnapshotFilter: Equatable, Sendable {
    let version: UUID
    let projectID: UUID?
    let enableDateFilter: Bool
    let filterStart: Date
    let filterEnd: Date
    let calendar: Calendar
    let auditRevision: UUID?

    func apply(to original: BackupSnapshot) -> ExportView.FilteredExportResult {
        var snapshot = original
        filterProjectScope(&snapshot, projectId: projectID)
        let audit = auditRevision == nil ? [] : ExportView.auditEntries(
            OperationAuditLog.entries(), enableDateFilter: enableDateFilter, start: filterStart, end: filterEnd, calendar: calendar
        ).map(\.redactedForExport)
        guard enableDateFilter else {
            return .init(snapshot: snapshot, invalidDateCount: 0, filter: self, audit: audit)
        }
        var invalidDateCount = 0
        snapshot.laborRecords = snapshot.laborRecords.filter {
            isWithinDateRange($0.date, invalidDateCount: &invalidDateCount)
        }
        snapshot.dailyLogs = snapshot.dailyLogs.filter {
            isWithinDateRange($0.date, invalidDateCount: &invalidDateCount)
        }
        snapshot.progressTasks = snapshot.progressTasks.filter {
            isOverlappingDateRange(
                startDate: $0.startDate,
                endDate: $0.dueDate,
                invalidDateCount: &invalidDateCount
            )
        }
        snapshot.historyRecords = snapshot.historyRecords.filter {
            isWithinDateRange($0.date, invalidDateCount: &invalidDateCount)
        }
        snapshot.siteTodos = snapshot.siteTodos.filter {
            isWithinDateRange($0.dueDate, invalidDateCount: &invalidDateCount)
        }
        snapshot.projectFinancialRecords = snapshot.projectFinancialRecords.filter {
            isWithinDateRange($0.date, invalidDateCount: &invalidDateCount)
        }
        snapshot.projectDocuments = snapshot.projectDocuments.filter {
            isWithinDateRange($0.createdAt, invalidDateCount: &invalidDateCount)
        }
        snapshot.quoteItems = snapshot.quoteItems.filter {
            !$0.customerConfirmedDate.storageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                isWithinDateRange($0.customerConfirmedDate, invalidDateCount: &invalidDateCount)
        }
        snapshot.projectDrawings = snapshot.projectDrawings.filter {
            isWithinDateRange($0.importedAt, invalidDateCount: &invalidDateCount)
        }
        snapshot.projectWarehouseMovements = snapshot.projectWarehouseMovements.filter {
            isWithinDateRange($0.date, invalidDateCount: &invalidDateCount)
        }
        snapshot.quickNotes = snapshot.quickNotes.filter {
            isWithinDateRange($0.updatedAt, invalidDateCount: &invalidDateCount)
        }
        return .init(snapshot: snapshot, invalidDateCount: invalidDateCount, filter: self, audit: audit)
    }

    private func filterProjectScope(_ snapshot: inout BackupSnapshot, projectId: UUID?) {
        if let pid = projectId {
            snapshot.materialItems = snapshot.materialItems.filter { $0.projectId == pid }
            snapshot.quoteItems = snapshot.quoteItems.filter { $0.projectId == pid }
            snapshot.laborRecords = snapshot.laborRecords.filter { $0.projectId == pid }
            snapshot.dailyLogs = snapshot.dailyLogs.filter { $0.projectId == pid }
            snapshot.progressTasks = snapshot.progressTasks.filter { $0.projectId == pid }
            snapshot.siteTodos = snapshot.siteTodos.filter { $0.projectId == pid }
            snapshot.projectContacts = snapshot.projectContacts.filter { $0.projectId == pid }
            snapshot.projectFinancialRecords = snapshot.projectFinancialRecords.filter { $0.projectId == pid }
            snapshot.projectDocuments = snapshot.projectDocuments.filter { $0.projectId == pid }
            snapshot.projectDrawings = snapshot.projectDrawings.filter { $0.projectId == pid }
            snapshot.projectWarehouseMovements = snapshot.projectWarehouseMovements.filter { $0.projectId == pid }
            snapshot.quickNotes = snapshot.quickNotes.filter { $0.projectId == pid }
            snapshot.materialSheetDrafts = snapshot.materialSheetDrafts.filter { $0.projectId == pid }
            snapshot.historyRecords = snapshot.historyRecords.filter { $0.projectId == pid }
            snapshot.projects = snapshot.projects.filter { $0.id == pid }
        }
    }

    func isWithinDateRange(_ dateValue: BusinessDateValue, invalidDateCount: inout Int) -> Bool {
        guard !dateValue.isEmpty else { return false }
        guard let isWithin = ExportView.isDate(dateValue, within: filterStart, filterEnd, calendar: calendar) else {
            invalidDateCount += 1
            return false
        }
        return isWithin
    }

    func isOverlappingDateRange(
        startDate: BusinessDateValue,
        endDate: BusinessDateValue,
        invalidDateCount: inout Int
    ) -> Bool {
        guard !startDate.isEmpty, !endDate.isEmpty else { return false }
        guard let itemStart = startDate.date(in: calendar.timeZone),
              let itemEnd = endDate.date(in: calendar.timeZone) else {
            invalidDateCount += 1
            return false
        }
        let lower = calendar.startOfDay(for: min(filterStart, filterEnd))
        let lastDay = calendar.startOfDay(for: max(filterStart, filterEnd))
        guard let upper = calendar.date(byAdding: .day, value: 1, to: lastDay) else { return false }
        return itemStart < upper && itemEnd >= lower
    }
}

extension ExportContentOptions {
    /// Audit entries have no project identity. They are available only for all-project exports.
    func scoped(to projectId: UUID?) -> Self {
        guard projectId != nil else { return self }
        var result = self
        result.includeOperationAuditLogs = false
        result.operationAuditEntries = []
        return result
    }

    var selectedModuleCount: Int {
        [
            includeMaterials, includeQuotes, includeLabor, includeDailyLogs,
            includeProgress, includeTodos, includeProjectFinance, includeProjectDocuments,
            includeProjectContacts, includeProjectDrawings, includeWarehouseMovements,
            includeQuickNotes, includeProjectOverview == true, includeOperationAuditLogs
        ].filter { $0 }.count
    }
}
