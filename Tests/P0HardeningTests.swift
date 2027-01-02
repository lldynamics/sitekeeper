import Foundation
import os
import PDFKit
import Testing
import UIKit
@testable import sitekeeper

private final class CountingAppLockEvaluator: AppLockAuthEvaluating {
    private let state: OSAllocatedUnfairLock<(icon: String, iconQueryCount: Int)>

    private let outcome: AppLockEvaluationOutcome

    init(icon: String = "faceid", outcome: AppLockEvaluationOutcome = .cancelled(message: "")) {
        self.outcome = outcome
        state = OSAllocatedUnfairLock(initialState: (icon: icon, iconQueryCount: 0))
    }

    var iconQueryCount: Int {
        state.withLock { $0.iconQueryCount }
    }

    func setIcon(_ icon: String) {
        state.withLock { $0.icon = icon }
    }

    func canEvaluateDeviceOwnerAuthentication() -> Bool { true }

    func evaluateDeviceOwnerAuthentication(localizedReason: String) async -> AppLockEvaluationOutcome {
        outcome
    }

    func preferredUnlockIconSystemName() -> String {
        state.withLock {
            $0.iconQueryCount += 1
            return $0.icon
        }
    }
}

@MainActor
struct P0HardeningTests {
    @Test @MainActor func appActivationReleasesCoverWithoutSwiftUIPhaseChange() async {
        let evaluator = CountingAppLockEvaluator(outcome: .succeeded)
        let lock = AppLockCoordinator(isEnabled: true, evaluator: evaluator)
        let center = NotificationCenter()
        let presenter = AppLockWindowPresenter.Coordinator(notificationCenter: center)
        defer { presenter.tearDown() }
        presenter.configure(appLock: lock, isVisible: true, tint: .blue, preferredColorScheme: nil,
                            preferredLocale: .current, onOverlayWindowStateChange: nil)
        lock.handleInitialAppear()
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        await lock.waitForAuthentication()
        #expect(!lock.isLocked && lock.blocksContent)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(!lock.blocksContent)
    }

    @Test func appLockCachesUnlockIconAndCoversImmediatelyOnWillResignActive() async {
        let evaluator = CountingAppLockEvaluator(icon: "faceid")
        let coordinator = AppLockCoordinator(isEnabled: false, evaluator: evaluator)
        #expect(evaluator.iconQueryCount == 0)
        #expect(coordinator.unlockIconSystemName == "lock.open.fill")

        coordinator.syncEnabled(true)
        #expect(evaluator.iconQueryCount == 1)
        #expect(coordinator.unlockIconSystemName == "faceid")

        for _ in 0..<5 {
            #expect(coordinator.unlockIconSystemName == "faceid")
        }
        #expect(evaluator.iconQueryCount == 1)

        coordinator.handleWillResignActive()
        #expect(coordinator.blocksContent)
        #expect(coordinator.isLocked)

        evaluator.setIcon("touchid")
        coordinator.handleScenePhaseChange(.active)
        await coordinator.waitForAuthentication()
        #expect(evaluator.iconQueryCount == 2)
        #expect(coordinator.unlockIconSystemName == "touchid")
    }

    @Test func protectedAtomicWritePersistsBytesWithDataProtection() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-p0-protection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let targetURL = directory.appendingPathComponent("sensitive.json")
        let firstPayload = Data("{\"amount\":\"12800.00\"}".utf8)
        let secondPayload = Data("{\"amount\":\"25600.00\"}".utf8)

        try BackupArchiveSecurity.writeProtectedAtomically(firstPayload, to: targetURL)
        #expect(try Data(contentsOf: targetURL) == firstPayload)

        try BackupArchiveSecurity.writeProtectedAtomically(secondPayload, to: targetURL)
        #expect(try Data(contentsOf: targetURL) == secondPayload)

