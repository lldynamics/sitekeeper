import SwiftUI

struct ConstructionMethodProcessEditorSections: View {
    @Binding var procedureSteps: [ChecklistLine]
    @Binding var newProcedureStep: String

    private var stepTemplates: [String] {
        [
            AppLocalization.string("现场交底"),
            AppLocalization.string("材料进场验收"),
            AppLocalization.string("放线定位"),
            AppLocalization.string("分步施工"),
            AppLocalization.string("隐蔽验收"),
            AppLocalization.string("成品保护")
        ]
    }

    var body: some View {
        Group {
            Section(AppLocalization.string("施工步骤")) {
                if procedureSteps.isEmpty {
                    Text(AppLocalization.string("暂无步骤，先新增一条。"))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(procedureSteps.enumerated()), id: \.element.id) { index, line in
                    ConstructionMethodChecklistItemRow(
                        title: String(format: AppLocalization.string("步骤 %lld"), Int64(index + 1)),
                        text: constructionMethodChecklistBinding(for: $procedureSteps, id: line.id),
                        canMoveUp: index > 0,
                        canMoveDown: index < procedureSteps.count - 1,
                        onMoveUp: { moveProcedureStepUp(index) },
                        onMoveDown: { moveProcedureStepDown(index) },
                        onDelete: { removeProcedureStep(index) }
                    )
                }
                ConstructionMethodChecklistAddRow(
                    placeholder: AppLocalization.string("新增步骤"),
                    text: $newProcedureStep,
                    onAdd: appendProcedureStep
                )
            }
            Section(AppLocalization.string("常用步骤模板")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(stepTemplates, id: \.self) { template in
                            Button(template) { applyStepTemplate(template) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private func applyStepTemplate(_ template: String) {
        let normalized = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !procedureSteps.contains(where: { $0.text == normalized }) else { return }
        procedureSteps.append(ChecklistLine(normalized))
    }

    private func appendProcedureStep() {
        let value = newProcedureStep.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        procedureSteps.append(ChecklistLine(value))
        newProcedureStep = ""
    }

    private func moveProcedureStepUp(_ index: Int) {
        guard procedureSteps.indices.contains(index), index > 0 else { return }
        procedureSteps.swapAt(index, index - 1)
    }

    private func moveProcedureStepDown(_ index: Int) {
        guard procedureSteps.indices.contains(index), index < procedureSteps.count - 1 else { return }
        procedureSteps.swapAt(index, index + 1)
    }

    private func removeProcedureStep(_ index: Int) {
        guard procedureSteps.indices.contains(index) else { return }
        procedureSteps.remove(at: index)
    }
}

struct ConstructionMethodQualityChecklistEditorSections: View {
    @Binding var qualityChecklist: [ChecklistLine]
    @Binding var safetyChecklist: [ChecklistLine]
    @Binding var newQualityItem: String
    @Binding var newSafetyItem: String

    var body: some View {
        Group {
            Section(AppLocalization.string("质量检查项")) {
                if qualityChecklist.isEmpty {
                    Text(AppLocalization.string("暂无质量检查项。"))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(qualityChecklist.enumerated()), id: \.element.id) { index, line in
                    ConstructionMethodChecklistItemRow(
                        title: String(format: AppLocalization.string("检查项 %lld"), Int64(index + 1)),
                        text: constructionMethodChecklistBinding(for: $qualityChecklist, id: line.id),
                        canMoveUp: index > 0,
                        canMoveDown: index < qualityChecklist.count - 1,
                        onMoveUp: { moveQualityItemUp(index) },
                        onMoveDown: { moveQualityItemDown(index) },
                        onDelete: { removeQualityItem(index) }
                    )
                }
                ConstructionMethodChecklistAddRow(
                    placeholder: AppLocalization.string("新增质量检查项"),
                    text: $newQualityItem,
                    onAdd: appendQualityItem
                )
            }
            Section(AppLocalization.string("安全注意项")) {
                if safetyChecklist.isEmpty {
                    Text(AppLocalization.string("暂无安全注意项。"))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(safetyChecklist.enumerated()), id: \.element.id) { index, line in
                    ConstructionMethodChecklistItemRow(
                        title: String(format: AppLocalization.string("注意项 %lld"), Int64(index + 1)),
                        text: constructionMethodChecklistBinding(for: $safetyChecklist, id: line.id),
                        canMoveUp: index > 0,
                        canMoveDown: index < safetyChecklist.count - 1,
                        onMoveUp: { moveSafetyItemUp(index) },
                        onMoveDown: { moveSafetyItemDown(index) },
                        onDelete: { removeSafetyItem(index) }
                    )
                }
                ConstructionMethodChecklistAddRow(
                    placeholder: AppLocalization.string("新增安全注意项"),
                    text: $newSafetyItem,
                    onAdd: appendSafetyItem
                )
            }
        }
    }

    private func appendQualityItem() {
        let value = newQualityItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        qualityChecklist.append(ChecklistLine(value))
        newQualityItem = ""
    }

    private func appendSafetyItem() {
        let value = newSafetyItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        safetyChecklist.append(ChecklistLine(value))
        newSafetyItem = ""
    }

    private func moveQualityItemUp(_ index: Int) {
        guard qualityChecklist.indices.contains(index), index > 0 else { return }
        qualityChecklist.swapAt(index, index - 1)
    }

    private func moveQualityItemDown(_ index: Int) {
        guard qualityChecklist.indices.contains(index), index < qualityChecklist.count - 1 else { return }
        qualityChecklist.swapAt(index, index + 1)
    }

    private func removeQualityItem(_ index: Int) {
        guard qualityChecklist.indices.contains(index) else { return }
        qualityChecklist.remove(at: index)
    }

    private func moveSafetyItemUp(_ index: Int) {
        guard safetyChecklist.indices.contains(index), index > 0 else { return }
        safetyChecklist.swapAt(index, index - 1)
    }

    private func moveSafetyItemDown(_ index: Int) {
        guard safetyChecklist.indices.contains(index), index < safetyChecklist.count - 1 else { return }
        safetyChecklist.swapAt(index, index + 1)
    }

    private func removeSafetyItem(_ index: Int) {
        guard safetyChecklist.indices.contains(index) else { return }
        safetyChecklist.remove(at: index)
    }
}

private struct ConstructionMethodChecklistItemRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    @Binding var text: String
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            layout {
                TextField(AppLocalization.string("输入内容"), text: $text, axis: .vertical)
                    .accessibilityLabel(Text(verbatim: title))
                HStack(spacing: 8) {
                    Button(action: onMoveUp) {
                        Image(systemName: "arrow.up")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(!canMoveUp)
                    .accessibilityLabel(AppLocalization.string("checklist.moveUp"))
                    .accessibilityValue(Text(verbatim: title))
                    Button(action: onMoveDown) {
                        Image(systemName: "arrow.down")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(!canMoveDown)
                    .accessibilityLabel(AppLocalization.string("checklist.moveDown"))
                    .accessibilityValue(Text(verbatim: title))
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppLocalization.string("删除"))
                    .accessibilityValue(Text(verbatim: title))
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

private struct ConstructionMethodChecklistAddRow: View {
    let placeholder: String
    @Binding var text: String
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(placeholder)
        }
    }
}

struct ChecklistLine: Identifiable {
    let id = UUID()
    var text: String

    init(_ text: String) { self.text = text }
}

private func constructionMethodChecklistBinding(for items: Binding<[ChecklistLine]>, id: UUID) -> Binding<String> {
    Binding(
        get: { items.wrappedValue.first { $0.id == id }?.text ?? "" },
        set: { newValue in
            guard let index = items.wrappedValue.firstIndex(where: { $0.id == id }) else { return }
            items.wrappedValue[index].text = newValue
        }
    )
}
