import SwiftUI

extension DashboardView {

    func createBackupFollowupTodo() {
        saveRiskTodos([riskTodo(
            marker: "[dashboard-risk:backup-overdue]",
            title: AppLocalization.string("检查备份策略"),
            note: AppLocalization.string("工作台检测到备份超期，请检查本地和云端备份是否成功。"),
            projectId: nil
        )])
    }

    func createMissingReceiptTodo() {
        let missing = Dictionary(grouping: ProjectFinancialMetrics.missingReceiptRecords(
            activeFinancialRecords, documents: projectStore.projectDocuments
        ), by: \.projectId)
        let todos = activeProjects.compactMap { project -> SiteTodo? in
            let count = missing[project.id]?.count ?? 0
            guard count > 0 else { return nil }
            return riskTodo(
                marker: "[dashboard-risk:missing-receipt]",
                title: AppLocalization.string("补齐票据资料"),
                note: String(
                    format: AppLocalization.string("%@ 当前有 %lld 笔账目缺票，请补齐附件并关联账目。"),
                    project.name,
                    Int64(count)
                ),
                projectId: project.id
            )
        }
        saveRiskTodos(todos)
    }

    func createPriceSpikeTodo() {
        let todos = activeProjects.compactMap { project -> SiteTodo? in
            let count = financeStore.materialPriceSpikeCount(for: project.id)
            guard count > 0 else { return nil }
            return riskTodo(
                marker: "[dashboard-risk:price-spike]",
                title: AppLocalization.string("处理材料价格异动"),
                note: String(
                    format: AppLocalization.string("%@ 当前有 %lld 项价格异动，请复核采购价或调整阈值。"),
                    project.name,
                    Int64(count)
                ),
                projectId: project.id
            )
        }
        saveRiskTodos(todos)
    }

    func createNegativeStockTodo() {
        let groups = Dictionary(grouping: projectStore.projectWarehouseMovements, by: \.projectId)
        let todos = activeProjects.compactMap { project -> SiteTodo? in
            let count = WarehouseStockCalculator.stockLines(for: project.id, movements: groups[project.id] ?? []).filter { $0.quantity.isNegative }.count
            guard count > 0 else { return nil }
            return riskTodo(
                marker: "[dashboard-risk:negative-stock]",
                title: AppLocalization.string("核对负库存"),
                note: String(
                    format: AppLocalization.string("%@ 当前有 %lld 项负库存，请补录入库或修正数量。"),
                    project.name,
                    Int64(count)
                ),
                projectId: project.id
            )
        }
        saveRiskTodos(todos)
    }

    func createDataHealthTodo() {
        saveRiskTodos([riskTodo(
            marker: "[dashboard-risk:data-health]",
            title: AppLocalization.string("处理数据健康异常"),
            note: String(
                format: AppLocalization.string("工作台检测到数据健康检查有 %lld 个异常，请打开数据健康检查处理。"),
                Int64(displayedDataHealthIssueCount)
            ),
            projectId: nil
        )])
    }

    private func riskTodo(marker: String, title: String, note: String, projectId: UUID?) -> SiteTodo {
        SiteTodo(
            title: title, dueDate: .day(todayDay), priority: .medium, issueType: .general,
            note: "\(note)\n\(marker)", projectId: projectId
        )
    }

    private func saveRiskTodos(_ candidates: [SiteTodo]) {
        guard !savingRiskTodos, !candidates.isEmpty else { return }
        guard store.canEditBusinessData else {
            showDashboardActionFeedback(AppLocalization.string("保存失败"))
            return
        }
        let todos = DashboardRiskTodoBatch.pending(candidates, existing: store.siteTodos)
        guard !todos.isEmpty else {
            AppHaptics.warning()
            showDashboardActionFeedback(AppLocalization.string("相同提醒待办已存在"))
            return
        }
        savingRiskTodos = true
        let epoch = store.persistenceEpoch
        store.replaceSiteTodos(Array(todos.reversed()) + store.siteTodos)
        Task { @MainActor in
            defer { savingRiskTodos = false }
            do {
                try await store.flushSaveOrThrow()
                guard epoch == store.persistenceEpoch else { return }
                AppHaptics.success()
                showDashboardActionFeedback(AppLocalization.string("已生成处理待办"))
            } catch {
                guard epoch == store.persistenceEpoch, store.canEditBusinessData else { return }
                let ids = DashboardRiskTodoBatch.rollbackIDs(todos, current: store.siteTodos)
                if !ids.isEmpty {
                    store.rollbackUnlinkedSiteTodoInserts(ids: ids)
                    store.scheduleSave()
                }
                showDashboardActionFeedback(AppLocalization.string("保存失败"))
            }
        }
    }
}

enum DashboardRiskTodoBatch {
    static func pending(_ candidates: [SiteTodo], existing: [SiteTodo]) -> [SiteTodo] {
        guard let marker = candidates.first?.note.split(separator: "\n").last else { return [] }
        var seen = Set(existing.filter { !$0.isDone && $0.note.contains(String(marker)) }.map(\.projectId))
        return candidates.filter { seen.insert($0.projectId).inserted }
    }

    static func rollbackIDs(_ submitted: [SiteTodo], current: [SiteTodo]) -> Set<UUID> {
        var fingerprints: [UUID: Data] = [:]
        for item in submitted { fingerprints[item.id] = BusinessDraftStore.fingerprint(item) }
        return Set(current.compactMap { item in
            guard let original = fingerprints[item.id], BusinessDraftStore.fingerprint(item) == original else { return nil }
            return item.id
        })
    }
}
