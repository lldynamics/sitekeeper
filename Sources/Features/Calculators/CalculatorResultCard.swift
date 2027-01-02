import SwiftUI

struct CalculatorResultCard: View {
    @Environment(DataStore.self) var store
    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    let title: String
    let result: CalculationResult
    let copyText: String

    @State var savedToHistory = false
    @State var historyRequestID: UUID?
    @State var copied = false
    @State var savedMessage: String?
    @State var savedDestination: CalculatorSavedProjectDestination?
    @State var activeDestination: CalculatorSavedProjectDestination?
    @State var selectedProjectId: UUID?
    @State var pendingProjectDraft: CalculatorProjectDraftRequest?
    @State var saveMessageToken = UUID()
    @State var saveErrorMessage = ""
    @State var showSaveError = false

    init(
        title: String,
        result: CalculationResult,
        copyText: String? = nil
    ) {
        self.title = title
        self.result = result
        self.copyText = copyText ?? result.plainText(title: title)
    }
}

extension CalculatorResultCard {
    func projectDraftConfirmation(_ request: CalculatorProjectDraftRequest) -> some View {
        let project = store.projects.first { $0.id == request.projectId }
        let confirmationTitle = request.kind == .materialSheet
            ? calculatorLoc("核对材料单草稿") : calculatorLoc("核对报价项")
        let reviewNotice = request.materialDraft == nil
            ? calculatorLoc("初始数量为 1 项，计算结果保留在备注中。请在生成后核对实际数量、单位和单价。")
            : calculatorLoc("已带入计算用量，请核对数量、单位和单价。")
        return AppBusinessFormSheet(
            title: confirmationTitle,
            primaryActionTitle: calculatorLoc("确认生成"),
            isPrimaryActionDisabled: project == nil || request.materialDraft?.isValid == false,
            onCancel: { pendingProjectDraft = nil },
            onPrimaryAction: { confirmProjectDraft(request) }
        ) {
            Section {
                if let project {
                    LabeledContent(calculatorLoc("目标工程"), value: project.name)
                        .accessibilityIdentifier("calculator-draft-project")
                } else {
                    Text(calculatorLoc("已选择的工程已不存在，请重新选择。"))
                        .foregroundStyle(.appWarning)
                }
                if !request.structuredMaterialItems.isEmpty {
                    ForEach(request.structuredMaterialItems, id: \.name) { item in
                        LabeledContent(item.name, value: "\(item.quantity.wireText) \(item.unit)")
                    }
                    Text(calculatorLoc("将按上方明细逐行生成条目，请核对数量、单位和单价。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LabeledContent(calculatorLoc("名称"), value: request.materialDraft?.name ?? title)
                    LabeledContent(calculatorLoc("数量"), value: request.materialDraft?.quantity.wireText ?? "1")
                    LabeledContent(calculatorLoc("单位"), value: request.materialDraft?.unit ?? calculatorLoc("项"))
                    LabeledContent(calculatorLoc("单价"), value: calculatorLoc("待填写"))
                    Text(reviewNotice)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("calculator-draft-review-notice")
                }
                if request.materialDraft?.isValid == false {
                    Text(calculatorLoc("材料名称、数量或单位无效，请重新计算。"))
                        .foregroundStyle(.appWarning)
                }
            }
            Section(calculatorLoc("备注")) {
                Text(copyText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

enum CalculatorProjectSelection {
    static func resolve(id: UUID?, availableIDs: [UUID]) -> UUID? {
        guard let id, availableIDs.contains(id) else { return nil }
        return id
    }
}

struct CalculatorMaterialDraft: Equatable, Sendable {
    let name: String
    let quantity: QuantityValue
    let unit: String

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        quantity.isPositive &&
        !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct CalculatorProjectDraftRequest: Identifiable {
    enum Kind: Equatable, Sendable {
        case materialSheet
        case quoteItem
    }

    let id = UUID()
    let kind: Kind
    let projectId: UUID
    let materialDraft: CalculatorMaterialDraft?
    let structuredMaterialItems: [CalculatorMaterialDraft]

    init(
        kind: Kind,
        projectId: UUID,
        materialDraft: CalculatorMaterialDraft? = nil,
        structuredMaterialItems: [CalculatorMaterialDraft] = []
    ) {
        self.kind = kind
        self.projectId = projectId
        self.materialDraft = kind == .materialSheet ? materialDraft : nil
        self.structuredMaterialItems = structuredMaterialItems.filter(\.isValid)
    }
}

struct CalculatorSavedProjectDestination: Identifiable, Hashable {
    let id = UUID()
    let projectId: UUID
    let mode: ProjectDetailMode
    let focus: ProjectDetailFocus?
    let actionTitle: String

    static func == (lhs: CalculatorSavedProjectDestination, rhs: CalculatorSavedProjectDestination) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
