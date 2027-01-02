import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct HandoffCompletenessTests {
    @Test func missingOriginalsBlockHandoffAndRemoveTemporaryArchive() async throws {
        try await withProject { store, project in
            let photo = "\(UUID().uuidString).jpg"
            let drawing = "\(UUID().uuidString).dwg"
            let receipt = "\(UUID().uuidString).pdf"
            store.replaceDailyLogs([
                DailyLog(date: BusinessDateValue(legacyText: "2026-05-03"), weather: "晴", content: "施工",
                         workers: NumericInputSupport.quantity("2"), photos: [LogPhoto(fileName: photo)], projectId: project.id)
            ])
            store.replaceProjectDrawings([
                ProjectDrawing(projectId: project.id, name: "水电图", fileName: drawing, fileType: "dwg")
            ])
            store.replaceProjectDocuments([
                ProjectDocument(projectId: project.id, title: "票据", fileName: receipt)
            ])
            let before = temporaryHandoffs()
            do {
                let outcome = try await export(project, from: store)
                ExportFileURLPreparer.cleanup(fileURL: outcome.preparedFileURL)
                Issue.record("An incomplete handoff must never reach the file exporter")
            } catch let error as ProjectHandoffPackageError {
                guard case let .missingOriginals(count, examples) = error else { throw error }
                #expect(count == 3)
                #expect(examples.count == 3)
                #expect(error.localizedDescription.contains("3"))
                for name in [photo, drawing, receipt] {
                    #expect(error.localizedDescription.contains(name))
                }
            }
            #expect(!store.isExportingBackup)
            #expect(temporaryHandoffs().subtracting(before).isEmpty)
        }
    }

    @Test func completeHandoffIncludesOriginalAndIgnoresOtherProjectMissingFiles() async throws {
        try await withProject { store, project in
            let other = Project(name: "其他项目", location: "")
            let data = Data("Synthetic handoff receipt".utf8)
            let name = try ProjectDocumentStorage.saveDataOrThrow(data: data, projectId: project.id, fileExtension: "txt")
            defer { ProjectDocumentStorage.deletePermanently(fileNames: [name]) }
            store.replaceProjects([project, other])
            store.replaceProjectDocuments([
                ProjectDocument(projectId: project.id, title: "票据", fileName: name),
                ProjectDocument(projectId: other.id, title: "缺失票据", fileName: "\(UUID().uuidString).pdf")
            ])
            let outcome = try await export(project, from: store)
            defer { ExportFileURLPreparer.cleanup(fileURL: outcome.preparedFileURL) }
            #expect(outcome.verifiedComplete)
            #expect(!store.isExportingBackup)
            let manifest = try BackupArchiveService.validateArchive(at: outcome.preparedFileURL)
            #expect(manifest.scope == .partial)
            let decoded = try BackupArchiveService.decodeBackup(from: outcome.preparedFileURL)
            #expect(decoded.projects.map(\.id) == [project.id])
            #expect(decoded.projectDocuments.map(\.fileName) == [name])
            #expect(decoded.documentFiles.map(\.data) == [data])
        }
    }

    @Test func cancellationAfterLastWriteReleasesLeaseAndRemovesTemporaryArchive() async throws {
        try await withProject { store, project in
            let cancel = TaskCancellationRelay()
            let before = temporaryHandoffs()
            do {
                let outcome = try await ProjectHandoffPackageService.exportArchive(
                    projectID: project.id, projectName: project.name, store: store,
                    progress: { if $0.completedSteps == $0.totalSteps { cancel.cancel() } },
                    shouldCancel: { cancel.isCancelled() }
                )
                ExportFileURLPreparer.cleanup(fileURL: outcome.preparedFileURL)
                Issue.record("Cancelled handoff reached the file exporter")
            } catch BackupArchiveError.cancelled { }
            #expect(cancel.isCancelled())
            #expect(!store.isExportingBackup)
            #expect(temporaryHandoffs().subtracting(before).isEmpty)
        }
    }

    private func temporaryHandoffs() -> Set<URL> {
        Set(BackupImportExportTestSupport.temporaryFiles(withPrefix: "project-handoff-"))
    }

    private func export(_ project: Project, from store: DataStore) async throws -> BackupExportOutcome {
        try await ProjectHandoffPackageService.exportArchive(
            projectID: project.id, projectName: project.name, store: store,
            progress: { _ in }, shouldCancel: { false }
        )
    }

    private func withProject(_ body: @MainActor (DataStore, Project) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory)
        defer {
            store.dataHealthScanTask?.cancel()
            try? FileManager.default.removeItem(at: directory)
        }
        await store.awaitInitialLoad()
        let project = Project(name: "交接测试", location: "")
        store.replaceProjects([project])
        try await body(store, project)
    }
}
