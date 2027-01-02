import Foundation
import Testing
@testable import sitekeeper

@MainActor
struct LargeDataPerformanceTests {
    @Test func projectFileSearchVersionAdvancesOnceForLargeBatch() {
        let store = ProjectStore()
        let initialVersion = store.fileSearchVersion
        let projects = (0..<10_000).map { index in
            Project(name: "性能项目 \(index)", location: "区域 \(index % 20)", status: .active)
        }

        store.setProjects(projects)

        #expect(store.projects.count == 10_000)
        #expect(store.fileSearchVersion == initialVersion + 1)
    }

    @Test func searchableCollectionMutationsInvalidateFileSearchVersion() {
        let store = ProjectStore()
        let projectID = UUID()
        let initialVersion = store.fileSearchVersion

        store.setProjects([Project(id: projectID, name: "项目", location: "", status: .active)])
        store.setDailyLogs([DailyLog(date: BusinessDateValue(legacyText: "2026-07-13"), weather: "晴", content: "日志", workers: NumericInputSupport.quantity("1"), projectId: projectID)])
        store.setSiteTodos([SiteTodo(title: "待办", projectId: projectID)])
        store.setProjectDrawings([ProjectDrawing(projectId: projectID, name: "图纸", fileName: "a.pdf", fileType: "pdf")])
        store.setProjectDocuments([ProjectDocument(projectId: projectID, title: "资料", fileName: "b.pdf")])
        store.setQuickNotes([QuickNote(title: "随手记", projectId: projectID)])

        #expect(store.fileSearchVersion == initialVersion + 6)
    }

    @Test func bigramIndexFindsRareMatchInLargeFileCollection() async throws {
        let rows = (0..<10_000).map { index in
            ProjectFileSearchIndexRow(
                id: "row-\(index)",
                searchableText: index == 7_777 ? "地下室防水验收 报告" : "常规资料 项目 \(index)",
                sortDate: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }

        let service = try ProjectFileSearchIndexService(rows: rows)
        let ids = try await service.search(keyword: "防水验收")

        #expect(ids == ["row-7777"])
    }

    @Test func fileIndexVerifiesSubstringsAndKeepsStableDateOrder() async throws {
        let old = Date(timeIntervalSince1970: 0)
        let latest = Date(timeIntervalSince1970: 1)
        let service = try ProjectFileSearchIndexService(rows: [
            .init(id: "old", searchableText: "café施工", sortDate: old),
            .init(id: "first", searchableText: "CAFE施工", sortDate: latest),
            .init(id: "separate", searchableText: "CAFE 工程 E施工", sortDate: latest),
            .init(id: "second", searchableText: "cafe施工", sortDate: latest)
        ])

        #expect(try await service.search(keyword: "  Café施工  ") == ["first", "second", "old"])
        #expect(try await service.search(keyword: "工") == ["first", "separate", "second", "old"])
        #expect(try await service.search(keyword: "不存在").isEmpty)
        #expect(try await service.search(keyword: " \n ").isEmpty)
    }

    @Test func persistenceSkipsIdenticalSnapshotWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("datastore-identical-write-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let actor = DataStorePersistenceActor(storeURL: directory.appendingPathComponent("store.json"))
        let snapshot = TestFixtures.projectSnapshot(projectName: "相同内容")

        #expect(try await actor.persist(snapshot: snapshot))
        #expect(try await !actor.persist(snapshot: snapshot))
        #expect(try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "更新内容")))
    }
}
