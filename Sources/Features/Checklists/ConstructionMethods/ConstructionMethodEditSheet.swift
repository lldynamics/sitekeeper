import SwiftUI
import PhotosUI
import UIKit

private let constructionMethodEditorDeleteUndoHint = AppLocalization.string("删除后可在提示中撤销，附件会延迟清理。")

struct ConstructionMethodEditSheet: View {
    @Environment(DataStore.self) var store
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let method: ConstructionMethod?
    let draftScopeID: UUID
    let onSave: (ConstructionMethod) -> Void
    var onDelete: ((ConstructionMethod) -> Void)?

    @State var title: String
    @State var trade: String
    @State var versionName: String
    @State var publishStatus: ConstructionMethod.PublishStatus
    @State var tutorialBody: String
    @State var tutorialAttachments: [QuickNoteAttachment]
    @State var procedureSteps: [ChecklistLine]
    @State var qualityChecklist: [ChecklistLine]
    @State var safetyChecklist: [ChecklistLine]
    @State private var newProcedureStep = ""
    @State private var newQualityItem = ""
    @State private var newSafetyItem = ""
    @State var selectedTutorialMediaItems: [PhotosPickerItem] = []
    @State var showTutorialCamera = false
    @State var previewAttachment: QuickNoteAttachment?
    @State var isImportingTutorialMedia = false
    @State var tutorialMediaImportMessage = ""
    @State var alertMessage = ""
    @State var showAlert = false
    @State var showDeleteConfirm = false
    private static let newMethodDraftScopeID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    @State var sessionAddedFileNames: Set<String> = []
    @State var didSave = false
    @State var didCancel = false
    @State var didRestoreDraft = false
    @State var mediaImportTask: Task<Void, Never>?
    @State var draftSaveTask: Task<Void, Never>?

    init(method: ConstructionMethod?, onSave: @escaping (ConstructionMethod) -> Void, onDelete: ((ConstructionMethod) -> Void)? = nil) {
        self.method = method
        self.draftScopeID = method?.id ?? Self.newMethodDraftScopeID
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: method?.title ?? "")
        _trade = State(initialValue: method?.trade ?? "")
        _versionName = State(initialValue: method?.versionName ?? "V1")
        _publishStatus = State(initialValue: method?.publishStatus ?? .draft)
        _tutorialBody = State(initialValue: method?.tutorialBody ?? "")
        _tutorialAttachments = State(initialValue: method?.tutorialAttachments ?? [])
        _procedureSteps = State(initialValue: (method?.procedureSteps ?? []).map(ChecklistLine.init))
        _qualityChecklist = State(initialValue: (method?.qualityChecklist ?? []).map(ChecklistLine.init))
        _safetyChecklist = State(initialValue: (method?.safetyChecklist ?? []).map(ChecklistLine.init))
    }

    var body: some View {
        AppBusinessFormSheet(
            title: method == nil ? AppLocalization.string("新增施工工艺") : AppLocalization.string("编辑施工工艺"),
            isPrimaryActionDisabled: !store.canEditBusinessData || isImportingTutorialMedia || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { cancelEditingAndDismiss() },
            onPrimaryAction: { saveAndDismiss() }
        ) {
            basicInfoSection
            ConstructionMethodProcessEditorSections(
                procedureSteps: $procedureSteps,
                newProcedureStep: $newProcedureStep
            )
            tutorialSections
            ConstructionMethodQualityChecklistEditorSections(
                qualityChecklist: $qualityChecklist,
                safetyChecklist: $safetyChecklist,
                newQualityItem: $newQualityItem,
                newSafetyItem: $newSafetyItem
            )
        }
        .onAppear {
            restoreDraftIfNeeded()
        }
        .onDisappear {
            cancelMediaImport()
            draftSaveTask?.cancel()
            if didSave || didCancel {
                ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
                return
            }
            if hasDraftContent {
                persistDraftImmediately()
            } else {
                ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
                cleanupAddedAttachments()
            }
        }
        .onChange(of: draftAutosaveFingerprint) { _, _ in
            scheduleDraftSave()
        }
        .onChange(of: scenePhase) { _, phase in
            guard !didSave, !didCancel else { return }
            if phase == .inactive || phase == .background {
                draftSaveTask?.cancel()
                persistDraftImmediately()
            }
        }
        .onChange(of: selectedTutorialMediaItems) { _, newItems in
            guard !newItems.isEmpty, !didSave, !didCancel else { return }
            mediaImportTask?.cancel()
            mediaImportTask = Task { await importTutorialMediaItems(newItems) }
        }
        .sheet(isPresented: $showTutorialCamera) {
            ImagePickerView(sourceType: .camera) { image in
                appendTutorialCameraImageAttachment(image)
            }
        }
        .sheet(item: $previewAttachment) { attachment in
            QuickNoteAttachmentPreview(attachment: attachment)
        }
        .toolbar {
            if method != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { showDeleteConfirm = true } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(!store.canEditBusinessData)
                    .accessibilityLabel(AppLocalization.string("删除"))
                    .accessibilityValue(Text(verbatim: title))
                }
            }
        }
        .alert(AppLocalization.string("删除这条施工工艺？"), isPresented: $showDeleteConfirm) {
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("删除"), role: .destructive) {
                deleteAndDismiss()
            }
        } message: {
            Text(constructionMethodEditorDeleteUndoHint)
        }
        .alert(AppLocalization.string("无法添加媒体"), isPresented: $showAlert) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }
}
