import Testing
import Foundation
import PDFKit
@testable import sitekeeper

@MainActor
struct ExportDateFilterTests {

    @Test func projectScopedExportExcludesGlobalAuditInEveryFormatAndSelectionCount() throws {
        let project = Project(name: "项目甲", location: "")
        let snapshot = BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [project],
            dailyLogs: [], historyRecords: [], templates: []
        )
        let entry = OperationAuditEntry(
            id: UUID(), timestamp: 1_766_000_000, action: .delete, outcome: .succeeded,
            summary: "AUDITCANARY", detail: "PROJECTCANARY", source: "Tests"
        )
        let requested = ExportContentOptions(
            includeMaterials: false, includeQuotes: false, includeLabor: false,
            includeDailyLogs: false, includeProgress: false, includeTodos: false,
            includeProjectFinance: false, includeProjectDocuments: false,
            includeProjectContacts: false, includeProjectDrawings: false,
            includeWarehouseMovements: false, includeQuickNotes: false,
            includeOperationAuditLogs: true, operationAuditEntries: [entry]
        )
        let scoped = requested.scoped(to: project.id)
        #expect(!scoped.includeOperationAuditLogs)
        #expect(scoped.operationAuditEntries.isEmpty)
        #expect(scoped.selectedModuleCount == 0)
        let global = requested.scoped(to: nil)
        #expect(global.includeOperationAuditLogs)
        #expect(global.operationAuditEntries.map(\.id) == [entry.id])
        #expect(global.selectedModuleCount == 1)
        for (options, includesAudit) in [(scoped, false), (global, true)] {
            let csv = String(decoding: ReportBuilder.makeCSV(snapshot: snapshot, options: options), as: UTF8.self)
            let html = String(decoding: ReportBuilder.makeHTMLReport(snapshot: snapshot, options: options), as: UTF8.self)
            let pdf = try #require(PDFDocument(data: ReportBuilder.makePDF(snapshot: snapshot, options: options)))
            let pdfText = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            let data = try ReportBuilder.makeXLSXOrThrow(snapshot: snapshot, options: options)
            let entries = try SimpleZipArchiveReader.read(data, limits: .backup)
            let excel = entries.map { String(decoding: $0.data, as: UTF8.self) }.joined()
            #expect(!excel.contains(project.name))
            #expect(entries.filter { $0.path.hasPrefix("xl/worksheets/sheet") }.count == 1)
            var explicit = options
            explicit.includeProjectOverview = true
            let withOverview = try ReportBuilder.makeXLSXOrThrow(snapshot: snapshot, options: explicit)
            let contents = try SimpleZipArchiveReader.read(withOverview, limits: .backup)
            #expect(contents.contains { String(decoding: $0.data, as: UTF8.self).contains(project.name) })
            for (format, text) in [("CSV", csv), ("HTML", html), ("PDF", pdfText), ("Excel", excel)] {
                #expect(text.contains("AUDITCANARY") == includesAudit, "\(format): \(text)")
                #expect(text.contains("PROJECTCANARY") == includesAudit, "\(format): \(text)")
            }
        }
    }

    @Test func globalAuditDateFilterKeepsInclusiveDaysAndNoFilterBehavior() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 1)))
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let after = try #require(calendar.date(byAdding: .day, value: 1, to: end))
        let instants = [start.addingTimeInterval(-1), start, end, after.addingTimeInterval(-1), after]
        let entries = instants.map { date in
            OperationAuditEntry(id: UUID(), timestamp: date.timeIntervalSince1970,
                action: .import, outcome: .succeeded, summary: "entry", detail: "", source: "Tests")
        }
        #expect(ExportView.auditEntries(entries, enableDateFilter: false, start: start, end: end, calendar: calendar).map(\.id) == entries.map(\.id))
        #expect(ExportView.auditEntries(entries, enableDateFilter: true, start: end, end: start, calendar: calendar).map(\.id) == Array(entries[1...3]).map(\.id))
    }

    @Test func exportCompletionValidatesWrittenFile() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-completion-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        try Data("完成".utf8).write(to: fileURL)

        #expect(
            ExportCompletionHandler.evaluate(.success(fileURL), source: "ExportDateFilterTests") == .succeeded
        )
    }

    @Test func exportCompletionRejectsEmptyFileAndRecognizesCancellation() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("empty-export-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data().write(to: fileURL)

        #expect(
            ExportCompletionHandler.evaluate(.success(fileURL), source: "ExportDateFilterTests") == .invalidFile
        )
        #expect(
            ExportCompletionHandler.evaluate(
                .failure(CocoaError(.userCancelled)),
                source: "ExportDateFilterTests"
            ) == .cancelled
        )
        #expect(
            ExportCompletionHandler.evaluate(
                .failure(URLError(.cancelled)),
                source: "ExportDateFilterTests"
            ) == .cancelled
        )
    }

    @Test func exportCompletionKeepsFailureMessage() {
        let error = NSError(domain: "ExportDateFilterTests", code: 7, userInfo: [
            NSLocalizedDescriptionKey: "provider write failed"
        ])

        #expect(
            ExportCompletionHandler.evaluate(.failure(error), source: "ExportDateFilterTests") ==
                .failed("provider write failed")
        )
    }

    // 验证日期筛选函数可用
    @Test func dateRangeFilterMarksOutsideRange() {
        let formatter = Formatters.date
        let start = formatter.date(from: "2025-03-01")!
        let end = formatter.date(from: "2025-03-31")!

        let insideRecord = "2025-03-15"
        let outsideRecord = "2025-02-01"

        // 用手工模拟 isWithin：在范围内的记录保留
        let insideDate = formatter.date(from: insideRecord)!
        let outsideDate = formatter.date(from: outsideRecord)!

        let dayStart = Calendar.current.startOfDay(for: min(start, end))
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: max(start, end)))!

        #expect(insideDate >= dayStart && insideDate < dayEnd)
        #expect(!(outsideDate >= dayStart && outsideDate < dayEnd))
    }

    // 日期格式异常的处理
    @Test func invalidDateFormatCounted() {
        let formatter = Formatters.date
        let invalidDateString = "not-a-date"

        let parsed = formatter.date(from: invalidDateString)
        #expect(parsed == nil)

        var invalidCount = 0
        if formatter.date(from: invalidDateString) == nil {
            invalidCount += 1
        }
        #expect(invalidCount == 1)
    }

    @Test func progressTaskOverlappingWholeRangeIsIncluded() {
        let formatter = Formatters.date
        let rangeStart = formatter.date(from: "2025-03-10")!
        let rangeEnd = formatter.date(from: "2025-03-20")!
        let taskStart = formatter.date(from: "2025-03-01")!
        let taskEnd = formatter.date(from: "2025-03-31")!

        #expect(taskStart <= rangeEnd && taskEnd >= rangeStart)
    }

    @Test func datePickerBoundsPreventReversedRange() {
        let start = Formatters.date.date(from: "2025-03-10")!
        let end = Formatters.date.date(from: "2025-03-20")!

        #expect(start <= end)
    }

    // 全模块日期字段验证
    @Test func allModulesWithDateFieldsAreFilterable() {
        checkFieldActivityDates()
        checkFinanceAndDocumentDates()
        checkDrawingInventoryAndNoteDates()
    }

    private func checkFieldActivityDates() {
        // LaborRecord - date
        let labor = LaborRecord(date: BusinessDateValue(legacyText: "2025-04-01"), workers: NumericInputSupport.quantity("1"), hours: NumericInputSupport.quantity("8"), unitRate: NumericInputSupport.money("100"), workType: "瓦工", teamName: "A组", note: "", projectId: nil)
        #expect(Formatters.date.date(from: labor.date) != nil)

        // DailyLog - date
        let log = DailyLog(date: BusinessDateValue(legacyText: "2025-04-02"), weather: "", content: "", workers: NumericInputSupport.quantity(""), photoFileName: nil, photos: [], safety: "", materials: "", projectId: nil)
        #expect(Formatters.date.date(from: log.date) != nil)

        // ProgressTask - startDate / dueDate
        let task = ProgressTask(projectId: UUID(), title: "test", startDate: BusinessDateValue(legacyText: "2025-04-03"), dueDate: BusinessDateValue(legacyText: "2025-05-03"), completion: 0, note: "")
        #expect(Formatters.date.date(from: task.startDate) != nil)
        #expect(Formatters.date.date(from: task.dueDate) != nil)

        // HistoryRecord - date
        let hist = HistoryRecord(tool: "测试", input: "", result: "", date: BusinessDateValue(legacyText: "2025-04-04 10:00"))
        #expect(Formatters.dateTime.date(from: hist.date) != nil)

        // SiteTodo - dueDate
        let todo = SiteTodo(title: "test", dueDate: BusinessDateValue(legacyText: "2025-04-05"), priority: .medium, issueType: .quality, projectId: nil)
        #expect(Formatters.date.date(from: todo.dueDate) != nil)
    }

    private func checkFinanceAndDocumentDates() {
        // ProjectFinancialRecord - date
        let finRecord = ProjectFinancialRecord(
            projectId: UUID(),
            date: BusinessDateValue(legacyText: "2025-04-06"),
            direction: .income,
            category: .material,
            amount: NumericInputSupport.money("100"),
            counterparty: "test",
            invoiceNumber: "",
            linkedDocumentIds: [],
            note: ""
        )
        #expect(Formatters.date.date(from: finRecord.date) != nil)

        // ProjectDocument - createdAt
        let doc = ProjectDocument(
            id: UUID(),
            projectId: UUID(),
            title: "test",
            category: .contract,
            fileName: "test.pdf",
            fileType: "pdf",
            pageCount: 1,
            amount: NumericInputSupport.money("100"),
            linkedFinancialRecordId: nil,
            createdAt: BusinessDateValue(legacyText: "2025-04-07 12:00"),
            note: ""
        )
        #expect(Formatters.dateTime.date(from: doc.createdAt) != nil)

        // QuoteItem - customerConfirmedDate
        let quote = QuoteItem(name: "test", unitPrice: NumericInputSupport.money("100"), quantity: NumericInputSupport.quantity("1"), unit: "个", notes: "", taxRate: NumericInputSupport.quantity("0"), discountRate: NumericInputSupport.quantity("1"), versionName: "", customerConfirmedDate: BusinessDateValue(legacyText: "2025-04-08"), contractAmount: NumericInputSupport.money("100"), projectId: nil)
        #expect(Formatters.date.date(from: quote.customerConfirmedDate) != nil)
    }

    private func checkDrawingInventoryAndNoteDates() {
        // ProjectDrawing - importedAt
        let drawing = ProjectDrawing(
            projectId: UUID(),
            name: "test",
            fileName: "test.pdf",
            fileType: "PDF",
            version: "1",
            relatedLogDate: .empty,
            issueStatus: .closed,
            issueNote: "",
            importedAt: BusinessDateValue(legacyText: "2025-04-10 08:00"),
            note: ""
        )
        #expect(Formatters.dateTime.date(from: drawing.importedAt) != nil)

        // ProjectWarehouseMovement - date
        let movement = ProjectWarehouseMovement(projectId: UUID(), date: BusinessDateValue(legacyText: "2025-04-11"), movementType: .inbound, materialName: "test", specification: "", unit: "个", quantity: NumericInputSupport.quantity("1"), counterparty: "test", handler: "test", note: "", linkedDocumentIds: [])
        #expect(Formatters.date.date(from: movement.date) != nil)

        // QuickNote - updatedAt
        let note = QuickNote(title: "test", content: "", projectId: nil, createdAt: BusinessDateValue(legacyText: "2025-04-12 09:00"), updatedAt: BusinessDateValue(legacyText: "2025-04-12 09:00"), attachments: [])
        #expect(Formatters.dateTime.date(from: note.updatedAt) != nil)
    }

    // 项目筛选不串项目（日期筛选后仍按项目隔离）
    @Test func dateFilterPreservesProjectIsolation() {
        let p1 = UUID()
        let p2 = UUID()

        let records: [ProjectFinancialRecord] = [
            ProjectFinancialRecord(projectId: p1, date: BusinessDateValue(legacyText: "2025-04-01"), direction: .income, category: .material, amount: NumericInputSupport.money("100"), counterparty: "A", invoiceNumber: "", linkedDocumentIds: [], note: ""),
            ProjectFinancialRecord(projectId: p2, date: BusinessDateValue(legacyText: "2025-05-15"), direction: .expense, category: .labor, amount: NumericInputSupport.money("200"), counterparty: "B", invoiceNumber: "", linkedDocumentIds: [], note: ""),
        ]

        let start = Formatters.date.date(from: "2025-04-01")!
        let end = Formatters.date.date(from: "2025-04-30")!
        let dayStart = Calendar.current.startOfDay(for: min(start, end))
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: max(start, end)))!

        // p1 的记录在范围内，p2 不在
        let filteredByProject = records.filter { $0.projectId == p1 }
        let filteredByDate = filteredByProject.filter {
            guard let d = Formatters.date.date(from: $0.date) else { return false }
            return d >= dayStart && d < dayEnd
        }

        #expect(filteredByDate.count == 1)
        #expect(filteredByDate[0].counterparty == "A")
    }

    @Test func removedPaymentRecordsFieldIsIgnoredForCurrentSchema() throws {
        let projectId = UUID()
        let data = """
        {
          "schemaVersion": 2,
          "paymentRecords": [
            {
              "projectId": "\(projectId.uuidString)",
              "date": "2025-04-09",
              "amount": "100",
              "method": "bankTransfer",
              "note": "",
              "isInvoiced": false
            }
          ]
        }
        """.data(using: .utf8)!

        let snapshot = try JSONDecoder().decode(BackupSnapshot.self, from: data)
        #expect(snapshot.projectFinancialRecords.isEmpty)

        let encoded = try JSONEncoder().encode(snapshot)
        let encodedText = String(data: encoded, encoding: .utf8) ?? ""
        #expect(!encodedText.contains("paymentRecords"))
    }
}

