import Darwin
import Foundation
import PDFKit
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct CADWorkflowTests {
    @Test func markupDateWritesUTCAndReadsLegacySecondsOrMissingDate() throws {
        let item = CADMarkupItem(layoutName: "Model", tool: .text, color: .red, points: [])
        let data = try JSONEncoder().encode(item)
        #expect(try JSONDecoder().decode(CADMarkupItem.self, from: data).created == nil)
        var raw = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        raw["created"] = 0.125
        let legacy = try JSONDecoder().decode(CADMarkupItem.self, from: JSONSerialization.data(withJSONObject: raw))
        let encoded = try JSONEncoder().encode(legacy)
        let current = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(current["created"] as? String == "2001-01-01T00:00:00.125Z")
        #expect(try JSONDecoder().decode(CADMarkupItem.self, from: encoded).created == legacy.created)
    }

    @Test func drawingBackupAndLegacyFields() throws {
        var d = ProjectDrawing(projectId: UUID(), name: "A", fileName: "a.dwg", fileType: "dwg")
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(ProjectDrawing.self, from: encoder.encode(d)).cadWorkspace == nil)
        let item = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init(.zero)])
        d.cadWorkspace = CADWorkspace(markups: [item], scales: ["A": 100, "Model": 1])
        let copy = try decoder.decode(ProjectDrawing.self, from: encoder.encode(d))
        #expect(copy.cadWorkspace?.markups == [item])
        #expect(copy.cadWorkspace?.scales?["A"] == 100)
        let location = CADIssuePinCodec.formatLocation(layoutName: "Model", worldX: 0.000123, worldY: 0.05)
        let result = try #require(CADIssuePinCodec.parse(location: location, layerOrPage: ""))
        #expect(abs(result.worldPoint.x - 0.000123) < 1e-10)
    }

    @Test func markupsOutliveViewCacheAndPreserveDamagedFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { AppCADMarkupStore.clearAll(storeURL: url) }
        let mark = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init(.zero)])
        for i in 0...100 {
            #expect(AppCADMarkupStore.save([mark], for: url.appendingPathExtension(String(i)), storeURL: url))
        }
        #expect(AppCADMarkupStore.load(for: url.appendingPathExtension("0"), storeURL: url) == [mark])
        try Data([0]).write(to: url)
        #expect(!AppCADMarkupStore.save([], for: url, storeURL: url))
        #expect(try Data(contentsOf: url) == Data([0]))
    }
}

extension CADWorkflowTests {

    @Test func savingAnIssueKeepsNewerCADChanges() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DataStore(storageDirectory: url)
        await store.awaitInitialLoad()
        let p = Project(name: "CAD", location: "")
        store.appendProject(p)
        let drawing = ProjectDrawing(projectId: p.id, name: "A", fileName: "a.dwg", fileType: "dwg")
        store.appendProjectDrawing(drawing)
        store.mutateProjectDrawing(id: drawing.id) { $0.cadWorkspace = CADWorkspace(scales: ["Model": 3]) }
        try await DrawingIssueSaveService.save(SiteTodo(title: "A", projectId: p.id), drawing: drawing, store: store)
        #expect(store.projectDrawings.first?.cadWorkspace?.scales?["Model"] == 3)
    }
}

extension CADWorkflowTests {

    @Test func layerPresetsAndLargeBlockGroups() {
        let layers = ["A-WALL", "给水", "HATCH", "柱"].enumerated().map {
            CADLayerInfo(id: UInt16($0.offset), name: $0.element, colorDarkRGBA: 0, colorLightRGBA: 0, defaultVisible: true)
        }
        #expect(CADTrade.architecture.matches(layers) == [0])
        #expect(CADTrade.utilities.matches(layers) == [1])
        #expect(CADTrade.clean.matches(layers) == [0, 1, 3])
        let block = CADBlockInsertItem(id: 1, name: "Lamp", posX: 1, posY: 1, minX: 0, minY: 0, maxX: 2, maxY: 2, layerIndex: 0)
        #expect(CADBlockSummaryGroup.summarize(Array(repeating: block, count: 15000)).first?.count == 15000)
    }
}

extension CADWorkflowTests {

