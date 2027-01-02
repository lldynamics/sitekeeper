import Foundation

/// Resolve only at the start of a new entry. Lists and edits retain their own scope.
enum EntryProjectContext {
    static func resolve(_ projects: [Project], selected: String, explicit: UUID? = nil) -> Project? {
        if let explicit { return projects.first { $0.id == explicit } }
        let id = UUID(uuidString: selected)
        var candidate: Project?
        var count = 0
        for project in projects where project.status == .active || project.status == .paused {
            if project.id == id { return project }
            candidate = project
            count += 1
        }
        return count == 1 ? candidate : nil
    }
}

@MainActor
extension DataStore {
    var currentEntryProjectID: UUID? {
        EntryProjectContext.resolve(projects, selected: UserPreferencesStore.shared.string(UserPreferenceKeys.dashboardCurrentProjectId))?.id
    }
}
