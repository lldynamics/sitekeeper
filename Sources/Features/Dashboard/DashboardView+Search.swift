import SwiftUI

@MainActor @Observable
final class DashboardSearchSelection {
    var text = ""
    var projectID: UUID?
    var category: RealtimeSearchSuggestion.Category?

    var keyword: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A tap can arrive after the user changed the query or its underlying
    /// records but before SwiftUI replaced the old row.
    func accept(
        _ suggestion: RealtimeSearchSuggestion,
        displayedFor request: DashboardSearchRequest,
        current: DashboardSearchRequest,
        model: DashboardSearchModel
    ) -> Bool {
        guard request == current, !keyword.isEmpty, request.keyword == keyword,
              request.projectID == projectID, request.category == category,
              model.suggestions(for: request).contains(suggestion) else { return false }
        text = ""
        return true
    }

    func reconcileProject(contains: (UUID) -> Bool) {
        guard let id = projectID, !contains(id) else { return }
        // Do not widen an in-progress project query to all projects.
        text = ""
        projectID = nil
    }
}

extension DashboardView {
    var globalSearchInput: some View {
        DashboardSearchSection(
            selection: dashboardSearch,
            masked: $privacyMaskAmountsEnabled,
            onSelect: { openDashboardDestination(dashboardDestination(for: $0)) }
        )
    }
}

// The workspace retains the query and scopes, never the rows or a pending
// presentation. A remounted search refreshes from the current stores.
private struct DashboardSearchSection: View {
    @Environment(DataStore.self) private var store
    @Environment(ProjectStore.self) private var projectStore
    @Environment(FinanceStore.self) private var financeStore
    @Environment(\.locale) private var dashboardSearchLocale
    @Bindable var selection: DashboardSearchSelection
    @Binding var masked: Bool
    @State private var model = DashboardSearchModel()
    let onSelect: (RealtimeSearchSuggestion) -> Void

    var body: some View {
        let request = dashboardSearchRequest
        DashboardGlobalSearch(
            text: $selection.text, projectID: $selection.projectID, category: $selection.category,
            projects: projectStore.projects,
            selectedProjectName: selection.projectID.flatMap { projectStore.projectsByID[$0]?.name },
            suggestions: model.suggestions(for: request),
            isSearching: model.isSearching(for: request),
            onSelect: { suggestion in
                guard store.canEditBusinessData,
                      selection.accept(suggestion, displayedFor: request, current: dashboardSearchRequest, model: model)
                else { return }
                onSelect(suggestion)
            }
        )
        .task(id: request) {
            let snapshot = request.keyword.isEmpty ? DashboardSearchSnapshot() : dashboardSearchSnapshot
            await model.refresh(snapshot: snapshot, request: request)
        }
    }

    private var dashboardSearchRequest: DashboardSearchRequest {
        let keyword = selection.keyword
        guard !keyword.isEmpty else { return DashboardSearchRequest(keyword: "", masked: masked) }
        let versions = store.persistenceVersions
        let keys = ["projects", "dailyLogs", "siteTodos", "quickNotes", "projectContacts",
                    "projectFinancialRecords", "projectDrawings", "projectDocuments", "quoteItems",
                    "supplierProfiles", "materialPriceEntries", "constructionMethods"]
        return DashboardSearchRequest(
            keyword: keyword,
            projectID: selection.projectID, category: selection.category,
            collectionVersions: keys.map { versions[$0, default: 0] },
            language: dashboardSearchLocale.identifier + AppLanguage.current.resourceLanguageCode,
            timeZoneIdentifier: projectStore.dayContext.calendar.timeZone.identifier,
            storeSource: ObjectIdentifier(store), projectSource: ObjectIdentifier(projectStore),
            financeSource: ObjectIdentifier(financeStore), libraryEpoch: store.persistenceEpoch, masked: masked
        )
    }

    private var dashboardSearchSnapshot: DashboardSearchSnapshot {
        DashboardSearchSnapshot(
            projects: projectStore.projects, contacts: projectStore.projectContacts,
            suppliers: store.supplierProfiles, materials: store.materialPriceEntries,
            methods: store.constructionMethods, logs: projectStore.dailyLogs,
            todos: projectStore.siteTodos, notes: projectStore.quickNotes,
            quotes: financeStore.quoteItems, financialRecords: projectStore.projectFinancialRecords,
            drawings: projectStore.projectDrawings, documents: projectStore.projectDocuments
        )
    }
}
