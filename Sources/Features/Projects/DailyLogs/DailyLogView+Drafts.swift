import SwiftUI

extension DailyLogView {
    var businessDraftStore: BusinessDraftStore { .scoped(to: store.storeURL) }
    func closeComposer() {
        showAdd = false
        if standaloneComposer { dismissComposer() }
    }

    var composerDraftKey: BusinessDraftStore.Key { .daily(projectID: draftScopeID) }
    var composerDraft: DailyLogFormDraft { DailyLogFormDraft(composer: composer, recordID: draftRecordID) }

    var canPrefillComposer: Bool {
        draftLoaded && !restoredComposer && draftError == nil && !composer.hasDraftContent
    }

    func prepareComposer() {
        let seeded = !seedInputsApplied && (!initialContent.isEmpty || !initialPhotoDrafts.isEmpty)
        let target = queryModel.projectID ?? initialProjectId ?? (seeded ? nil : store.currentEntryProjectID)
        prepareComposer(for: target, seeded: seeded)
    }

    func prepareComposer(for target: UUID?, seeded: Bool = false) {
        if draftLoaded, !draftCompleted, draftScopeID == target { return }
        if draftLoaded, !draftCompleted {
            persistComposerDraft()
            guard draftError == nil else { return }
        }
        draftError = nil
        draftLoaded = false
        restoredComposer = false
        draftCompleted = false
        draftRecordID = UUID()
        draftScopeID = target
        if seeded { composer.projectId = target } else { composer = DailyLogComposerState(initialProjectId: target) }
        restoreComposerDraft()
    }

    func restoreComposerDraft() {
        guard !draftLoaded else { return }
        do {
            if let saved = try businessDraftStore.load(DailyLogFormDraft.self, key: composerDraftKey) {
                var restored = try saved.composer(store: businessDraftStore, key: composerDraftKey)
                guard restored.projectId == draftScopeID else { throw CocoaError(.fileReadCorruptFile) }
                if !seedInputsApplied {
                    mergeSeedInputs(into: &restored)
                }
                composer = restored
                restoredComposer = restored.hasDraftContent
                draftRecordID = saved.recordID
            }
            seedInputsApplied = true
            draftLoaded = true
        } catch { draftError = String(format: AppLocalization.string("读取草稿失败，原文件已保留：%@"), error.localizedDescription) }
    }

    /// Content provenance survives reopening; an explicitly reimported removed photo can return.
    /// Byte comparison also recognizes old drafts written before provenance was stored.
    func mergeSeedInputs(into restored: inout DailyLogComposerState) {
        var hasNewContentInput = false
        for seed in initialPhotoDrafts {
            if let sourceID = seed.sourcePhotoID, !restored.appliedSeedSourceIDs.contains(sourceID) {
                hasNewContentInput = true
            }
            if let index = restored.photoDrafts.firstIndex(where: { photo in
                if let sourceID = seed.sourcePhotoID, photo.sourcePhotoID == sourceID { return true }
                return photo.data == seed.data
            }) {
                if restored.photoDrafts[index].sourcePhotoID == nil {
                    restored.photoDrafts[index].sourcePhotoID = seed.sourcePhotoID
                }
            } else {
                restored.photoDrafts.append(seed.photoDraft)
                if seed.sourcePhotoID == nil { hasNewContentInput = true }
            }
            if let sourceID = seed.sourcePhotoID { restored.appliedSeedSourceIDs.insert(sourceID) }
        }
        let content = initialContent.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = restored.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let containsContent = ("\n" + existing + "\n").contains("\n" + content + "\n")
        if !content.isEmpty, !containsContent, hasNewContentInput || initialPhotoDrafts.isEmpty {
            restored.content += (restored.content.isEmpty ? "" : "\n") + initialContent
        }
    }

    func switchComposerDraftScope(to projectID: UUID?, copying: Bool) {
        guard draftLoaded, !draftCompleted, !isSavingLog, !photoImportSession.isImporting,
              projectID != draftScopeID else { return }
        persistComposerDraft()
        guard draftError == nil else { return }
        do {
            let target = try businessDraftStore.dailyEntry(projectID: projectID, copying: copying ? composer : nil)
            cancelPhotoImportAndResetSession()
            draftScopeID = projectID
            draftRecordID = target.recordID
            composer = target.composer
            restoredComposer = target.composer.hasDraftContent
            persistComposerDraft()
        } catch {
            draftError = String(format: AppLocalization.string("读取草稿失败，原文件已保留：%@"), error.localizedDescription)
        }
    }

    func persistComposerDraft(background: Bool = false) {
        guard draftLoaded, !draftCompleted, !isSavingLog, composer.projectId == draftScopeID else { return }
        guard composer.hasDraftContent else {
            do {
                if businessDraftStore.hasDraft(composerDraftKey) {
                    guard store.loadState == .ready, !store.isApplyingBackup else {
                        throw DataStore.PersistenceBlockedError(message: store.persistenceErrorMessage)
                    }
                    try cleanupUncommittedDraftPhotos()
                    try businessDraftStore.discard(key: composerDraftKey)
                }
                restoredComposer = false
                draftError = nil
            } catch { draftError = error.localizedDescription }
            return
        }
        let key = composerDraftKey
        let photos = composer.photoDrafts.map { ($0.id, $0.data) }
        businessDraftStore.persist(composerDraft, key: key, photos: photos, background: background) { message in
            if composerDraftKey == key, !draftCompleted { draftError = message }
        }
    }

    func persistEditorDraft(background: Bool = false) {
        guard !isSavingLog else { return }
        editSession?.persist(background: background)
    }

    func cleanupUncommittedDraftPhotos() throws {
        try businessDraftStore.cleanupPendingPhotos(key: composerDraftKey, in: store, summary: "dailyDraft.discardUnreferenced")
    }

    func discardComposerDraft() {
        do {
            guard store.loadState == .ready, !store.isApplyingBackup else {
                throw DataStore.PersistenceBlockedError(message: store.persistenceErrorMessage)
            }
            try cleanupUncommittedDraftPhotos()
            try businessDraftStore.discard(key: composerDraftKey)
            draftCompleted = true
            clearDraft()
            closeComposer()
        } catch { draftError = error.localizedDescription }
    }

    var draftStatusSection: some View {
        Section {
            if let draftError { Text(draftError).foregroundStyle(Color.appRisk) } else { Text(AppLocalization.string("自动保留草稿，关闭后可继续填写。")).foregroundStyle(.secondary) }
            if store.dailyLogs.contains(where: { $0.id == draftRecordID }) {
                Text(AppLocalization.string("这份草稿对应的记录已保存，请丢弃草稿或作为新记录继续。"))
                Button(AppLocalization.string("作为新记录继续")) { draftRecordID = UUID()
                persistComposerDraft() }
            }
            if isSavingLog { ProgressView(AppLocalization.string("正在保存，请稍候…")) }
        }
    }
}
