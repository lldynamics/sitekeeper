import Foundation
import PDFKit

extension ReportBuilder {
    static func fieldReportContentLines(
        _ report: ProjectFieldReport, title: String, photoCaptions: [UUID: [String]] = [:]
    ) -> [String] {
        var lines = [title, report.projectName, locFormat("报表期间：%@", report.period.displayText),
                     locFormat("生成时间: %@", Formatters.displayNow()), "", loc("期间施工记录")]
        if report.logs.isEmpty { lines.append(loc("本期间没有施工日志。")) }
        for log in report.logs {
            lines.append(log.date.calendarDay(in: report.period.timeZone)?.storageText ?? log.date.storageText)
            appendFieldText(log.content, label: loc("施工内容"), to: &lines)
            appendFieldText(log.safety, label: loc("安全事项"), to: &lines)
            appendFieldText(log.qualityIssue, label: loc("质量问题"), to: &lines)
            appendFieldText(log.rectification, label: loc("整改情况"), to: &lines)
            appendFieldText(log.tomorrowPlan, label: loc("明日计划（日志原文）"), to: &lines)
            if let captions = photoCaptions[log.id] { lines += captions }
            lines.append("")
        }
        lines.append(loc("期间明确完成的待办"))
        if report.completedTodos.isEmpty { lines.append(loc("本期间没有带明确完成日期的已完成待办。")) }
        lines += report.completedTodos.map { "- \($0.completedAt?.calendarDay(in: report.period.timeZone)?.storageText ?? "")  \($0.title)" }
        lines += ["", loc("当前未完成事项"), loc("以下为生成时的当前状态，不代表期间历史状态。")]
        if report.currentOpenTodos.isEmpty { lines.append(loc("当前没有未完成待办。")) }
        lines += report.currentOpenTodos.map { "- \($0.title)  \(loc("计划日期"))：\(fieldReportDate($0.dueDate))" }
        lines += ["", loc("当前进度快照"), loc("进度没有历史快照，无法计算本期间新增或还原期末进度。")]
        if report.currentProgress.isEmpty { lines.append(loc("当前没有进度任务。")) }
        lines += report.currentProgress.map {
            let completion = $0.completion.isFinite ? "\($0.completionPercent)%" : loc("进度待确认")
            return "- \($0.title)  \(completion)"
        }
        if report.excludedUndatedLogCount > 0 || report.excludedUndatedCompletionCount > 0 {
            lines += ["", locFormat("未纳入期间：日期不明日志 %lld 条、完成日期不明待办 %lld 项。",
                                    Int64(report.excludedUndatedLogCount), Int64(report.excludedUndatedCompletionCount))]
        }
        return lines
    }

    static func fieldReportLines(_ report: ProjectFieldReport, title: String, selectedPhotoIDs: Set<String> = []) -> [String] {
        let photoCount = report.photos.filter { selectedPhotoIDs.contains($0.id) }.count
        return fieldReportContentLines(report, title: title)
            + ["", locFormat("已选照片 %lld 张。照片通过独立照片 PDF 预览和分享，不嵌入本正文 PDF。", Int64(photoCount))]
    }

    static func makeFieldReportPDF(_ report: ProjectFieldReport, title: String, selectedPhotoIDs: Set<String> = []) -> Data {
        pdfData(lines: paginatedFieldLines(fieldReportLines(report, title: title, selectedPhotoIDs: selectedPhotoIDs)))
    }

    static func monthlyLedgerLines(_ report: ProjectLedgerMonth, projectName: String, masked: Bool) -> [String] {
        func amount(_ value: MoneyValue?) -> String {
            guard let value else { return loc("cost_basis_unknown") }
            return masked ? AppPrivacyMask.placeholder : fieldReportMoney(value)
        }
        var lines = [loc("month.title"), projectName, locFormat("报表期间：%@", report.period.displayText),
                     loc("month.internal"), locFormat("month.count", Int64(report.recordCount)),
                     locFormat("month.income", amount(report.totals?.income)),
                     locFormat("month.collections", amount(report.totals?.collectionAmount)),
                     locFormat("month.expense", amount(report.totals?.expense)),
                     locFormat("month.material", amount(report.materials)),
                     locFormat("month.labor", amount(report.labor)),
                     locFormat("month.net", amount(report.totals?.balance)), loc("month.rule")]
        if report.undatedCount > 0 { lines.append(locFormat("month.undated", Int64(report.undatedCount))) }
        return lines
    }

