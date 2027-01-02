import Foundation
import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

extension ProjectDetailFinanceDocumentActions {
    @MainActor
    private static func canAttachImport(_ file: String, project: UUID, record: UUID?, store: DataStore) -> Bool {
        let valid = record.map { id in
            store.projectFinancialRecords.contains { $0.id == id && $0.projectId == project }
        } ?? true
        guard !Task.isCancelled, valid, store.canEditBusinessData, store.projects.contains(where: { $0.id == project }) else {
            let live = Set(store.projectDocuments.map(\.fileName))
            DataStoreDeferredFileCleanup.projectDocumentFiles(
                [file].excludingFileAliases(in: live), summary: "project.abandonedImport"
            )?.perform()
            return false
        }
        return true
    }

    @MainActor
    static func saveScannedDocument(
        target: ProjectScanTarget,
        data: Data,
        pageCount: Int,
        projectId: UUID,
        store: DataStore
    ) async -> String? {
        let fileName: String
        do {
            fileName = try await FileIOTaskRunner.run {
                try ProjectDocumentStorage.savePDFOrThrow(data: data, projectId: projectId)
            }
            guard canAttachImport(fileName, project: projectId, record: target.linkedFinancialRecordId, store: store) else {
                return AppLocalization.string("操作失败")
            }
        } catch {
            return String(format: AppLocalization.string("import.scanSaveFailed"), error.localizedDescription)
        }
        appendProjectDocument(fileName: fileName, pageCount: pageCount, target: target, projectId: projectId, store: store)
        return nil
    }

    @MainActor
    static func previewURL(for document: ProjectDocument) -> ProjectDetailActionResult<URL> {
        let url = ProjectDocumentStorage.fileURL(for: document.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure(AppLocalization.string("import.documentMissing"))
        }
        return .success(url)
    }

