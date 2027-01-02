import Testing
import Foundation
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DrawingFileAvailabilityTests {
    @Test func repairRetainsIdentityAndRejectsStaleReplacement() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let drawing = ProjectDrawing(projectId: UUID(), name: "A", fileName: "", fileType: "dwg", version: "V3")
        store.replaceProjectDrawings([drawing])
        let source = directory.appendingPathComponent("original.dwg")
        try Data("AC1032".utf8).write(to: source)
        let repaired = try await store.repairMissingDrawing(drawing, from: source)
        defer { DrawingStorage.deletePermanently(fileNames: [repaired.fileName]) }
        #expect(repaired.id == drawing.id && repaired.version == "V3")
        #expect(DrawingStorage.exists(fileName: repaired.fileName))
        await #expect(throws: DataStore.PersistenceBlockedError.self) {
            try await store.repairMissingDrawing(drawing, from: source)
        }
        let reopened = DataStore(storageDirectory: directory)
        await reopened.awaitInitialLoad()
        #expect(reopened.projectDrawings.first?.fileName == repaired.fileName)
    }

    @Test func projectDrawingDecodesLegacyAvailabilityDefaults() throws {
        let projectID = UUID()
        let drawingID = UUID()
        let json = """
        {
          "id": "\(drawingID.uuidString)",
          "projectId": "\(projectID.uuidString)",
          "name": "总平图",
          "fileName": "site-plan.dwg",
          "fileType": "dwg"
        }
        """

        let drawing = try JSONDecoder().decode(ProjectDrawing.self, from: Data(json.utf8))

        #expect(drawing.fileAvailabilityStatus == .unknown)
        #expect(drawing.fileAvailabilityCheckedAt.isEmpty)
        #expect(drawing.externalOpenFailureReason.isEmpty)
        #expect(drawing.externalOpenFailedAt.isEmpty)
    }

    @Test func missingDrawingOpenPersistsAvailabilityFailure() throws {
        let store = DataStore()
        let drawing = ProjectDrawing(
            projectId: UUID(),
            name: "缺失图纸",
            fileName: "missing-\(UUID().uuidString).dwg",
            fileType: "dwg"
        )
        store.replaceProjectDrawings([drawing])

        let result = ProjectDetailAssetActions.previewDrawingURL(for: drawing, store: store)

        guard case .failure(let message) = result else {
            Issue.record("预期缺失图纸应打开失败")
            return
        }
        let updated = try #require(store.projectDrawings.first)
        #expect(updated.fileAvailabilityStatus == .missing)
        #expect(!updated.fileAvailabilityCheckedAt.isEmpty)
        #expect(updated.externalOpenFailureReason == message)
        #expect(!updated.externalOpenFailedAt.isEmpty)
    }

    @Test func externalOpenResultPersistsAndClearsFailureReason() throws {
        let store = DataStore()
        let drawing = ProjectDrawing(
            projectId: UUID(),
            name: "外部图纸",
            fileName: "external-\(UUID().uuidString).dxf",
            fileType: "dxf"
        )
        store.replaceProjectDrawings([drawing])

        ProjectDetailAssetActions.recordDrawingExternalOpenResult(
            completed: false,
            drawingID: drawing.id,
            store: store
        )

        var updated = try #require(store.projectDrawings.first)
        #expect(updated.fileAvailabilityStatus == .available)
        #expect(!updated.fileAvailabilityCheckedAt.isEmpty)
        #expect(!updated.externalOpenFailureReason.isEmpty)
        #expect(!updated.externalOpenFailedAt.isEmpty)

        ProjectDetailAssetActions.recordDrawingExternalOpenResult(
            completed: true,
            drawingID: drawing.id,
            store: store
        )

        updated = try #require(store.projectDrawings.first)
        #expect(updated.fileAvailabilityStatus == .available)
        #expect(updated.externalOpenFailureReason.isEmpty)
        #expect(updated.externalOpenFailedAt.isEmpty)
    }

    @Test func externalOpenFailureReasonSurvivesStoreReload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DrawingFileAvailabilityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let drawing = ProjectDrawing(
            projectId: UUID(),
            name: "外部打开失败图纸",
            fileName: "external-failed-\(UUID().uuidString).dwg",
            fileType: "dwg"
        )
        store.replaceProjectDrawings([drawing])

        ProjectDetailAssetActions.recordDrawingExternalOpenResult(
            completed: false,
            drawingID: drawing.id,
            store: store
        )

        let failed = try #require(store.projectDrawings.first)
        #expect(failed.fileAvailabilityStatus == .available)
        #expect(!failed.externalOpenFailureReason.isEmpty)
        #expect(!failed.externalOpenFailedAt.isEmpty)

        try await store.flushSaveOrThrow()

        let reloadedStore = DataStore(storageDirectory: directory)
        await reloadedStore.awaitInitialLoad()
        let persisted = try #require(reloadedStore.projectDrawings.first)
        #expect(persisted.id == drawing.id)
        #expect(persisted.fileAvailabilityStatus == .available)
        #expect(persisted.externalOpenFailureReason == failed.externalOpenFailureReason)
        #expect(persisted.externalOpenFailedAt == failed.externalOpenFailedAt)
    }

    @Test func drawingAvailabilityFiltersRespectProjectAndSearchScope() throws {
        let projectID = UUID()
        let otherProjectID = UUID()
        let projects = [
            Project(id: projectID, name: "A 项目", location: ""),
            Project(id: otherProjectID, name: "B 项目", location: "")
        ]
        let missing = ProjectDrawing(
            projectId: projectID,
            name: "总平图",
            fileName: "site-plan.dwg",
            fileType: "dwg",
            fileAvailabilityStatus: .missing
        )
        let failedExternalOpen = ProjectDrawing(
            projectId: projectID,
            name: "消防图",
            fileName: "fire.dxf",
            fileType: "dxf",
            fileAvailabilityStatus: .available,
            externalOpenFailureReason: "未选择外部软件"
        )
        let additionalDrawings = availabilityFilterControls(projectID: projectID, otherProjectID: otherProjectID)

        var model = DrawingListViewModel(
            projects: projects,
            drawings: [missing, failedExternalOpen] + additionalDrawings,
            selectedProjectID: projectID,
            searchText: "",
            recentDrawingIDs: [],
            availabilityFilter: .missing
        )

        #expect(model.count(for: .all) == 4)
        #expect(model.count(for: .current) == 3)
        #expect(model.count(for: .missing) == 1)
        #expect(model.count(for: .externalOpenFailed) == 1)
        #expect(model.count(for: .unchecked) == 1)
        #expect(model.filteredDrawings.map(\.id) == [missing.id])

        model.availabilityFilter = .externalOpenFailed
        #expect(model.filteredDrawings.map(\.id) == [failedExternalOpen.id])

        model.searchText = "总平"
        #expect(model.count(for: .all) == 1)
        #expect(model.count(for: .missing) == 1)
        #expect(model.count(for: .externalOpenFailed) == 0)
    }

    private func availabilityFilterControls(projectID: UUID, otherProjectID: UUID) -> [ProjectDrawing] {
        let unchecked = ProjectDrawing(
            projectId: projectID,
            name: "结构图",
            fileName: "structure.pdf",
            fileType: "pdf"
        )
        let historical = ProjectDrawing(
            projectId: projectID,
            name: "历史平面图",
            fileName: "old-plan.pdf",
            fileType: "pdf",
            isCurrentVersion: false,
            fileAvailabilityStatus: .available
        )
        let otherProjectMissing = ProjectDrawing(
            projectId: otherProjectID,
            name: "其他项目图纸",
            fileName: "other.dwg",
            fileType: "dwg",
            fileAvailabilityStatus: .missing
        )
        return [unchecked, historical, otherProjectMissing]
    }
}