    static func monthlyLedgerPDF(_ report: ProjectLedgerMonth, projectName: String) -> Data {
        pdfData(lines: paginatedFieldLines(monthlyLedgerLines(report, projectName: projectName, masked: false)))
    }

    static func customerStatementLines(_ statement: ProjectCustomerStatement, maskedAmount: String? = nil) -> [String] {
        func amount(_ value: MoneyValue) -> String {
            maskedAmount ?? fieldReportMoney(value)
        }
        let source = statement.paidSource == .unresolved ? loc("statement_collection_invalid") : statement.paidSource == .recordedCollections
            ? loc("已收来源：本项目正式收款记录累计。")
            : loc("已收来源：历史手填已收；没有原始收款日期，不计入本期收款。")
        var lines = [loc("客户精简对账单"), statement.projectName,
                     locFormat("报表期间：%@", statement.period.displayText),
                     locFormat("生成时间: %@", Formatters.displayNow()), "",
                     loc("当前合同与累计金额"),
                     loc("累计值为生成时的当前累计，不是所选期间期末余额。"),
                     locFormat("合同金额：%@", amount(statement.contractAmount)),
                     locFormat("当前累计已收：%@", amount(statement.currentCumulativePaid)), source,
                     locFormat("当前合同未收：%@", amount(statement.currentOutstanding)), "",
                     loc("本期正式收款"), locFormat("本期收款合计：%@", amount(statement.periodReceived))]
        if statement.periodReceipts.isEmpty { lines.append(loc("本期间没有正式收款记录。")) }
        lines += statement.periodReceipts.map {
            "- \($0.date.calendarDay(in: statement.period.timeZone)?.storageText ?? "")  \(amount($0.amount))"
        }
        if statement.undatedReceiptCount > 0 {
            lines.append(locFormat("另有 %lld 笔日期不明的正式收款参与当前累计，未计入本期。", Int64(statement.undatedReceiptCount)))
        }
        if !statement.plannedReceipts.isEmpty {
            lines += ["", loc("当前应收分期计划"), loc("计划金额仅为约定，不代表已收款，也不额外计入合同未收。")]
            lines += statement.plannedReceipts.map {
                "- \($0.title)  \(fieldReportDate($0.dueDate))  \(amount($0.amount))"
            }
        }
        lines += ["", loc("请核对项目、期间及金额后，手动分享给客户。")]
        return lines
    }

    static func makeCustomerStatementPDF(_ statement: ProjectCustomerStatement) -> Data {
        pdfData(lines: paginatedFieldLines(customerStatementLines(statement)))
    }

    static func makeFieldReportCombinedPDF(_ report: ProjectFieldReport, title: String, selectedPhotoIDs: Set<String>) throws -> Data {
        try fieldReportWithPhotos(report, selectedPhotoIDs: selectedPhotoIDs, bodyTitle: title)
    }

    static func makeFieldReportPhotosPDF(_ report: ProjectFieldReport, selectedPhotoIDs: Set<String>) throws -> Data {
        try fieldReportWithPhotos(report, selectedPhotoIDs: selectedPhotoIDs, bodyTitle: nil)
    }

