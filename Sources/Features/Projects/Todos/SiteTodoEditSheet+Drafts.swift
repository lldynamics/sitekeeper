import SwiftUI

extension SiteTodoEditSheet {
    var draftStore: BusinessDraftStore { .scoped(to: store.storeURL) }
    var draftKey: BusinessDraftStore.Key {
        todo.map { .todoEdit($0.id) } ?? .todo(projectID: draftScopeID)
    }
    var isImportingPhoto: Bool { cameraPermissionTask != nil || beforePhotoImportTask != nil || afterPhotoImportTask != nil }

    func loadDraft() {
        guard !draftLoaded else { return }
        do {
            if let saved = try draftStore.load(SiteTodoFormDraft.self, key: draftKey) {
                hasSavedDraft = true
                if todo != nil || saved.record.projectId != draftScopeID {
                    pendingRestoration = saved
                } else { try restore(saved) }
            }
            draftLoaded = true
            draftError = nil
            // Preserve the incoming camera photo independently while an older draft is unresolved.
            if pendingRestoration == nil { applyIncomingPhotosIfVacant() }
        } catch { draftError = String(format: AppLocalization.string("读取草稿失败，原文件已保留：%@"), error.localizedDescription) }
    }

    func switchTodoProject(to projectID: UUID?, copying: Bool) {
        guard todo == nil, !isSaving, !isImportingPhoto, pendingRestoration == nil, projectID != draftScopeID else { return }
        persistDraft()
        guard draftError == nil else { return }
        let key = BusinessDraftStore.Key.todo(projectID: projectID)
        do {
            let target = try draftStore.todoEntry(projectID: projectID, copying: copying ? draft : nil)
            // Verify both files before replacing any visible field.
            let before = try target.beforePhotoID.map { try draftStore.photo(id: $0, key: copying ? draftKey : key) }
            let after = try target.afterPhotoID.map { try draftStore.photo(id: $0, key: copying ? draftKey : key) }
            beforePhotoData = before
            afterPhotoData = after
            draftScopeID = projectID
            hasSavedDraft = draftStore.hasDraft(key)
            draft = target
            persistDraft()
        } catch {
            draftError = String(format: AppLocalization.string("读取草稿失败，原文件已保留：%@"), error.localizedDescription)
        }
    }

    func restore(_ saved: SiteTodoFormDraft) throws {
        // Read all blobs before changing the form, so a missing photo cannot partially restore it.
        let before = try saved.beforePhotoID.map { try draftStore.photo(id: $0, key: draftKey) }
        let after = try saved.afterPhotoID.map { try draftStore.photo(id: $0, key: draftKey) }
        var restored = saved
        if let todo {
            guard saved.record.id == todo.id else { throw CocoaError(.fileReadCorruptFile) }
            restored.baseRecord = store.siteTodos.first { $0.id == todo.id }.flatMap { BusinessDraftStore.fingerprint($0) }
        }
        beforePhotoData = before
        afterPhotoData = after
        draft = restored
        pendingRestoration = nil
        applyIncomingPhotosIfVacant()
    }

    var hasIncomingProjectMismatch: Bool {
        initialAfterPhotoSourceID != nil && draft.record.projectId != initialProjectId
    }

    func applyIncomingPhotosIfVacant() {
        if draft.record.projectId == initialProjectId, draft.beforePhotoID == nil, draft.record.rectificationBeforePhotoFileName == nil, let initialBeforePhotoData {
            beforePhotoData = initialBeforePhotoData
            draft.beforePhotoID = UUID()
        }
        guard incomingAfterPhotoPending, let initialAfterPhotoData, !hasIncomingProjectMismatch else { return }
        if draft.afterPhotoSourceID == initialAfterPhotoSourceID, draft.afterPhotoID != nil,
           afterPhotoData == initialAfterPhotoData {
            incomingAfterPhotoPending = false
        } else if draft.afterPhotoID == nil, draft.record.rectificationAfterPhotoFileName == nil {
            stageIncomingAfterPhoto()
        }
    }

    func stageIncomingAfterPhoto() {
        guard let initialAfterPhotoData, !hasIncomingProjectMismatch else { return }
        afterPhotoData = initialAfterPhotoData
        draft.afterPhotoID = UUID()
        draft.afterPhotoSourceID = initialAfterPhotoSourceID
        incomingAfterPhotoPending = false
        persistDraft()
    }

    @ViewBuilder
    var incomingAfterPhotoSection: some View {
        if initialAfterPhotoData != nil, hasIncomingProjectMismatch {
            Section {
                Text(AppLocalization.string("草稿归属与本次拍摄项目不同，请先核对归属再保存。"))
                    .foregroundStyle(.orange)
                Button(AppLocalization.string("将草稿归属改为拍摄项目")) {
                    draft.record.projectId = initialProjectId
                    if pendingRestoration == nil { applyIncomingPhotosIfVacant() }
                }
                .disabled(pendingRestoration != nil)
            }
        }
        if incomingAfterPhotoPending {
            Section(AppLocalization.string("本次拍摄照片待处理")) {
                Text(AppLocalization.string("本次照片仍单独保留。请先处理旧草稿，再决定是否将本次照片作为整改后证据。"))
                    .font(.subheadline).foregroundStyle(.secondary)
                if pendingRestoration == nil {
                    Button(AppLocalization.string("使用本次照片作为整改后证据")) { stageIncomingAfterPhoto() }
                        .disabled(hasIncomingProjectMismatch)
                    if draft.afterPhotoID != nil || draft.record.rectificationAfterPhotoFileName != nil {
                        Text(AppLocalization.string("使用本次照片会替换表单中的整改后证据，保存后生效。"))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(AppLocalization.string("保留旧证据，本次照片暂不关联")) {
                            incomingAfterPhotoPending = false
                        }
                    }
                }
            }
        }
    }

