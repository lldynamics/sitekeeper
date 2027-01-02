import SwiftUI

extension ConstructionMethodEditSheet {
    var formSnapshot: ConstructionMethodEditFormSnapshot {
        ConstructionMethodEditFormSnapshot(
            title: title,
            trade: trade,
            versionName: versionName,
            publishStatus: publishStatus,
            tutorialBody: tutorialBody,
            tutorialAttachments: tutorialAttachments,
            procedureSteps: procedureSteps.map(\.text),
            qualityChecklist: qualityChecklist.map(\.text),
            safetyChecklist: safetyChecklist.map(\.text)
        )
    }

    var hasDraftContent: Bool {
        formSnapshot.hasDraftContent
    }

    var draftAutosaveFingerprint: String {
        formSnapshot.autosaveFingerprint
    }

    private var currentDraft: ConstructionMethodEditDraft {
        var draft = formSnapshot.draft
        draft.sessionAddedFileNames = sessionAddedFileNames
        return draft
    }

    func cleanupAddedAttachments() {
        let candidates = tutorialAttachments.filter { sessionAddedFileNames.contains($0.fileName) }
        DataStoreDeferredFileCleanup.quickNoteAttachments(
            store.unusedNoteAttachments(candidates, drafts: []), summary: "constructionMethodEditor.cancelCleanup"
        )?.perform()
        sessionAddedFileNames.removeAll()
    }

    func cancelEditingAndDismiss() {
        cancelMediaImport()
        draftSaveTask?.cancel()
        didCancel = true
        ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
        cleanupAddedAttachments()
        dismiss()
    }

    func saveAndDismiss() {
        guard store.canEditBusinessData, !isImportingTutorialMedia else { return }
        cancelMediaImport()
        draftSaveTask?.cancel()
        didSave = true
        onSave(formSnapshot.applying(to: method))
        ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
        dismiss()
    }

    func deleteAndDismiss() {
        guard store.canEditBusinessData, let method, let onDelete else { return }
        onDelete(method)
        cancelEditingAndDismiss()
    }

    func restoreDraftIfNeeded() {
        guard !didRestoreDraft, let draft = ConstructionMethodEditDraftStore.load(methodID: method?.id, scopeID: draftScopeID) else { return }
        title = draft.title
        trade = draft.trade
        versionName = draft.versionName
        publishStatus = draft.publishStatus
        tutorialBody = draft.tutorialBody
        tutorialAttachments = draft.tutorialAttachments
        sessionAddedFileNames = draft.addedFileNames(relativeTo: method)
        procedureSteps = draft.procedureSteps.map(ChecklistLine.init)
        qualityChecklist = draft.qualityChecklist.map(ChecklistLine.init)
        safetyChecklist = draft.safetyChecklist.map(ChecklistLine.init)
        didRestoreDraft = true
    }

    func scheduleDraftSave() {
        draftSaveTask?.cancel()
        guard !didSave, !didCancel else { return }
        guard hasDraftContent else {
            ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
            return
        }
        let snapshot = currentDraft
        let methodID = method?.id
        let scopeID = draftScopeID
        draftSaveTask = Task {
            guard await DebouncedTask.wait(for: .milliseconds(350)) else { return }
            ConstructionMethodEditDraftStore.save(snapshot, methodID: methodID, scopeID: scopeID)
        }
    }

    func persistDraftImmediately() {
        guard hasDraftContent else {
            ConstructionMethodEditDraftStore.clear(methodID: method?.id, scopeID: draftScopeID)
            return
        }
        let snapshot = currentDraft
        ConstructionMethodEditDraftStore.save(snapshot, methodID: method?.id, scopeID: draftScopeID)
    }
}
