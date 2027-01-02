import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct WatermarkCameraWorkspace: View {
    @Environment(DataStore.self) var store
    @Environment(AppLockCoordinator.self) private var appLock
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(UserPreferenceKeys.dashboardCurrentProjectId) private var currentProjectRaw = ""
    let initialProjectId: UUID?
    let autoOpenCameraOnAppear: Bool
    let settings: WatermarkCameraSettingsStore
    let captures: WatermarkCameraCaptureStore
    @State private var authorization = WatermarkCameraAuthorization()
    @StateObject var locationManager = WatermarkCameraLocationManager()
    @State private var selectedIDs = Set<UUID>()
    @State private var showCamera = false
    @State var showWatermarkSettings = false
    @State private var showRectificationCapture = false
    @State private var pendingRectificationID: UUID?
    @State private var rectificationInitialID: UUID?
    @State private var captureTarget = WatermarkCameraTarget()
    @State private var captureTask: Task<Void, Never>?
    @State private var sessionPhotoIDs = Set<UUID>()
    @State private var queuedCaptures = 0
    @State private var finishingSession = false
    @State var pendingAlbumError: (message: String, url: URL?)?
    @State private var pendingTransition: SessionTransition?

    private enum SessionTransition {
        case log
        case rectification(UUID)
    }
    @State var savingAlbumBatch = false
    @State private var didAutoOpenCamera = false
    @State var isWorking = false
    @State private var showClearPhotosConfirm = false
    @State private var annotationPhoto: WatermarkCapturedPhoto?
    @State private var rectificationPhoto: WatermarkCapturedPhoto?
    @State var showLogDraft = false
    @State var logPhotos: [DailyLogSeedPhoto] = []
    @State var logProjectId: UUID?
    @State var logContent = ""
    @State var showTodo = false
    @State var todoData: Data?
    @State var todoProjectId: UUID?
    @State var preparedExport: WatermarkPreparedExport?
    @State var exportCleanupURL: URL?
    @State var exportTask: Task<Void, Never>?
    @State var batchTask: Task<Void, Never>?
    @State private var draftRefreshTask: Task<Void, Never>?
    @State var operationID = UUID()
    @State var workProgress = (done: 0, total: 0)
    @State var recoveryToDelete: WatermarkRecoveredDraft?
    @State var pendingLogPhotoIDs = Set<UUID>()
    @State private var albumAttemptPhoto: WatermarkCapturedPhoto?
    @State var alertTitle = AppLocalization.string("wm_camera_alert_cannot_continue_title")
    @State var alertMessage = ""
    @State var alertSettingsURL: URL?
    @State var showAlert = false
    @State var toast: WatermarkToast?

    init(settings: WatermarkCameraSettingsStore, captures: WatermarkCameraCaptureStore, initialProjectId: UUID?, autoOpenCameraOnAppear: Bool) {
        self.settings = settings
        self.captures = captures
        self.initialProjectId = initialProjectId
        self.autoOpenCameraOnAppear = autoOpenCameraOnAppear
    }

    var selectedPhotos: [WatermarkCapturedPhoto] { captures.photos.filter { selectedIDs.contains($0.id) } }
    var busy: Bool {
        isWorking || captures.busy || savingAlbumBatch || queuedCaptures > 0 || finishingSession ||
            !didAutoOpenCamera || authorization.pending != nil
    }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                ProjectContextStrip(title: AppLocalization.string("wm_camera_current_project_title"), projects: store.projects,
                    selectedProjectId: binding(for: \.selectedProjectId), emptyText: AppLocalization.string("wm_camera_unlinked_project_text"))
            }
            WatermarkCaptureSection(openCamera: openCamera).disabled(busy)
            Section {
                Button { requestCamera(rectification: true) } label: {
                    Label(AppLocalization.string("拍摄整改后照片"), systemImage: "square.on.square")
                }.disabled(busy || settings.selectedProjectId == nil)
            }
            draftSection.id("watermark-drafts")
            watermarkSettingsSummarySection
        }
        .sheet(isPresented: $showWatermarkSettings) {
            watermarkSettingsSheet
        }
        .accessibilityIdentifier("watermark-camera-form")
        .onChange(of: captures.selectedPhotoID) { _, _ in
            withAnimation { proxy.scrollTo("watermark-drafts", anchor: .top) }
        }
        }
        .navigationTitle(AppLocalization.string("wm_camera_nav_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openCamera) { Image(systemName: "camera.fill") }
                    .accessibilityLabel(AppLocalization.string("wm_camera_capture_button")).disabled(busy)
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: finishCameraSession) {
            let target = captureTarget
            WatermarkCameraCaptureView(watermarkContext: target.context, showGrid: settings.showGrid,
                flashEnabled: settings.flashEnabled, burstCount: settings.boundedBurstCount) { images, date in
                handleCapturedImages(images, capturedAt: date, target: target)
            }
        }
        .fullScreenCover(isPresented: $showRectificationCapture, onDismiss: finishRectificationCapture) {
            let target = captureTarget
            WatermarkRectificationCapturePicker(projectId: target.projectID, context: target.context,
                showGrid: settings.showGrid, flashEnabled: settings.flashEnabled, burstCount: settings.boundedBurstCount,
                onCapture: { handleCapturedImages($0, capturedAt: $1, target: target) }, onFinished: { pendingRectificationID = $0 })
        }
        .sheet(item: $annotationPhoto) { photo in
            WatermarkPhotoAnnotationView(photo: photo) { image in
                guard let id = await captures.addAnnotatedCopy(image: image, of: photo) else {
                    throw WatermarkDraftImageError.encodingFailed
                }
                selectedIDs = [id]
                if captures.photos.first(where: { $0.id == id })?.isPersisted == false {
                    presentInfo(AppLocalization.string("标注副本暂存在本次会话中，请勿关闭应用并重试保存草稿。"))
                }
            }
        }
        .sheet(item: $rectificationPhoto) { photo in
            WatermarkRectificationSheet(photo: photo, initialTodoId: rectificationInitialID) { _ in presentInfo(AppLocalization.string("整改照片已保存到原待办。")) }
        }
        .onDisappear {
            authorization.disappear()
            draftRefreshTask?.cancel()
            exportTask?.cancel()
            if preparedExport == nil { cleanupExport() }
        }
        .sheet(item: $preparedExport, onDismiss: cleanupExport) { file in
            WatermarkFileExportPicker(file: file) { saved in
                if saved { presentInfo(AppLocalization.string("wm_camera_export_photo_success")) }
                preparedExport = nil
            }
        }
        .onChange(of: showAlert) { _, visible in
            if !visible { continueCameraDelivery() }
        }
        .alert(alertTitle, isPresented: $showAlert) {
            if let alertSettingsURL { Button(AppLocalization.string("wm_camera_go_to_settings_button")) { openURL(alertSettingsURL) } }
            Button(AppLocalization.string("wm_camera_ack_button"), role: .cancel) {}
        } message: { Text(alertMessage) }
        .confirmationDialog(AppLocalization.string("删除未完成草稿？"), isPresented: Binding(get: { recoveryToDelete != nil }, set: { if !$0 { recoveryToDelete = nil } }), titleVisibility: .visible) {
            Button(AppLocalization.string("删除未完成草稿"), role: .destructive) {
                if let item = recoveryToDelete { Task { await captures.removeRecovery(id: item.id) } }
                recoveryToDelete = nil
            }
        } message: { Text(AppLocalization.string("这会删除保留的恢复文件，建议先导出留存。")) }
        .confirmationDialog(AppLocalization.string("核对相册保存结果"), isPresented: Binding(get: { albumAttemptPhoto != nil }, set: { if !$0 { albumAttemptPhoto = nil } }), titleVisibility: .visible) {
            Button(AppLocalization.string("已在相册中找到，标记完成")) {
                if let photo = albumAttemptPhoto { Task { await captures.resolveAlbumAttempt(id: photo.id, retryConfirmed: false) } }
                albumAttemptPhoto = nil
            }
            Button(AppLocalization.string("未找到，允许重新保存")) {
                if let photo = albumAttemptPhoto { Task { await captures.resolveAlbumAttempt(id: photo.id, retryConfirmed: true)
                await saveToAlbum([photo]) } }
                albumAttemptPhoto = nil
            }
        } message: { Text(AppLocalization.string("上次保存结果尚未确认。请先检查系统相册，重复保存可能产生重复照片。")) }
        .confirmationDialog(AppLocalization.string("删除所选照片草稿？"), isPresented: $showClearPhotosConfirm, titleVisibility: .visible) {
            Button(AppLocalization.string("删除所选草稿"), role: .destructive) {
                let ids = selectedIDs
                Task {
                    for id in ids { await captures.remove(id: id) }
                    selectedIDs.formIntersection(Set(captures.photos.map(\.id)))
                }
            }
        } message: { Text(AppLocalization.string("将删除所选草稿的原片与标注副本文件；已存入相册或项目的照片保留。")) }
        .navigationDestination(isPresented: $showLogDraft) {
            DailyLogView(initialProjectId: logProjectId, autoOpenComposer: true, initialPhotoDrafts: logPhotos, initialContent: logContent)
        }
        .navigationDestination(isPresented: $showTodo) {
            SiteTodoView(initialProjectId: todoProjectId, autoOpenComposer: true, initialBeforePhotoData: todoData)
        }
        .overlay(alignment: .top) {
            if let toast { WatermarkToastView(toast: toast).padding(.top, 10) }
        }
        .task {
            guard !Task.isCancelled else { return }
            authorization.appear()
            if !didAutoOpenCamera {
                settings.selectedProjectId = initialProjectId ?? store.currentEntryProjectID
            }
            await captures.restore()
            guard !Task.isCancelled, authorization.isVisible else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uitest-watermark-fixture"),
               ProcessInfo.processInfo.arguments.contains("-uitest-skip-onboarding"), captures.photos.isEmpty {
                let project = store.projects.first
                settings.selectedProjectId = project?.id
                let context = CameraWatermarkContext(projectName: project?.name ?? "Camera Test Site", tag: "现场测试", photographer: "测试员", locationText: "测试工区", workSection: "1号楼", floor: "2层", process: "钢筋绑扎")
                let images = await Task.detached { WatermarkCameraTestFixture.images() }.value
                _ = await captures.append(images: images, capturedAt: Date(timeIntervalSince1970: 1_793_000_000), context: context, projectId: project?.id)
            }
            #endif
            if selectedIDs.isEmpty, let photo = captures.selectedPhoto, initialProjectId == nil || photo.projectId == initialProjectId {
                selectedIDs = [photo.id]
            }
            let shouldOpen = autoOpenCameraOnAppear && !didAutoOpenCamera
            await refreshLogDraftStatus()
            guard !Task.isCancelled, authorization.isVisible else { return }
            didAutoOpenCamera = true
            if shouldOpen, initialProjectId == nil || settings.selectedProjectId == initialProjectId { openCamera() }
        }
        .onReceive(NotificationCenter.default.publisher(for: WatermarkCameraDraftStorage.didChangeNotification).receive(on: RunLoop.main)) { notification in
            guard notification.userInfo?["directory"] as? String == captures.draftDirectory.standardizedFileURL.path else { return }
            draftRefreshTask?.cancel()
            draftRefreshTask = Task { @MainActor in
                guard await DebouncedTask.wait(for: .milliseconds(200)) else { return }
                await captures.restore()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: WatermarkCameraSettingsStore.didClearNotification)) { _ in
            authorization.cancel()
            captureTarget = WatermarkCameraTarget()
            locationManager.cancelRequest()
            draftRefreshTask?.cancel()
            captureTask?.cancel()
            batchTask?.cancel()
            exportTask?.cancel()
        }
        .onChange(of: currentProjectRaw) { _, selected in
            guard initialProjectId == nil, !showCamera, !showRectificationCapture, !busy else { return }
            settings.selectedProjectId = EntryProjectContext.resolve(store.projects, selected: selected)?.id
        }
        .onChange(of: showLogDraft) { _, shown in
            if !shown { Task { await refreshLogDraftStatus() } }
        }
        .onChange(of: scenePhase) { _, phase in
            resolveCameraRequest()
            if phase == .active { Task { await captures.restore()
            await refreshLogDraftStatus() } }
        }
        .onChange(of: authorization.pending?.granted) { _, _ in resolveCameraRequest() }
        .onChange(of: appLock.blocksContent) { _, _ in resolveCameraRequest() }
        .onChange(of: appLock.isLocked) { _, _ in resolveCameraRequest() }
        .onChange(of: settings.selectedProjectId) { _, _ in resolveCameraRequest() }
        .onReceive(locationManager.$snapshot) { snapshot in
            if let snapshot { settings.acceptDeviceLocation(snapshot) }
        }
    }
}