        #if os(iOS)
        #expect(
            BackupArchiveSecurity.protectedAtomicWriteOptions
                .contains(.completeFileProtectionUntilFirstUserAuthentication)
        )
        // Simulator can omit NSFileProtectionKey from FileManager even when
        // the URL resource value contains the file's actual protection class.
        let protection = try targetURL.resourceValues(forKeys: [.fileProtectionKey]).fileProtection
        #expect(protection == .completeUntilFirstUserAuthentication)
        if let raw = try FileManager.default.attributesOfItem(atPath: targetURL.path)[.protectionKey] {
            #expect(raw as? FileProtectionType == .completeUntilFirstUserAuthentication)
        }
        #endif
    }

    @Test func orientationCoordinatorAllowsNestedPhoneLandscapeAndLeavesPadUnchanged() {
        var phoneMasks: [UIInterfaceOrientationMask] = []
        let phone = AppOrientationCoordinator(
            isPhoneProvider: { true },
            onOrientationMaskChanged: { phoneMasks.append($0) }
        )
        let firstViewer = UUID()
        let nestedViewer = UUID()

        #expect(phone.supportedOrientations == .portrait)
        phone.acquireLandscapeAllowance(id: firstViewer)
        #expect(phone.supportedOrientations == .allButUpsideDown)
        phone.acquireLandscapeAllowance(id: nestedViewer)
        #expect(phone.supportedOrientations == .allButUpsideDown)
        phone.releaseLandscapeAllowance(id: nestedViewer)
        #expect(phone.supportedOrientations == .allButUpsideDown)
        phone.releaseLandscapeAllowance(id: firstViewer)
        #expect(phone.supportedOrientations == .portrait)
        #expect(phoneMasks == [.allButUpsideDown, .portrait])

        var padMasks: [UIInterfaceOrientationMask] = []
        let pad = AppOrientationCoordinator(
            isPhoneProvider: { false },
            onOrientationMaskChanged: { padMasks.append($0) }
        )
        #expect(pad.supportedOrientations == .all)
        pad.acquireLandscapeAllowance(id: firstViewer)
        pad.releaseLandscapeAllowance(id: firstViewer)
        #expect(pad.supportedOrientations == .all)
        #expect(padMasks.isEmpty)
    }
}

// MARK: - Document recognition and exports

extension P0HardeningTests {
    @Test func pdfOCRPrefersStructuredEmbeddedTextLayerWithoutVisionRasterization() throws {
        let pageText = """
        增值税电子普通发票
        发票号码：24312000001234567890
        开票日期：2026-06-15
        销售方：上海建工材料有限公司
        价税合计：¥12,800.00
        """
        let pdfData = makePDFData(pages: [pageText])
        let document = try #require(PDFDocument(data: pdfData))

        var visionCalls = 0
        let output = try ReceiptOCRService.recognizeText(in: document) { _ in
            visionCalls += 1
            return ["Vision fallback should not run"]
        }
        #expect(visionCalls == 0)
        #expect(output.scannedPageCount == 1)
        #expect(output.totalPageCount == 1)

        let parsed = ReceiptOCRService.parseStructuredResult(from: output.text)
        #expect(parsed.amount == "12800.00")
        #expect(parsed.invoiceNumber == "24312000001234567890")
        #expect(parsed.date == "2026-06-15")
        #expect(parsed.counterparty == "上海建工材料有限公司")
    }

    @Test func pdfPageCountersAreNotAmountsAndDoNotHideRealTotals() {
        for text in ["第 2 页 共 18 页", "第 2／18 頁", "Page 2 of 18", "Page 2/18"] {
            #expect(ReceiptOCRService.usableEmbeddedPDFPageLines(from: text) == nil)
        }
        let result = ReceiptOCRService.parseStructuredResult(from: "第 6 页 共 23 页  合计：¥680.50")
        #expect(result.amountCandidates.map(\.amount) == ["680.50"])
    }