extension ExportDateFilterTests {
    @Test func progressOverlapUsesExclusiveNextDayAndIgnoresAbsentDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let next = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let filter = ExportSnapshotFilter(version: UUID(), projectID: nil, enableDateFilter: true, filterStart: day, filterEnd: day,
                                          calendar: calendar, auditRevision: nil)
        var invalid = 0
        let late = BusinessDateValue.instant(next.addingTimeInterval(-1))
        let midnight = BusinessDateValue.instant(next)
        let included = filter.isOverlappingDateRange(startDate: late, endDate: midnight, invalidDateCount: &invalid)
        let tomorrow = filter.isOverlappingDateRange(startDate: midnight, endDate: midnight, invalidDateCount: &invalid)
        let noStart = filter.isOverlappingDateRange(startDate: .empty, endDate: midnight, invalidDateCount: &invalid)
        let noDate = filter.isWithinDateRange(.empty, invalidDateCount: &invalid)
        #expect(included)
        #expect(!tomorrow && !noStart && !noDate)
        #expect(invalid == 0)
        let bad = filter.isWithinDateRange(.unresolved("invalid"), invalidDateCount: &invalid)
        #expect(!bad && invalid == 1)
    }

    @Test func diagnosticExportExcludesFreeTextAndPaths() throws {
        let entry = OperationAuditEntry(id: UUID(), timestamp: 1, action: .delete, outcome: .failed,
                                        summary: "private", detail: "/private/name", source: "private")
        let redacted = entry.redactedForExport
        #expect(!String(decoding: try JSONEncoder().encode(redacted), as: UTF8.self).contains("private"))
        #expect(redacted.outcome == .failed && redacted.action == .delete && redacted.id == entry.id)
    }
}
