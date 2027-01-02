import SwiftUI
import UIKit
import PDFKit

struct ProjectFinancialAttachmentRow: View {
    let document: ProjectDocument
    let isSelected: Bool
    let trailingTitle: String
    var warning: String?
    let onToggleSelection: () -> Void
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleSelection) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.appPrimaryAction : .secondary)
            }
            .buttonStyle(.plain)
            ProjectDocumentPDFThumbnail(document: document)
            VStack(alignment: .leading, spacing: 3) {
                Text(document.title)
                    .font(.callout.weight(.medium))
                Text(metaText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let warning {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(Color.appPrimaryAction)
                }
            }
            Spacer()
            Button(trailingTitle, action: onAction)
                .font(.caption.weight(.semibold))
        }
    }

    private var metaText: String {
        let fileType = document.fileType.isEmpty ? AppLocalization.string("附件") : document.fileType.uppercased()
        let pageText = document.fileType.lowercased() == "pdf" ? String(format: AppLocalization.string(" · %lld 页"), Int64(document.pageCount)) : ""
        return String(format: AppLocalization.string("%@ · %@%@ · %@"), document.category.displayName, fileType, pageText, Formatters.displayDateText(document.createdAt))
    }
}

private struct ProjectDocumentPDFThumbnail: View {
    let document: ProjectDocument
    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: fallbackIcon)
                    .font(.title3)
                    .foregroundStyle(Color.appDoc)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appDocSurfaceSubtle)
            }
        }
        .frame(width: 44, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.appStrokeSeparator, lineWidth: 0.5))
        .task(id: document.fileName) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        thumbnail = nil
        guard let url = try? ProjectDocumentStorage.validatedFileURL(for: document.fileName) else { return }
        let fileType = document.fileType.lowercased()
        let fileName = document.fileName
        let loaded = await StorageThumbnailCache.preview(
            url: url, size: CGSize(width: 88, height: 108), variant: "receipt216", isPDF: fileType == "pdf"
        ) {
            try? await FileIOTaskRunner.run(
                priority: .utility,
                logContext: .init(
                    event: "project.document.thumbnail_decode",
                    source: "ProjectDocumentPDFThumbnail.loadThumbnail",
                    category: .fileStorage,
                    details: ["file_name": fileName]
                )
            ) {
                ImageDownsampleService.downsampledImage(at: url, maxPixelSize: 216)?.cgImage
            }
        }
        guard !Task.isCancelled else { return }
        thumbnail = loaded
    }

    private var fallbackIcon: String {
        switch document.fileType.lowercased() {
        case "jpg", "jpeg", "png", "heic", "webp":
            return "photo"
        case "mov", "mp4", "m4v":
            return "video.fill"
        case "dwg", "dxf":
            return "ruler"
        case "xls", "xlsx", "csv", "numbers":
            return "tablecells"
        case "doc", "docx", "pages":
            return "doc.text"
        default:
            return ProjectDetailFinanceDocumentHelper.documentIcon(document.category)
        }
    }
}