    @Test func concaveRoomAndQuantityDeductions() throws {
        let v: [SIMD2<Double>] = [[0, 0], [5, 0], [5, 2], [2, 2], [2, 4], [0, 4]]
        let edges = v.indices.map { (v[$0], v[($0+1) % v.count]) }
        let boundary = try #require(CADRoom.ordered([edges[4], edges[1], edges[5], edges[3], edges[0], edges[2]]))
        #expect(CADRoom.contains([1, 1], polygon: boundary))
        #expect(!CADRoom.contains([4, 3], polygon: boundary))
        #expect(CADRoom.ordered(Array(edges.dropLast())) == nil)
        var m = CADMeasurementState()
        m.insunits = 6
        m.mode = .area
        m.points = boundary
        let room = try #require(CADSurvey.make(m, name: "1F", layout: "A", origin: [100, 100],
                height: 3, openings: 4, holes: 1, doors: 2, loss: 10, subtract: false))
        #expect(room.floor == 13 && room.walls == 50 && room.baseboard == 16)
        #expect(abs(room.purchase - 14.3) < 0.001)
        var adjacent = m
        adjacent.points[1].x += 1
        let neighbor = try #require(CADSurvey.make(adjacent, name: "1F", layout: "A", origin: [100, 100],
            height: 3, openings: 4, holes: 1, doors: 2, loss: 10, subtract: false))
        #expect(neighbor.floorMaterialKey != room.floorMaterialKey)
        #expect(CADSurvey.make(m, name: "1F", layout: "A", origin: .zero,
                height: 3, openings: 4, holes: 15, doors: 2, loss: 10, subtract: false) == nil)
    }
}

extension CADWorkflowTests {

    @Test func purchaseConsumesStockOnceAndQuoteUsesFullQuantity() throws {
        let a = CADRequirement(id: "A", title: "Lamp", amount: 8, unit: "pc")
        let b = CADRequirement(id: "B", title: "Light", amount: 5, unit: "pc")
        let item = MaterialPriceEntry(name: "Lamp", specification: "LED", unit: "个", referencePrice: 15)
        let key = MaterialIdentity.key(name: "Lamp", specification: "LED", unit: "个")
        let stock = WarehouseStockLine(id: key, materialName: "Lamp", specification: "LED", unit: "个", quantity: 10)
        let lines = CADCostLine.plan([(a, item), (b, item)], stock: [stock], history: [])
        #expect(lines.map(\.purchase) == [0, 3])
        #expect(lines.map(\.total) == [120, 75])
        #expect(lines.last?.quote(projectID: UUID(), version: "v", note: "A").quantity == 5)
        #expect(!a.compatible(MaterialPriceEntry(name: "Lamp", unit: "m")))
    }
}

extension CADWorkflowTests {

    @Test func twoLandmarksCorrectOffsetRotationAndScale() throws {
        let t = try #require(CADAlignment.matching([[10, 1], [12, 1]], to: [[5, 5], [5, 9]]))
        #expect(t.apply([10, 2]) == [3, 5])
        #expect(t.scale == 2)
        #expect(CADAlignment.matching([[0, 0], [0, 0]], to: [[0, 0], [1, 1]]) == nil)
        func report(_ x: Double) -> CADTakeoffReport {
            let row = CADLayerTakeoffSummary(id: 0, layerName: "wall", colorDarkRGBA: 0, colorLightRGBA: 0,
                entityCount: 1, blockCount: 0, totalLengthMeters: x, totalAreaSquareMeters: 10)
            return CADTakeoffReport(layerSummaries: [row], blockSummaries: [], totalLengthMeters: x,
                totalAreaSquareMeters: 10, totalEntityCount: 1, totalBlockInstances: 0)
        }
        let rows = CADDelta.changes(old: report(12), new: report(9))
        #expect(rows.count == 1 && rows.first?.description.contains("-3.000") == true)
    }
}

extension CADWorkflowTests {

    @MainActor @Test func inkAndHighlightRespectLayoutAndFocusedLayers() throws {
        let layouts = ["Model", "A", "a"].enumerated().map { index, name in
            CADLayoutSnapshot(id: index, name: name, isModelSpace: index == 0, originX: 20, originY: 30, minX: 0, minY: 0,
                              maxX: 200, maxY: 200, chunks: [], lineData: Data(), lineCount: 0, triData: Data(), triCount: 0, texts: [])
        }
        var mark = CADMarkupItem(layoutName: "MODEL", tool: .arrow, color: .red, points: [.init([2, 4])])
        mark.origin = .init([30, 50])
        var history = CADInkHistory()
        history.record([mark])
        history.record([mark])
        history.rebase([mark], layouts: layouts)
        #expect(history.current.first?.layoutName == "Model")
        #expect(history.undo()?.first?.points.first?.simd == SIMD2(12, 24))
        #expect(history.redo()?.first?.layoutName == "Model")
        let id = UUID()
        let archive = CADInkArchive(drawingID: id, version: "1", items: [mark])
        let restored = try archive.validated(for: id, version: "1", layouts: layouts)
        #expect(restored.first?.layoutName == "Model")
        let blocks = [UInt16(0), 1, 2].enumerated().map { index, layer in
            CADBlockInsertItem(id: index, name: "Lamp", posX: 1, posY: 1, minX: 0, minY: 0, maxX: 2, maxY: 2, layerIndex: layer)
        }
        let hits = AppCADCanvasController.highlightedBlocks(blocks, named: "LAMP", visible: [0, 1], faded: [1])
        #expect(hits.map(\.layerIndex) == [0])
    }

