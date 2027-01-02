import SwiftUI
import UniformTypeIdentifiers

struct ProjectDetailDataManagementDestination: Identifiable, Hashable {
    let route: DataManagementRoute

    var id: DataManagementRoute { route }
}

struct ProjectDetailContainer: View {
    @State var drawingWork = DrawingImportProgress()
    @State private var snapshotCache = ProjectDetailSnapshotCache()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var inspectedOriginals: ProjectDetailSnapshot.OriginalInspection?
    @State private var inspectedSignature: FileInspectionSignature?
    @Environment(\.scenePhase) private var scenePhase

    private struct FileInspectionSignature: Equatable {
        let project: UUID
        let projectVersion: UInt64
        let logs: UInt64
        let todos: UInt64
        let drawings: UInt64
        let documents: UInt64
        let notes: UInt64
    }

    private struct InspectionKey: Equatable {
        let signature: FileInspectionSignature
        let active: Bool
    }
    @Environment(DataStore.self) var store
    @Environment(ProjectStore.self) var projectStore
    @Environment(FinanceStore.self) var financeStore
    @AppStorage(UserPreferenceKeys.useMetric) var useMetric = true
    let projectId: UUID
    private let padWorkspace: PadWorkspaceState?
    let focus: ProjectDetailFocus?
    let autoOpenFinancialAdd: Bool
    let autoOpenDocumentScanSetup: Bool
    let autoOpenDeliveryGuide: Bool

    @State var exportState = ProjectDetailExportStateModel()
    @State var routeState: ProjectDetailRouteState
    @State var financeState = ProjectDetailFinanceState()
    @State var assetState = ProjectDetailAssetState()
    @State var operationNotice: OperationToastNotice?
    @State var undoableDeletion = UndoableDeletionCoordinator()

    @State var didAutoOpenFinancialAdd = false
    @State var didAutoOpenDocumentScanSetup = false
    @State var didAutoOpenDeliveryGuide = false
    @State var didOpenFocusedItem = false
    @State var showsClientSetup = false
    @State var showTodoFilterView = false
    @State var dataManagementDestination: ProjectDetailDataManagementDestination?

    init(
        projectId: UUID,
        initialMode: ProjectDetailMode? = nil,
        focus: ProjectDetailFocus? = nil,
        autoOpenFinancialAdd: Bool = false,
        autoOpenDocumentScanSetup: Bool = false,
        autoOpenDeliveryGuide: Bool = false,
        padWorkspace: PadWorkspaceState? = nil
    ) {
        self.projectId = projectId
        self.padWorkspace = padWorkspace
        self.focus = focus
        self.autoOpenFinancialAdd = autoOpenFinancialAdd
        self.autoOpenDocumentScanSetup = autoOpenDocumentScanSetup
        self.autoOpenDeliveryGuide = autoOpenDeliveryGuide
        let saved = padWorkspace?.selectedProjectID == projectId ? padWorkspace?.projectLocation : nil
        var route = ProjectDetailRouteState(
            mode: initialMode ?? saved?.mode ?? .overview,
            financeJumpFilter: saved?.financeFilter ?? .none,
            drawingFilter: saved?.drawingFilter ?? .all
        )
        if saved != nil, route.mode != .overview {
            route.requestAnchorScroll(Self.anchor(for: route.mode))
        }
        _routeState = State(initialValue: route)
    }

    static let drawingImportTypes: [UTType] = {
        var types: [UTType] = [.pdf, .zip]
        if let dwg = UTType(filenameExtension: "dwg") {
            types.append(dwg)
        }
        if let dxf = UTType(filenameExtension: "dxf") {
            types.append(dxf)
        }
        if !types.contains(.item) {
            types.append(.item)
        }
        return types
    }()

    static let documentImportTypes: [UTType] = [.item]

    var drawingShareSheetPresented: Binding<Bool> {
        Binding(
            get: { assetState.drawingShareURL != nil },
            set: { isPresented in
                if !isPresented {
                    assetState.drawingShareURL = nil
                    assetState.drawingShareDrawingID = nil
                }
            }
        )
    }

    var project: Project? { projectStore.projectsByID[projectId] }

    private var fileInspectionSignature: FileInspectionSignature {
        let versions = projectStore.dashboardCollectionVersions
        return FileInspectionSignature(
            project: projectId,
            projectVersion: versions["projects", default: 0],
            logs: versions["dailyLogs", default: 0],
            todos: versions["siteTodos", default: 0],
            drawings: versions["projectDrawings", default: 0],
            documents: versions["projectDocuments", default: 0],
            notes: versions["quickNotes", default: 0]
        )
    }

    var projectSnapshot: ProjectDetailSnapshot? {
        guard let project else { return nil }
        let currentSignature = fileInspectionSignature
        return snapshotCache.value(
            project: project,
            projectStore: projectStore,
            financeStore: financeStore,
            originals: inspectedOriginals.flatMap { result in
                result.projectID == projectId && inspectedSignature == currentSignature ? result : nil
            }
        )
    }

    var usesSingleCanvasLayoutOnPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass != .compact
    }

    var drawingImportConflictDialogMessage: String {
        let names = assetState.drawingImportConflictNames
        guard !names.isEmpty else {
            return AppLocalization.string("检测到同名图纸，请选择导入策略。")
        }
        let preview = names.prefix(3).joined(separator: "、")
        if names.count > 3 {
            return String(
                format: AppLocalization.string("检测到同名图纸：%@ 等 %lld 项，请选择导入策略。"),
                preview,
                Int64(names.count)
            )
        }
        return String(
            format: AppLocalization.string("检测到同名图纸：%@，请选择导入策略。"),
            preview
        )
    }

    var body: some View {
        Group {
            if let snapshot = projectSnapshot {
                let signature = fileInspectionSignature
                let key = InspectionKey(signature: signature, active: scenePhase == .active)
                self.content(snapshot: snapshot)
                    .onChange(of: PadWorkspaceState.ProjectLocation(
                        mode: routeState.mode,
                        drawingFilter: routeState.drawingFilter,
                        financeFilter: routeState.mode == .finance ? routeState.financeJumpFilter : .none
                    )) { _, location in
                        padWorkspace?.record(location, for: projectId)
                    }
                    .task(id: key) {
                        guard key.active else { return }
                        if inspectedSignature == signature, inspectedOriginals != nil { return }
                        guard let result = try? await snapshot.inspectOriginals(version: store.dataVersion),
                              !Task.isCancelled, fileInspectionSignature == signature else { return }
                        inspectedSignature = signature
                        inspectedOriginals = result
                    }
                    .modifier(DrawingWorkOverlay(work: drawingWork))
                    .sheet(isPresented: $showsClientSetup) {
                        if let project { ClientPresentationSetup(project: project) }
                    }
            } else {
                ContentUnavailableView(AppLocalization.string("项目不存在"), systemImage: "questionmark.folder")
            }
        }
    }
}

enum DetailSheet: String, Identifiable {
    case material, quote, log, labor
    var id: String { rawValue }
}
