import Foundation

@MainActor
protocol ProjectAcceptancePhotoSource {
    func canAttachLogPhotos(_ names: Set<String>, projectID: UUID) -> Bool
}

/// Persists field/hidden-work acceptance checklists under the project save lock.
@MainActor
enum ProjectAcceptanceService {
    static func save(
        _ value: ProjectAcceptanceRecord,
        projectID: UUID,
        expected: ProjectAcceptanceRecord?,
        store: any BusinessWorkflowStore,
        persist: (() async throws -> Void)? = nil
    ) async throws {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        guard store.savingPaymentProjects.insert(projectID).inserted else {
            throw ProjectChangeOrderService.SaveError.inProgress
        }
        defer { store.savingPaymentProjects.remove(projectID) }
        guard var project = store.projects.first(where: { $0.id == projectID }) else {
            throw BusinessWorkflowError.missingSource
        }
        let previous = project.acceptanceRecords.first { $0.id == value.id }
        guard previous == expected else { throw BusinessWorkflowError.staleSource }
        try value.validate(projectID: projectID, documents: store.projectDocuments)
        // Existing links outlive their logs. Recheck only newly selected files against
        // the live project, after loading and before publishing any changes.
        let added = Set(value.photoFileNames).subtracting(previous?.photoFileNames ?? [])
        if !added.isEmpty {
            guard let source = store as? any ProjectAcceptancePhotoSource,
                  source.canAttachLogPhotos(added, projectID: projectID) else {
                throw ProjectAcceptanceRecord.ValidationError.invalidPhotoReference
            }
        }
        if let index = project.acceptanceRecords.firstIndex(where: { $0.id == value.id }) {
            project.acceptanceRecords[index] = value
        } else {
            project.acceptanceRecords.insert(value, at: 0)
        }
        guard store.updateProject(project) else { throw BusinessWorkflowError.missingSource }
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
        } catch {
            rollbackSave(value: value, previous: previous, projectID: projectID, store: store)
            throw error
        }
    }

    static func delete(
        id: UUID,
        projectID: UUID,
        expected: ProjectAcceptanceRecord,
        store: any BusinessWorkflowStore,
        persist: (() async throws -> Void)? = nil
    ) async throws {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        guard store.savingPaymentProjects.insert(projectID).inserted else {
            throw ProjectChangeOrderService.SaveError.inProgress
        }
        defer { store.savingPaymentProjects.remove(projectID) }
        guard var project = store.projects.first(where: { $0.id == projectID }) else {
            throw BusinessWorkflowError.missingSource
        }
        guard let index = project.acceptanceRecords.firstIndex(where: { $0.id == id }),
              project.acceptanceRecords[index] == expected else {
            throw BusinessWorkflowError.staleSource
        }
        project.acceptanceRecords.remove(at: index)
        guard store.updateProject(project) else { throw BusinessWorkflowError.missingSource }
        do {
            if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
        } catch {
            if var current = store.projects.first(where: { $0.id == projectID }),
               !current.acceptanceRecords.contains(where: { $0.id == id }) {
                let targetIndex = min(index, current.acceptanceRecords.count)
                current.acceptanceRecords.insert(expected, at: targetIndex)
                store.updateProject(current)
            }
            throw error
        }
    }

    private static func rollbackSave(
        value: ProjectAcceptanceRecord,
        previous: ProjectAcceptanceRecord?,
        projectID: UUID,
        store: any BusinessWorkflowStore
    ) {
        if var current = store.projects.first(where: { $0.id == projectID }),
           current.acceptanceRecords.first(where: { $0.id == value.id }) == value {
            if let index = current.acceptanceRecords.firstIndex(where: { $0.id == value.id }), let previous {
                current.acceptanceRecords[index] = previous
            } else {
                current.acceptanceRecords.removeAll { $0.id == value.id }
            }
            store.updateProject(current)
        }
    }
}