    @Test func inkHistoryAndFieldHandoff() async throws {
        var mark = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init(SIMD2(1, 2))])
        mark.origin = .init(SIMD2(300, 500))
        var stroke = mark
        stroke.points.append(.init(SIMD2(9, 2)))
        #expect(stroke.hits(SIMD2(5, 2.4), tolerance: 0.5))
        #expect(!stroke.hits(SIMD2(10, 2), tolerance: 0.5))
        var history = CADInkHistory()
        history.record([mark])
        #expect(history.undo() == [])
        #expect(history.redo() == [mark])
        let id = UUID()
        let archive = CADInkArchive(drawingID: id, version: "1", items: [mark])
        let layouts = ["Model", "A"].enumerated().map { index, name in
            CADLayoutSnapshot(id: index, name: name, isModelSpace: index == 0, originX: 200, originY: 400, minX: 0, minY: 0,
                maxX: 200, maxY: 200, chunks: [], lineData: Data(), lineCount: 0, triData: Data(), triCount: 0, texts: [])
        }
        history.record([stroke])
        #expect(history.undo() == [mark])
        history.rebase([mark], layouts: layouts)
        #expect(history.current.first?.points.first?.simd == SIMD2(101, 102))
        #expect(history.redo()?.first?.points.last?.simd == SIMD2(109, 102))
        #expect(history.undo()?.first?.id == mark.id)
        let items = try archive.validated(for: id, version: "1", layouts: layouts)
        #expect(items.first?.points.first?.simd == SIMD2(101, 102))
        #expect(items.first?.id != mark.id)
        #expect(throws: CocoaError.self) { try archive.validated(for: id, version: "2", layouts: layouts) }
        let pins = layouts.map { CADIssuePin(id: UUID(), title: "Review", layoutName: $0.name, worldX: 301, worldY: 502,
            layerName: "Wall", isDone: false, owner: "Site", review: .awaitingReview) }
        #expect(pins[0].matches("site", status: SiteTodoReview.Status.awaitingReview.displayName))
        #expect(!pins[0].matches("site", status: SiteTodoReview.Status.closed.displayName))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dwg")
        try Data("fixture".utf8).write(to: url)
        defer { CADHandoff.remove(url) }
        let report = try await CADHandoff.report(url: url, name: "Testing", snapshot: .init(formatVersion: "1", layers: [], layouts: layouts),
            pins: pins, annotations: items, progress: { _ in })
        let bytes = try #require(report)
        let document = try #require(PDFDocument(data: bytes))
        #expect(document.pageCount >= 2)
        let zip = try CADHandoff.write(source: url, pdf: report, ink: archive)
        defer { CADHandoff.remove(zip) }
        #expect(try ZipArchiveEnvelope.entryCount(at: zip, maximumEntries: 3, maximumEntryBytes: 20_000_000) == 3)
    }
}

extension CADWorkflowTests {

    @Test func compatibilityNamesAndRealNativeRoundtrip() async throws {
        let info = CADCompatibility("F\thztxt.shx\nM\tslab.dwg\nR\tgrid.dxf\nP\t25")
        #expect(info.fonts == ["hztxt.shx"] && info.missing == ["slab.dwg"])
        #expect(info.resolved == ["grid.dxf"] && info.proxies == 25)
        #expect(CADFontChoice.available.contains(CADFontChoice.standard))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dwg")
        defer { CADHandoff.remove(url) }
        #expect(AppCADLoader.writeSampleDWG(to: url))
        guard case .loaded(let snapshot) = await AppCADLoader.load(url: url) else {
            Issue.record("Expected the native viewer to load the synthetic drawing")
            return
        }
        #expect(snapshot.diagnostics.compatibility.contains("P\t"))
        let diagnostics = try JSONEncoder().encode(snapshot.diagnostics)
        #expect(try JSONDecoder().decode(CADDocumentDiagnostics.self, from: diagnostics) == snapshot.diagnostics)
        let old = try JSONDecoder().decode(CADDocumentDiagnostics.self, from: Data("{}".utf8))
        #expect(old.compatibility.isEmpty)
        let id = UUID()
        let workspace = CADWorkspace(fallbackFont: CADFontChoice.standard, references: ["slab.dwg": id])
        let copy = try JSONDecoder().decode(CADWorkspace.self, from: JSONEncoder().encode(workspace))
        #expect(copy.references?["slab.dwg"] == id)
    }
}

