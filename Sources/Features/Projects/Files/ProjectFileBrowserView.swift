import SwiftUI

struct ProjectFileBrowserView: View {
    @Environment(ProjectStore.self) var projectStore
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @State var searchText = ""
    @State var searchPage = ProjectFileSearchPage()
    @State var fileBrowserModel = ProjectFileBrowserModel()
    @State var previewURL: URL?
    @State var previewIdentity: CADPreviewIdentity?
    @State var selectedProjectId: UUID?
    @State var selectedCategory: ProjectFileCategory = .images
    @State var healthFilter: ProjectFileHealthFilter = .all
    @State var selectedSplitItemId: String?
    @State var browserColumns: NavigationSplitViewVisibility = .automatic
    @ScaledMetric(relativeTo: .body) private var minimumBrowserWidth: CGFloat = 900
    @ScaledMetric(relativeTo: .body) var categoryIconWidth: CGFloat = 20
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @State var deliveryInspectionExportPayload: ExportPayload?
    @State var showDeliveryInspectionExporter = false
    @State var operationNotice: OperationToastNotice?

    var body: some View {
        Group {
            if usesThreeColumnLayout {
                GeometryReader { geometry in
                    splitBrowserLayout(collapseOnSelection: geometry.size.width < max(900, minimumBrowserWidth))
                }
            } else {
                compactBrowserLayout
            }
        }
        .appFilePreview($previewURL, drawingIdentity: previewIdentity)
        .fileExporter(
            isPresented: $showDeliveryInspectionExporter,
            document: ExportDocument(data: deliveryInspectionExportPayload?.data ?? Data()),
            contentType: deliveryInspectionExportPayload?.contentType ?? .pdf,
            defaultFilename: deliveryInspectionExportPayload?.defaultFilename ?? AppLocalization.string("交付体检清单.pdf")
        ) { result in
            switch result {
            case .success:
                AppHaptics.success()
                operationNotice = .info(AppLocalization.string("已导出体检清单"))
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    AppHaptics.error()
                    operationNotice = .info(String(format: AppLocalization.string("导出失败：%@"), error.localizedDescription))
                }
            }
            deliveryInspectionExportPayload = nil
        }
        .operationToast(notice: $operationNotice)
        .onAppear {
            syncSplitSelectionIfNeeded()
        }
        .onChange(of: fileSearchExecutionKey) { _, _ in searchPage.reset() }
        .task(id: fileSearchDataSignature) {
            guard preparedFiles == nil else { return }
            await runFileSearchTask(for: "")
        }
        .task(id: preparedFiles == nil ? nil : fileSearchExecutionKey) {
            guard preparedFiles != nil else { return }
            await runFileSearchTask(for: normalizedQuery)
        }
        .onChange(of: fileBrowserModel.loadedSignature) { _, _ in
            syncSplitSelectionIfNeeded()
        }
        .onChange(of: filteredProjects.map(\.id)) { _, _ in
            syncSplitSelectionIfNeeded()
        }
        .onChange(of: displayedFileSearchResults.map(\.id)) { _, _ in
            syncSplitSelectionIfNeeded()
        }
        .onChange(of: selectedCategory) { _, _ in
            syncSplitSelectionIfNeeded()
        }
        .onChange(of: healthFilter) { _, _ in
            searchPage.reset()
            syncSplitSelectionIfNeeded()
        }
        .onDisappear {
            fileBrowserModel.cancel()
        }
    }
}
