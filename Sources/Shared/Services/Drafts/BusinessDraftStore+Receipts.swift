import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only this small descriptor goes in draft.json. The original is an immutable,
/// protected file in the same draft directory, independent of the file provider.
struct DraftReceipt: Codable, Equatable, Sendable {
    let id: UUID
    let fileType: String
    let pageCount: Int
    let bytes: Int
    let sha256: String
    var archive = true

    enum Source: Sendable {
        case scan(Data)
        case file(URL)
    }

    static func fileURL(for id: UUID, fileType: String, in directory: URL) throws -> URL {
        guard fileType == "pdf" || UTType(filenameExtension: fileType)?.conforms(to: .image) == true else {
            throw FileStorageError.unsupportedFileType(fileType)
        }
        return try AttachmentStoragePath.fileURL(for: "receipt-\(id.uuidString).\(fileType)", in: directory)
    }
}

extension BusinessDraftStore {
    func receiptURL(_ original: DraftReceipt, key: Key) throws -> URL {
        try DraftReceipt.fileURL(for: original.id, fileType: original.fileType, in: root.appendingPathComponent(key.fileName))
    }

    func stageReceipt(_ source: DraftReceipt.Source, key: Key) async throws -> DraftReceipt {
        let id = UUID()
        beginReceiptStage(id: id, key: key)
        defer { endReceiptStage(id: id) }
        return try await FileIOTaskRunner.run(priority: .userInitiated) {
            let type: String
            let bytes: Int
            var scopedURL: URL?
            let maximum = ImportLimitPolicy.maxImportBytes
            defer { scopedURL?.stopAccessingSecurityScopedResource() }
            switch source {
            case .scan(let data):
                type = "pdf"
                bytes = data.count
                scopedURL = nil
            case .file(let url):
                scopedURL = url.startAccessingSecurityScopedResource() ? url : nil
                type = url.pathExtension.lowercased()
                guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
                bytes = values.fileSize ?? 0
            }
            guard bytes > 0 else {
                throw DataStore.PersistenceBlockedError(message: AppLocalization.string("ocr_size_unavailable"))
            }
            guard bytes <= maximum else {
                throw DataStore.PersistenceBlockedError(message: ImportLimitPolicy.fileTooLargeMessage(
                    fileName: AppLocalization.string("票据"), size: bytes))
            }
            let target = try DraftReceipt.fileURL(for: id, fileType: type, in: FileManager.default.temporaryDirectory)
            do {
                switch source {
                case .scan(let data):
                    try data.write(to: target, options: .atomic)
                    BackupArchiveSecurity.applyDataProtection(to: target)
                case .file(let url):
                    let copied = try FileOps.copyImportedFile(from: url, to: target, maximumBytes: maximum)
                    guard copied == bytes else { throw CocoaError(.fileReadCorruptFile) }
                }
                try Task.checkCancellation()
                let pageCount = try Self.pageCount(at: target, type: type)
                let receipt = DraftReceipt(id: id, fileType: type, pageCount: pageCount, bytes: bytes,
                                           sha256: try BackupArchiveSecurity.sha256Hex(of: target))
                try publishReceipt(receipt, key: key, from: target)
                return receipt
            } catch {
                _ = try? FileOps.removeIfExists(at: target, context: .init(event: "receipt_draft.stage_failed", category: .fileStorage, source: "BusinessDraftStore"))
                throw error
            }
        }
    }

    private static func pageCount(at target: URL, type: String) throws -> Int {
        if type == "pdf" {
            guard let pdf = CGPDFDocument(target as CFURL), pdf.numberOfPages > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return pdf.numberOfPages
        } else {
            guard let image = CGImageSourceCreateWithURL(target as CFURL, nil), CGImageSourceGetCount(image) > 0 else {
                throw FileStorageError.invalidImageData
            }
            return 1
        }
    }

    func discardReceipt(_ original: DraftReceipt, key: Key) {
        guard let url = try? receiptURL(original, key: key) else { return }
        _ = try? FileOps.removeIfExists(at: url, context: .init(event: "receipt_draft.replace", category: .fileStorage, source: "BusinessDraftStore"))
    }