    @MainActor
    static func importProjectDocuments(
        _ urls: [URL],
        projectId: UUID,
        linkedFinancialRecordId: UUID? = nil,
        ledgerSettings: ProjectDocumentImportLedgerSettings? = nil,
        store: DataStore
    ) async -> [String] {
        guard !urls.isEmpty else { return [] }
        guard urls.count <= ImportLimitPolicy.maximumBatchMembers else {
            return [AppLocalization.string("文件数量过多")]
        }
        var failures: [String] = []
        var remaining = ImportLimitPolicy.maximumBatchBytes
        for url in urls {
            if Task.isCancelled { break }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasAccess { url.stopAccessingSecurityScopedResource() }
            }
            let (fileType, category) = importMetadata(for: url, linkedFinancialRecordId: linkedFinancialRecordId)
            let maxBytes = min(remaining, maxImportedDocumentBytes)
            guard maxBytes > 0 else {
                failures.append(AppLocalization.string("本次导入已达到容量上限。"))
                break
            }
            let fileName: String
            let pageCount: Int
            do {
                let imported = try await FileIOTaskRunner.run {
                    let result = try ProjectDocumentStorage.saveImportedFileOrThrow(
                        from: url, projectId: projectId, fileExtension: fileType, maximumBytes: maxBytes
                    )
                    let pages = fileType == "pdf" ? ProjectDetailFinanceDocumentHelper.pdfPageCount(
                        at: ProjectDocumentStorage.fileURL(for: result.name)
                    ) : 1
                    return (result.name, result.bytes, pages)
                }
                fileName = imported.0
                remaining -= imported.1
                pageCount = imported.2
                guard canAttachImport(fileName, project: projectId, record: linkedFinancialRecordId, store: store) else {
                    failures.append(AppLocalization.string("操作失败"))
                    break
                }
            } catch {
                failures.append(String(format: AppLocalization.string("%@（%@）"), url.lastPathComponent, error.localizedDescription))
                continue
            }
            appendImportedDocument(
                from: url, fileName: fileName, fileType: fileType, pageCount: pageCount,
                projectId: projectId, linkedFinancialRecordId: linkedFinancialRecordId, category: category,
                ledgerSettings: ledgerSettings, store: store
            )
        }
        return failures
    }

    @MainActor
    private static func importMetadata(
        for url: URL, linkedFinancialRecordId: UUID?
    ) -> (String, ProjectDocumentCategory) {
        let ext = url.pathExtension.lowercased()
        let sourceType = documentSourceType(for: ext)
        let fileType: String
        let category: ProjectDocumentCategory
        switch sourceType {
        case "pdf":
            fileType = "pdf"
            category = linkedFinancialRecordId == nil ? .constructionRecord : .invoice
        case "image":
            fileType = ext.isEmpty ? "jpg" : ext
            category = linkedFinancialRecordId == nil ? .constructionRecord : .receipt
        default:
            fileType = ext.isEmpty ? "dat" : ext
            category = .other
        }
        return (fileType, category)
    }

    @MainActor
    private static func appendImportedDocument(
        from url: URL, fileName: String, fileType: String, pageCount: Int,
        projectId: UUID, linkedFinancialRecordId: UUID?, category: ProjectDocumentCategory,
        ledgerSettings: ProjectDocumentImportLedgerSettings?, store: DataStore
    ) {
        let resolvedSettings = (ledgerSettings ?? ProjectDocumentImportLedgerSettings(category: category)).normalized
        appendProjectDocument(
            fileName: fileName,
            pageCount: pageCount,
            target: ProjectScanTarget(
                title: url.deletingPathExtension().lastPathComponent,
                category: resolvedSettings.category,
                amount: .empty,
                linkedFinancialRecordId: linkedFinancialRecordId,
                linkedConstructionMethodIDs: [],
                submissionStatus: resolvedSettings.submissionStatus,
                responsiblePerson: resolvedSettings.responsiblePerson,
                formedAt: resolvedSettings.formedAt,
                workSection: resolvedSettings.workSection,
                note: AppLocalization.string("来源: 文件导入")
            ),
            projectId: projectId,
            store: store,
            fileType: fileType
        )
    }

    @MainActor
    static func importAttachmentDocumentData(
        _ data: Data,
        fileExtension: String,
        title: String,
        category: ProjectDocumentCategory = .other,
        note: String,
        projectId: UUID,
        linkedFinancialRecordId: UUID?,
        store: DataStore
    ) -> ProjectDetailActionResult<ProjectDocument> {
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fileName: String
        do {
            fileName = try ProjectDocumentStorage.saveDataOrThrow(data: data, projectId: projectId, fileExtension: ext.isEmpty ? "dat" : ext)
        } catch {
            return .failure(String(format: AppLocalization.string("import.attachmentSaveFailed"), error.localizedDescription))
        }
        let document = appendProjectDocument(
            fileName: fileName,
            pageCount: 1,
            target: ProjectScanTarget(
                title: title,
                category: category,
                amount: .empty,
                linkedFinancialRecordId: linkedFinancialRecordId,
                linkedConstructionMethodIDs: [],
                note: note
            ),
            projectId: projectId,
            store: store,
            fileType: ext.isEmpty ? "dat" : ext
        )
        return .success(document)
    }

    static func image(from item: PhotosPickerItem) async -> ProjectDetailActionResult<UIImage> {
        guard let image = await ImageDownsampleService.pickerImage(item) else {
            return .failure(AppLocalization.string("import.photoReadFailed"))
        }
        return .success(image)
    }

    @MainActor
    static func importCapturedImage(
        _ image: UIImage,
        title: String? = nil,
        createdAt: String = Formatters.now(),
        category: ProjectDocumentCategory = .receipt,
        note: String,
        projectId: UUID,
        linkedFinancialRecordId: UUID? = nil,
        store: DataStore
    ) -> String? {
        guard let imageData = ProjectDetailFinanceDocumentHelper.compressedJPEGData(from: image) else {
            return String(format: AppLocalization.string("quick_note_media_image_save_failed_error_format"), AppLocalization.string("图片编码失败。"))
        }
        let fileName: String
        do {
            fileName = try ProjectDocumentStorage.saveDataOrThrow(data: imageData, projectId: projectId, fileExtension: "jpg")
        } catch {
            return String(format: AppLocalization.string("quick_note_media_image_save_failed_error_format"), error.localizedDescription)
        }
        appendProjectDocument(
            fileName: fileName,
            pageCount: 1,
            target: ProjectScanTarget(
                title: title ?? String(format: AppLocalization.string("import.photoTitle"), Formatters.date.string(from: Date())),
                category: category,
                amount: .empty,
                linkedFinancialRecordId: linkedFinancialRecordId,
                linkedConstructionMethodIDs: [],
                note: note
            ),
            projectId: projectId,
            createdAt: createdAt,
            store: store,
            fileType: "jpg"
        )
        return nil
    }

    private static func documentSourceType(for ext: String) -> String {
        if ext == "pdf" { return "pdf" }
        if let type = UTType(filenameExtension: ext),
           type.conforms(to: .image) {
            return "image"
        }
        return "file"
    }
}
