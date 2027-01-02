import Foundation
import SwiftUI

extension ProjectListView {
    var shouldUseProminentProjectCreateAction: Bool {
        UIDevice.current.userInterfaceIdiom == .pad || projectStore.projects.isEmpty
    }

    func clearAllFilters() {
        filters.searchText = ""
        filters.status = nil
        filters.overview = nil
    }

    func handleAutoOpenComposer() {
        guard autoOpenComposerToken > 0,
              autoOpenComposerToken != lastHandledAutoOpenComposerToken else { return }
        lastHandledAutoOpenComposerToken = autoOpenComposerToken
        showAdd = true
        onAutoOpenComposerConsumed(autoOpenComposerToken)
    }

    func deleteProject(keepData: Bool) {
        guard let pid = projectToDelete?.id else { return }
        if keepData {
            archiveProject()
            return
        }

        projectToDelete = nil
        projectDeletion = ProjectDeletionRequest.enqueue(store: store, projectID: pid, notice: $operationNotice)
    }

    func archiveProject() {
        guard let pid = projectToDelete?.id,
              let index = projectStore.projects.firstIndex(where: { $0.id == pid }) else { return }
        var project = projectStore.projects[index]
        project.status = .archived
        guard store.updateProject(project) else { return }
        projectToDelete = nil
        store.scheduleSave()
    }

    @discardableResult
    func addProject() -> Bool {
        guard canCreateProject else { return false }
        do {
            let (created, clonedRecordCount) = try blueprint.create(newProjectFromFields(), in: store)
            if clonedRecordCount > 0 {
                operationNotice = .info(String(
                    format: AppLocalization.string("project.clone.createdNoticeFormat"),
                    Int64(clonedRecordCount)
                ))
            }
            if hasAnyFilterApplied && !createdProjectIsVisible(created) { clearAllFilters() }
            createdProjectID = created.id
            clearProject()
            return true
        } catch {
            store.persistenceErrorMessage = error.localizedDescription
            return false
        }
    }

