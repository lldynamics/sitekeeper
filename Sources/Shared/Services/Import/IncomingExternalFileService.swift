import Foundation
import PDFKit
import UIKit

enum IncomingFileKind: String, Equatable, Sendable {
    case cadDrawing
    case pdf
    case image
    case backupArchive
    case other

    var supportedTargets: [IncomingArchiveTarget] {
        switch self {
        case .cadDrawing:
            [.drawing, .quickNote]
        case .pdf:
            [.projectDocument, .drawing, .receiptOCR, .quickNote]
        case .image:
            [.receiptOCR, .projectDocument, .quickNote]
        case .backupArchive:
            []
        case .other:
            [.projectDocument, .quickNote]
        }
    }

    var defaultTarget: IncomingArchiveTarget {
        switch self {
        case .cadDrawing: .drawing
        case .pdf: .projectDocument
        case .image: .receiptOCR
        case .backupArchive: .projectDocument
        case .other: .projectDocument
        }
    }
}

enum IncomingArchiveTarget: String, CaseIterable, Identifiable, Sendable {
    case drawing
    case projectDocument
    case receiptOCR
    case quickNote

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .drawing: AppLocalization.string("incoming_archive_target_drawing")
        case .projectDocument: AppLocalization.string("incoming_archive_target_document")
        case .receiptOCR: AppLocalization.string("incoming_archive_target_receipt_ocr")
        case .quickNote: AppLocalization.string("incoming_archive_target_quick_note")
        }
    }
}

struct StagedIncomingFile: Identifiable, Equatable, Sendable {
    let id: UUID
    let stagedURL: URL
    let originalFileName: String
    let fileExtension: String
    let byteSize: Int
    let kind: IncomingFileKind

    var suggestedTitle: String {
        let base = (originalFileName as NSString).deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? originalFileName : base
    }
}