    /// Use the same scoped selection, missing-file notices and page checks in both exports.
    private static func fieldReportWithPhotos(
        _ report: ProjectFieldReport, selectedPhotoIDs: Set<String>, bodyTitle: String?
    ) throws -> Data {
        try Task.checkCancellation()
        let selected = report.photos.filter { selectedPhotoIDs.contains($0.id) }
        guard !selected.isEmpty else { throw FieldReportError.incompletePhotoPDF }
        let items = selected.map { item in
            let date = item.date.calendarDay(in: report.period.timeZone).map(BusinessDateValue.day) ?? item.date
            return ReportPhotoItem(date: date, projectName: report.projectName, tag: item.photo.tag.displayName,
                                   note: item.photo.note, fileName: item.photo.fileName)
        }
        let missing = try items.filter {
            try Task.checkCancellation()
            return !PhotoStorage.exists(fileName: $0.fileName)
        }
        let title = loc("施工报表照片附件")
        // Number in selection order, matching the photo cards. The text pages
        // preserve long notes in full even when the card can only fit one line.
        var captions: [UUID: [String]] = [:]
        for (index, item) in selected.enumerated() {
            let label = "#\(index + 1) · \(item.photo.tag.displayName)"
            captions[item.logID, default: []].append(item.photo.note.isEmpty ? label : "\(label) · \(item.photo.note)")
        }
        var cover: [String]
        if let bodyTitle {
            cover = fieldReportContentLines(report, title: bodyTitle, photoCaptions: captions)
            cover += ["", locFormat("report.photos.included", Int64(selected.count))]
        } else {
            cover = [title, report.projectName, locFormat("报表期间：%@", report.period.displayText),
                     locFormat("已选照片 %lld 张，其中缺失文件 %lld 张。", Int64(selected.count), Int64(missing.count)),
                     loc("本文件是独立照片附件。缺失或无法读取的照片显示为空白占位，不能作为已附照片凭证。")]
            cover += report.logs.flatMap { captions[$0.id] ?? [] }
        }
        cover += missing.map { "- \(fieldReportDate($0.date))  \(loc("照片文件缺失"))" }
        let text = pdfData(lines: paginatedFieldLines(cover), trailingPages: photoWallPageCount(for: items.count))
        try Task.checkCancellation()
        let photoData = renderPhotoWallPDF(title: title, items: items, source: .fieldReport(precedingPages: text.pageCount))
        return try mergeFieldReportPhotos(text.data, photoData: photoData, photoCount: selected.count, expectedCoverPages: text.pageCount)
    }

    enum FieldReportError: Error {
        case incompletePhotoPDF
    }

    static func mergeFieldReportPhotos(
        _ coverData: Data,
        photoData: Data,
        photoCount: Int,
        expectedCoverPages: Int? = nil,
        serialize: (PDFDocument) -> Data? = { $0.dataRepresentation() }
    ) throws -> Data {
        try Task.checkCancellation()
        guard photoCount > 0,
              let document = PDFDocument(data: coverData), document.pageCount > 0,
              expectedCoverPages == nil || expectedCoverPages == document.pageCount,
              let photos = PDFDocument(data: photoData),
              photos.pageCount == photoWallPageCount(for: photoCount) else {
            throw FieldReportError.incompletePhotoPDF
        }
        let coverPages = document.pageCount
        let expectedPages = coverPages + photos.pageCount
        // Read from the end so transferring a page cannot shift any unread indexes.
        for index in (0..<photos.pageCount).reversed() {
            try Task.checkCancellation()
            guard let page = photos.page(at: index) else { throw FieldReportError.incompletePhotoPDF }
            document.insert(page, at: coverPages)
        }
        try Task.checkCancellation()
        guard let merged = serialize(document),
              let verified = PDFDocument(data: merged), verified.pageCount == expectedPages else {
            throw FieldReportError.incompletePhotoPDF
        }
        for index in 0..<expectedPages {
            try Task.checkCancellation()
            guard verified.page(at: index) != nil else { throw FieldReportError.incompletePhotoPDF }
        }
        return merged
    }

    static func fieldReportMoney(_ value: MoneyValue) -> String {
        value.isEmpty ? loc("未填写") : money(value)
    }

    static func fieldReportDate(_ value: BusinessDateValue) -> String {
        value.isEmpty ? loc("日期未填写") : value.storageText
    }

    private static func appendFieldText(_ text: String, label: String, to lines: inout [String]) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        lines.append("\(label)：\(text)")
    }

    /// Let the PDF renderer wrap ordinary paragraphs at the page width. Bound
    /// very long records so they can still be paginated between chunks.
    static func paginatedFieldLines(_ lines: [String]) -> [String] {
        lines.flatMap { line in
            line.components(separatedBy: .newlines).flatMap { paragraph -> [String] in
                guard !paragraph.isEmpty else { return [""] }
                var result: [String] = []
                var start = paragraph.startIndex
                while start < paragraph.endIndex {
                    var end = paragraph.index(start, offsetBy: 160, limitedBy: paragraph.endIndex) ?? paragraph.endIndex
                    if end < paragraph.endIndex {
                        let tail = paragraph.index(end, offsetBy: -40)
                        if let space = paragraph[tail..<end].lastIndex(where: { $0.isWhitespace }) {
                            end = paragraph.index(after: space)
                        }
                    }
                    result.append(String(paragraph[start..<end]))
                    start = end
                }
                return result
            }
        }
    }
}
