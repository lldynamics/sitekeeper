import SwiftUI

extension QuickNoteView {
    var noteList: some View {
        // Give history and the draft separate hit regions. Keep the keyboard
        // action on the visible pane even when the draft needs to scroll.
        GeometryReader { geometry in
            let available = geometry.size.height
            let limit = min(available, max(210, available * 0.52))
            let height = composerHeight > 0 ? min(composerHeight, limit) : limit
            VStack(spacing: 0) {
                noteHistory(availableHeight: available - height)
                ScrollView {
                    messageComposer
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { content in
                                Color.clear
                                    .onAppear { composerHeight = content.size.height }
                                    .onChange(of: content.size.height) { _, height in composerHeight = height }
                            }
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: height)
                .accessibilityIdentifier("quick-note-composer-pane")
            }
        }
        .appKeyboardToolbar {
            HStack {
                Spacer()
                Button(AppLocalization.string("quick_note_composer_done_button")) { AppKeyboard.dismiss() }
                    .accessibilityIdentifier("keyboard-done")
            }
        }
    }

    func noteHistory(availableHeight: CGFloat) -> some View {
        let notes = visibleNotes
        return List {
            if usesExpandedWorkspace || workspaceSelection != .all {
                VStack(alignment: .leading, spacing: 6) {
                    Text(workspaceTitle)
                        .font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if workspaceSelection != .all {
                        Button(AppLocalization.string("quick_note_workspace_all")) { workspaceSelection = .all }
                            .frame(minHeight: 44)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if !store.quickNotes.isEmpty {
                quickFilterStrip
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if notes.isEmpty, availableHeight < emptyStateHeight {
                Label(AppLocalization.string("quick_note_timeline_empty_title"), systemImage: "bubble.left.and.text.bubble.right")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint(AppLocalization.string("quick_note_timeline_empty_message"))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                QuickNoteTimelineView(
                    notes: notes,
                    projectsByID: store.projectStore.projectsByID,
                    confirmedSavedNoteId: lastSavedNoteId,
                    usesWorkspaceCards: usesExpandedWorkspace,
                    onEdit: { editingNote = $0 },
                    onConvert: { editingNote = $0 },
                    onDelete: deleteNotes(_:),
                    onPreview: { previewAttachment = $0 }
                )
                .disabled(isPublishing)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("quick-note-records-pane")
    }

    private var quickFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.tight) {
                ForEach(QuickNoteQuickFilter.allCases) { option in
                    let isSelected = quickFilter == option
                    Button {
                        quickFilter = option
                        AppHaptics.impact(.light)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: option.systemImage)
                                .font(.caption2.weight(.semibold))
                            Text(option.title)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground, in: Capsule())
                        .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("quick-note-filter-\(option.rawValue)")
                }
            }
            .padding(.vertical, 2)
        }
    }
}

extension QuickNoteView {
    private func validateDraftProject(_ note: QuickNote) async throws {
        await store.awaitInitialLoad()
        try store.requireBusinessWritesAllowed()
        if let id = note.projectId, !store.projects.contains(where: { $0.id == id }) {
            if draftProjectId == id { draftProjectId = nil }
            throw BusinessWorkflowError.staleSource
        }
    }

    func publishDraft() {
        guard !isPublishing, !hasAttachmentActivity else { return }
        let originalContent = draftContent
        let content = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty || !draftAttachments.isEmpty else { return }
        let note = QuickNote(
            title: QuickNoteText.title(from: content, attachments: draftAttachments),
            content: content,
            projectId: draftProjectId,
            attachments: draftAttachments
        )
        saveDraftState()
        isPublishing = true
        publishingNoteId = note.id
        Task { @MainActor in
            defer {
                isPublishing = false
                publishingNoteId = nil
                followWorkspaceSelectionIfDraftIsEmpty()
            }
            let expectedFingerprint = BusinessDraftStore.fingerprint(note)
            var didInsert = false
            do {
                try await validateDraftProject(note)
                guard expectedFingerprint != nil else { throw CocoaError(.fileWriteUnknown) }
                store.insertQuickNoteAtTop(note)
                didInsert = true
                try await store.flushSaveOrThrow()

                // A media import already in flight can append to the next draft while saving.
                if draftContent == originalContent { draftContent = "" }
                let publishedAttachmentIds = Set(note.attachments.map(\.id))
                draftAttachments.removeAll { publishedAttachmentIds.contains($0.id) }
                saveDraftState()
                hasExplicitDraftProject = false
                lastSavedNoteId = note.id
                publishNotice = .info(AppLocalization.string("quick_note_saved_notice"))
            } catch {
                if didInsert, let expectedFingerprint,
                   let current = store.quickNotes.first(where: { $0.id == note.id }),
                   BusinessDraftStore.fingerprint(current) == expectedFingerprint {
                    store.replaceQuickNotes(store.quickNotes.filter { $0.id != note.id })
                }
                saveDraftState()
                publishNotice = .info(String(
                    format: AppLocalization.string("quick_note_save_failed_notice"),
                    error.localizedDescription
                ))
            }
        }
    }

    func saveEditedNote(original: QuickNote, updated: QuickNote) {
        guard store.canEditBusinessData else { return }
        let updatedFileNames = Set(updated.attachments.map(\.fileName))
        let removedAttachments = original.attachments.filter { !updatedFileNames.contains($0.fileName) }
        if store.quickNotes.contains(where: { $0.id == updated.id }) {
            let restoreSnapshot = store.quickNotes.map { note in
                guard note.id == updated.id else { return note }
                var restore = updated
                restore.attachments = uniqueAttachments(original.attachments + updated.attachments)
                return restore
            }
            if lastSavedNoteId == updated.id { lastSavedNoteId = nil }
            store.updateQuickNote(updated)
            store.scheduleSave()
            queueAttachmentRemovalUndo(
                removedAttachments,
                restoreSnapshot: restoreSnapshot,
                noteId: updated.id
            )
        }
    }

    func deleteNotes(_ notes: [QuickNote]) {
        guard store.canEditBusinessData else { return }
        let ids = Set(notes.map(\.id))
        guard !ids.isEmpty else { return }

        let restoreSnapshot = store.quickNotes
        let targets = restoreSnapshot.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        let attachments = uniqueAttachments(targets.flatMap(\.attachments))
        let deletion = store.removeQuickNotes(
            ids: ids,
            audit: DataStoreDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除随手记 %lld 条"), Int64(targets.count)),
                detail: String(format: AppLocalization.string("关联附件文件 %lld 个"), Int64(attachments.count)),
                source: "QuickNoteView"
            ),
            deferredFileCleanup: DataStoreDeferredFileCleanup.quickNoteAttachments(
                attachments,
                summary: "quickNote.attachments"
            )
        )
        guard !deletion.isEmpty else { return }
        if let lastSavedNoteId, ids.contains(lastSavedNoteId) { self.lastSavedNoteId = nil }

        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已删除 %lld 条随手记"), Int64(deletion.deletedCount)),
            commit: {
                DataStoreDeferredFileCleanup.quickNoteAttachments(
                    store.unusedNoteAttachments(attachments, drafts: draftAttachments), summary: "quickNote.attachments"
                )?.perform()
                store.scheduleSave()
            },
            undo: {
                store.replaceQuickNotes(UndoableDeletionCoordinator.restoringItems(
                    snapshot: restoreSnapshot,
                    current: store.quickNotes,
                    deletedIDs: ids
                ))
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }

    func uniqueAttachments(_ attachments: [QuickNoteAttachment]) -> [QuickNoteAttachment] {
        var seen = Set<String>()
        return attachments.filter { attachment in
            guard !attachment.fileName.isEmpty else { return false }
            return seen.insert(attachment.fileName).inserted
        }
    }

    func queueAttachmentRemovalUndo(
        _ attachments: [QuickNoteAttachment],
        restoreSnapshot: [QuickNote],
        noteId: UUID
    ) {
        let dedupedAttachments = uniqueAttachments(attachments)
        guard !dedupedAttachments.isEmpty else { return }

        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已移除 %lld 个随手记附件"), Int64(dedupedAttachments.count)),
            commit: {
                DataStoreDeferredFileCleanup.quickNoteAttachments(
                    store.unusedNoteAttachments(dedupedAttachments, drafts: draftAttachments),
                    summary: "quickNote.removeAttachments"
                )?.perform()
                store.scheduleSave()
            },
            undo: {
                store.replaceQuickNotes(UndoableDeletionCoordinator.restoringItems(
                    snapshot: restoreSnapshot,
                    current: store.quickNotes,
                    deletedIDs: Set([noteId])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除随手记附件 %lld 个"), Int64(dedupedAttachments.count)),
                detail: dedupedAttachments.map(\.displayName).joined(separator: "、"),
                source: "QuickNoteView"
            )
        )
    }

    func openFocusedNoteIfNeeded() {
        guard let focusedNoteId, !didOpenFocusedNote,
              let note = store.quickNotes.first(where: { $0.id == focusedNoteId }) else { return }
        didOpenFocusedNote = true
        Task { @MainActor in
            editingNote = note
        }
    }

    func restoreDraftIfNeeded() {
        guard !didRestoreDraft else { return }
        didRestoreDraft = true
        draftContent = storedDraftContent
        draftProjectId = UUID(uuidString: storedDraftProjectId).flatMap { id in
            store.loadState != .ready || store.projects.contains(where: { $0.id == id }) ? id : nil
        }
        let trimmedAttachments = storedDraftAttachments.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAttachments.isEmpty, let data = trimmedAttachments.data(using: .utf8) {
            do {
                let decoded = try JSONDecoder().decode([QuickNoteAttachment].self, from: data)
                draftAttachments = decoded.filter { QuickNoteAttachmentStorage.exists(fileName: $0.fileName) }
            } catch {
                StorageIssueLog.recordEvent(
                    "quick_note.draft_attachments_decode_failed",
                    category: .dataStore,
                    details: [
                        "source": "QuickNoteView.restoreDraftIfNeeded",
                        "stored_bytes": "\(data.count)"
                    ],
                    error: error
                )
            }
        } else {
            draftAttachments = []
        }
        saveDraftState()
    }

    func scheduleDraftStateSave() {
        guard didRestoreDraft else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            guard await DebouncedTask.wait(for: .milliseconds(300)) else { return }
            saveDraftState()
        }
    }

    func saveDraftState() {
        guard didRestoreDraft else { return }
        draftSaveTask?.cancel()
        draftSaveTask = nil
        storedDraftContent = draftContent
        storedDraftProjectId = draftProjectId?.uuidString ?? ""
        if draftAttachments.isEmpty {
            storedDraftAttachments = ""
            return
        }
        do {
            let data = try JSONEncoder().encode(draftAttachments)
            if let text = String(data: data, encoding: .utf8) {
                storedDraftAttachments = text
            } else {
                StorageIssueLog.recordEvent(
                    "quick_note.draft_attachments_utf8_encode_failed",
                    category: .dataStore,
                    details: [
                        "source": "QuickNoteView.saveDraftState",
                        "attachment_count": "\(draftAttachments.count)"
                    ]
                )
            }
        } catch {
            StorageIssueLog.recordEvent(
                "quick_note.draft_attachments_encode_failed",
                category: .dataStore,
                details: [
                    "source": "QuickNoteView.saveDraftState",
                    "attachment_count": "\(draftAttachments.count)"
                ],
                error: error
            )
        }
    }

    func clearStoredDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        storedDraftContent = ""
        storedDraftProjectId = ""
        storedDraftAttachments = ""
    }

    func clearComposerDraft(deleteFiles: Bool) {
        guard !isPublishing, !hasAttachmentActivity else { return }
        if deleteFiles {
            DataStoreDeferredFileCleanup.quickNoteAttachments(
                store.unusedNoteAttachments(draftAttachments, drafts: []),
                summary: "quickNote.clearDraftAttachments"
            )?.perform()
        }
        draftContent = ""
        draftProjectId = nil
        draftAttachments = []
        clearStoredDraft()
        hasExplicitDraftProject = false
        followWorkspaceSelectionIfDraftIsEmpty()
    }
}
