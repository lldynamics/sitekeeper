import Testing
import Foundation
import UIKit
@testable import sitekeeper

extension DataStoreTests {
    @Test func acceptanceSaveRechecksNewPhotosAndPreservesExistingOrphanedLinks() async throws {
        let image = try TestFixtures.makeJPEGData()
        let selected = try PhotoStorage.saveOrThrow(original: image, logId: UUID())
        defer { PhotoStorage.delete(fileNames: [selected]) }
        let project = Project(name: "Project", location: "")
        let other = Project(name: "Other", location: "")
        let record = ProjectAcceptanceRecord(title: "Inspection", items: [.init(title: "Item")], photoFileNames: [selected])
        testStore.replaceProjects([project, other])
        var log = DailyLog(date: .today(), weather: "", content: "Source", workers: .zero,
                           photoFileName: selected, projectId: project.id)
        testStore.replaceDailyLogs([log])
        testStore.removeDailyLogs(ids: [log.id])
        await #expect(throws: ProjectAcceptanceRecord.ValidationError.invalidPhotoReference) {
            try await testStore.saveProjectAcceptanceRecord(record, projectID: project.id, expected: nil)
        }
        log.projectId = other.id
        testStore.replaceDailyLogs([log])
        await #expect(throws: ProjectAcceptanceRecord.ValidationError.invalidPhotoReference) {
            try await testStore.saveProjectAcceptanceRecord(record, projectID: project.id, expected: nil)
        }
        #expect(testStore.projects.first?.acceptanceRecords.isEmpty == true)
        log.projectId = project.id
        testStore.replaceDailyLogs([log])
        try await testStore.saveProjectAcceptanceRecord(record, projectID: project.id, expected: nil)
        testStore.removeDailyLogs(ids: [log.id])
        var edited = record
        edited.conclusion = "Updated"
        try await testStore.saveProjectAcceptanceRecord(edited, projectID: project.id, expected: record)
        let missing = "\(UUID().uuidString).jpg"
        log.photoFileName = missing
        testStore.replaceDailyLogs([log])
        var invalid = edited
        invalid.photoFileNames.append(missing)
        await #expect(throws: ProjectAcceptanceRecord.ValidationError.invalidPhotoReference) {
            try await testStore.saveProjectAcceptanceRecord(invalid, projectID: project.id, expected: edited)
        }
        #expect(testStore.projects.first?.acceptanceRecords == [edited])
        #expect(!testStore.savingPaymentProjects.contains(project.id))
    }

    @Test func acceptanceEditorShowsRestoredPhotosWithoutSourceLogsAndRetainsLogDetails() {
        let projectID = UUID()
        let record = ProjectAcceptanceRecord(title: "Inspection", photoFileNames: ["own.jpg", "shared.jpg"])
        let restored = ProjectAcceptanceEditorSheet(projectID: projectID, record: record, expected: record, candidatePhotos: [])
        #expect(restored.candidatePhotos.map(\.fileName) == record.photoFileNames)

        let logPhoto = AcceptancePhotoAttachment(fileName: "SHARED.JPG", dateText: "2026-01-01", tagText: "Tag", note: "Original")
        let editor = ProjectAcceptanceEditorSheet(projectID: projectID, record: record, expected: record, candidatePhotos: [logPhoto])
        #expect(editor.candidatePhotos.map(\.fileName) == ["shared.jpg", "own.jpg"])
        #expect(editor.candidatePhotos.first?.note == "Original")
        #expect(editor.candidatePhotos.first?.dateText == logPhoto.dateText)
    }

    @Test func acceptancePhotosSurviveLogRemovalAndSnapshotIncludesEachOriginalOnce() throws {
        let image = try TestFixtures.makeJPEGData()
        let shared = try PhotoStorage.saveOrThrow(original: image, logId: UUID())
        defer { PhotoStorage.delete(fileNames: [shared]) }
        let only = try PhotoStorage.saveOrThrow(original: image, logId: UUID())
        defer { PhotoStorage.delete(fileNames: [only]) }
        let record = ProjectAcceptanceRecord(title: "Evidence", photoFileNames: [shared, only])
        let project = Project(name: "Site", location: "", acceptanceRecords: [record])
        let log = DailyLog(date: .today(), weather: "", content: "Source", workers: .zero, photoFileName: shared, projectId: project.id)
        let todo = SiteTodo(title: "Repair", rectificationBeforePhotoFileName: shared, projectId: project.id)
        testStore.replaceProjects([project])
        testStore.replaceDailyLogs([log])
        testStore.replaceSiteTodos([todo])
        let backup = testStore.makeSnapshot(includePhotoFiles: true)
        #expect(backup.photoFiles.map(\.fileName) == [shared, only].sorted())
        #expect(backup.photoFiles.allSatisfy { $0.data == image })
        #expect(testStore.makeSnapshot(includePhotoFiles: false).photoFiles.isEmpty)
        testStore.removeDailyLogs(ids: [log.id])
        testStore.removeSiteTodos(ids: [todo.id])
        #expect(testStore.unreferencedPhotos([shared.lowercased(), only, "free.jpg"]) == ["free.jpg"])
        let orphans = PhotoStorage.orphanFileNames(logs: [], todos: [], projects: testStore.projects)
        #expect(!orphans.contains(shared) && !orphans.contains(only))
    }

    @Test func cleanupSelectsAcceptanceOnlyPhotosAndPreservesOtherProjectAliases() {
        let first = Project(name: "A", location: "", acceptanceRecords: [
            ProjectAcceptanceRecord(title: "A", photoFileNames: ["only.jpg", "shared.jpg"])
        ])
        let second = Project(name: "B", location: "", acceptanceRecords: [
            ProjectAcceptanceRecord(title: "B", photoFileNames: ["SHARED.JPG"])
        ])
        testStore.replaceProjects([first, second])
        let result = testStore.clearProjectPhotoReferences(projectId: first.id)
        #expect(result.photoFileNames == ["only.jpg"])
        #expect(testStore.projects.first?.acceptanceRecords.first?.photoFileNames.isEmpty == true)
        #expect(testStore.projects.last?.acceptanceRecords == second.acceptanceRecords)
    }

    @Test func legacyAndStructuredPhotosStaySelectableAcrossSnapshots() throws {
        var log = DailyLog(date: BusinessDateValue(legacyText: "2026-05-16"), weather: "", content: "Test",
                           workers: NumericInputSupport.quantity("2"), photoFileName: "legacy.jpg")
        let recent = LogPhoto(fileName: "today.jpg")
        log.photos = [recent]
        let selected = try #require(log.photoAttachments.first?.id)
        #expect(log.photoAttachments.map(\.id) == [selected, recent.id])
        #expect(selected != log.id && selected != recent.id)
        log.photoFileName = "replacement.jpg"
        #expect(log.photoAttachments.first?.id != selected)
        log.photoFileName = recent.fileName
        #expect(log.photoAttachments.map(\.id) == [recent.id])
    }

    @Test func projectPhotoCleanupClearsReferencesAndKeepsSharedFiles() throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let projectA = UUID()
        let projectB = UUID()
        let targetLog = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-16"),
            weather: "晴",
            content: "日志",
            workers: NumericInputSupport.quantity("2"),
            photoFileName: "legacy.jpg",
            photos: [
                LogPhoto(fileName: "target.jpg"),
                LogPhoto(fileName: "shared.jpg")
            ],
            projectId: projectA
        )
        let otherLog = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-17"),
            weather: "晴",
            content: "其他",
            workers: NumericInputSupport.quantity("1"),
            photos: [LogPhoto(fileName: "shared.jpg")],
            projectId: projectB
        )
        let targetTodo = SiteTodo(
            title: "整改",
            rectificationBeforePhotoFileName: "before.jpg",
            rectificationAfterPhotoFileName: "after.jpg",
            projectId: projectA
        )
        let otherTodo = SiteTodo(
            title: "其他整改",
            rectificationBeforePhotoFileName: "other-before.jpg",
            projectId: projectB
        )
        testStore.replaceDailyLogs([targetLog, otherLog])
        testStore.replaceSiteTodos([targetTodo, otherTodo])

        let result = testStore.clearProjectPhotoReferences(projectId: projectA)

        let cleanedLog = try #require(testStore.dailyLogs.first { $0.id == targetLog.id })
        let untouchedLog = try #require(testStore.dailyLogs.first { $0.id == otherLog.id })
        let cleanedTodo = try #require(testStore.siteTodos.first { $0.id == targetTodo.id })
        let untouchedTodo = try #require(testStore.siteTodos.first { $0.id == otherTodo.id })
        #expect(cleanedLog.photoFileName == nil)
        #expect(cleanedLog.photos.isEmpty)
        #expect(untouchedLog.allPhotoFileNames == ["shared.jpg"])
        #expect(cleanedTodo.rectificationBeforePhotoFileName == nil)
        #expect(cleanedTodo.rectificationAfterPhotoFileName == nil)
        #expect(untouchedTodo.rectificationBeforePhotoFileName == "other-before.jpg")
        #expect(result.photoFileNames == Set(["legacy.jpg", "target.jpg", "before.jpg", "after.jpg"]))
    }

    @Test func updateDailyLogPhotoPromotesLegacyPhotoIntoStructuredPhotos() throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let log = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-16"),
            weather: "晴",
            content: "日志",
            workers: NumericInputSupport.quantity("2"),
            photoFileName: "legacy.jpg"
        )
        testStore.replaceDailyLogs([log])

        let updated = testStore.updateDailyLogPhoto(
            logId: log.id,
            photoId: UUID(),
            legacyFileName: "legacy.jpg",
            note: "现场门口",
            tag: .hiddenWork
        )

        #expect(updated)
        let stored = try #require(testStore.dailyLogs.first)
        #expect(stored.photoFileName == "legacy.jpg")
        #expect(stored.photos.count == 1)
        #expect(stored.photos.first?.fileName == "legacy.jpg")
        #expect(stored.photos.first?.note == "现场门口")
        #expect(stored.photos.first?.tag == .hiddenWork)
    }

    @Test func removeDailyLogPhotoRepairsPrimaryPhotoReference() throws {
        testStore.clearAllBusinessData(deleteStoredFiles: false)
        let firstPhoto = LogPhoto(fileName: "first.jpg")
        let secondPhoto = LogPhoto(fileName: "second.jpg")
        let log = DailyLog(
            date: BusinessDateValue(legacyText: "2026-05-16"),
            weather: "晴",
            content: "日志",
            workers: NumericInputSupport.quantity("2"),
            photoFileName: "first.jpg",
            photos: [firstPhoto, secondPhoto]
        )
        testStore.replaceDailyLogs([log])

        let deletedFileName = testStore.removeDailyLogPhoto(
            logId: log.id,
            photoId: firstPhoto.id,
            legacyFileName: firstPhoto.fileName
        )

        #expect(deletedFileName == "first.jpg")
        let stored = try #require(testStore.dailyLogs.first)
        #expect(stored.photoFileName == "second.jpg")
        #expect(stored.photos.map(\.fileName) == ["second.jpg"])
    }
}
