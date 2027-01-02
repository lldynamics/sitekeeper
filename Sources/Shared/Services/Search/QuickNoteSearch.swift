import Foundation
import Observation

enum QuickNoteSearch {
    static func filter(_ notes: [QuickNote], projects: [Project], keyword: String) -> [QuickNote] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        func newestFirst(_ a: QuickNote, _ b: QuickNote) -> Bool {
            Formatters.isLater(a.createdAt, than: b.createdAt)
        }
        guard !query.isEmpty else { return notes.sorted(by: newestFirst) }
        var matchingProjects: [UUID: Bool] = [:]
        for project in projects where matchingProjects[project.id] == nil {
            if Task.isCancelled { return [] }
            matchingProjects[project.id] = project.name.localizedStandardContains(query)
        }
        // Equal dates can have different original spellings. Search exactly the stored text.
        var dateMatches: [String: Bool] = [:]
        func matchesDate(_ text: String) -> Bool {
            if let match = dateMatches[text] { return match }
            let match = text.localizedStandardContains(query)
            if dateMatches.count < 512 { dateMatches[text] = match }
            return match
        }
        var matches: [QuickNote] = []
        for note in notes {
            if Task.isCancelled { return [] }
            if note.projectId.flatMap({ matchingProjects[$0] }) == true ||
                note.title.localizedStandardContains(query) ||
                note.content.localizedStandardContains(query) ||
                matchesDate(note.createdAt.storageText) ||
                matchesDate(note.updatedAt.storageText) ||
                (!note.attachments.isEmpty && QuickNoteText.attachmentSummary(note.attachments).localizedStandardContains(query)) {
                matches.append(note)
            }
        }
        return matches.sorted(by: newestFirst)
    }
}

struct QuickNoteSearchRequest: Equatable {
    let version: Int
    let keyword: String
}

@MainActor
@Observable
final class QuickNoteSearchModel {
    typealias Search = @Sendable ([QuickNote], [Project], String) async -> [QuickNote]

    private(set) var notes: [QuickNote] = []
    private var generation = 0
    private let search: Search

    init(search: @escaping Search = { QuickNoteSearch.filter($0, projects: $1, keyword: $2) }) {
        self.search = search
    }

    func refresh(notes: [QuickNote], projects: [Project], keyword: String,
                 debounce: Duration = .milliseconds(150)) async {
        generation &+= 1
        let requestedGeneration = generation
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyword.isEmpty, !(await DebouncedTask.wait(for: debounce)) { return }
        guard !Task.isCancelled, generation == requestedGeneration else { return }

        // The view supplies value snapshots; filtering never reads its live store.
        let search = search
        let work = Task.detached(priority: .userInitiated) {
            await search(notes, projects, keyword)
        }
        let results = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled, generation == requestedGeneration else { return }
        self.notes = results
    }
}