extension WatermarkCameraWorkspace {
    private var draftSection: some View {
        Section {
            if busy {
                if workProgress.total > 0 {
                    ProgressView(value: Double(workProgress.done), total: Double(workProgress.total)) {
                        Text(String(format: AppLocalization.string("正在处理 %lld / %lld 张"), workProgress.done, workProgress.total))
                    }
                    if batchTask != nil || exportTask != nil { Button(AppLocalization.string("取消处理")) { batchTask?.cancel()
                exportTask?.cancel() } }
                } else { ProgressView(AppLocalization.string("正在处理照片，请稍候…")) }
            }
            recoverySection
            if let error = captures.persistenceError {
                Text(error).font(.caption).foregroundStyle(Color.appRisk)
                Button(AppLocalization.string("重试暂存")) { Task { await captures.retryPendingDrafts() } }.disabled(busy)
            }
            if captures.photos.isEmpty {
                Text(AppLocalization.string("拍摄后自动保留本地草稿，可继续拍摄并统一整理。")).foregroundStyle(.secondary)
            } else {
                WatermarkDraftGallery(photos: captures.photos, selectedPhotoID: Binding(get: { captures.selectedPhotoID }, set: { captures.selectedPhotoID = $0 }), selectedIDs: $selectedIDs, logStatuses: logStatuses)
                if let photo = selectedPhotos.first(where: { $0.albumAttemptID != nil && $0.albumStatus != .completed }) {
                    Button(AppLocalization.string("核对相册保存结果")) { albumAttemptPhoto = photo }.disabled(busy)
                }
                batchActions.disabled(busy || selectedPhotos.isEmpty)
            }
        } header: { Text(AppLocalization.string("照片草稿")) }
    }