extension CADWorkflowTests {

    @Test func pinRetainsSourcePrecisionAndManualChangesWin() throws {
        let pick = CADPickedLocation(layoutName: "A (1,2)", worldX: 0.000000012345, worldY: 9.876543219876, layerName: "A · B")
        var todo = SiteTodo(title: "Test")
        todo.drawingIssueLocation = pick.formattedLocationText
        todo.drawingIssueLayerOrPage = pick.formattedLayerOrPageText
        todo.cadAnchor = CADAnchor(drawingID: UUID(), version: "V1", location: pick.formattedLocationText, x: pick.worldX,
            y: pick.worldY, layout: pick.layoutName, layer: pick.layerName, layerOrPage: pick.formattedLayerOrPageText)
        let restored = try JSONDecoder().decode(SiteTodo.self, from: JSONEncoder().encode(todo))
        let pin = try #require(CADIssuePinCodec.makePins(from: [restored]).first)
        #expect(pin.worldX == pick.worldX && pin.worldY == pick.worldY)
        #expect(pin.layerName == pick.layerName && pin.layoutName == pick.layoutName)
        todo.drawingIssueLocation = "Model (5,7)"
        #expect(CADIssuePinCodec.makePins(from: [todo]).first?.worldX == 5)
        let state = CADMeasurementState(mode: .area, points: [[1e10, 1e10], [1e10+3, 1e10], [1e10+3, 1e10+2], [1e10, 1e10+2]])
        #expect(state.polygonWorldArea == 6)
    }
}

extension CADWorkflowTests {
    @Test func rotatedSquareAndCloudPreserveBothAxes() throws {
        let size = CGSize(width: 400, height: 400)
        let viewport = CADViewportState(center: .zero, pointsPerWorldUnit: 1, rotationRadians: .pi / 4, isFitted: false)
        for tool in [CADMarkupTool.rectangle, .cloud] {
            let item = CADMarkupItem(layoutName: "Model", tool: tool, color: .red, points: [.init([-50, -50]), .init([50, 50])])
            let path = try #require(CADMarkupGeometry.projectedPath(item, viewport: viewport, size: size))
            #expect(path.boundingBoxOfPath.width > 130)
            #expect(path.boundingBoxOfPath.height > 130)
            #expect(path.contains(CGPoint(x: 200, y: 200)))
        }
    }

    @Test func partialDXFCountsRejectedSwiftAndNativeMarkups() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
        defer {
            CADHandoff.remove(source)
            CADHandoff.remove(out)
        }
        #expect(AppCADLoader.writeSampleDXF(to: source))
        let valid = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init([0, 0]), .init([20, 20])])
        var missing = valid
        missing.layoutName = "unknown-layout"
        var malformed = valid
        malformed.points = []
        let outcome: CADMarkupExportOutcome = await AppCADLoader.exportDXFWithMarkups(
            sourceURL: source, outputURL: out, markups: [valid, missing, malformed], layouts: []
        )
        #expect(outcome == .exported(writtenCount: 1, skippedCount: 2))
    }

    @Test func scheduledMarkupAndViewportFlushAreVisibleOnDisk() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
        let support = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let mark = CADMarkupItem(layoutName: "Model", tool: .arrow, color: .red, points: [.init([1, 2]), .init([4, 5])])
        AppCADMarkupStore.scheduleSave([], for: source)
        AppCADMarkupStore.scheduleSave([mark], for: source)
        #expect(AppCADMarkupStore.flushPending())
        let saved = AppCADMarkupStore.load(for: source, storeURL: support.appendingPathComponent("CADMarkups.json"))
        #expect(saved.map(\.id) == [mark.id])
        var view = CADPersistedViewState(layoutIndex: 0, centerX: 1, centerY: 2, pointsPerWorldUnit: 1,
                                         rotationRadians: 0, isFitted: false, hiddenLayerNames: [], measurementUnitRaw: "m",
                                         calibrationFactor: 1, updatedAt: 0)
        AppCADViewStateStore.scheduleSave(view, for: source)
        view.centerX = 50
        AppCADViewStateStore.scheduleSave(view, for: source)
        AppCADViewStateStore.flushPending()
        let actual = AppCADViewStateStore.load(for: source, storeURL: support.appendingPathComponent("CADViewStates.json"))
        #expect(actual?.centerX == 50)
    }
}