    func persistDraft(background: Bool = false) {
        guard draftLoaded, !draftCompleted, !isSaving, pendingRestoration == nil else { return }
        if draft.matchesBaseline(editing: todo != nil) {
            do {
                if hasSavedDraft || draftStore.hasDraft(draftKey) { try draftStore.discardTodo(key: draftKey, in: store) }
                hasSavedDraft = false
                draftError = nil
            } catch { draftError = error.localizedDescription }
            return
        }
        var photos: [(UUID, Data)] = []
        if let id = draft.beforePhotoID, let beforePhotoData { photos.append((id, beforePhotoData)) }
        if let id = draft.afterPhotoID, let afterPhotoData { photos.append((id, afterPhotoData)) }
        let key = draftKey
        if background { hasSavedDraft = true }
        draftStore.persist(draft, key: key, photos: photos, background: background) { message in
            guard key == draftKey else { return }
            if message == nil { hasSavedDraft = true }
            draftError = message
        }
    }

    func saveDraft() {
        guard draftLoaded, !draftCompleted, !isSaving, !dictation.isBusy, !isImportingPhoto,
              pendingRestoration == nil, !incomingAfterPhotoPending, !hasIncomingProjectMismatch else { return }
        persistDraft()
        guard draftError == nil else { return }
        isSaving = true
        let savedDraft = draft
        Task { @MainActor in
            defer { isSaving = false }
            do {
                let receipt = try await draftStore.commitTodoWithReceipt(savedDraft, key: draftKey, editing: todo != nil, in: store)
                draftCompleted = true
                onSave(receipt.record)
                onSaveReceipt?(receipt)
                dismiss()
            } catch { draftError = String(format: AppLocalization.string("保存失败，草稿已保留：%@"), error.localizedDescription) }
        }
    }

    func discardDraft() {
        do {
            try draftStore.discardTodo(key: draftKey, in: store)
            draftCompleted = true
            dismiss()
        } catch { draftError = error.localizedDescription }
    }

    var draftStatusSection: some View {
        Section {
            if let draftError {
                Text(draftError).foregroundStyle(Color.appRisk)
                if !draftLoaded {
                    Button(AppLocalization.string("重试"), action: loadDraft)
                }
            } else {
                Text(AppLocalization.string("自动保留草稿，关闭后可继续填写。")).foregroundStyle(.secondary)
            }
            if isSaving || isImportingPhoto { ProgressView(AppLocalization.string("正在保存，请稍候…")) }
            if let pendingRestoration {
                if todo == nil, pendingRestoration.record.projectId != draftScopeID {
                    Text(AppLocalization.string("草稿归属与本次所选工程不同，请核对后再恢复。")).foregroundStyle(Color.appWarning)
                }
                if pendingRestoration.baseRecord != todo.flatMap({ BusinessDraftStore.fingerprint($0) }) {
                    Text(AppLocalization.string("原记录在草稿保存后已有变化，恢复后请逐项核对。")).foregroundStyle(Color.appWarning)
                }
                Text(AppLocalization.string("恢复草稿只会填入表单；请核对当前记录后再保存。"))
                Button(AppLocalization.string("恢复草稿")) {
                    do { try restore(pendingRestoration) } catch { draftError = error.localizedDescription }
                }
                .accessibilityIdentifier("todo-restore-draft")
                Button(AppLocalization.string("保留当前记录并丢弃草稿"), role: .destructive) {
                    do {
                        try draftStore.discardTodo(key: draftKey, in: store)
                        self.pendingRestoration = nil
                        hasSavedDraft = false
                        draftError = nil
                        applyIncomingPhotosIfVacant()
                    } catch { draftError = error.localizedDescription }
                }
            }
            if todo == nil, store.siteTodos.contains(where: { $0.id == draft.record.id }) {
                Text(AppLocalization.string("这份草稿对应的记录已保存，请丢弃草稿或作为新记录继续。"))
                Button(AppLocalization.string("作为新记录继续")) { draft.record.id = UUID() }
            }
            Button(AppLocalization.string("丢弃草稿"), role: .destructive) { showDiscardDraft = true }
                .accessibilityIdentifier("todo-discard-draft")
        }
    }
}

extension SiteTodoFormDraft {
    func matchesBaseline(editing: Bool) -> Bool {
        guard editing else { return !hasEntryContent }
        guard let baseRecord, beforePhotoID == nil, afterPhotoID == nil else { return false }
        return BusinessDraftStore.fingerprint(record) == baseRecord
    }
}