    private func finishRectificationCapture() {
        let pending = captureTask
        let issueID = pendingRectificationID
        let session = captureTarget.id
        finishingSession = true
        Task { @MainActor in
            await pending?.value
            defer { finishingSession = false }
            guard session == captureTarget.id, captures.isCurrent(for: store), !appLock.blocksContent else { return }
            pendingTransition = issueID.map(SessionTransition.rectification)
            continueCameraDelivery()
        }
    }

    private func handleCapturedImages(_ images: [UIImage], capturedAt: Date, target: WatermarkCameraTarget) {
        guard store.canEditBusinessData, captures.isCurrent(for: store) else { return }
        let previous = captureTask
        queuedCaptures += 1
        let autoSave = settings.autoSaveToAlbum
        captureTask = Task { @MainActor in
            await previous?.value
            defer { queuedCaptures -= 1 }
            guard !Task.isCancelled, store.canEditBusinessData, captures.isCurrent(for: store) else { return }
            let newPhotos = await captures.appendBatch(
                images: images, capturedAt: capturedAt, context: target.context, projectId: target.projectID
            )
            guard target.id == captureTarget.id, captures.isCurrent(for: store), !appLock.blocksContent else { return }
            sessionPhotoIDs.formUnion(newPhotos.map(\.id))
            selectedIDs = sessionPhotoIDs
            if autoSave { await saveToAlbum(newPhotos, deferError: true) }
        }
    }

