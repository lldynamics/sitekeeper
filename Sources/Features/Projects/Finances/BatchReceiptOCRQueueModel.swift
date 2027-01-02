import Foundation
import Observation
import PDFKit
import UIKit

@Observable
@MainActor
final class BatchReceiptOCRQueueCoordinator {
    var items: [BatchReceiptQueueItem] = []
    var isRunningOCR = false
    var isPosting = false
    var splitMultiPageScan = true
    var lastError = ""

    private let stagingDirectory: URL
    private var ocrTask: Task<Void, Never>?
    private(set) var photoImportTask: Task<Void, Never>?

    var isImportingPhotos: Bool { photoImportTask != nil }

    init() {
        stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch-receipt-ocr-\(UUID().uuidString)", isDirectory: true)
    }

    var selectedValidItems: [BatchReceiptQueueItem] {
        items.filter { $0.isSelectedForPosting && $0.isValidForPosting }
    }

    var selectedTotalAmount: MoneyValue? {
        var total = MoneyValue.zero
        for item in selectedValidItems {
            let next = total + item.parsedAmount
            guard next.isValid else { return nil }
            total = next
        }
        return total
    }

    func enqueueScannedPDF(_ data: Data, pageCount: Int) {
        lastError = ""
        guard ensureStagingDirectory() else { return }
        if splitMultiPageScan, pageCount > 1, let pdfDoc = PDFDocument(data: data), pdfDoc.pageCount > 1 {
            for index in 0..<pdfDoc.pageCount {
                guard let page = pdfDoc.page(at: index) else { continue }
                let singleDoc = PDFDocument()
                singleDoc.insert(page, at: 0)
                guard let pageData = singleDoc.dataRepresentation(), !pageData.isEmpty else { continue }
                let label = String(
                    format: AppLocalization.string("finance.batchOCR.scanPageLabelFormat"),
                    Int64(index + 1)
                )
                stageData(pageData, fileExtension: "pdf", label: label, pageCount: 1)
            }
        } else {
            let label = String(
                format: AppLocalization.string("finance.batchOCR.scanBundleLabelFormat"),
                Int64(max(pageCount, 1))
            )
            stageData(data, fileExtension: "pdf", label: label, pageCount: max(pageCount, 1))
        }
        startOCRWorkerIfNeeded()
    }

    func importPickedPhotos(count: Int, load: @escaping @MainActor (Int) async -> Data?) {
        guard !isImportingPhotos, !isPosting, count > 0 else { return }
        lastError = ""
        photoImportTask = Task { @MainActor [weak self] in
            var failures = [String]()
            for index in 0..<count {
                guard !Task.isCancelled else { return }
                let jpeg = await load(index)
                guard let self, !Task.isCancelled else { return }
                let label = String(format: AppLocalization.string("finance.batchOCR.photoLabelFormat"), Int64(index + 1))
                guard let jpeg, !jpeg.isEmpty else {
                    failures.append(label)
                    continue
                }
                enqueueImageData(jpeg, label: label)
                if !lastError.isEmpty { failures.append("\(label) (\(lastError))") }
            }
            guard let self, !Task.isCancelled else { return }
            photoImportTask = nil
            if !failures.isEmpty {
                lastError = String(format: AppLocalization.string("以下文件导入失败：%@"), failures.joined(separator: ", "))
            }
        }
    }

    func enqueueImageData(_ data: Data, fileExtension: String = "jpg", label: String) {
        lastError = ""
        guard ensureStagingDirectory() else { return }
        stageData(data, fileExtension: fileExtension, label: label, pageCount: 1)
        startOCRWorkerIfNeeded()
    }

    func enqueueImportedURLs(_ urls: [URL]) {
        lastError = ""
        guard ensureStagingDirectory() else { return }
        for url in urls {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let ext = normalizedExtension(url.pathExtension)
            let dest = stagingDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            do {
                try FileOps.copyImportedFile(from: url, to: dest, maximumBytes: TransferLimitPolicy.maxImportBytes)
                let pages = ext == "pdf" ? max(PDFDocument(url: dest)?.pageCount ?? 1, 1) : 1
                items.append(BatchReceiptQueueItem(
                    stagedFileURL: dest,
                    fileExtension: ext,
                    displayLabel: url.lastPathComponent,
                    pageCount: pages
                ))
            } catch {
                lastError = error.localizedDescription
            }
        }
        startOCRWorkerIfNeeded()
    }

    func retryOCR(itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              items[index].status != .saved else { return }
        items[index].status = .queued
        items[index].errorMessage = ""
        startOCRWorkerIfNeeded()
    }

    func removeItem(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        _ = try? FileOps.removeIfExists(
            at: removed.stagedFileURL,
            context: .init(event: "batch_ocr.remove_staged", category: .fileStorage, source: "BatchReceiptOCRQueueCoordinator")
        )
    }

    func duplicateWarnings(
        for item: BatchReceiptQueueItem,
        projectID: UUID,
        existingRecords: [ProjectFinancialRecord]
    ) -> [ProjectFinancialDuplicateWarning] {
        guard item.isValidForPosting else { return [] }
        let draft = item.makeDraftRecord(projectID: projectID)
        var pool = existingRecords
        for other in items where other.id != item.id && other.isSelectedForPosting && other.isValidForPosting {
            pool.append(other.makeDraftRecord(projectID: projectID))
        }
        return ProjectFinancialDuplicateDetector.warnings(for: draft, in: pool)
    }

    func hasAnyDuplicateWarnings(projectID: UUID, existingRecords: [ProjectFinancialRecord]) -> Bool {
        selectedValidItems.contains { item in
            !duplicateWarnings(for: item, projectID: projectID, existingRecords: existingRecords).isEmpty
        }
    }

