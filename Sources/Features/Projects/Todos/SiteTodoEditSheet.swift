import SwiftUI
import PhotosUI
import UIKit

struct SiteTodoEditSheet: View {
    @Environment(\.dismiss) var dismiss
    @Environment(DataStore.self) var store
    @Environment(\.scenePhase) var scenePhase
    let todo: SiteTodo?
    let projects: [Project]
    let constructionMethods: [ConstructionMethod]
    let initialProjectId: UUID?
    let initialBeforePhotoData: Data?
    let initialAfterPhotoData: Data?
    let initialAfterPhotoSourceID: UUID?
    let onSaveReceipt: ((SiteTodoSaveReceipt) -> Void)?
    let onSave: (SiteTodo) -> Void
    var onDelete: ((SiteTodo) -> Void)?

    @State var draftScopeID: UUID?
    @State var draft: SiteTodoFormDraft
    @State var dictation = FieldDictation()
    @State var cameraTarget: TodoPhotoTarget?
    @State var cameraPermissionTask: Task<Void, Never>?
    @State var useWatermark = false
    @State var cameraError: String?
    @State var beforePhotoData: Data?
    @State var afterPhotoData: Data?
    @State var beforePhotoItem: PhotosPickerItem?
    @State var afterPhotoItem: PhotosPickerItem?
    @State var beforePhotoImportTask: Task<Void, Never>?
    @State var afterPhotoImportTask: Task<Void, Never>?
    @State var draftLoaded = false
    @State var hasSavedDraft = false
    @State var draftCompleted = false
    @State var draftError: String?
    @State var pendingRestoration: SiteTodoFormDraft?
    @State var incomingAfterPhotoPending = false
    @State var isSaving = false
    @State var showDeleteConfirm = false
    @State var showDiscardDraft = false
    @FocusState private var noteFocused: Bool