    /// Stage the final copy before mutating either collection. Recheck identity
    /// after I/O and flush the document and both links with the record once.
    @MainActor
    func commitWithReceipt(
        _ proposed: ProjectFinancialRecord, original: DraftReceipt,
        editingBase: Data? = nil, in store: DataStore,
        persist: (() async throws -> Void)? = nil
    ) async throws -> ProjectFinancialRecord {
        let key: Key = editingBase == nil ? .finance(projectID: proposed.projectId) : .financeEdit(proposed.id)
        let source = try receiptURL(original, key: key)
        let conflict = DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
        try validateReceipt(proposed, original: original, editingBase: editingBase, store: store, conflict: conflict)
        let copy = try await FileIOTaskRunner.run {
            guard original.bytes > 0, QuickNoteAttachmentStorage.fileSize(at: source) == original.bytes else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try ProjectDocumentStorage.saveImportedFileOrThrow(
                from: source, projectId: proposed.projectId, fileExtension: original.fileType,
                maximumBytes: min(original.bytes, ImportLimitPolicy.maxImportBytes))
        }
        var committed = false
        defer {
            if !committed && !store.projectDocuments.contains(where: { $0.fileName == copy.name }) {
                DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles([copy.name])
            }
        }
        guard copy.bytes == original.bytes else { throw CocoaError(.fileReadCorruptFile) }
        // Verify the actual archived file, including same-length changes to a recovered draft.
        let checksum = try await FileIOTaskRunner.run {
            try BackupArchiveSecurity.sha256Hex(of: ProjectDocumentStorage.validatedFileURL(for: copy.name))
        }
        guard checksum == original.sha256 else { throw CocoaError(.fileReadCorruptFile) }
        try validateReceipt(proposed, original: original, editingBase: editingBase, store: store, conflict: conflict)
        let previous = store.projectFinancialRecords.first { $0.id == proposed.id }
        let document = receiptDocument(original, record: proposed, fileName: copy.name)
        var linked = proposed
        if !linked.linkedDocumentIds.contains(document.id) { linked.linkedDocumentIds.append(document.id) }
        if previous != nil {
            guard store.updateProjectFinancialRecord(linked) else { throw conflict }
        } else {
            store.appendProjectFinancialRecord(linked)
        }
        store.appendProjectDocument(document)
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
            committed = true
        } catch {
            rollbackReceipt(document, linked: linked, previous: previous, store: store)
            throw error
        }
        try discard(key: key)
        return linked
    }

    @MainActor
    private func validateReceipt(
        _ proposed: ProjectFinancialRecord, original: DraftReceipt, editingBase: Data?,
        store: DataStore, conflict: DataStore.PersistenceBlockedError
    ) throws {
        try store.requireBusinessWritesAllowed()
        guard original.archive, store.projects.contains(where: { $0.id == proposed.projectId }),
              !store.projectDocuments.contains(where: { $0.id == original.id }) else { throw conflict }
        if let previous = store.projectFinancialRecords.first(where: { $0.id == proposed.id }) {
            guard let editingBase, previous.projectId == proposed.projectId,
                  Self.fingerprint(previous) == editingBase else { throw conflict }
        } else if editingBase != nil { throw conflict }
        try ProjectPaymentMetrics.validateAllocation(proposed, projects: store.projects, records: store.projectFinancialRecords)
    }

    @MainActor
    private func receiptDocument(
        _ original: DraftReceipt, record proposed: ProjectFinancialRecord, fileName: String
    ) -> ProjectDocument {
        let category = ProjectDetailFinanceDocumentHelper.documentCategory(for: proposed.category)
        return ProjectDocument(
            id: original.id, projectId: proposed.projectId,
            title: "\(proposed.category.displayName)-\(Formatters.displayDateText(proposed.date))",
            category: category == .other ? .receipt : category, fileName: fileName, fileType: original.fileType,
            pageCount: original.pageCount, amount: proposed.amount, linkedFinancialRecordId: proposed.id,
            formedAt: proposed.date, note: proposed.note
        )
    }

    @MainActor
    private func rollbackReceipt(
        _ document: ProjectDocument, linked: ProjectFinancialRecord, previous: ProjectFinancialRecord?, store: DataStore
    ) {
        if let current = store.projectFinancialRecords.first(where: { $0.id == linked.id }),
           Self.fingerprint(current) == Self.fingerprint(linked),
           let liveDocument = store.projectDocuments.first(where: { $0.id == document.id }),
           Self.fingerprint(liveDocument) == Self.fingerprint(document) {
            store.removeProjectDocuments(ids: [document.id])
            if let previous { store.updateProjectFinancialRecord(previous) } else { store.removeProjectFinancialRecords(ids: [linked.id]) }
        }
    }
}
