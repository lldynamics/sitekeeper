import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ProjectDocumentDeliveryInspectionExportFormat {
    case pdf
    case csv

    var contentType: UTType {
        switch self {
        case .pdf:
            return .pdf
        case .csv:
            return .commaSeparatedText
        }
    }

    var fileExtension: String {
        switch self {
        case .pdf:
            return "pdf"
        case .csv:
            return "csv"
        }
    }

    var defaultFileName: String {
        String(format: AppLocalization.string("project.deliveryInspection.export.filename.format"), Formatters.date.string(from: Date()), fileExtension)
    }
}

@MainActor
enum ProjectDocumentDeliveryInspectionExport {
    static func makePayload(
        for inspections: [ProjectDocumentDeliveryInspection],
        format: ProjectDocumentDeliveryInspectionExportFormat
    ) -> ExportPayload {
        let data: Data
        switch format {
        case .pdf:
            data = pdfData(for: inspections)
        case .csv:
            data = csvData(for: inspections)
        }

        return ExportPayload(
            data: data,
            contentType: format.contentType,
            defaultFilename: format.defaultFileName
        )
    }

    static func csvData(for inspections: [ProjectDocumentDeliveryInspection]) -> Data {
        let header = [
            AppLocalization.string("project.deliveryInspection.export.csv.project"),
            AppLocalization.string("project.deliveryInspection.export.csv.issueType"),
            AppLocalization.string("project.deliveryInspection.export.csv.item"),
            AppLocalization.string("project.deliveryInspection.export.csv.status"),
            AppLocalization.string("project.deliveryInspection.export.csv.detail")
        ]
        let lines = [csvLine(header)] + inspections.flatMap(rows).map { row in
            csvLine([row.projectName, row.issueTitle, row.itemTitle, row.status, row.detail])
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\n")).utf8)
    }

    static func pdfData(for inspections: [ProjectDocumentDeliveryInspection]) -> Data {
        let pageBounds = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let margin: CGFloat = 36
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let issueProjects = inspections.filter { !$0.isReadyForDelivery }.count
        let issueCount = inspections.reduce(0) { $0 + $1.issueDetailCount }

        return renderer.pdfData { context in
            context.beginPage()
            var cursor = PDFCursor(context: context, pageBounds: pageBounds, margin: margin, y: margin)

            cursor.draw(AppLocalization.string("project.deliveryInspection.export.pdf.title"), font: .boldSystemFont(ofSize: 22), spacingAfter: 10)
            cursor.draw(
                String(
                    format: AppLocalization.string("project.deliveryInspection.export.pdf.summary.format"),
                    Formatters.displayNow(),
                    Int64(inspections.count),
                    Int64(issueProjects),
                    Int64(issueCount)
                ),
                font: .systemFont(ofSize: 10),
                color: .darkGray,
                spacingAfter: 14
            )

            for inspection in inspections {
                cursor.draw(
                    inspection.project.name,
                    font: .boldSystemFont(ofSize: 14),
                    color: inspection.isReadyForDelivery ? .systemGreen : .black,
                    spacingAfter: 4
                )
                for row in rows(for: inspection) {
                    let line = "\(row.issueTitle) · \(row.itemTitle) · \(row.status)"
                    cursor.draw(line, font: .systemFont(ofSize: 11), indent: 12, spacingAfter: 3)
                    if !row.detail.isEmpty {
                        cursor.draw(row.detail, font: .systemFont(ofSize: 9), color: .darkGray, indent: 24, spacingAfter: 5)
                    }
                }
                cursor.y += 8
            }
        }
    }

    @MainActor
    private struct PDFCursor {
        let context: UIGraphicsPDFRendererContext
        let pageBounds: CGRect
        let margin: CGFloat
        var y: CGFloat

        mutating func draw(
            _ text: String,
            font: UIFont,
            color: UIColor = .black,
            indent: CGFloat = 0,
            spacingAfter: CGFloat = 6
        ) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
            let width = pageBounds.width - margin * 2 - indent
            let rect = text.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes,
                context: nil
            ).integral
            if y + rect.height > pageBounds.height - margin {
                context.beginPage()
                y = margin
            }
            text.draw(
                with: CGRect(x: margin + indent, y: y, width: width, height: rect.height),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes,
                context: nil
            )
            y += rect.height + spacingAfter
        }
    }

    private static func rows(for inspection: ProjectDocumentDeliveryInspection) -> [ProjectDocumentDeliveryInspectionExportRow] {
        var rows = missingRows(for: inspection)

        for document in inspection.returnedDocuments {
            rows.append(documentRow(
                inspection: inspection,
                document: document,
                kind: .returnedDocuments,
                status: document.submissionStatus.displayName,
                detail: AppLocalization.string("project.deliveryInspection.export.detail.returnedDocument")
            ))
        }

        for document in inspection.unarchivedDocuments {
            rows.append(documentRow(
                inspection: inspection,
                document: document,
                kind: .unarchivedDocuments,
                status: document.submissionStatus.displayName,
                detail: AppLocalization.string("project.deliveryInspection.export.detail.unarchivedDocument")
            ))
        }

        for document in inspection.missingResponsibleDocuments {
            rows.append(documentRow(
                inspection: inspection,
                document: document,
                kind: .missingResponsiblePerson,
                status: AppLocalization.string("project.deliveryInspection.export.status.missingResponsiblePerson"),
                detail: AppLocalization.string("project.deliveryInspection.export.detail.missingResponsiblePerson")
            ))
        }

        for document in inspection.missingFormedDateDocuments {
            rows.append(documentRow(
                inspection: inspection,
                document: document,
                kind: .missingFormedDate,
                status: AppLocalization.string("project.deliveryInspection.export.status.missingFormedDate"),
                detail: AppLocalization.string("project.deliveryInspection.export.detail.missingFormedDate")
            ))
        }

        if rows.isEmpty {
            rows.append(ProjectDocumentDeliveryInspectionExportRow(
                projectName: inspection.project.name,
                issueTitle: AppLocalization.string("project.deliveryInspection.export.issue.passed"),
                itemTitle: "-",
                status: AppLocalization.string("project.deliveryInspection.export.status.passed"),
                detail: AppLocalization.string("project.deliveryInspection.export.detail.passed")
            ))
        }

        return rows
    }

    private static func missingRows(for inspection: ProjectDocumentDeliveryInspection) -> [ProjectDocumentDeliveryInspectionExportRow] {
        var rows: [ProjectDocumentDeliveryInspectionExportRow] = []

        for category in inspection.missingCategories {
            rows.append(ProjectDocumentDeliveryInspectionExportRow(
                projectName: inspection.project.name,
                issueTitle: ProjectDocumentDeliveryInspectionIssueKind.missingCategories.title,
                itemTitle: category.displayName,
                status: AppLocalization.string("project.deliveryInspection.export.status.missingCategory"),
                detail: AppLocalization.string("project.deliveryInspection.export.detail.missingCategory")
            ))
        }

        for missingFile in inspection.missingFiles {
            rows.append(ProjectDocumentDeliveryInspectionExportRow(
                projectName: inspection.project.name,
                issueTitle: ProjectDocumentDeliveryInspectionIssueKind.missingFiles.title,
                itemTitle: missingFile,
                status: AppLocalization.string("project.deliveryInspection.export.status.missingFile"),
                detail: AppLocalization.string("project.deliveryInspection.export.detail.missingFile")
            ))
        }
        return rows
    }

    private static func documentRow(
        inspection: ProjectDocumentDeliveryInspection,
        document: ProjectDocument,
        kind: ProjectDocumentDeliveryInspectionIssueKind,
        status: String,
        detail: String
    ) -> ProjectDocumentDeliveryInspectionExportRow {
        let ledgerDetail = ProjectDocumentDeliveryInspection.documentLedgerDetail(document)
        return ProjectDocumentDeliveryInspectionExportRow(
            projectName: inspection.project.name,
            issueTitle: kind.title,
            itemTitle: ProjectDocumentDeliveryInspection.documentDisplayName(document),
            status: status,
            detail: ledgerDetail.isEmpty ? detail : "\(detail) \(ledgerDetail)"
        )
    }

    private static func csvLine(_ fields: [String]) -> String {
        fields.map { field in
            let escaped = ReportBuilder.spreadsheetText(field)
                .replacingOccurrences(of: "\"", with: "\"\"")
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            return "\"\(escaped)\""
        }
        .joined(separator: ",")
    }
}

private struct ProjectDocumentDeliveryInspectionExportRow {
    let projectName: String
    let issueTitle: String
    let itemTitle: String
    let status: String
    let detail: String
}
