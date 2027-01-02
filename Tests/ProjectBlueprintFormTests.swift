import Foundation
import Testing
@testable import sitekeeper

@Suite(.serialized, SharedSandbox())
struct ProjectBlueprintFormTests {
    private func source() throws -> Project {
        let start = try #require(CalendarDay("2026-04-01"))
        let end = try #require(CalendarDay("2026-04-11"))
        return Project(
            name: "一期", location: "", startDate: .day(start), expectedEndDate: .day(end),
            requiredDocumentCategories: [.constructionMaterial, .constructionRecord]
        )
    }

    @Test func switchingAndClearingBlueprintRestoresOriginalFields() throws {
        let first = try source()
        let second = Project(name: "无工期", location: "", requiredDocumentCategories: [.processAcceptance])
        var form = ProjectBlueprintForm(startDate: try #require(CalendarDay("2026-05-01")?.date(in: .current)))
        let originalEnd = form.expectedEndDate
        form.requiredDocumentCategories = [.constructionSurvey]
        form.selectSource(first)
        #expect(form.requiredDocumentCategories == Set(first.requiredDocumentCategories))
        #expect(CalendarDay(date: form.expectedEndDate).storageText == "2026-05-11")
        form.options.copyDocumentRequirements = false
        #expect(form.requiredDocumentCategories == [.constructionSurvey])
        form.selectSource(second)
        #expect(form.expectedEndDate == originalEnd)
        #expect(form.requiredDocumentCategories == [.constructionSurvey])
        form.options.copyDocumentRequirements = true
        #expect(form.requiredDocumentCategories == [.processAcceptance])
        form.selectSource(first)
        form.selectSource(nil)
        #expect(form.sourceProjectID == nil)
        #expect(form.expectedEndDate == originalEnd)
        #expect(form.requiredDocumentCategories == [.constructionSurvey])
    }

    @Test func explicitEditsSurviveSourceAndStartDateChanges() throws {
        var form = ProjectBlueprintForm(startDate: try #require(CalendarDay("2026-05-01")?.date(in: .current)))
        form.selectSource(try source())
        form.startDate = try #require(CalendarDay("2026-05-04")?.date(in: .current))
        #expect(CalendarDay(date: form.expectedEndDate).storageText == "2026-05-14")
        let manualEnd = try #require(CalendarDay("2026-06-20")?.date(in: .current))
        form.expectedEndDate = manualEnd
        form.requiredDocumentCategories.remove(.constructionMaterial)
        #expect(!form.options.copyDocumentRequirements)
        form.startDate = try #require(CalendarDay("2026-05-07")?.date(in: .current))
        form.selectSource(Project(name: "三期", location: "", requiredDocumentCategories: [.completionAcceptance]))
        #expect(form.requiredDocumentCategories == [.constructionRecord])
        #expect(form.expectedEndDate == manualEnd)
        form.selectSource(nil)
        #expect(form.requiredDocumentCategories == [.constructionRecord])
        #expect(form.expectedEndDate == manualEnd)
    }

    @Test @MainActor func savingAndReloadingUsesFinalChecklistAndKeepsClonedTasks() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let original = try source()
        try store.createProject(original)
        store.appendProgressTask(ProgressTask(
            projectId: original.id, title: "测量", startDate: original.startDate,
            dueDate: original.expectedEndDate, completion: 0.5, note: ""
        ))
        var form = ProjectBlueprintForm(startDate: try #require(CalendarDay("2026-05-01")?.date(in: .current)))
        form.selectSource(original)
        form.requiredDocumentCategories = [.completionAcceptance]
        form.expectedEndDate = try #require(CalendarDay("2026-05-19")?.date(in: .current))
        let edited = try form.create(Project(name: "二期", location: ""), in: store)
        #expect(edited.clonedRecordCount == 1)
        form.options.copyDocumentRequirements = true
        let copied = try form.create(Project(name: "三期", location: ""), in: store)
        form.selectSource(nil)
        let blank = try form.create(Project(name: "空白项目", location: ""), in: store)
        #expect(blank.clonedRecordCount == 0)
        try await store.flushSaveOrThrow()

        let reloaded = DataStore(storageDirectory: directory)
        await reloaded.awaitInitialLoad()
        let projects = reloaded.projectStore.projectsByID
        let saved = try #require(projects[edited.project.id])
        #expect(saved.requiredDocumentCategories == [.completionAcceptance])
        #expect(saved.startDate.storageText == "2026-05-01")
        #expect(saved.expectedEndDate.storageText == "2026-05-19")
        #expect(projects[copied.project.id]?.requiredDocumentCategories == original.requiredDocumentCategories)
        #expect(projects[blank.project.id]?.requiredDocumentCategories == [.completionAcceptance])
        #expect(projects[original.id]?.requiredDocumentCategories == original.requiredDocumentCategories)
        #expect(reloaded.progressTasks.contains { $0.projectId == saved.id && $0.startDate == saved.startDate })
        #expect(!reloaded.progressTasks.contains { $0.projectId == blank.project.id })
    }
}