    @Test func pdfOCRFallsBackToVisionForWatermarkOrGarbledTextLayer() throws {
        #expect(ReceiptOCRService.usableEmbeddedPDFPageLines(from: "第 1 页\n施工资料") == nil)
        #expect(ReceiptOCRService.usableEmbeddedPDFPageLines(from: "价税合计：¥100.00\u{FFFD}") == nil)

        let pdfData = makePDFData(pages: ["第 1 页\n附件扫描件"])
        let document = try #require(PDFDocument(data: pdfData))
        var visionCalls = 0
        let output = try ReceiptOCRService.recognizeText(in: document) { _ in
            visionCalls += 1
            return ["合计：¥680.50"]
        }
        #expect(visionCalls == 1)
        let parsed = ReceiptOCRService.parseStructuredResult(from: output.text)
        #expect(parsed.amount == "680.50")
    }

    @Test func pdfOCRCapsScannedPagesAndReportsTruncationNotice() async throws {
        var pages = (1...8).map { "送货单 第\($0)页\n防水涂料 10m2 100" }
        pages.append("送货单 第9页\n合计：¥999999.00")
        pages.append("送货单 第10页\n合计：¥888888.00")
        let pdfData = makePDFData(pages: pages)

        let result = try await ReceiptOCRService.recognize(pdfData: pdfData)
        #expect(result.scannedPDFPageCount == ReceiptOCRService.maximumPDFPagesToScan)
        #expect(result.totalPDFPageCount == 10)
        #expect(result.didTruncatePDFPages)
        #expect(!result.recognizedText.contains("999999"))
        #expect(!result.recognizedText.contains("888888"))

        let summary = ProjectFinancialReceiptOCRSupport.summaryLines(from: result)
        let expectedNotice = String(
            format: AppLocalization.string("finance.ocr.pdfTruncated"),
            Int64(10),
            Int64(ReceiptOCRService.maximumPDFPagesToScan)
        )
        #expect(summary.contains(expectedNotice))
    }

    @Test func pdfOCRThrowsCancellationErrorWhenTaskIsCancelled() async throws {
        let document = try #require(PDFDocument(data: makePDFData(pages: ["合计：¥100.00"])))
        let task = Task {
            try ReceiptOCRService.recognizeText(in: document)
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected CancellationError")
        } catch is CancellationError {
            // Expected cancellation path.
        }
    }

    @Test func cadMarkupExportReportsCountsMissingSourceAndCancellation() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-cad-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcDXF = dir.appendingPathComponent("src.dxf")
        let missingDXF = dir.appendingPathComponent("missing.dxf")
        let outDXF = dir.appendingPathComponent("out.dxf")
        #expect(AppCADLoader.writeSampleDXF(to: srcDXF))

