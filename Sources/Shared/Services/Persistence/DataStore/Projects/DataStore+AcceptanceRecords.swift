import Foundation
import PDFKit

extension DataStore: ProjectAcceptancePhotoSource {
    func canAttachLogPhotos(_ names: Set<String>, projectID: UUID) -> Bool {
        var unresolved = names
        for log in projectStore.dailyLogs(for: projectID) {
            unresolved.subtract(log.allPhotoFileNames)
            if unresolved.isEmpty { break }
        }
        return unresolved.isEmpty && names.allSatisfy { PhotoStorage.fileSize(for: $0) > 0 }
    }
}

@MainActor
extension DataStore {
    func saveProjectAcceptanceRecord(
        _ value: ProjectAcceptanceRecord,
        projectID: UUID,
        expected: ProjectAcceptanceRecord?
    ) async throws {
        try await ProjectAcceptanceService.save(value, projectID: projectID, expected: expected, store: self)
    }

    func deleteProjectAcceptanceRecord(
        id: UUID,
        projectID: UUID,
        expected: ProjectAcceptanceRecord
    ) async throws {
        try await ProjectAcceptanceService.delete(id: id, projectID: projectID, expected: expected, store: self)
    }

    enum PDFArchiveSource {
        case acceptance(ProjectAcceptanceRecord)
        case changeOrder(ProjectChangeOrder)

        func link(_ document: ProjectDocument, to project: inout Project, documents: [ProjectDocument]) throws {
            switch self {
            case .acceptance(let expected):
                guard let index = project.acceptanceRecords.firstIndex(where: { $0.id == expected.id }),
                      project.acceptanceRecords[index] == expected else { throw BusinessWorkflowError.staleSource }
                var value = expected
                value.archivedDocumentID = document.id
                value.updatedAt = .now()
                try value.validate(projectID: project.id, documents: [document])
                project.acceptanceRecords[index] = value
            case .changeOrder(let expected):
                guard let index = project.changeOrders.firstIndex(where: { $0.id == expected.id }),
                      project.changeOrders[index] == expected else { throw BusinessWorkflowError.staleSource }
                var value = expected
                value.documentIDs.append(document.id)
                try value.validate(projectID: project.id, documents: documents + [document])
                project.changeOrders[index] = value
            }
        }

        /// Roll back only this link. Other fields may have changed while persistence was suspended.
        func unlink(_ document: ProjectDocument, from project: inout Project, saved: Project) {
            switch self {
            case .acceptance(let expected):
                guard let index = project.acceptanceRecords.firstIndex(where: {
                    $0.id == expected.id && $0.archivedDocumentID == document.id
                }) else { return }
                if project.acceptanceRecords[index] == saved.acceptanceRecords.first(where: { $0.id == expected.id }) {
                    project.acceptanceRecords[index] = expected
                } else {
                    project.acceptanceRecords[index].archivedDocumentID = expected.archivedDocumentID
                }
            case .changeOrder(let expected):
                guard let index = project.changeOrders.firstIndex(where: { $0.id == expected.id }) else { return }
                project.changeOrders[index].documentIDs.removeAll { $0 == document.id }
            }
        }
    }

    /// Validate the source before writing the file. Publish the document and link in the same snapshot.
    @discardableResult
    func archiveGeneratedPDFDocument(
        pdfData: Data,
        projectID: UUID,
        source: PDFArchiveSource,
        title: String,
        category: ProjectDocumentCategory,
        responsiblePerson: String = "",
        formedAt: BusinessDateValue = .today(),
        workSection: String = "",
        note: String = "",
        persist: (() async throws -> Void)? = nil
    ) async throws -> ProjectDocument {
        await awaitInitialLoad()
        try requireBusinessWritesAllowed()
        guard savingPaymentProjects.insert(projectID).inserted else { throw ProjectChangeOrderService.SaveError.inProgress }
        defer { savingPaymentProjects.remove(projectID) }
        guard var project = projects.first(where: { $0.id == projectID }) else {
            throw BusinessWorkflowError.missingSource
        }
        guard let pdf = PDFDocument(data: pdfData), pdf.pageCount > 0 else {
            throw BusinessWorkflowError.invalidInput
        }
        var document = ProjectDocument(
            projectId: projectID,
            title: title,
            category: category,
            fileName: "",
            fileType: "pdf",
            pageCount: pdf.pageCount,
            submissionStatus: .confirmed,
            responsiblePerson: responsiblePerson,
            formedAt: formedAt,
            workSection: workSection,
            createdAt: .now(),
            note: note
        )
        try source.link(document, to: &project, documents: projectDocuments)
        try Task.checkCancellation()
        document.fileName = try ProjectDocumentStorage.savePDFOrThrow(data: pdfData, projectId: projectID)
        do {
            appendProjectDocument(document)
            guard updateProject(project) else { throw BusinessWorkflowError.missingSource }
            if let persist { try await persist() } else { try await flushSaveOrThrow() }
            return document
        } catch {
            if var current = projects.first(where: { $0.id == projectID }) {
                source.unlink(document, from: &current, saved: project)
                updateProject(current)
            }
            removeProjectDocuments(ids: [document.id])
            let live = Set(projectDocuments.map(\.fileName))
            DataStoreDeferredFileCleanup.projectDocumentFiles(
                [document.fileName].excludingFileAliases(in: live),
                summary: "project.abandonedGeneratedPDF"
            )?.perform()
            throw error
        }
    }
}
