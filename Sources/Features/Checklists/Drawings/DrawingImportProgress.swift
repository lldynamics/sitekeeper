import SwiftUI

@Observable @MainActor
final class DrawingImportProgress {
    private(set) var task: Task<Void, Never>?
    var committing = false
    var count = 0
    var total = 0

    func start(urls: [URL], projectID: UUID, strategy: ProjectDrawingImportStrategy,
               store: DataStore, summary: String, finished: @escaping (DrawingImportResult) -> Void,
               failed: @escaping (String) -> Void) {
        guard task == nil, !urls.isEmpty else { return }
        committing = false
        total = urls.count
        count = 0
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let result = try await DrawingImportCoordinator.importAndSave(
                    urls, projectId: projectID, strategy: strategy, store: store,
                    replacementCleanupSummary: summary, progress: { count, _ in
                        Task { @MainActor in self.count = count }
                    }, committing: { self.committing = true }
                )
                finished(result)
            } catch is CancellationError {
                return
            } catch {
                failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        if !committing { task?.cancel() }
    }
}

struct DrawingWorkOverlay: ViewModifier {
    let work: DrawingImportProgress
    func body(content: Content) -> some View {
        content.disabled(work.task != nil)
            .overlay {
                if work.task != nil {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(work.committing ? AppLocalization.string("drawing.commit") :
                            String(format: AppLocalization.string("drawing.work"), Int64(work.count), Int64(work.total)))
                        if !work.committing { Button(AppLocalization.string("取消")) { work.cancel() } }
                    }
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .onDisappear { work.cancel() }
    }
}