        let items = [
            CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init([0, 0]), .init([1200, 0])]),
            CADMarkupItem(layoutName: "Model", tool: .rectangle, color: .yellow, points: [.init([100, 100]), .init([500, 400])]),
            CADMarkupItem(layoutName: "Model", tool: .text, color: .green, points: [.init([300, 300])], text: "核验OK")
        ]

        let missingOutcome: CADMarkupExportOutcome = await AppCADLoader.exportDXFWithMarkups(
            sourceURL: missingDXF,
            outputURL: outDXF,
            markups: items,
            layouts: []
        )
        #expect(missingOutcome == .failed(AppLocalization.string("图纸文件不存在，可能已被清理。")))
        #expect(!FileManager.default.fileExists(atPath: outDXF.path))

        let cancelledTask = Task { () -> CADMarkupExportOutcome in
            await AppCADLoader.exportDXFWithMarkups(
                sourceURL: srcDXF,
                outputURL: outDXF,
                markups: items,
                layouts: []
            )
        }
        cancelledTask.cancel()
        #expect(await cancelledTask.value == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: outDXF.path))

        let okOutcome: CADMarkupExportOutcome = await AppCADLoader.exportDXFWithMarkups(
            sourceURL: srcDXF,
            outputURL: outDXF,
            markups: items,
            layouts: []
        )
        #expect(okOutcome == .exported(writtenCount: 3, skippedCount: 0))
        #expect(FileManager.default.fileExists(atPath: outDXF.path))
    }

    @Test func receiptOCRDecodesChinaInvoiceQRAndPrefersTaxInclusiveTotal() {
        let vatQR = "01,04,011002300111,87654321,1000.00,20261226,12345678901234567890,ABCD,"
        let parsed = ReceiptOCRService.parseStructuredResult(
            from: "增值税电子普通发票\n发票号码：8765432I\n价税合计（小写）¥1130.00\n销售方名称：华东建材有限公司",
            qrPayloads: [vatQR]
        )
        #expect(parsed.invoiceNumber == "87654321")
        #expect(parsed.date == "2026-12-26")
        #expect(parsed.amount == "1130.00")
        #expect(parsed.amountCandidates.contains { $0.amount == "1000.00" })
        #expect(parsed.qrInvoicePayload?.invoiceCode == "011002300111")

        let eInvoiceQR = "01,32,,26117000000123456789,580.50,20261220,,1234"
        let qrOnly = ReceiptOCRService.parseStructuredResult(from: "", qrPayloads: [eInvoiceQR])
        #expect(qrOnly.invoiceNumber == "26117000000123456789")
        #expect(qrOnly.date == "2026-12-20")
        #expect(qrOnly.amount == "580.50")
    }

    @Test func receiptOCRClustersMultiColumnTableBoxesIntoLineItems() {
        let boxes: [ReceiptOCRService.RecognizedTextBox] = [
            .init(text: "送货清单", minX: 0.40, midY: 0.90, height: 0.03),
            .init(text: "18.50", minX: 0.78, midY: 0.701, height: 0.025),
            .init(text: "镀锌线管DN20", minX: 0.10, midY: 0.700, height: 0.025),
            .init(text: "200根", minX: 0.52, midY: 0.699, height: 0.025),
            .init(text: "防水涂料", minX: 0.10, midY: 0.620, height: 0.025),
            .init(text: "12桶", minX: 0.52, midY: 0.621, height: 0.025)
        ]
        let lines = ReceiptOCRService.clusterTextBoxesIntoLines(boxes)
        #expect(lines.count == 3)
        let parsed = ReceiptOCRService.parseStructuredResult(from: lines.joined(separator: "\n"))
        #expect(parsed.lineItems.count == 2)
        #expect(parsed.lineItems[0].name == "镀锌线管DN20")
        #expect(parsed.lineItems[0].quantity == "200")
        #expect(parsed.lineItems[0].unit == "根")
        #expect(parsed.lineItems[0].unitPrice == "18.50")
    }

    @Test func streamingZipCompressesTextEntriesAndStoresMedia() throws {
        let zipURL = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "zip-compress-test")
        defer { try? FileManager.default.removeItem(at: zipURL) }
        let jsonPayload = Data(String(repeating: "{\"project\":\"sitekeeper\",\"amount\":\"100.00\"},", count: 500).utf8)
        let fakeJpeg = Data((0..<4096).map { UInt8(($0 * 37) & 0xFF) })
        #expect(StreamingZipArchiveWriter.preferredCompressionMethod(for: "data/backup.json", size: UInt64(jsonPayload.count)) == .deflate)
        #expect(StreamingZipArchiveWriter.preferredCompressionMethod(for: "files/photos/a.jpg", size: UInt64(fakeJpeg.count)) == .none)

        var writer = try StreamingZipArchiveWriter(fileURL: zipURL, limits: .backup)
        try writer.addFile(path: "data/backup.json", data: jsonPayload)
        try writer.addFile(path: "files/photos/a.jpg", data: fakeJpeg)
        _ = try writer.finish()

        let archiveBytes = try Data(contentsOf: zipURL)
        #expect(archiveBytes.count < jsonPayload.count / 2 + fakeJpeg.count)
        let entries = try SimpleZipArchiveReader.read(archiveBytes, limits: .backup)
        #expect(entries.first(where: { $0.path == "data/backup.json" })?.data == jsonPayload)
        #expect(entries.first(where: { $0.path == "files/photos/a.jpg" })?.data == fakeJpeg)
    }

    private func makePDFData(pages: [String]) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16),
                .foregroundColor: UIColor.black
            ]
            for text in pages {
                context.beginPage()
                (text as NSString).draw(in: bounds.insetBy(dx: 36, dy: 36), withAttributes: attributes)
            }
        }
    }
}
