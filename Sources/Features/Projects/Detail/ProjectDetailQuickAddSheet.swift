import SwiftUI

struct QuickAddSheet: View {
    let sheet: DetailSheet
    let projectId: UUID

    var body: some View {
        switch sheet {
        case .log: DailyLogView(initialProjectId: projectId, standaloneComposer: true)
        case .material: QuickEntryForm(kind: .material, projectID: projectId)
        case .quote: QuickEntryForm(kind: .quote, projectID: projectId)
        case .labor: QuickEntryForm(kind: .labor, projectID: projectId)
        }
    }
}

private struct QuickEntryForm: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft: QuickEntryDraft
    @State private var initial: QuickEntryDraft
    @State private var loaded = false
    @State private var saved = false
    @State private var hasDraft = false
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDiscard = false
    @AppStorage(UserPreferenceKeys.laborSavedTeams) private var teamsRaw = ""
    @AppStorage(UserPreferenceKeys.laborSavedWorkTypes) private var typesRaw = ""

    init(kind: QuickEntryKind, projectID: UUID) {
        let empty = QuickEntryDraft(kind: kind, projectID: projectID)
        _draft = State(initialValue: empty)
        _initial = State(initialValue: empty)
    }

    private var drafts: BusinessDraftStore { .scoped(to: store.storeURL) }
    private var title: String {
        switch draft.kind {
        case .material: AppLocalization.string("添加材料")
        case .quote: AppLocalization.string("添加报价")
        case .labor: AppLocalization.string("记人工")
        }
    }

    private var canSave: Bool {
        loaded && !saving && !saved && draft.isValid && store.canEditBusinessData && !draft.hasSavedRecords(in: store)
    }

    var body: some View {
        AppBusinessFormSheet(
            title: title, isPrimaryActionDisabled: !canSave,
            onCancel: { if !loaded || persist() { dismiss() } }, onPrimaryAction: save
        ) {
            if let error { Text(error).foregroundStyle(.appRisk) }
            if saving { ProgressView(AppLocalization.string("正在保存，请稍候…")) }
            if !saving && draft.hasSavedRecords(in: store) {
                Text(AppLocalization.string("quickEntry.alreadySaved"))
            }
            if loaded {
                Group {
                    switch draft.kind {
                    case .material, .quote: QuickItemFields(draft: $draft)
                    case .labor:
                        QuickLaborFields(draft: $draft, teams: LaborRecordView.decodeSavedList(teamsRaw),
                                         workTypes: LaborRecordView.decodeSavedList(typesRaw))
                    }
                }
                .disabled(draft.hasSavedRecords(in: store))
            }
            if hasDraft || draft != initial {
                Button(AppLocalization.string("丢弃草稿"), role: .destructive) { confirmDiscard = true }
                    .accessibilityIdentifier("quick-entry-discard")
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving || error != nil)
        .onAppear(perform: load)
        .onChange(of: draft) { _, _ in enqueueEdit() }
        .onChange(of: phase) { _, phase in if phase != .active { persist() } }
        .onDisappear { persist() }
        .confirmationDialog(AppLocalization.string("丢弃草稿？"), isPresented: $confirmDiscard) {
            Button(AppLocalization.string("丢弃草稿"), role: .destructive) {
                do {
                    try drafts.discard(key: draft.key)
                    saved = true
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        do {
            if let restored = try drafts.load(QuickEntryDraft.self, key: draft.key) {
                guard restored.key == draft.key, !restored.lines.isEmpty,
                      Set(restored.lines.map(\.id)).count == restored.lines.count else { throw CocoaError(.fileReadCorruptFile) }
                draft = restored
                hasDraft = true
            }
            loaded = true
        } catch {
            self.error = String(format: AppLocalization.string("读取草稿失败，原文件已保留：%@"), error.localizedDescription)
        }
    }

    private func enqueueEdit() {
        guard loaded, !saving, !saved else { return }
        guard draft != initial else {
            persist()
            return
        }
        // Include the first queued edit in the discard barrier, even before it reaches disk.
        hasDraft = true
        drafts.persist(draft, key: draft.key, background: true) { error = $0 }
    }

    // Closing, backgrounding and committing must observe the final write or its failure.
    @discardableResult
    private func persist() -> Bool {
        guard loaded, !saving, !saved else { return false }
        do {
            if draft != initial {
                try drafts.save(draft, key: draft.key)
                hasDraft = true
            } else if hasDraft {
                try drafts.discard(key: draft.key)
                hasDraft = false
            }
            error = nil
            return true
        } catch {
            self.error = String(format: AppLocalization.string("草稿保存失败，请保留此页面并重试：%@"), error.localizedDescription)
            return false
        }
    }

    private func save() {
        guard canSave, persist() else { return }
        saving = true
        let entry = draft
        Task { @MainActor in
            defer { saving = false }
            do {
                try await entry.commit(to: store, drafts: drafts)
                saved = true
                if entry.kind == .labor { remember(entry) }
                AppHaptics.success()
                dismiss()
            } catch {
                self.error = String(format: AppLocalization.string("保存失败，草稿已保留：%@"), error.localizedDescription)
                AppHaptics.error()
            }
        }
    }

    private func remember(_ entry: QuickEntryDraft) {
        var teams = LaborRecordView.decodeSavedList(teamsRaw)
        let team = entry.team.trimmingCharacters(in: .whitespacesAndNewlines)
        if !team.isEmpty && !teams.contains(team) {
            teams.append(team)
            teamsRaw = LaborRecordView.encodeSavedList(teams)
        }
        var types = LaborRecordView.decodeSavedList(typesRaw)
        let prices = LaborRateMemory(projectID: entry.projectID, unit: entry.workloadUnit)
        for line in entry.filledLines {
            let type = line.workType.trimmingCharacters(in: .whitespacesAndNewlines)
            if !type.isEmpty && !types.contains(type) { types.append(type) }
            prices.save(workType: type, rate: line.unitRate)
        }
        typesRaw = LaborRecordView.encodeSavedList(types)
    }
}
