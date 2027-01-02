import SwiftUI

/// One microphone owner per form. Recognition can finish after a tap on Stop.
/// Keep its destination fixed until the final transcript has been delivered.
@MainActor
@Observable
final class FieldDictation {
    let controller = QuickNoteSpeechDictationController()
    private(set) var field: String?
    var isBusy: Bool { controller.isBusy }

    func toggle(_ id: String, text: Binding<String>, singleLine: Bool) {
        guard !isBusy || field == id else { return }
        field = id
        controller.errorMessage = nil
        controller.toggleDictation { transcript in
            text.wrappedValue = Self.appending(transcript, to: text.wrappedValue, singleLine: singleLine)
            AppHaptics.success()
        }
    }

    static func appending(_ transcript: String, to original: String, singleLine: Bool) -> String {
        let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return original }
        if original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return spoken }
        let separator = original.last?.isWhitespace == true ? "" : (singleLine ? " " : "\n")
        return original + separator + spoken
    }

    func stop() {
        controller.stopDictation()
        controller.errorMessage = nil
        field = nil
    }
}

extension View {
    func dictationInput(_ session: FieldDictation, field: String, title: String, text: Binding<String>,
                        singleLine: Bool = false) -> some View {
        let active = session.field == field && session.isBusy
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                self.frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    AppKeyboard.dismiss()
                    session.toggle(field, text: text, singleLine: singleLine)
                } label: {
                    Image(systemName: active ? "stop.circle.fill" : "waveform.and.mic")
                        .font(.title3)
                        .foregroundStyle(active ? Color.appRisk : Color.appPrimaryAction)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title) · \(AppLocalization.string(active ? "quick_note_dictation_stop" : "quick_note_dictation_start"))")
                .accessibilityIdentifier("dictate-\(field)")
                .disabled(session.controller.isFinishing || (session.isBusy && !active))
            }
            if session.field == field, let error = session.controller.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.appRisk)
            }
        }
        .onDisappear {
            if session.field == field, session.isBusy { session.controller.finishImmediately() }
        }
    }
}

struct ConstructionMethodPickerSection: View {
    let methods: [ConstructionMethod]
    @Binding var selection: Set<UUID>
    @State private var presented = false
    @State private var query = ""

    private func title(_ method: ConstructionMethod) -> String {
        let trimmed = method.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppLocalization.string("未命名工艺") : trimmed
    }

    private var matches: [ConstructionMethod] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return methods.filter { method in
            search.isEmpty || [title(method), method.trade, method.versionName, method.publishStatus.displayName]
                .contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        Section(AppLocalization.string("关联施工工艺")) {
            if methods.isEmpty {
                Text(AppLocalization.string("暂无工艺条目，可先在工具箱-施工工艺库新增"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button {
                    query = ""
                    presented = true
                } label: {
                    Label(String(format: AppLocalization.string("entry.methodCount"), Int64(selection.count)),
                          systemImage: "checklist")
                }
                .accessibilityIdentifier("field-methods-open")
                .sheet(isPresented: $presented) {
                    NavigationStack {
                        List(matches) { method in
                            Toggle(isOn: Binding(get: { selection.contains(method.id) }, set: { selected in
                                if selected { selection.insert(method.id) } else { selection.remove(method.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title(method))
                                    Text([method.trade, method.versionName.isEmpty ? "V1" : method.versionName,
                                          method.publishStatus.displayName].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .searchable(text: $query)
                        .navigationTitle(AppLocalization.string("关联施工工艺"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(AppLocalization.string("完成")) { presented = false }
                            }
                        }
                    }
                }
                if !selection.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(methods.filter { selection.contains($0.id) }) { method in
                                Button {
                                    selection.remove(method.id)
                                } label: {
                                    Label(title(method), systemImage: "xmark.circle.fill")
                                        .padding(.horizontal, 10).padding(.vertical, 7)
                                        .background(Color.appPrimaryAction.opacity(0.08), in: Capsule())
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(AppLocalization.string("移除")) · \(title(method))")
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A project change can load a different draft. Never silently move text or photographs
/// from a populated form, or replace an existing draft in the destination.
struct DraftProjectPicker: View {
    let label: String
    let unassigned: String
    let projects: [Project]
    let selected: UUID?
    let hasContent: Bool
    let canCopy: (UUID?) -> Bool
    let select: (UUID?, Bool) -> Void
    @State private var pending: Selection?

    private struct Selection {
        let id: UUID?
        let allowsCopy: Bool
    }

    var body: some View {
        Picker(label, selection: Binding(get: { selected }, set: { next in
            guard next != selected else { return }
            if hasContent {
                pending = Selection(id: next, allowsCopy: canCopy(next))
            } else {
                select(next, false)
            }
        })) {
            Text(unassigned).tag(nil as UUID?)
            ForEach(projects) { project in Text(project.name).tag(project.id as UUID?) }
        }
        .accessibilityIdentifier("draft-project-picker")
        .confirmationDialog(AppLocalization.string("切换工程？"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { target in
            Button(AppLocalization.string("保存原草稿并切换")) { select(target.id, false) }
            if target.allowsCopy {
                Button(AppLocalization.string("复制填写内容和照片到所选工程")) { select(target.id, true) }
            }
            Button(AppLocalization.string("取消"), role: .cancel) {}
        } message: { target in
            Text(AppLocalization.string(target.allowsCopy
                ? "两个工程的草稿分别保留。切换后默认从空白开始。"
                : "将打开所选工程的草稿，当前内容和照片保留在原工程。"))
        }
    }
}
