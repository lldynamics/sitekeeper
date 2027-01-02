import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct ReleasePhase2HardeningTests {
    @Test func templateImportPreservesAnExistingEdit() {
        let content = " A \r\n  \n B "
        #expect(QuotationTemplatePolicy.lines(content, editing: true).isEmpty)
        #expect(QuotationTemplatePolicy.lines(content, editing: false) == ["A", "B"])
        #expect(QuotationTemplatePolicy.lines("\n  A  \n", editing: true) == ["A"])
        #expect(QuotationContractWritePlanner.normalizedVersion("  ") == "V1")
    }

    @Test func validatesAmountsAndKeepsDistinctMaterialIdentities() {
        #expect(!InputValidator.validate("100.1", kind: .discountRate, requirement: .requiredNonNegative).isValid)
        #expect(InputValidator.validate("100", kind: .discountRate, requirement: .requiredNonNegative).isValid)
        #expect(MaterialIdentity.key(name: "a|b", specification: "c", unit: "m")
            != MaterialIdentity.key(name: "a", specification: "b|c", unit: "m"))
        var task = ProgressTask(projectId: UUID(), title: "A", startDate: .empty, dueDate: .empty, completion: .nan, note: "")
        #expect(task.completionPercent == 0)
        task.completion = 0.999
        #expect(task.completionPercent == 100)
        let parsed = ReceiptOCRService.parseStructuredResult(from: "销售方：中铁建工（北京）有限公司")
        #expect(parsed.counterparty == "中铁建工（北京）有限公司")
    }

    @Test func dataStoreSaveClearsPersistTaskAndPendingWorkOnCompletion() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-phase2-datastore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            _ = try? FileOps.removeIfExists(
                at: tempDir,
                context: .init(event: "test.cleanup", category: .fileStorage, source: "ReleasePhase2HardeningTests")
            )
        }

        let store = DataStore(storageDirectory: tempDir)
        await store.awaitInitialLoad()
        #expect(store.loadState == .ready)

        store.appendProject(Project(name: "Phase2 Store Test", location: "Test Site"))
        store.cancelScheduledSave()
        store.save()
        let task = try #require(store.persistTask)
        await task.value

        #expect(store.persistTask == nil)
        #expect(!store.hasUnpersistedMutations)
        #expect(!store.hasPendingPersistenceWork)

        await store.cancelAndDrainInFlightPersistence()
        #expect(store.persistTask == nil)
        #expect(store.activeFlushTasks.isEmpty)
    }

    @Test func photoBatchRecoveryPreservesCommittedBatchAndRollsBackRelocatedUncommittedBatch() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-phase2-photo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer {
            _ = try? FileOps.removeIfExists(
                at: tempRoot,
                context: .init(event: "test.cleanup", category: .fileStorage, source: "ReleasePhase2HardeningTests")
            )
        }

        let jpegData = makeTestJPEGData()
        try PhotoStorage.saveBatchOrThrow(originals: [jpegData], fileNames: ["keep.jpg"], directory: tempRoot)
        let keptPhotoURL = tempRoot.appendingPathComponent("Photos/keep.jpg")
        #expect(FileManager.default.fileExists(atPath: keptPhotoURL.path))

        // Case 1: Leftover transaction with .committed sentinel must clean staging without deleting kept photo.
        let committedTx = tempRoot.appendingPathComponent(".photo-transaction-committed", isDirectory: true)
        try FileManager.default.createDirectory(at: committedTx, withIntermediateDirectories: true)
        let committedManifest: [[String: String]] = [[
            "folder": "Photos",
            "fileName": "keep.jpg",
            "destination": keptPhotoURL.path,
            "staged": "new-0",
            "previous": ""
        ]]
        try JSONSerialization.data(withJSONObject: committedManifest, options: [.sortedKeys])
            .write(to: committedTx.appendingPathComponent("manifest.json"), options: .atomic)
        try Data("committed".utf8).write(to: committedTx.appendingPathComponent(".committed"), options: .atomic)

        // Case 2: Uncommitted transaction whose stored absolute path points to a rotated container UUID
        // must still resolve via folder + fileName inside tempRoot and restore previous bytes.
        let rolledBackURL = tempRoot.appendingPathComponent("Photos/rolledback.jpg")
        try Data("new-partial-bytes".utf8).write(to: rolledBackURL, options: .atomic)

        let staleTx = tempRoot.appendingPathComponent(".photo-transaction-stale", isDirectory: true)
        try FileManager.default.createDirectory(at: staleTx, withIntermediateDirectories: true)
        try Data("previous-good-bytes".utf8).write(to: staleTx.appendingPathComponent("previous-0"), options: .atomic)
        let staleManifest: [[String: String]] = [[
            "folder": "Photos",
            "fileName": "rolledback.jpg",
            "destination": "/var/mobile/Containers/Data/Application/OLD-UUID/Documents/Photos/rolledback.jpg",
            "staged": "new-0",
            "previous": "previous-0"
        ]]
        try JSONSerialization.data(withJSONObject: staleManifest, options: [.sortedKeys])
            .write(to: staleTx.appendingPathComponent("manifest.json"), options: .atomic)

        PhotoStorage.recoverPendingTransactions(in: tempRoot)

        #expect(!FileManager.default.fileExists(atPath: committedTx.path))
        #expect(try Data(contentsOf: keptPhotoURL) == jpegData)

        #expect(!FileManager.default.fileExists(atPath: staleTx.path))
        #expect(try Data(contentsOf: rolledBackURL) == Data("previous-good-bytes".utf8))
    }

    @Test func receiptOCRLineItemRegexHandlesSquareMetersAndAlphanumericSpecs() {
        let receiptText = """
        送货单
        防水涂料 10m2
        商混C30混凝土 15m3 420
        PPR管 DN25 30根 12.5
        BV2.5电线 4卷 ¥185
        800×800瓷砖 50片 68
        12345 10根 50
        合计：12800.00
        """

        let result = ReceiptOCRService.parseStructuredResult(from: receiptText)
        let byName = Dictionary(uniqueKeysWithValues: result.lineItems.map { ($0.name, $0) })

        #expect(byName["防水涂料"]?.quantity == "10")
        #expect(byName["防水涂料"]?.unit == "m2")
        #expect(byName["防水涂料"]?.unitPrice == nil)

        #expect(byName["商混C30混凝土"]?.quantity == "15")
        #expect(byName["商混C30混凝土"]?.unit == "m3")
        #expect(byName["商混C30混凝土"]?.unitPrice == "420")

        #expect(byName["PPR管 DN25"]?.quantity == "30")
        #expect(byName["PPR管 DN25"]?.unit == "根")
        #expect(byName["PPR管 DN25"]?.unitPrice == "12.5")

        #expect(byName["BV2.5电线"]?.quantity == "4")
        #expect(byName["BV2.5电线"]?.unit == "卷")
        #expect(byName["BV2.5电线"]?.unitPrice == "185")

        #expect(byName["800×800瓷砖"]?.quantity == "50")
        #expect(byName["800×800瓷砖"]?.unit == "片")
        #expect(byName["800×800瓷砖"]?.unitPrice == "68")

        #expect(byName["12345"] == nil)
    }

    @Test func cadMeasurementAnglePrefillAndShearedParallelogramRejection() throws {
        var angleState = CADMeasurementState(mode: .angle, insunits: 4)
        angleState.points = [
            SIMD2<Double>(1000, 0),
            SIMD2<Double>(0, 0),
            SIMD2<Double>(0, 1000)
        ]
        let degrees = try #require(angleState.angleDegrees)
        #expect(abs(degrees - 90.0) < 0.01)

        let anglePrefill = angleState.makeCalculatorPrefill()
        #expect(anglePrefill.lengthMeters == nil)
        #expect(anglePrefill.widthMeters == nil)
        #expect(anglePrefill.areaSquareMeters == nil)
        #expect(anglePrefill.perimeterMeters == nil)
        #expect(abs(anglePrefill.displayValue - 90.0) < 0.01)

        // True 4m x 3m rectangle infers length & width.
        var rectState = CADMeasurementState(mode: .area, insunits: 4)
        rectState.points = [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(4000, 0),
            SIMD2<Double>(4000, 3000),
            SIMD2<Double>(0, 3000)
        ]
        let rectPrefill = rectState.makeCalculatorPrefill()
        #expect(abs((rectPrefill.lengthMeters ?? 0) - 4.0) < 0.01)
        #expect(abs((rectPrefill.widthMeters ?? 0) - 3.0) < 0.01)
        #expect(abs((rectPrefill.areaSquareMeters ?? 0) - 12.0) < 0.01)

        // Sheared 30-degree parallelogram (sides 4m and 3m, area 6 m^2) must NOT infer rectangle L x W.
        var parallelogramState = CADMeasurementState(mode: .area, insunits: 4)
        parallelogramState.points = [
            SIMD2<Double>(0, 0),
            SIMD2<Double>(4000, 0),
            SIMD2<Double>(6598.076, 1500),
            SIMD2<Double>(2598.076, 1500)
        ]
        let parallelogramPrefill = parallelogramState.makeCalculatorPrefill()
        #expect(parallelogramPrefill.lengthMeters == nil)
        #expect(parallelogramPrefill.widthMeters == nil)
        #expect(abs((parallelogramPrefill.areaSquareMeters ?? 0) - 6.0) < 0.05)
    }

    @Test func cadCompareTextDiffTwoPassPreventsOrderDependentBaselineStealing() throws {
        let baseText = CADTextItem(
            id: 1, posX: 100, posY: 100, height: 10,
            rotationRad: 0, widthFactor: 1, text: "DN100",
            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let addedNearbyText = CADTextItem(
            id: 2, posX: 101, posY: 100, height: 10,
            rotationRad: 0, widthFactor: 1, text: "NEW_NOTE",
            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )
        let unchangedText = CADTextItem(
            id: 3, posX: 100, posY: 100, height: 10,
            rotationRad: 0, widthFactor: 1, text: "DN100",
            colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000,
            layerIndex: 0, hAlign: 0, vAlign: 0
        )

        let baseLayout = makeMinimalLayout(texts: [baseText])
        // Place the added text BEFORE the unchanged text in the same position bucket.
        let curLayout = makeMinimalLayout(texts: [addedNearbyText, unchangedText])
        let layers = [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFFF_FFFF, colorLightRGBA: 0xFF00_0000, defaultVisible: true)]
        let diag = CADDocumentDiagnostics(missingXrefCount: 0, unsupportedEntityCount: 0, insunits: 4)
        let diff = try #require(CADGeometryDiffBuilder.build(
            current: CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [curLayout], diagnostics: diag),
            baseline: CADDocumentSnapshot(formatVersion: "AC1032", layers: layers, layouts: [baseLayout], diagnostics: diag)
        ))

        #expect(diff.textDiffs.count == 1)
        #expect(diff.textDiffs.first?.kind == .added)
        #expect(diff.textDiffs.first?.currentText == "NEW_NOTE")
    }

    private func makeTestJPEGData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }

    private func makeMinimalLayout(texts: [CADTextItem]) -> CADLayoutSnapshot {
        let stride = CADLineLayout.stride
        var lineData = Data(count: stride)
        let lineEntityData = Data(count: 4)
        lineData.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: Float(0).bitPattern, toByteOffset: 4, as: UInt32.self)
            base.storeBytes(of: Float(500).bitPattern, toByteOffset: 8, as: UInt32.self)
            base.storeBytes(of: Float(500).bitPattern, toByteOffset: 12, as: UInt32.self)
            base.storeBytes(of: UInt32(0xFFFF_FFFF), toByteOffset: 16, as: UInt32.self)
            base.storeBytes(of: UInt32(0xFF00_0000), toByteOffset: 20, as: UInt32.self)
            base.storeBytes(of: Float(10).bitPattern, toByteOffset: 24, as: UInt32.self)
            base.storeBytes(of: UInt16(0), toByteOffset: 28, as: UInt16.self)
            base.storeBytes(of: UInt16(0), toByteOffset: 30, as: UInt16.self)
        }
        let chunk = CADTileChunkMeta(
            minX: 0, minY: 0, maxX: 500, maxY: 500,
            lineOffset: 0, lineCountLOD0: 1, lineCountLOD1: 1, lineCountLOD2: 1,
            triOffset: 0, triCount: 0
        )
        return CADLayoutSnapshot(
            id: 0, name: "Model", isModelSpace: true, originX: 0, originY: 0,
            minX: 0, minY: 0, maxX: 500, maxY: 500,
            chunks: [chunk], lineData: lineData, lineCount: 1,
            lineEntityData: lineEntityData, triData: Data(), triCount: 0,
            texts: texts, entities: [], blockInserts: []
        )
    }
}