    func postSelectedItems(projectID: UUID, store: DataStore) async throws -> Int {
        guard !isPosting, !isImportingPhotos, !isRunningOCR else { return 0 }
        try store.requireBusinessWritesAllowed()
        let targets = selectedValidItems
        guard !targets.isEmpty else { return 0 }
        isPosting = true
        defer { isPosting = false }

        var state = BatchPostRollbackState()
        do {
            for item in targets {
                try appendSingleItem(item, projectID: projectID, store: store, state: &state)
            }
            store.scheduleSave()
            try await store.flushSaveOrThrow()
            for idx in items.indices where state.postedItemIDs.contains(items[idx].id) {
                items[idx].status = .saved
                items[idx].isSelectedForPosting = false
            }
            return state.postedItemIDs.count
        } catch {
            rollbackPosted(state, in: store)
            throw error
        }
    }

    func cleanupStagingFiles() {
        photoImportTask?.cancel()
        photoImportTask = nil
        ocrTask?.cancel()
        ocrTask = nil
        isRunningOCR = false
        _ = try? FileOps.removeIfExists(
            at: stagingDirectory,
            context: .init(event: "batch_ocr.cleanup_dir", category: .fileStorage, source: "BatchReceiptOCRQueueCoordinator")
        )
    }
}

private extension BatchReceiptOCRQueueCoordinator {
    struct BatchPostRollbackState {
        var createdRecordIDs: [UUID] = []
        var createdDocumentIDs: [UUID] = []
        var archivedFileNames: [String] = []
        var postedItemIDs: Set<UUID> = []
    }

    func appendSingleItem(
        _ item: BatchReceiptQueueItem,
        projectID: UUID,
        store: DataStore,
        state: inout BatchPostRollbackState
    ) throws {
        var linkedDocIDs: [UUID] = []
        let recordID = UUID()
        if item.archiveOriginal {
            guard FileManager.default.isReadableFile(atPath: item.stagedFileURL.path) else {
                throw FileStorageError.readFailed(item.displayLabel)
            }
            let savedFileName = try ProjectDocumentStorage.saveImportedFileOrThrow(
                from: item.stagedFileURL,
                projectId: projectID,
                fileExtension: item.fileExtension
            )
            state.archivedFileNames.append(savedFileName)
            let docCategory: ProjectDocumentCategory = item.category == .invoice ? .invoice : .receipt
            let docTitle = item.counterparty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? item.displayLabel
                : "\(item.counterparty) · \(item.displayLabel)"
            let doc = ProjectDocument(
                projectId: projectID,
                title: docTitle,
                category: docCategory,
                fileName: savedFileName,
                fileType: item.fileExtension,
                pageCount: item.pageCount,
                amount: item.parsedAmount,
                linkedFinancialRecordId: recordID,
                note: item.note
            )
            store.appendProjectDocument(doc)
            state.createdDocumentIDs.append(doc.id)
            linkedDocIDs.append(doc.id)
        }
        var record = item.makeDraftRecord(projectID: projectID, linkedDocumentIDs: linkedDocIDs)
        record.id = recordID
        store.appendProjectFinancialRecord(record)
        state.createdRecordIDs.append(record.id)
        state.postedItemIDs.insert(item.id)
    }

    func rollbackPosted(_ state: BatchPostRollbackState, in store: DataStore) {
        if !state.createdRecordIDs.isEmpty {
            store.removeProjectFinancialRecords(ids: Set(state.createdRecordIDs))
        }
        if !state.createdDocumentIDs.isEmpty {
            store.removeProjectDocuments(ids: Set(state.createdDocumentIDs))
        }
        if !state.archivedFileNames.isEmpty {
            DataStoreDeferredFileCleanup
                .projectDocumentFiles(state.archivedFileNames, summary: "batch_receipt.rollback")?
                .perform()
        }
        store.scheduleSave()
    }

    func ensureStagingDirectory() -> Bool {
        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func stageData(_ data: Data, fileExtension: String, label: String, pageCount: Int) {
        let ext = normalizedExtension(fileExtension)
        let dest = stagingDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: dest, options: .atomic)
            items.append(BatchReceiptQueueItem(
                stagedFileURL: dest,
                fileExtension: ext,
                displayLabel: label,
                pageCount: pageCount
            ))
        } catch {
            lastError = error.localizedDescription
        }
    }

    func startOCRWorkerIfNeeded() {
        guard ocrTask == nil else { return }
        isRunningOCR = true
        ocrTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.isRunningOCR = false
                    self.ocrTask = nil
                }
            }
            while !Task.isCancelled {
                guard let nextIndex = self.items.firstIndex(where: { $0.status == .queued }) else {
                    break
                }
                let itemID = self.items[nextIndex].id
                let url = self.items[nextIndex].stagedFileURL
                self.items[nextIndex].status = .recognizing
                do {
                    let result = try await ReceiptOCRService.recognize(from: url)
                    guard !Task.isCancelled,
                          let liveIndex = self.items.firstIndex(where: { $0.id == itemID }) else { continue }
                    self.items[liveIndex].applyOCRResult(result)
                } catch is CancellationError {
                    break
                } catch {
                    guard !Task.isCancelled,
                          let liveIndex = self.items.firstIndex(where: { $0.id == itemID }) else { continue }
                    self.items[liveIndex].status = .failed
                    self.items[liveIndex].errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    func normalizedExtension(_ raw: String) -> String {
        let ext = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ext.isEmpty ? "jpg" : ext
    }
}
