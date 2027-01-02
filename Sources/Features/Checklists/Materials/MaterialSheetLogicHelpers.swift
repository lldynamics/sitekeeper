import Foundation

struct MaterialSheetTotals {
    let estimate: MoneyValue
    let labor: MoneyValue

    var grand: MoneyValue {
        estimate + labor
    }

    @MainActor
    var estimateText: String {
        estimate.isValid ? AppPrivacyMask.displayMoney(estimate) : AppLocalization.string("金额待核对")
    }

    @MainActor
    var laborText: String {
        labor.isValid ? AppPrivacyMask.displayMoney(labor) : AppLocalization.string("金额待核对")
    }

    @MainActor
    var grandText: String {
        grand.isValid ? AppPrivacyMask.displayMoney(grand) : AppLocalization.string("金额待核对")
    }
}

enum MaterialSheetLogicHelpers {
    struct DraftArchiveContext {
        let archivedDraft: MaterialSheetDraft
        let updatedDrafts: [MaterialSheetDraft]
    }

    struct DraftEditorState {
        let sheetItems: [MaterialSheetItem]
        let exportProjectName: String
        let exportPreparer: String
    }

    static func activeDrafts(from drafts: [MaterialSheetDraft]) -> [MaterialSheetDraft] {
        drafts
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                let lhsDate = Formatters.parseDateOrDateTime(lhs.updatedAt) ?? .distantPast
                let rhsDate = Formatters.parseDateOrDateTime(rhs.updatedAt) ?? .distantPast
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    static func selectedDraft(
        selectedDraftID: UUID?,
        activeDrafts: [MaterialSheetDraft]
    ) -> MaterialSheetDraft? {
        guard let selectedDraftID else { return nil }
        return activeDrafts.first(where: { $0.id == selectedDraftID })
    }

    static func priceSuggestions(
        keyword: String,
        entries: [MaterialPriceEntry],
        limit: Int = 10
    ) -> [MaterialPriceEntry] {
        guard !keyword.isEmpty else { return [] }
        return Array(SearchMatcher.filter(entries, keyword: keyword).prefix(limit))
    }

    static func librarySuggestions(
        keyword: String,
        materials: [CommonMaterial],
        limit: Int = 10
    ) -> [CommonMaterial] {
        guard !keyword.isEmpty else { return [] }
        return Array(SearchMatcher.filter(materials, keyword: keyword).prefix(limit))
    }

    static func hasInvalidAmount(_ item: MaterialSheetItem) -> Bool {
        let row = item.draftItem
        return (!row.quantity.isEmpty && !(row.quantity.optionalDecimal.map { $0 >= 0 } ?? false)) ||
            (!row.unitPrice.isEmpty && !(row.unitPrice.optionalDecimal.map { $0 >= 0 } ?? false)) ||
            (!row.laborCost.isEmpty && !(row.laborCost.optionalDecimal.map { $0 >= 0 } ?? false)) ||
            !lineTotalValue(for: item).isValid || !(lineTotalValue(for: item) + row.laborCost).isValid
    }

    static func canExport(_ items: [MaterialSheetItem]) -> Bool {
        !items.contains(where: hasInvalidAmount) && totals(for: items).grand.isValid
    }

    static func totals(for items: [MaterialSheetItem]) -> MaterialSheetTotals {
        guard !items.contains(where: hasInvalidAmount) else {
            return MaterialSheetTotals(estimate: MoneyValue(.nan), labor: MoneyValue(.nan))
        }
        let estimate = items.reduce(MoneyValue.zero) { total, item in
            total + lineTotalValue(for: item)
        }
        let labor = items.reduce(MoneyValue.zero) { total, item in
            total + item.draftItem.laborCost
        }
        return MaterialSheetTotals(estimate: estimate, labor: labor)
    }

    static func lineTotalValue(for item: MaterialSheetItem) -> MoneyValue {
        item.draftItem.quantity * item.draftItem.unitPrice
    }

    static func draftDisplayName(_ draft: MaterialSheetDraft) -> String {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? AppLocalization.string("未命名材料单") : title
    }

    static func projectName(for projectId: UUID, projects: [Project]) -> String? {
        projects.first(where: { $0.id == projectId })?.name
    }

    static func defaultDraftTitle(projectId: UUID?, projects: [Project], now: Date = Date()) -> String {
        if let projectId,
           let projectName = projectName(for: projectId, projects: projects),
           !projectName.isEmpty {
            return String(format: AppLocalization.string("%@-材料单"), projectName)
        }
        return String(format: AppLocalization.string("材料单-%@"), Formatters.date.string(from: now))
    }

    static func resolvedDraftTitle(input: String, projectId: UUID?, projects: [Project]) -> String {
        let normalizedTitle = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedTitle.isEmpty {
            return normalizedTitle
        }
        return defaultDraftTitle(projectId: projectId, projects: projects)
    }
}

extension MaterialSheetLogicHelpers {
    static func makeDraft(
        title: String,
        projectId: UUID?,
        projects: [Project],
        now: BusinessDateValue,
        items: [MaterialSheetDraftItem]
    ) -> MaterialSheetDraft {
        MaterialSheetDraft(
            title: resolvedDraftTitle(input: title, projectId: projectId, projects: projects),
            projectId: projectId,
            exportProjectName: projectId.flatMap { projectName(for: $0, projects: projects) } ?? "",
            items: items,
            createdAt: now,
            updatedAt: now
        )
    }

