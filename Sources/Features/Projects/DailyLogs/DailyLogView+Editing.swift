import SwiftUI
import PhotosUI
import UIKit

extension DailyLogView {
    func save() {
        guard canSaveLog, !isSavingLog else { return }
        persistComposerDraft()
        guard draftError == nil else { return }
        isSavingLog = true
        let draft = composer
        let logId = draftRecordID
        Task { @MainActor in
            defer { isSavingLog = false }
            var attemptPhotoNames: [String] = []
            do {
                await store.awaitInitialLoad()
                guard store.loadState == .ready, !store.isApplyingBackup else {
                    throw DataStore.PersistenceBlockedError(message: store.persistenceErrorMessage)
                }
                try cleanupUncommittedDraftPhotos()
                let photoAttemptID = UUID()
                try businessDraftStore.registerPhotoAttempt(id: photoAttemptID, count: draft.photoDrafts.count, key: composerDraftKey)
                let fileNames = try await PhotoStorage.saveManyAsyncOrThrow(originals: draft.photoDrafts.map(\.data), logId: photoAttemptID)
                attemptPhotoNames = fileNames
                let photos = zip(fileNames, draft.photoDrafts).map { LogPhoto(fileName: $0.0, note: $0.1.note, tag: $0.1.tag, sourcePhotoID: $0.1.sourcePhotoID) }
                let log = DailyLog(
                    id: logId, date: draft.date, weather: draft.weather,
                    content: draft.content, workers: NumericInputSupport.quantity(draft.workers), photoFileName: fileNames.first, photos: photos,
                    safety: draft.safety, materials: draft.materials, tomorrowPlan: draft.tomorrowPlan,
                    qualityIssue: draft.qualityIssue, rectification: draft.rectification, confirmer: draft.confirmer,
                    linkedConstructionMethodIDs: sortedLinkedMethodIDs(draft.linkedMethodIDs), projectId: draft.projectId
                )
                try await businessDraftStore.commitNewDailyLog(log, in: store)
                onLogCreated?()
                draftCompleted = true
                clearDraft()
                closeComposer()
            } catch {
                let removable = store.unreferencedPhotos(attemptPhotoNames, excludingDraft: composerDraftKey)
                DataStoreDeferredFileCleanup.photoFiles(removable, summary: "dailyDraft.failedSave")?.perform()
                draftError = String(format: AppLocalization.string("保存失败，草稿已保留：%@"), error.localizedDescription)
            }
        }
    }

    func clearDraft() {
        draftRecordID = UUID()
        draftScopeID = initialProjectId
        composer.date = .today()
        cancelPhotoImportAndResetSession()
        composer.selectedPhotos = []
        composer.photoDrafts = []
        composer.appliedSeedSourceIDs = []
        composer.showLogCamera = false
        composer.cameraPhotoTag = .general
        composer.projectId = initialProjectId
        composer.content = ""
        composer.workers = ""
        composer.safety = ""
        composer.materials = ""
        composer.tomorrowPlan = ""
        composer.qualityIssue = ""
        composer.rectification = ""
        composer.confirmer = ""
        composer.linkedMethodIDs.removeAll()
        composer.weather = ""
    }

    func startEdit(_ log: DailyLog) {
        editSession = DailyLogEditSession(log: log, store: businessDraftStore)
    }

    func openFocusedLogIfNeeded() {
        guard let focusedLogId, !didOpenFocusedLog,
              let log = store.dailyLogs.first(where: { $0.id == focusedLogId }) else { return }
        didOpenFocusedLog = true
        viewMode = .list
        queryModel.projectID = log.projectId
        queryModel.searchText = ""
        Task { @MainActor in
            startEdit(log)
        }
    }

    func saveEditedLog(_ session: DailyLogEditSession) {
        guard session === editSession, canSaveEditedLog(session) else { return }
        session.persist()
        let id = session.id
        let editor = session.fields
        guard session.errorMessage == nil,
              let previous = store.dailyLogs.first(where: { $0.id == id }) else { return }
        var log = previous
        guard BusinessDraftStore.fingerprint(log) == editor.baseRecord else {
            session.errorMessage = AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。")
            return
        }
        log.date = editor.date
        log.weather = editor.weather
        log.content = editor.content
        log.workers = NumericInputSupport.quantity(editor.workers)
        log.safety = editor.safety
        log.materials = editor.materials
        log.tomorrowPlan = editor.tomorrowPlan
        log.qualityIssue = editor.qualityIssue
        log.rectification = editor.rectification
        log.confirmer = editor.confirmer
        log.linkedConstructionMethodIDs = sortedLinkedMethodIDs(editor.linkedMethodIDs)
        log.projectId = editor.projectId
        isSavingLog = true
        Task { @MainActor in
            defer { isSavingLog = false }
            var committed = false
            do {
                await store.awaitInitialLoad()
                guard store.loadState == .ready, !store.isApplyingBackup,
                      let current = store.dailyLogs.first(where: { $0.id == id }),
                      BusinessDraftStore.fingerprint(current) == editor.baseRecord else {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("原记录已变化，草稿仍保留。请关闭后重新打开并核对。"))
                }
                store.updateDailyLog(log)
                try await businessDraftStore.complete(key: .dailyEdit(id)) {
                    try await store.flushSaveOrThrow()
                    committed = true
                    session.fields.baseRecord = BusinessDraftStore.fingerprint(log)
                }
                if session === editSession { editSession = nil }
            } catch {
                if !committed, let live = store.dailyLogs.first(where: { $0.id == id }),
                   BusinessDraftStore.fingerprint(live) == BusinessDraftStore.fingerprint(log) {
                    store.updateDailyLog(previous)
                }
                session.errorMessage = String(format: AppLocalization.string("保存失败，草稿已保留：%@"), error.localizedDescription)
            }
        }
    }

    func copyLogToToday(_ log: DailyLog) {
        prepareComposer(for: log.projectId)
        if canPrefillComposer, composer.projectId == log.projectId {
            composer.date = .today()
            composer.weather = ""
            composer.reuse(log, includeOtherFields: true)
        }
        showAdd = true
    }

    func applyDailyLogTemplate(_ template: ProjectTemplate) {
        composer.content = template.content
    }
}

extension DailyLogView {
    func deleteLogIds(_ ids: [UUID]) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }

        let targets = store.dailyLogs.filter { idSet.contains($0.id) }
        guard !targets.isEmpty else { return }

        let photoFileNames = targets.flatMap(\.allPhotoFileNames)
        let deletion = store.removeDailyLogs(
            ids: idSet,
            audit: DataStoreDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除施工日志 %lld 条"), Int64(targets.count)),
                detail: String(format: AppLocalization.string("关联照片文件 %lld 个"), Int64(photoFileNames.count)),
                source: "DailyLogView"
            )
        )
        guard !deletion.isEmpty else { return }

        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已删除 %lld 条施工日志"), Int64(deletion.deletedCount)),
            commit: {
                let removable = store.unreferencedPhotos(photoFileNames)
                DataStoreDeferredFileCleanup.photoFiles(removable, summary: "dailyLog.photoFiles")?.perform()
                BusinessDraftStore.scoped(to: store.storeURL).discardEditDrafts(dailyLogIDs: Array(idSet))
                store.scheduleSave()
            },
            undo: {
                store.restoreDailyLogs(from: deletion)
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }
}