    init(
        todo: SiteTodo?, projects: [Project], constructionMethods: [ConstructionMethod], initialProjectId: UUID?,
        initialBeforePhotoData: Data? = nil, initialAfterPhotoData: Data? = nil,
        initialAfterPhotoSourceID: UUID? = nil,
        onSave: @escaping (SiteTodo) -> Void, onSaveReceipt: ((SiteTodoSaveReceipt) -> Void)? = nil,
        onDelete: ((SiteTodo) -> Void)? = nil
    ) {
        self.todo = todo
        self.projects = projects
        self.constructionMethods = constructionMethods
        self.initialProjectId = initialProjectId
        _draftScopeID = State(initialValue: initialProjectId)
        self.initialBeforePhotoData = initialBeforePhotoData
        self.initialAfterPhotoData = initialAfterPhotoData
        self.initialAfterPhotoSourceID = initialAfterPhotoSourceID
        self.onSaveReceipt = onSaveReceipt
        _incomingAfterPhotoPending = State(initialValue: initialAfterPhotoData != nil)
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: SiteTodoFormDraft(
            record: todo ?? SiteTodo(title: "", projectId: initialProjectId),
            baseRecord: todo.flatMap { BusinessDraftStore.fingerprint($0) }
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
            Form {
                draftStatusSection
                incomingAfterPhotoSection
                Section(AppLocalization.string("事项")) {
                    TextField(AppLocalization.string("待办事项"), text: $draft.record.title, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("todo-draft-title")
                        .dictationInput(dictation, field: "todo-title", title: AppLocalization.string("待办事项"), text: $draft.record.title, singleLine: true)
                    TextField(AppLocalization.string("负责人"), text: $draft.record.owner)
                        .accessibilityIdentifier("todo-draft-owner")
                    DatePicker(AppLocalization.string("日期"), selection: $draft.record.dueDate.daySelection, displayedComponents: .date)
                    Picker(AppLocalization.string("优先级"), selection: $draft.record.priority) {
                        ForEach(TodoPriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Picker(AppLocalization.string("问题类型"), selection: $draft.record.issueType) {
                        ForEach(TodoIssueType.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    if draft.record.containsPriceReminder && AppPrivacyMask.isEnabledForDisplay {
                        Text(AppPrivacyMask.placeholder)
                    } else {
                        TextField(AppLocalization.string("备注"), text: $draft.record.readableNote, axis: .vertical)
                            .lineLimit(2...5)
                            .focused($noteFocused)
                            .id("todo-note-field")
                            .accessibilityIdentifier("todo-draft-note")
                            .dictationInput(dictation, field: "todo-note", title: AppLocalization.string("备注"), text: $draft.record.readableNote)
                    }
                }
                if showsDrawingIssueClosureFields { drawingIssueSection }
                methodSection
                Section(AppLocalization.string("归属项目")) {
                    projectPicker
                        .disabled(initialAfterPhotoSourceID != nil || dictation.isBusy || !draftLoaded || pendingRestoration != nil)
                }
                Section(AppLocalization.string("整改照片")) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Toggle(AppLocalization.string("拍照添加水印"), isOn: $useWatermark)
                            .accessibilityIdentifier("todo-camera-watermark")
                    }
                    if let cameraError { Text(cameraError).foregroundStyle(Color.appRisk).font(.caption) }
                    photoPickerRow(before: true)
                    photoPickerRow(before: false)
                }
                Section(AppLocalization.string("状态")) {
                    if draft.record.review == nil {
                        Toggle(AppLocalization.string("已完成"), isOn: $draft.record.isDone)
                    }
                    if let completedAt = draft.record.completedAt, draft.record.isDone {
                        LabeledContent(AppLocalization.string("完成时间"), value: completedAt)
                    }
                }
                SiteTodoReviewSection(record: $draft.record)
                if todo != nil, onDelete != nil {
                    Section {
                        Button(AppLocalization.string("删除待办"), role: .destructive) { showDeleteConfirm = true }
                    }
                }
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar { AppKeyboard.dismiss() }
            }
            .environment(\.keyboardToolbarCancelAction, KeyboardToolbarCancelAction(title: AppLocalization.string("取消")) {
                persistDraft()
                if draftError == nil || !draftLoaded { dismiss() }
            })
            .onChange(of: noteFocused) { _, focused in
                guard UIDevice.current.userInterfaceIdiom == .pad, focused else { return }
                withAnimation { scrollProxy.scrollTo("todo-note-field", anchor: .center) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard UIDevice.current.userInterfaceIdiom == .pad, noteFocused else { return }
                withAnimation { scrollProxy.scrollTo("todo-note-field", anchor: .center) }
            }
            }
            .navigationTitle(todo == nil ? AppLocalization.string("新增待办") : AppLocalization.string("编辑待办"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { persistDraft()
                    if draftError == nil || !draftLoaded { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存"), action: saveDraft)
                        .disabled(!draftLoaded || dictation.isBusy || pendingRestoration != nil || incomingAfterPhotoPending || hasIncomingProjectMismatch || draft.record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("todo-draft-save")
                }
            }
            .disabled(isSaving || isImportingPhoto)
            .interactiveDismissDisabled(isSaving || dictation.isBusy || isImportingPhoto || draftError != nil)
            .sheet(item: $cameraTarget) { target in
                ImagePickerView(sourceType: .camera, watermarkContext: target.context) { image in
                    receiveCameraImage(image, before: target.before)
                }
                .ignoresSafeArea()
            }
            .confirmationDialog(AppLocalization.string("丢弃草稿？"), isPresented: $showDiscardDraft, titleVisibility: .visible) {
                Button(AppLocalization.string("丢弃草稿"), role: .destructive, action: discardDraft)
            }
            .alert(AppLocalization.string("删除这条待办？"), isPresented: $showDeleteConfirm) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("删除"), role: .destructive) {
                    do {
                        try draftStore.discardTodo(key: draftKey, in: store)
                        draftCompleted = true
                        if let todo { onDelete?(todo) }
                        dismiss()
                    } catch { draftError = error.localizedDescription }
                }
            }
            .onChange(of: beforePhotoItem) { _, item in
                guard let item else { return }
                beforePhotoImportTask?.cancel()
                beforePhotoImportTask = Task { await importTodoPhoto(item, before: true) }
            }
            .onChange(of: afterPhotoItem) { _, item in
                guard let item else { return }
                afterPhotoImportTask?.cancel()
                afterPhotoImportTask = Task { await importTodoPhoto(item, before: false) }
            }
            .onChange(of: draft) { _, _ in persistDraft(background: true) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { dictation.stop() }
                if phase != .active { persistDraft() }
            }
            .onAppear(perform: loadDraft)
            .onDisappear {
                persistDraft()
                dictation.stop()
                cameraPermissionTask?.cancel()
                beforePhotoImportTask?.cancel()
                afterPhotoImportTask?.cancel()
            }
        }
    }

    @ViewBuilder
    private var projectPicker: some View {
        let available = projects.filter { $0.status != .archived || $0.id == draft.record.projectId }
        if todo == nil {
            DraftProjectPicker(
                label: AppLocalization.string("项目"), unassigned: AppLocalization.string("不关联项目"),
                projects: available, selected: draft.record.projectId, hasContent: draft.hasEntryContent,
                canCopy: { !draftStore.hasDraft(.todo(projectID: $0)) },
                select: switchTodoProject
            )
        } else {
            Picker(AppLocalization.string("项目"), selection: $draft.record.projectId) {
                Text(AppLocalization.string("不关联项目")).tag(nil as UUID?)
                ForEach(available) { Text($0.name).tag($0.id as UUID?) }
            }
        }
    }

    var showsDrawingIssueClosureFields: Bool {
        let record = draft.record
        let haystack = "\(record.title)\n\(record.visibleNote(masked: AppPrivacyMask.isEnabledForDisplay))"
        return !record.drawingIssueLocation.isEmpty || !record.drawingIssueLayerOrPage.isEmpty
            || !record.drawingIssueMeasurement.isEmpty || !record.drawingIssueCloseEvidence.isEmpty
            || haystack.localizedCaseInsensitiveContains(AppLocalization.string("图纸问题"))
            || haystack.localizedCaseInsensitiveContains("Drawing Issue")
    }

    private var drawingIssueSection: some View {
        Section(AppLocalization.string("图纸问题闭环")) {
            TextField(AppLocalization.string("问题位置"), text: $draft.record.drawingIssueLocation, axis: .vertical).lineLimit(1...3)
            TextField(AppLocalization.string("图层/页码"), text: $draft.record.drawingIssueLayerOrPage)
            TextField(AppLocalization.string("测量结果"), text: $draft.record.drawingIssueMeasurement, axis: .vertical).lineLimit(1...4)
            TextField(AppLocalization.string("关闭证据（验收人/复测/照片说明）"), text: $draft.record.drawingIssueCloseEvidence, axis: .vertical).lineLimit(1...4)
            Text(AppLocalization.string("整改后照片和关闭证据会进入交付包的图纸问题清单。"))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var methodSection: some View {
        ConstructionMethodPickerSection(methods: constructionMethods, selection: Binding(
            get: { Set(draft.record.linkedConstructionMethodIDs) },
            set: { selected in
                let existing = draft.record.linkedConstructionMethodIDs.filter(selected.contains)
                let additions = constructionMethods.map(\.id).filter { selected.contains($0) && !existing.contains($0) }
                draft.record.linkedConstructionMethodIDs = existing + additions
            }
        ))
    }
}
