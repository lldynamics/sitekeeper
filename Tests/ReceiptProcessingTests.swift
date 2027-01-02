import Foundation
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct ReceiptProcessingTests {
    @Test func scannerReadsEachPageOnceAndDismissesBeforeDelivery() async throws {
        var events = [String]()
        var saved = Data()
        let scanner = DocumentScannerView(onSave: { data, pages in
            saved = data
            events.append("saved-\(pages)")
        }, onError: { _ in events.append("error") }, onCancel: { events.append("cancel") }).makeCoordinator()
        scanner.dismiss = { events.append("dismiss") }
        let sizes = [CGSize(width: 126, height: 80), CGSize(width: 90, height: 124)]
        scanner.finish(pageCount: sizes.count) { index in
            events.append("page-\(index)")
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: sizes[index], format: format).image { renderer in
                renderer.fill(CGRect(origin: .zero, size: sizes[index]))
            }
        }
        await scanner.worker?.value
        scanner.cancel()
        #expect(events == ["page-0", "page-1", "dismiss", "saved-2"])
        let pdf = try #require(PDFDocument(data: saved))
        #expect(pdf.pageCount == sizes.count)
        for index in sizes.indices {
            #expect(pdf.page(at: index)?.bounds(for: .mediaBox).size == sizes[index])
        }
    }

    @Test func scannerCancellationAndEmptyScanEachDismissExactlyOnce() async {
        for cancelled in [true, false] {
            var events = [String]()
            let scanner = DocumentScannerView(
                onSave: { _, _ in events.append("save") },
                onError: { _ in events.append("error") },
                onCancel: { events.append("cancel") }
            ).makeCoordinator()
            scanner.dismiss = { events.append("dismiss") }
            if cancelled { scanner.cancel() }
            scanner.finish(pageCount: 0) { _ in UIImage() }
            await scanner.worker?.value
            scanner.cancel()
            #expect(events == ["dismiss", cancelled ? "cancel" : "error"])
        }
    }

    @Test func watermarkedCameraImageIsBoundedInPixelsOnHighScaleDisplays() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let size = CGSize(width: 960, height: 160)
        let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            renderer.fill(CGRect(origin: .zero, size: size))
        }
        var delivered: UIImage?
        let picker = ImagePickerView(sourceType: .camera, watermarkContext: CameraWatermarkContext(projectName: "Sample")) {
            delivered = $0
        }.makeCoordinator()
        picker.deliver(source, source: .camera)
        #expect(delivered == nil)
        await picker.worker?.value
        let pixels = try #require(delivered?.cgImage)
        #expect(pixels.width == 2400)
        #expect(pixels.height == 400)
    }

    @Test func cancelledPhotoImportCannotRestageOrRestartOCR() async {
        let queue = BatchReceiptOCRQueueCoordinator()
        var calls = 0
        queue.importPickedPhotos(count: 2) { _ in
            calls += 1
            queue.cleanupStagingFiles()
            return Data([1, 2, 3])
        }
        await queue.photoImportTask?.value
        #expect(calls == 1)
        #expect(queue.items.isEmpty)
        #expect(!queue.isImportingPhotos)
        #expect(!queue.isRunningOCR)
        #expect(queue.lastError.isEmpty)
    }

    @Test func photoDecodeFailuresReportEveryFailedSelection() async {
        let queue = BatchReceiptOCRQueueCoordinator()
        queue.importPickedPhotos(count: 2) { _ in nil }
        await queue.photoImportTask?.value
        #expect(queue.items.isEmpty)
        #expect(!queue.isImportingPhotos)
        for index in 1...2 {
            #expect(queue.lastError.contains(String(format: AppLocalization.string("finance.batchOCR.photoLabelFormat"), Int64(index))))
        }
    }

    @Test func missingOriginalRollsBackTheWholeBatch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(storageDirectory: root)
        await store.awaitInitialLoad()
        let project = Project(name: "Receipt Test", location: "Test")
        store.appendProject(project)
        let queue = BatchReceiptOCRQueueCoordinator()
        queue.items = [false, true].map { archive in
            BatchReceiptQueueItem(
                stagedFileURL: root.appendingPathComponent("missing.pdf"), fileExtension: "pdf", displayLabel: "Missing",
                status: .ready, amountText: "120", archiveOriginal: archive
            )
        }
        do {
            _ = try await queue.postSelectedItems(projectID: project.id, store: store)
            Issue.record("Posting with a missing required original should fail")
        } catch let error as FileStorageError {
            #expect(error == .readFailed("Missing"))
        }
        #expect(store.projectFinancialRecords.isEmpty)
        #expect(store.projectDocuments.isEmpty)
        #expect(queue.selectedValidItems.count == 2)
        await store.cancelAndDrainInFlightPersistence()
    }

    @Test func lateRecognitionPreservesCorrectionsAndExplicitClearsOnRetry() {
        var item = BatchReceiptQueueItem(stagedFileURL: URL(fileURLWithPath: "/tmp/sample"), fileExtension: "jpg", displayLabel: "Test")
        let result = ReceiptOCRResult(
            amount: "52", amountCandidates: [], date: "2026-08-05", counterparty: "Supplier", invoiceNumber: "12345678", recognizedText: ""
        )
        item.amountText = "123.45"
        item.category = .labor
        item.applyOCRResult(result)
        #expect(item.amountText == "123.45")
        #expect(item.category == .labor)
        #expect(item.invoiceNumber == "12345678")
        #expect(item.counterparty == "Supplier")
        item.invoiceNumber = ""
        item.counterparty = "Correction"
        item.applyOCRResult(result)
        #expect(item.invoiceNumber.isEmpty)
        #expect(item.counterparty == "Correction")
        #expect(item.amountText == "123.45")
        #expect(item.status == .ready)
    }

    @Test func invoiceTotalsOutrankTaxAndExcludeIdentifiersAndFractionalCents() {
        let result = ReceiptOCRService.parseStructuredResult(from: """
        发票号码：12345678
        税额 1,560.00 价税合计（小写）￥13,560.00 税率 13%
        金额 20.999
        """)
        #expect(result.invoiceNumber == "12345678")
        #expect(result.amountCandidates.map(\.amount) == ["13560.00", "1560.00"])
        #expect(ReceiptOCRService.parseStructuredResult(from: "价税合计 1,234.567").amount == nil)
        #expect(ReceiptOCRService.parseStructuredResult(from: "税额 6600 元 价税合计 60,000.00").amount == "60000.00")
        #expect(ReceiptOCRService.parseChinaInvoiceQRCode("01,32,,12345678,3.001,20260612")?.amount == nil)
    }

    @Test func receiptEntryRejectsFractionalCents() {
        let id = UUID()
        func receipt(_ amount: String) -> ProjectFinancialRecord? {
            IncomingExternalFileService.receipt(projectID: id, amount: amount, date: "2026-04-07", party: "", invoice: "", note: "")
        }
        #expect(receipt("100.123") == nil)
        #expect(receipt("100.12")?.amount == NumericInputSupport.money("100.12"))
    }

    @Test func receiptSuggestionsRequireActiveRecordsInTheSameProject() {
        let id = UUID()
        let money = NumericInputSupport.money("99")
        let document = ProjectDocument(projectId: id, title: "Receipt", fileName: "receipt.pdf", amount: money)
        let active = ProjectFinancialRecord(projectId: id, amount: money)
        let excluded = [
            ProjectFinancialRecord(projectId: UUID(), amount: money),
            ProjectFinancialRecord(projectId: id, amount: money, status: .draft),
            ProjectFinancialRecord(projectId: id, amount: money, status: .archived)
        ]
        #expect(ProjectFinancialDocumentMatcher.bestMatch(for: document, in: excluded) == nil)
        #expect(ProjectFinancialDocumentMatcher.bestMatch(for: document, in: excluded + [active])?.record.id == active.id)
        for record in excluded {
            #expect(ProjectFinancialDocumentMatcher.suggestedDocuments(for: record, in: [document]).isEmpty)
        }
    }
}