    private func newProjectFromFields() -> Project {
        Project(
            name: newName.trimmingCharacters(in: .whitespacesAndNewlines),
            location: newLocation,
            status: .active,
            customerName: newCustomerName,
            customerPhone: newCustomerPhone,
            managerName: newManagerName,
            contractAmount: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newContractAmount, kind: .amount)),
            paidAmount: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newPaidAmount, kind: .amount)),
            paymentStatus: newPaymentStatus,
            materialCost: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newMaterialCost, kind: .amount)),
            laborCost: NumericInputSupport.money(NumericInputSupport.normalizedStorageText(newLaborCost, kind: .amount))
        )
    }

    func completeProjectCreation() {
        guard addProject() else { return }
        showAdd = false
        showBackupTip = !didShowBackupTip && (1...2).contains(store.projects.count)
            && autoBackupRaw == CloudBackupAutoInterval.disabled.rawValue
    }

    func clearProject() {
        newName = ""
        newLocation = ""
        newCustomerName = ""
        newCustomerPhone = ""
        newManagerName = ""
        newContractAmount = ""
        newPaidAmount = ""
        newMaterialCost = ""
        newLaborCost = ""
        newPaymentStatus = .unpaid
        blueprint = ProjectBlueprintForm()
    }

    var canCreateProject: Bool {
        store.canEditBusinessData &&
        !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        CalendarDay(date: blueprint.startDate) <= CalendarDay(date: blueprint.expectedEndDate) &&
        !blueprint.requiredDocumentCategories.isEmpty &&
        InputValidator.validate(newContractAmount, kind: .amount, requirement: .optionalNonNegative).isValid &&
        InputValidator.validate(newPaidAmount, kind: .amount, requirement: .optionalNonNegative).isValid &&
        InputValidator.validate(newMaterialCost, kind: .amount, requirement: .optionalNonNegative).isValid &&
        InputValidator.validate(newLaborCost, kind: .amount, requirement: .optionalNonNegative).isValid
    }

    var relatedCount: Int {
        guard let pid = projectToDelete?.id else { return 0 }
        return store.relatedDataCount(for: pid)
    }

    private func createdProjectIsVisible(_ project: Project) -> Bool {
        guard !scopedProjects([project]).isEmpty else { return false }
        guard !normalizedSearchText.isEmpty else { return true }
        let request = ProjectListSearchResult.Request(keyword: normalizedSearchText, generation: 0, locale: .current)
        return !ProjectListSearchResult(request: request, source: [project]).projects.isEmpty
    }

    func customerPhoneURL(for project: Project) -> URL? {
        let raw = project.customerPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let normalized = raw.filter { !" ()-".contains($0) }
        let digits = normalized.hasPrefix("+") ? normalized.dropFirst() : normalized[...]
        guard (1...20).contains(digits.count), digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "tel:\(normalized)")
    }

    func unpaidAmount(for project: Project) -> MoneyValue {
        ProjectFinancialMetrics.unpaidAmount(project: project, records: projectStore.projectFinancialRecords(for: project.id))
    }

    func projectRiskBadges(for project: Project, unpaid: MoneyValue) -> [ProjectRiskBadge] {
        var badges: [ProjectRiskBadge] = []
        let activity = projectStore.projectActivitySummary(for: project.id)
        if activity.overdueItemCount > 0 {
            badges.append(ProjectRiskBadge(title: AppLocalization.string("延期"), systemImage: "exclamationmark.triangle.fill", color: .appRisk))
        }
        let todos = activity.openTodoCount
        if todos > 0 {
            badges.append(ProjectRiskBadge(
                title: String(format: AppLocalization.string("%lld待办"), Int64(todos)),
                systemImage: "checklist",
                color: .appWarning
            ))
        }
        let missingReceipts = activity.unattachedReceiptCount
        if missingReceipts > 0 {
            badges.append(ProjectRiskBadge(
                title: String(format: AppLocalization.string("%lld缺票"), Int64(missingReceipts)),
                systemImage: AppSymbol.missingDocument,
                color: .appFinance
            ))
        }
        let priceSpikes = materialPriceSpikeCount(for: project)
        if priceSpikes > 0 {
            badges.append(ProjectRiskBadge(
                title: String(format: AppLocalization.string("%lld价格异动"), Int64(priceSpikes)),
                systemImage: "arrow.up.right.circle.fill",
                color: .appFinance
            ))
        }
        if unpaid > 0 {
            badges.append(ProjectRiskBadge(title: AppLocalization.string("未收"), systemImage: "yensign.circle.fill", color: .appDoc))
        }
        return badges
    }

    func applyProjectSuggestion(_ suggestion: RealtimeSearchSuggestion) {
        guard suggestion.category == .project else { return }
        if let project = projectStore.projectsByID[suggestion.entityId] {
            filters.searchText = project.name
        } else {
            filters.searchText = suggestion.title
        }
    }

    func hasOverdueItem(for project: Project) -> Bool {
        projectStore.projectActivitySummary(for: project.id).overdueItemCount > 0
    }

    func openTodoCount(for project: Project) -> Int {
        projectStore.projectActivitySummary(for: project.id).openTodoCount
    }

    func unattachedReceiptCount(for project: Project) -> Int {
        projectStore.projectActivitySummary(for: project.id).unattachedReceiptCount
    }

    func hasUnsettledFinancial(for project: Project) -> Bool {
        projectStore.projectActivitySummary(for: project.id).hasUnsettledFinancial
    }

    func hasReceivableAging(for project: Project) -> Bool {
        let context = projectStore.dayContext
        let schedule = ProjectReceivableScheduleSummary(
            project: project,
            records: projectStore.projectFinancialRecords(for: project.id),
            today: context.day,
            timeZone: context.calendar.timeZone
        )
        switch schedule.state {
        case .needsReview: return true
        case .noActiveIncomePlan:
            let amount = unpaidAmount(for: project)
            return !project.contractAmount.isValid || !amount.isValid || amount.isPositive
        case .ready:
            return (schedule.dueUnpaidAmount?.isPositive ?? false)
                || (schedule.futureUnpaidAmount?.isPositive ?? false)
        }
    }

    func hasRecentCollection(for project: Project, withinDays: Int = 30) -> Bool {
        let records = projectStore.projectFinancialRecordsByProjectID[project.id] ?? []
        guard let latest = ProjectFinancialMetrics.latestCollection(records: records, projectName: { _ in project.name }),
              let collectionDate = DataValueParser.parseDate(latest.date) else {
            return false
        }
        let context = projectStore.dayContext
        let startOfCollectionDay = context.calendar.startOfDay(for: collectionDate)
        let dayDiff = context.calendar.dateComponents([.day], from: startOfCollectionDay, to: context.dayStart).day ?? .max
        return dayDiff >= 0 && dayDiff <= max(withinDays, 1)
    }

    func hasCostAnomaly(for project: Project) -> Bool {
        let contract = project.contractAmount
        let materialItems = financeStore.materialItems(for: project.id)
        let quoteItems = financeStore.quoteItems(for: project.id)
        let laborRecords = financeStore.laborRecords(for: project.id)

        let basis = ProjectCostBasisMetrics.summary(project: project, materials: materialItems, labor: laborRecords,
                                                    records: projectStore.projectFinancialRecords(for: project.id))
        guard let materialCost = basis.material.amount, let laborCost = basis.labor.amount else { return true }
        let hasPending = materialItems.contains { $0.quantity.isZero } || quoteItems.contains { !$0.unitPrice.isPositive }

        let totalCost = materialCost + laborCost
        guard contract > 0 else { return true }
        guard totalCost > 0 else { return hasPending }

        let ratio = totalCost / contract
        return ratio >= 0.85 || hasPending
    }

    func hasLowMarginRisk(for project: Project) -> Bool {
        let contract = project.contractAmount
        guard contract.isValid, contract > 0 else { return true }

        let materialItems = financeStore.materialItems(for: project.id)
        let laborRecords = financeStore.laborRecords(for: project.id)
        let basis = ProjectCostBasisMetrics.summary(project: project, materials: materialItems, labor: laborRecords,
                                                    records: projectStore.projectFinancialRecords(for: project.id))
        guard let profit = basis.estimatedProfit(contract: contract) else { return true }
        let margin = profit / contract
        return profit < 0 || margin < 0.10
    }

    func materialPriceSpikeCount(for project: Project) -> Int {
        financeStore.materialPriceSpikeCount(for: project.id)
    }

    func missingTodayLog(for project: Project) -> Bool {
        guard project.status.isActiveOrPaused else {
            return false
        }
        return !projectStore.hasTodayLogCached(for: project.id)
    }
}