    private func finishCameraSession() {
        let pending = captureTask
        let session = captureTarget.id
        finishingSession = true
        Task { @MainActor in
            await pending?.value
            defer { finishingSession = false }
            guard session == captureTarget.id, captures.isCurrent(for: store), !appLock.blocksContent else { return }
            pendingTransition = settings.autoOpenLogDraft && !sessionPhotoIDs.isEmpty ? .log : nil
            continueCameraDelivery()
        }
    }

    private func continueCameraDelivery() {
        if let failure = pendingAlbumError {
            pendingAlbumError = nil
            presentBlockingError(failure.message, settingsURL: failure.url)
            return
        }
        defer { pendingTransition = nil }
        switch pendingTransition {
        case .log:
            prepareLog(captures.photos.filter { sessionPhotoIDs.contains($0.id) })
        case .rectification(let id):
            rectificationInitialID = id
            rectificationPhoto = captures.photos.last { sessionPhotoIDs.contains($0.id) }
        case nil:
            break
        }
    }

    private var batchActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { prepareLog(selectedPhotos) } label: { Label(AppLocalization.string("所选照片写入日志"), systemImage: "book.pages") }
                .accessibilityIdentifier("watermark-batch-log")
            Button { archiveSelected() } label: { Label(AppLocalization.string("按拍摄项目归档"), systemImage: "folder.badge.plus") }
                .accessibilityIdentifier("watermark-batch-archive")
            Menu {
                Button(AppLocalization.string("保存所选到相册")) { let photos = selectedPhotos
                Task { await saveToAlbum(photos) } }
                Button(AppLocalization.string("导出照片包 ZIP")) { exportSelected(.zip) }
                Button(AppLocalization.string("导出照片册 PDF")) { exportSelected(.pdf) }
                if selectedPhotos.count == 1 {
                    Button(AppLocalization.string("导出照片 JPEG")) { exportSelected(.jpeg) }
                    Button(AppLocalization.string("标注副本")) { annotationPhoto = selectedPhotos.first }
                        .accessibilityIdentifier("watermark-annotate-copy")
                    Button(AppLocalization.string("关联已有整改")) { rectificationInitialID = nil
                    rectificationPhoto = selectedPhotos.first }
                    Button(AppLocalization.string("新建整改待办")) { prepareTodo() }
                }
                Button(AppLocalization.string("删除所选草稿"), role: .destructive) { showClearPhotosConfirm = true }
            } label: { Label(AppLocalization.string("导出与更多操作"), systemImage: "ellipsis.circle") }
            .accessibilityIdentifier("watermark-photo-actions")
        }
        .buttonStyle(.borderless)
    }

    func binding<Value>(for keyPath: ReferenceWritableKeyPath<WatermarkCameraSettingsStore, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: keyPath] }, set: { settings[keyPath: keyPath] = $0 })
    }

    private func openCamera() { requestCamera(rectification: false) }

    private func requestCamera(rectification: Bool) {
        guard !busy, canUseCamera, scenePhase == .active, !appLock.blocksContent else { return }
        guard WatermarkCameraAccess.hasBackCamera else { presentBlockingError(AppLocalization.string("wm_camera_device_unavailable_error"))
        return }
        authorization.begin(projectID: settings.selectedProjectId, rectification: rectification)
    }

    private var canUseCamera: Bool {
        store.canEditBusinessData && captures.isCurrent(for: store) &&
            (settings.selectedProjectId.map { store.projectStore.projectsByID[$0] != nil } ?? true)
    }

    private func resolveCameraRequest() {
        guard let request = authorization.consume(
            projectID: settings.selectedProjectId, canEdit: canUseCamera,
            locked: appLock.isLocked || scenePhase == .background, ready: scenePhase == .active && !appLock.blocksContent
        ) else { return }
        guard request.granted == true, WatermarkCameraAccess.isAuthorized else {
            presentBlockingError(AppLocalization.string("wm_camera_permission_denied_error"), settingsURL: WatermarkCameraAccess.appSettingsURL)
            return
        }
        captureTarget = WatermarkCameraTarget(request: request, store: store, settings: settings)
        sessionPhotoIDs = []
        if request.rectification {
            pendingRectificationID = nil
            showRectificationCapture = true
        } else {
            showCamera = true
        }
    }
}
