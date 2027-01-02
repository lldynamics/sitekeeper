import SwiftUI

extension ProjectDetailContainer {
    func applyNavigationAndLifecycleModifiers<Content: View>(
        to content: Content,
        project: Project,
        snapshot: ProjectDetailSnapshot
    ) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                projectFieldActionBar(project: project)
            }
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(id: "project-add", placement: .topBarTrailing) {
                    projectAddMenu
                }
                ToolbarItem(id: "project-more", placement: .topBarTrailing) {
                    projectMoreMenu(project: project, snapshot: snapshot)
                }
            }
            .onAppear {
                handleOnAppear(snapshot: snapshot)
                // The overview anchor is below the summary. Keep the header in
                // view on first open, while still honoring deep links and taps.
                if routeState.mode != .overview {
                    syncSingleCanvasAnchorIfNeeded(for: routeState.mode)
                }
            }
            .onChange(of: routeState.mode) { _, newValue in
                if newValue != .finance {
                    routeState.financeJumpFilter = .none
                }
                syncSingleCanvasAnchorIfNeeded(for: newValue)
            }
            .onDisappear {
                exportState.cancelExportTask()
                flushPendingProjectDeletionIfNeeded()
            }
            .navigationDestination(isPresented: $showTodoFilterView) {
                SiteTodoView(initialProjectId: projectId)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .navigationDestination(item: $routeState.fieldCameraProjectID) { id in
                if id == projectId, projectStore.projectsByID[id] != nil {
                    WatermarkCameraToolView(initialProjectId: id, autoOpenCameraOnAppear: true)
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    ContentUnavailableView(AppLocalization.string("项目不存在"), systemImage: "questionmark.folder")
                }
            }
            .navigationDestination(item: $dataManagementDestination) { destination in
                DataManagementView(initialRoute: destination.route)
                    .navigationBarTitleDisplayMode(.inline)
            }
    }
}