enum IncomingExternalFileService {
    private static let inboxLock = NSLock()
    private static var stagingRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("IncomingInbox", isDirectory: true)
    }
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff"]
    private static let cadExtensions: Set<String> = ["dwg", "dxf"]

    static func classify(fileExtension rawExt: String) -> IncomingFileKind {
        let ext = rawExt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cadExtensions.contains(ext) { return .cadDrawing }
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if ext == "zip" || ext == "skbackup" { return .backupArchive }
        return .other
    }

    static func stageIncomingFile(
        from sourceURL: URL,
        stagingDirectory: URL? = nil,
        maximumBytes: Int? = nil,
        documentsDirectory: URL? = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    ) throws -> StagedIncomingFile {
        inboxLock.lock()
        defer { inboxLock.unlock() }
        let hasScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasScope { sourceURL.stopAccessingSecurityScopedResource() }
        }
        let originalName = sourceURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeOriginal = originalName.isEmpty ? "incoming.dat" : originalName
        let ext = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kind = classify(fileExtension: ext)
        let limit = maximumBytes ?? (kind == .backupArchive ? BackupArchiveLimits.maximumSourceBytes : TransferLimitPolicy.maxImportBytes)
        let root = stagingDirectory ?? stagingRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try requireDirectory(root)
        let id = UUID()
        let stagedExtension = kind == .backupArchive ? "zip" : ext
        let stagedName = stagedExtension.isEmpty ? id.uuidString : "\(id.uuidString).\(stagedExtension)"
        let targetURL = root.appendingPathComponent(stagedName)
        let bytes = try FileOps.copyImportedFile(from: sourceURL, to: targetURL, maximumBytes: limit)
        BackupArchiveSecurity.applyDataProtection(to: targetURL)
        if let inbox = documentsDirectory?.appendingPathComponent("Inbox", isDirectory: true),
           sourceURL.deletingLastPathComponent().standardizedFileURL.path == inbox.standardizedFileURL.path,
           (try? requireDirectory(inbox)) != nil,
           (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.type] as? FileAttributeType) == .typeRegular {
            // iOS owns the containing directory. Only remove its direct copy;
            // provider URLs and originals outside the app must remain untouched.
            _ = try? FileOps.removeIfExists(at: sourceURL, context: inboxContext)
        }
        return StagedIncomingFile(
            id: id,
            stagedURL: targetURL,
            originalFileName: safeOriginal,
            fileExtension: ext,
            byteSize: bytes,
            kind: kind
        )
    }

    private static let inboxContext = FileOps.Context(
        event: "incoming_file.inbox_cleanup", category: .fileStorage, source: "IncomingExternalFileService"
    )

    private static func requireDirectory(_ root: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw FileStorageError.unsafeAttachmentPath(root.lastPathComponent)
        }
    }

    static func clearInboxes(documentsDirectory: URL, stagingDirectory: URL? = nil) throws {
        inboxLock.lock()
        defer { inboxLock.unlock() }
        let manager = FileManager.default
        for root in [documentsDirectory.appendingPathComponent("Inbox", isDirectory: true), stagingDirectory ?? stagingRoot] {
            do {
                try requireDirectory(root)
            } catch CocoaError.fileReadNoSuchFile {
                continue
            }
            for url in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                try FileOps.removeIfExists(at: url, context: inboxContext)
            }
            guard try manager.contentsOfDirectory(atPath: root.path).isEmpty else {
                throw FileStorageError.deleteFailed(root.lastPathComponent)
            }
        }
    }

    static func cleanupStagedFile(_ file: StagedIncomingFile) {
        _ = try? FileOps.removeIfExists(
            at: file.stagedURL,
            strategy: .permanent,
            context: .init(
                event: "incoming_file.staging_cleanup",
                category: .fileStorage,
                source: "IncomingExternalFileService"
            )
        )
    }

    struct Request: Sendable {
        let target: IncomingArchiveTarget
        let projectID: UUID?
        let title: String
        let category: ProjectDocumentCategory
        let note: String
        var expense: ProjectFinancialRecord?

        func warnings(in records: [ProjectFinancialRecord]) -> [ProjectFinancialDuplicateWarning] {
            guard target == .receiptOCR, let expense else { return [] }
            return ProjectFinancialDuplicateDetector.warnings(for: expense, in: records)
        }
    }

    private enum Prepared: Sendable {
        case note(QuickNote)
        case drawing(ProjectDrawing)
        case document(ProjectDocument, ProjectFinancialRecord?)

        func discard() {
            switch self {
            case .note(let value):
                DataStoreDeferredFileCleanup.quickNoteAttachments(value.attachments, summary: "incoming.cancel")?.perform()
            case .drawing(let value):
                DataStoreDeferredFileCleanup.drawingFiles([value.fileName], summary: "incoming.cancel")?.perform()
            case .document(let value, _):
                DataStoreDeferredFileCleanup.projectDocumentFiles([value.fileName], summary: "incoming.cancel")?.perform()
            }
        }
    }

    static func receipt(projectID: UUID, amount: String, date: String, party: String, invoice: String, note: String) -> ProjectFinancialRecord? {
        guard NumericInputSupport.validateCurrency(amount).isValid else { return nil }
        let parsed = BusinessDateValue(legacyText: date.trimmingCharacters(in: .whitespacesAndNewlines))
        let money = NumericInputSupport.money(NumericInputSupport.normalizedStorageText(amount, kind: .amount))
        guard money.isPositive, parsed.calendarDay() != nil else { return nil }
        let invoice = invoice.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProjectFinancialRecord(projectId: projectID, date: parsed, direction: .expense,
                                      category: invoice.isEmpty ? .receipt : .invoice, amount: money,
                                      counterparty: party.trimmingCharacters(in: .whitespacesAndNewlines),
                                      invoiceNumber: invoice, note: note)
    }

    private static func prepare(_ file: StagedIncomingFile, request: Request) throws -> Prepared {
        let title = request.title.isEmpty ? file.suggestedTitle : request.title
        if request.target == .quickNote {
            let copied = try QuickNoteAttachmentStorage.importFileOrThrow(from: file.stagedURL)
            let kind: QuickNoteAttachmentKind = switch file.kind {
            case .image: .photo
            case .cadDrawing: .drawing
            default: .file
            }
            let attachment = QuickNoteAttachment(kind: kind, fileName: copied.fileName, originalName: file.originalFileName)
            return .note(QuickNote(title: title, content: request.note, projectId: request.projectID, attachments: [attachment]))
        }
        guard let id = request.projectID else { throw CocoaError(.fileReadCorruptFile) }
        if request.target == .drawing {
            var drawing = try DrawingStorage.saveImportedFileOrThrow(from: file.stagedURL, projectId: id)
            drawing.name = title
            drawing.note = request.note
            return .drawing(drawing)
        }
        var expense = request.target == .receiptOCR ? request.expense : nil
        guard request.target != .receiptOCR || (expense?.projectId == id && expense?.amount.isPositive == true) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let ext = file.fileExtension.isEmpty ? "dat" : file.fileExtension
        let pages = ext == "pdf" ? max(1, PDFDocument(url: file.stagedURL)?.pageCount ?? 1) : 1
        let savedName = try ProjectDocumentStorage.saveImportedFileOrThrow(from: file.stagedURL, projectId: id, fileExtension: ext)
        let document = ProjectDocument(projectId: id, title: title, category: expense == nil ? request.category : .receipt,
                                       fileName: savedName, fileType: ext, pageCount: pages, amount: expense?.amount ?? .empty,
                                       linkedFinancialRecordId: expense?.id, note: request.note)
        expense?.linkedDocumentIds = [document.id]
        return .document(document, expense)
    }

    @MainActor
    static func archive(_ file: StagedIncomingFile, request: Request, approvedDuplicates: Set<UUID>, store: DataStore) async throws {
        try store.requireMaintenanceAllowed()
        let epoch = store.persistenceEpoch
        let prepared = try await Task.detached(priority: .userInitiated) { try prepare(file, request: request) }.value
        var committed = false
        defer { if !committed { prepared.discard() } }
        try Task.checkCancellation()
        try store.requireMaintenanceAllowed()
        guard epoch == store.persistenceEpoch,
              request.projectID.map({ id in store.projects.contains { $0.id == id } }) ?? true,
              request.warnings(in: store.projectFinancialRecords).allSatisfy({ approvedDuplicates.contains($0.id) }) else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("数据已变化，请重新核对归档信息。"))
        }
        switch prepared {
        case .note(let note):
            store.appendQuickNote(note)
        case .drawing(var drawing):
            var drawings = store.projectDrawings
            let key = ProjectDetailDrawingHelper.normalizedDrawingNameKey(drawing.name)
            let indices = drawings.indices.filter {
                drawings[$0].projectId == drawing.projectId && ProjectDetailDrawingHelper.normalizedDrawingNameKey(drawings[$0].name) == key
            }
            guard let resolved = ProjectDetailDrawingHelper.resolvedImportMetadata(
                for: drawing, in: indices.map { drawings[$0] }, strategy: .createNewVersion
            ) else {
                throw DataStore.PersistenceBlockedError(message: AppLocalization.string("图纸版本号已达到上限，无法创建新版本。"))
            }
            drawing.version = resolved.version
            for index in indices { drawings[index].isCurrentVersion = false }
            store.replaceProjectDrawings(drawings + [drawing])
        case .document(let document, let expense):
            store.appendProjectDocument(document)
            if let expense { store.appendProjectFinancialRecord(expense) }
        }
        committed = true
        store.scheduleSave()
    }
}
