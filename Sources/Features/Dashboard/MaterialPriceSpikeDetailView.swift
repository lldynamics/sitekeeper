import SwiftUI

struct MaterialPriceSpikeDetailView: View {
    @Environment(DataStore.self) private var store
    @Environment(FinanceStore.self) private var financeStore
    @Environment(ProjectStore.self) private var projectStore
    @State private var showIgnored = false
    @State private var isSavingReminder = false
    @State private var actionFeedbackMessage: String?
    @State private var pendingThresholdAdjustment: MaterialPriceSpikeDetail?
    @State private var showThresholdAdjustmentDialog = false

    private var activeProjects: [Project] {
        projectStore.projects.filter { $0.status == .active || $0.status == .paused }
    }

    private var activeProjectIDs: Set<UUID> {
        Set(activeProjects.map(\.id))
    }

    private var projectNameByID: [UUID: String] {
        Dictionary(projectStore.projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private var allSpikeDetails: [MaterialPriceSpikeDetail] {
        financeStore.materialPriceSpikeDetails(for: activeProjectIDs, includeIgnored: true)
    }

    private var displayedSpikeDetails: [MaterialPriceSpikeDetail] {
        if showIgnored {
            return allSpikeDetails
        }
        return allSpikeDetails.filter { !$0.isIgnored }
    }

    private var activeSpikeCount: Int {
        allSpikeDetails.filter { !$0.isIgnored }.count
    }

    private var ignoredSpikeCount: Int {
        allSpikeDetails.filter(\.isIgnored).count
    }

    private var affectedProjectCount: Int {
        Set(displayedSpikeDetails.map(\.projectId)).count
    }

    private var thresholdBinding: Binding<Double> {
        Binding(
            get: { financeStore.materialPriceSpikeThreshold },
            set: { store.setMaterialPriceSpikeThreshold($0) }
        )
    }

    private var thresholdPercentText: String {
        "\(Int((financeStore.materialPriceSpikeThreshold * 100).rounded()))%"
    }

    var body: some View {
        List {
            if let actionFeedbackMessage {
                Section {
                    Text(actionFeedbackMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(AppLocalization.string("预警设置")) {
                VStack(alignment: .leading, spacing: AppSpacing.tight) {
                    HStack {
                        Text(AppLocalization.string("涨幅阈值"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(thresholdPercentText)
                            .font(.headline)
                            .foregroundStyle(Color.appFinance)
                    }
                    Slider(value: thresholdBinding, in: 0.05...0.50, step: 0.01)
                        .tint(Color.appFinance)
                    HStack {
                        Text(AppLocalization.string("仅比较同材料最近两次采购单价"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(AppLocalization.string("恢复 10%")) {
                            store.setMaterialPriceSpikeThreshold(0.10)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                Toggle(AppLocalization.string("显示已忽略项"), isOn: $showIgnored)

                LabeledContent(AppLocalization.string("当前命中")) {
                    Text(String(format: AppLocalization.string("%lld 项"), Int64(activeSpikeCount)))
                        .foregroundStyle(activeSpikeCount > 0 ? Color.appFinance : .secondary)
                }
                LabeledContent(AppLocalization.string("涉及项目")) {
                    Text(String(format: AppLocalization.string("%lld 个"), Int64(affectedProjectCount)))
                        .foregroundStyle(.secondary)
                }
                if ignoredSpikeCount > 0 {
                    LabeledContent(AppLocalization.string("已忽略")) {
                        Text(String(format: AppLocalization.string("%lld 项"), Int64(ignoredSpikeCount)))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(AppLocalization.string("异动明细")) {
                if displayedSpikeDetails.isEmpty {
                    ContentUnavailableView(
                        AppLocalization.string("暂无价格异动"),
                        systemImage: "checkmark.shield",
                        description: Text(AppLocalization.string("当前阈值下没有命中项"))
                    )
                } else {
                    ForEach(displayedSpikeDetails) { detail in
                        MaterialPriceSpikeRow(
                            detail: detail,
                            projectName: projectNameByID[detail.projectId] ?? AppLocalization.string("未命名工程"),
                            onSetIgnored: { ignored in
                                setIgnored(ignored, for: detail)
                            },
                            onAdjustThreshold: {
                                guard detail.ratio < Decimal(0.5) else {
                                    actionFeedbackMessage = AppLocalization.string("price_threshold_exceeded")
                                    return
                                }
                                pendingThresholdAdjustment = detail
                                showThresholdAdjustmentDialog = true
                            },
                            onCreateReminder: {
                                createPurchaseReminder(for: detail)
                            }
                        )
                    }
                }
            }
        }
        .task(id: actionFeedbackMessage) {
            guard actionFeedbackMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.2)) } catch { return }
            actionFeedbackMessage = nil
        }
        .confirmationDialog(
            AppLocalization.string("调整涨幅阈值"),
            isPresented: $showThresholdAdjustmentDialog,
            titleVisibility: .visible,
            presenting: pendingThresholdAdjustment
        ) { detail in
            let target = thresholdSuggestion(for: detail)
            Button(String(format: AppLocalization.string("调整到 %@"), percentText(target))) {
                applyThresholdSuggestion(for: detail)
            }
            Button(AppLocalization.string("取消"), role: .cancel) {}
        } message: { detail in
            Text(String(
                format: AppLocalization.string("该操作会把全局阈值提高到 %@，低于新阈值的异动将不再提醒。"),
                percentText(thresholdSuggestion(for: detail))
            ))
        }
        .navigationTitle(AppLocalization.string("材料价格异动"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func setIgnored(_ ignored: Bool, for detail: MaterialPriceSpikeDetail) {
        store.setMaterialPriceSpikeIgnored(ignored, for: detail.id)
        AppHaptics.impact(.light)
        actionFeedbackMessage = ignored
            ? String(format: AppLocalization.string("material.priceSpike.ignored.message"), spikeMaterialTitle(detail))
            : String(format: AppLocalization.string("material.priceSpike.unignored.message"), spikeMaterialTitle(detail))
    }

    private func thresholdSuggestion(for detail: MaterialPriceSpikeDetail) -> Double {
        var ratioPercent = detail.ratio * 100
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &ratioPercent, 0, .up)
        let roundedPercent = NSDecimalNumber(decimal: rounded).doubleValue
        let suggestion = (roundedPercent + 1) / 100
        return min(max(suggestion, financeStore.materialPriceSpikeThreshold), 0.50)
    }

    private func applyThresholdSuggestion(for detail: MaterialPriceSpikeDetail) {
        let current = financeStore.materialPriceSpikeThreshold
        let target = thresholdSuggestion(for: detail)
        guard detail.ratio < Decimal(0.5) else {
            actionFeedbackMessage = AppLocalization.string("price_threshold_exceeded")
            return
        }
        guard abs(current - target) > 0.0001 else {
            AppHaptics.warning()
            actionFeedbackMessage = AppLocalization.string("当前阈值已覆盖该异动，无需调整")
            return
        }
        store.setMaterialPriceSpikeThreshold(target)
        AppHaptics.success()
        actionFeedbackMessage = String(
            format: AppLocalization.string("已将阈值调整为 %@"),
            percentText(target)
        )
    }

    private func createPurchaseReminder(for detail: MaterialPriceSpikeDetail) {
        guard !isSavingReminder else { return }
        guard store.canEditBusinessData, store.projects.contains(where: { $0.id == detail.projectId }) else {
            actionFeedbackMessage = AppLocalization.string("保存失败")
            return
        }
        let marker = "[price-spike:\(detail.id)]"
        let duplicate = store.siteTodos.contains { todo in
            !todo.isDone && todo.projectId == detail.projectId && todo.note.contains(marker)
        }
        if duplicate {
            AppHaptics.warning()
            actionFeedbackMessage = AppLocalization.string("该材料已生成采购提醒")
            return
        }

        let projectName = projectNameByID[detail.projectId] ?? AppLocalization.string("未命名工程")
        let reminder = SiteTodo(
            title: String(
                format: AppLocalization.string("material.priceSpike.purchaseReminder.title"),
                spikeMaterialTitle(detail)
            ),
            owner: "",
            dueDate: .day(CalendarDay(date: Date())),
            priority: .medium,
            issueType: .material,
            note: String(format: AppLocalization.string("spike.note.safe"), projectName) + "\n" + marker,
            projectId: detail.projectId
        )
        isSavingReminder = true
        store.insertSiteTodoAtTop(reminder)
        let epoch = store.persistenceEpoch
        Task { @MainActor in
            defer { isSavingReminder = false }
            do {
                try await store.flushSaveOrThrow()
                guard epoch == store.persistenceEpoch, store.siteTodos.contains(where: { $0.id == reminder.id }) else { return }
                AppHaptics.success()
                actionFeedbackMessage = AppLocalization.string("已生成采购提醒")
            } catch {
                guard epoch == store.persistenceEpoch else { return }
                if let current = store.siteTodos.first(where: { $0.id == reminder.id }),
                   let fingerprint = BusinessDraftStore.fingerprint(reminder),
                   BusinessDraftStore.fingerprint(current) == fingerprint {
                    store.rollbackUnlinkedSiteTodoInserts(ids: [reminder.id])
                    store.scheduleSave()
                }
                actionFeedbackMessage = AppLocalization.string("保存失败")
            }
        }
    }

    private func percentText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