    static func createDraftSheetInput(
        selectedDraft: MaterialSheetDraft?,
        projects: [Project]
    ) -> (title: String, projectID: UUID?) {
        let projectID = selectedDraft?.projectId
        return (
            title: defaultDraftTitle(projectId: projectID, projects: projects),
            projectID: projectID
        )
    }

    static func renamedDrafts(
        selectedDraftID: UUID?,
        title: String,
        drafts: [MaterialSheetDraft],
        now: BusinessDateValue
    ) -> [MaterialSheetDraft]? {
        guard let selectedDraftID,
              let index = drafts.firstIndex(where: { $0.id == selectedDraftID }) else {
            return nil
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else { return nil }
        var updated = drafts
        updated[index].title = normalizedTitle
        updated[index].updatedAt = now
        return updated
    }

    static func archiveContext(
        selectedDraftID: UUID?,
        drafts: [MaterialSheetDraft],
        now: BusinessDateValue
    ) -> DraftArchiveContext? {
        guard let selectedDraftID,
              let index = drafts.firstIndex(where: { $0.id == selectedDraftID }) else {
            return nil
        }
        var updated = drafts
        updated[index].isArchived = true
        updated[index].updatedAt = now
        return DraftArchiveContext(
            archivedDraft: drafts[index],
            updatedDrafts: updated
        )
    }

    static func resolvedSelectedDraftID(
        currentSelectedDraftID: UUID?,
        activeDraftIDs: [UUID]
    ) -> UUID? {
        guard !activeDraftIDs.isEmpty else { return nil }
        if let currentSelectedDraftID, activeDraftIDs.contains(currentSelectedDraftID) {
            return currentSelectedDraftID
        }
        return activeDraftIDs.first
    }

    static func archivedDrafts(in drafts: [MaterialSheetDraft]) -> [MaterialSheetDraft] {
        drafts.filter(\.isArchived)
    }

    static func archivedPhotoDrafts(in drafts: [MaterialSheetDraft]) -> [MaterialSheetDraft] {
        archivedDrafts(in: drafts).filter { $0.items.contains { $0.attachmentData != nil } }
    }

    static func archivedDraftTitle(_ draft: MaterialSheetDraft) -> String {
        let photos = draft.items.lazy.filter { $0.attachmentData != nil }.count
        if photos > 0 {
            let count = String(format: AppLocalization.string("%lld 张照片"), Int64(photos))
            return String(format: AppLocalization.string("%@ · %@"), draftDisplayName(draft), count)
        }
        return String(format: AppLocalization.string("%@ · %lld 项 · 更新于 %@"),
                      draftDisplayName(draft), Int64(draft.items.count), Formatters.displayDateText(draft.updatedAt))
    }

    static func restoringArchivedDraft(
        id: UUID, drafts: [MaterialSheetDraft], now: BusinessDateValue
    ) -> [MaterialSheetDraft]? {
        guard let index = drafts.firstIndex(where: { $0.id == id && $0.isArchived }) else { return nil }
        var result = drafts
        result[index].isArchived = false
        result[index].updatedAt = now
        return result
    }

    static func draftEditorState(
        draft: MaterialSheetDraft,
        projects: [Project]
    ) -> DraftEditorState {
        let exportProjectName: String
        if draft.exportProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let projectID = draft.projectId,
           let projectName = projectName(for: projectID, projects: projects) {
            exportProjectName = projectName
        } else {
            exportProjectName = draft.exportProjectName
        }
        return DraftEditorState(
            sheetItems: draft.items.map(MaterialSheetItem.init(draftItem:)),
            exportProjectName: exportProjectName,
            exportPreparer: draft.exportPreparer
        )
    }

    static func persistingDrafts(
        selectedDraftID: UUID?,
        drafts: [MaterialSheetDraft],
        sheetItems: [MaterialSheetItem],
        exportProjectName: String,
        exportPreparer: String,
        exportDate: String,
        now: BusinessDateValue
    ) -> [MaterialSheetDraft]? {
        guard let selectedDraftID,
              let index = drafts.firstIndex(where: { $0.id == selectedDraftID && !$0.isArchived }) else {
            return nil
        }
        var updated = drafts
        updated[index].items = sheetItems.map(\.draftItem)
        updated[index].exportProjectName = exportProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[index].exportPreparer = exportPreparer.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[index].exportDate = BusinessDateValue(legacyText: exportDate)
        updated[index].updatedAt = now
        return updated
    }

    static func normalizedDeleteIDs(_ ids: [UUID]) -> Set<UUID> {
        Set(ids)
    }

    static func deletedItemCount(ids: Set<UUID>, sheetItems: [MaterialSheetItem]) -> Int {
        sheetItems.filter { ids.contains($0.id) }.count
    }

    static func suggestedUnitPrice(
        for item: MaterialSheetItem,
        entries: [MaterialPriceEntry]
    ) -> String? {
        let name = MaterialIdentity.normalizedComponent(item.name)
        let specification = MaterialIdentity.normalizedComponent(item.specification)
        let unit = MaterialIdentity.normalizedComponent(item.unit)
        guard !name.isEmpty, !unit.isEmpty else { return nil }
        let supplier = MaterialIdentity.normalizedComponent(item.supplier)
        let brand = MaterialIdentity.normalizedComponent(item.brand)
        let match = entries.lazy.filter { entry in
            if let priceID = item.source?.priceEntryID, entry.id != priceID { return false }
            return MaterialIdentity.normalizedComponent(entry.name) == name &&
                MaterialIdentity.normalizedComponent(entry.specification) == specification &&
                MaterialIdentity.normalizedComponent(entry.unit) == unit &&
                (brand.isEmpty || MaterialIdentity.normalizedComponent(entry.brand) == brand) &&
                (supplier.isEmpty || MaterialIdentity.normalizedComponent(entry.supplier) == supplier)
        }.min { $0.isPreferredReference(over: $1) }
        guard let match, match.referencePrice.optionalDecimal != nil else { return nil }
        return match.referencePrice.wireText
    }

    static func materialItemAccessibilityLabel(_ item: MaterialSheetItem, isExpanded: Bool, masked: Bool = false) -> String {
        var parts = [item.name]
        if !item.specification.isEmpty {
            parts.append(String(format: AppLocalization.string("规格 %@"), item.specification))
        }
        if !item.sourceDescription.isEmpty { parts.append(item.sourceDescription) }
        parts.append(String(format: AppLocalization.string("数量 %@%@"), item.quantity, item.unit))
        if !masked && !item.unitPrice.isEmpty {
            parts.append(String(format: AppLocalization.string("估价 %@ 元"), item.unitPrice))
        }
        parts.append(isExpanded ? AppLocalization.string("已展开") : AppLocalization.string("已收起"))
        return parts.joined(separator: AppLocalization.string("，"))
    }

    static func materialListCopies(_ items: [MaterialSheetItem], projectID: UUID?) -> [MaterialItem]? {
        guard !items.isEmpty, items.allSatisfy({
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                NumericInputSupport.quantity($0.quantity).isPositive && !hasInvalidAmount($0)
        }), canExport(items) else { return nil }
        return items.map { item in
            MaterialItem(name: item.name, quantity: NumericInputSupport.quantity(item.quantity),
                         unit: item.unit.isEmpty ? "个" : item.unit, unitPrice: NumericInputSupport.money(item.unitPrice),
                         specification: item.specification, brand: item.brand, supplier: item.supplier, projectId: projectID)
        }
    }

    static func materialSheetItemAuditDetail(_ items: [MaterialSheetItem]) -> String {
        ListFormatter.localizedString(
            byJoining: items.map { item in
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let specification = item.specification.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty { return AppLocalization.string("未命名材料") }
                return specification.isEmpty ? name : "\(name) \(specification)"
            }
        )
    }
}