/// A second cascade must not take its undo snapshot until the first has committed or
/// rolled back. Keep the chain per store so leaving and reopening a list cannot bypass it.
@MainActor
final class ProjectDeletionRequest {
    private static var tails: [ObjectIdentifier: ProjectDeletionRequest] = [:]
    private let undo = UndoableDeletionCoordinator()
    private var flushRequested = false
    private var ownNoticeID: UUID?
    private(set) var completion: Task<Bool, Never>?

    func flushPendingCommit() {
        flushRequested = true
        undo.flushPendingCommit()
    }

    static func enqueue(store: DataStore, projectID: UUID, notice: Binding<OperationToastNotice?>) -> ProjectDeletionRequest {
        let key = ObjectIdentifier(store)
        let previous = tails[key]
        let request = ProjectDeletionRequest()
        tails[key] = request
        previous?.flushPendingCommit()
        let epoch = store.persistenceEpoch
        let revision = store.mutationRevision
        request.completion = Task { @MainActor in
            defer { if tails[key] === request { tails[key] = nil } }
            do {
                if let prior = previous?.completion, !(await prior.value) {
                    throw ProjectDeletionError.outdated
                }
                try store.requireMaintenanceAllowed()
                guard epoch == store.persistenceEpoch, revision == store.mutationRevision else {
                    throw ProjectDeletionError.outdated
                }
                try await request.perform(store: store, projectID: projectID, notice: notice)
                return true
            } catch {
                if notice.wrappedValue == nil || notice.wrappedValue?.id == request.ownNoticeID {
                    notice.wrappedValue = .info(error.localizedDescription)
                }
                return false
            }
        }
        return request
    }

    private func perform(store: DataStore, projectID: UUID, notice: Binding<OperationToastNotice?>) async throws {
        let count = store.relatedDataCount(for: projectID)
        let deletion = store.removeProjectCascade(projectID)
        guard let project = deletion.removedProject else { throw ProjectDeletionError.outdated }
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? AppLocalization.string("项目") : name
        let audit = DataStoreDeletionAuditContext(
            summary: AppLocalization.string("删除项目及全部关联数据"),
            detail: [
                title, "related=\(count)", "records=\(deletion.deletedRecordCount)", "files=\(deletion.files.totalFileCount)"
            ].joined(separator: " · "),
            source: "ProjectListView"
        )
        audit.record(outcome: .started)
        do {
            if !flushRequested {
                let commit: Bool = await withCheckedContinuation { continuation in
                    let owned = Binding(get: { notice.wrappedValue }, set: { [weak self] value in
                        if let current = notice.wrappedValue, current.id != self?.ownNoticeID, value?.action == nil { return }
                        self?.ownNoticeID = value?.id
                        notice.wrappedValue = value
                    })
                    undo.queue(
                        notice: owned,
                        message: String(format: AppLocalization.string("已删除项目 %@"), title),
                        undoMessage: AppLocalization.string("正在保存…"),
                        commit: { continuation.resume(returning: true) },
                        undo: { continuation.resume(returning: false) }
                    )
                }
                if !commit {
                    try await store.undoProjectDeletion(deletion)
                    audit.record(outcome: .cancelled)
                    if notice.wrappedValue == nil || notice.wrappedValue?.id == ownNoticeID {
                        notice.wrappedValue = .info(AppLocalization.string("已撤销删除"))
                    }
                    return
                }
            }
            try await store.commitProjectDeletion(deletion)
            audit.record(outcome: .succeeded)
        } catch {
            audit.record(outcome: .failed)
            throw error
        }
    }
}
