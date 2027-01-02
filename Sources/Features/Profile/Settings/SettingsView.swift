import SwiftUI

struct SettingsView: View {
    @Environment(DataStore.self) private var store
    @Environment(AppLockCoordinator.self) private var appLock
    @AppStorage(UserPreferenceKeys.backupHealthReminderDays) private var backupHealthReminderDays = 7
    @AppStorage(UserPreferenceKeys.storageCleanupTrashRetentionDays) private var cleanupTrashRetentionDays = StorageCleanupTrashRetentionOption.defaultDays
    @AppStorage(UserPreferenceKeys.dueNotificationsEnabled) private var dueNotificationsEnabled = false
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    @AppStorage(UserPreferenceKeys.appLockBiometricEnabled) private var appLockBiometricEnabled = false
    @AppStorage(UserPreferenceKeys.pdfExportBrandingFooterEnabled) private var pdfExportBrandingFooterEnabled = false
    @AppStorage(UserPreferenceKeys.exportCurrencyDisplayMode) private var currencyDisplayModeRaw = ExportCurrencyDisplayMode.defaultMode.rawValue
    @State private var isUpdatingDueNotifications = false
    @State private var dueNotificationStatusMessage = ""
    @State private var lockChange: Task<Void, Never>?
    @Environment(\.scenePhase) private var lockScenePhase
    @State private var appLockStatusMessage = ""
    private struct ClearGate: Identifiable {
        let id = UUID()
        let startedAt = Date().timeIntervalSince1970
    }

    private struct ClearConfirmation: Identifiable {
        let id = UUID()
        let version: UUID
        let preview: ClearLocalDataImpactPreview
    }

    @State private var clearGate: ClearGate?
    @State private var pendingClearConfirmation: ClearConfirmation?
    @State private var clearConfirmation: ClearConfirmation?
    @State private var isClearingLocalData = false
    @State private var clearLocalDataPhase = ""
    @State private var clearLocalDataResultMessage = ""
    @State private var clearLocalDataFailed = false
    @State private var hasExistingRepositoryCopies = false

    private var showsRepositoryWorkspaceEntry: Bool {
#if DEBUG
        true
#else
        hasExistingRepositoryCopies
#endif
    }

    private var dueNotificationsBinding: Binding<Bool> {
        Binding(
            get: { dueNotificationsEnabled },
            set: { enabled in
                guard enabled != dueNotificationsEnabled else { return }
                dueNotificationsEnabled = enabled
                updateDueNotifications(enabled)
            }
        )
    }

    private var appLockBiometricBinding: Binding<Bool> {
        Binding(
            get: { appLockBiometricEnabled },
            set: { enabled in
                guard enabled != appLockBiometricEnabled, lockChange == nil else { return }
                lockChange = Task { @MainActor in
                    let outcome = await appLock.authorizeSettingsChange()
                    guard !Task.isCancelled else { return }
                    lockChange = nil
                    switch outcome {
                    case .succeeded:
                        appLockBiometricEnabled = enabled
                        appLockStatusMessage = ""
                    case .unavailable:
                        appLockStatusMessage = AppLocalization.string("settings.privacy.appLock.unavailable")
                    case .cancelled(let message), .failed(let message):
                        appLockStatusMessage = message
                    }
                }
            }
        )
    }
}

extension SettingsView {
    var body: some View {
        Form {
            dataManagementSection
            dangerZoneSection
            privacySection
            exportSection
            if showsRepositoryWorkspaceEntry {
                Section(AppLocalization.string("试用功能")) {
                    NavigationLink { RepositoryWorkspaceLauncher() } label: {
                        Label(AppLocalization.string("项目与日志试用副本"), systemImage: "flask")
                    }
                    .accessibilityIdentifier("repository-workspace-entry")
                }
            }
            Section {
                DashboardFocusPicker()
            } header: {
                Text(AppLocalization.string("快速录入"))
            } footer: {
                Text(AppLocalization.string("focus.hint"))
            }
            Section(AppLocalization.string("关于")) {
                HStack {
                    Label(AppLocalization.string("版本"), systemImage: "info.circle")
                    Spacer()
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                NavigationLink {
                    ThirdPartyNoticesView()
                } label: {
                    Label(AppLocalization.string("开源组件声明"), systemImage: "doc.plaintext")
                }
            }
        }
        .navigationTitle(AppLocalization.string("设置")).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $clearGate, onDismiss: {
            clearConfirmation = pendingClearConfirmation
            pendingClearConfirmation = nil
        }) { gate in
            ClearLocalDataBackupGateSheet(flowStartedAt: gate.startedAt) {
                defer { clearGate = nil }
                do {
                    let version = store.dataVersion
                    let preview = try await buildClearLocalDataPreview()
                    guard version == store.dataVersion else {
                        throw DataStore.PersistenceBlockedError(message: AppLocalization.string("请重新导出完整备份。"))
                    }
                    pendingClearConfirmation = ClearConfirmation(version: version, preview: preview)
                } catch {
                    clearLocalDataFailed = true
                    clearLocalDataResultMessage = error.localizedDescription
                }
            }
        }
        .sheet(item: $clearConfirmation) { confirmation in
            ClearLocalDataConfirmationSheet(preview: confirmation.preview) { deleteSnapshots in
                Task {
                    let localStore = confirmation.preview.incrementalStore
                    let keepHistory = localStore?.isEmpty == false && !deleteSnapshots
                    let snapshot = confirmation.preview.auditSnapshot + ", deleteSnapshots=\(deleteSnapshots)"
                    await MainActor.run {
                        clearLocalDataResultMessage = ""
                        clearLocalDataFailed = false
                        clearConfirmation = nil
                        isClearingLocalData = true
                        clearLocalDataPhase = AppLocalization.string("正在准备")
                        OperationAuditLog.record(
                            action: .delete,
                            outcome: .started,
                            summary: AppLocalization.string("清空本机全部数据"),
                            detail: snapshot,
                            source: "SettingsView"
                        )
                    }
                    let cleared = await store.clearAllBusinessDataAsync(
                        deleteStoredFiles: true,
                        expectedVersion: confirmation.version,
                        expectedRepositoryCopyCount: confirmation.preview.repositoryCopyCount,
                        expectedWatermarkDrafts: confirmation.preview.watermarkDrafts,
                        removeIncrementalStore: keepHistory ? nil : localStore
                    ) { phase in
                        clearLocalDataPhase = phase
                    }
                    await MainActor.run {
                        isClearingLocalData = false
                        clearLocalDataPhase = ""
                        clearLocalDataFailed = !cleared
                        refreshRepositoryCopyVisibility()
                        clearLocalDataResultMessage = cleared
                            ? (keepHistory ? AppLocalization.string("业务数据已清空，已保留本机增量快照。") : AppLocalization.string("本机数据已清空"))
                            : (store.persistenceErrorMessage ?? AppLocalization.string("清空本机数据失败，请稍后重试。"))
                        OperationAuditLog.record(
                            action: .delete,
                            outcome: cleared ? .succeeded : .failed,
                            summary: AppLocalization.string("清空本机全部数据"),
                            detail: cleared
                                ? snapshot
                                : "\(snapshot) · \(clearLocalDataResultMessage)",
                            source: "SettingsView"
                        )
                    }
                }
            } onCancel: {
                clearConfirmation = nil
                OperationAuditLog.record(
                    action: .delete,
                    outcome: .cancelled,
                    summary: AppLocalization.string("清空本机全部数据"),
                    source: "SettingsView"
                )
            }
        }
        .onAppear {
            backupHealthReminderDays = min(max(backupHealthReminderDays, 1), 30)
            cleanupTrashRetentionDays = StorageCleanupTrashRetentionOption.normalizedDays(cleanupTrashRetentionDays)
            refreshRepositoryCopyVisibility()
        }
        .onChange(of: backupHealthReminderDays) { _, _ in
            store.publishWidgetData()
        }
    }
}

extension SettingsView {
    private var dataManagementSection: some View {
        Section(AppLocalization.string("数据管理")) {
            VStack(alignment: .leading, spacing: 4) {
                Stepper(value: $backupHealthReminderDays, in: 1 ... 30) {
                    LabeledContent {
                        Text(String(format: AppLocalization.string("%lld 天"), Int64(backupHealthReminderDays))).monospacedDigit()
                    } label: {
                        Label(AppLocalization.string("备份健康提醒阈值"), systemImage: "clock.arrow.circlepath")
                    }
                }
                Text(AppLocalization.string("超过该天数未成功备份时，工作台会显示“备份超期”提醒。")).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: dueNotificationsBinding) {
                    Label(AppLocalization.string("到期系统通知"), systemImage: "bell.badge")
                }
                .disabled(isUpdatingDueNotifications)
                Text(AppLocalization.string("为未完成待办和待提醒的应收/应付流水安排本地通知，最多保留最近 60 条。")).font(.caption).foregroundStyle(.secondary)
                if !dueNotificationStatusMessage.isEmpty {
                    Text(dueNotificationStatusMessage).font(.caption).foregroundStyle(dueNotificationsEnabled ? Color.appSuccess : Color.appWarning)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Picker(selection: $cleanupTrashRetentionDays) {
                    ForEach(StorageCleanupTrashRetentionOption.allCases) { option in
                        Text(option.displayName).tag(option.days)
                    }
                } label: {
                    Label(AppLocalization.string("回收站保留时间"), systemImage: "trash.circle")
                }
                Text(AppLocalization.string("该设置会影响文件清理后的可恢复窗口，到期后将进入永久删除队列。")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var dangerZoneSection: some View {
        Section {
            Button(AppLocalization.string("清空本机全部数据（需先备份）"), role: .destructive) { clearGate = ClearGate() }
                .disabled(isClearingLocalData || !store.canEditBusinessData)
            if isClearingLocalData {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(clearLocalDataPhase.isEmpty ? AppLocalization.string("正在清空本机数据，请稍候...") : String(format: AppLocalization.string("%@..."), clearLocalDataPhase))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !clearLocalDataResultMessage.isEmpty {
                Text(clearLocalDataResultMessage)
                    .font(.caption)
                    .foregroundStyle(clearLocalDataFailed ? Color.appRisk : Color.appSuccess)
                    .accessibilityIdentifier("clear-local-data-result")
            }
        } header: {
            Label(AppLocalization.string("settings.danger.section"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.appRisk)
        } footer: {
            Text(AppLocalization.string("将删除本机所有项目、附件与导入文件，不会影响你已导出的备份 ZIP。"))
        }
    }

    private var privacySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $privacyMaskAmountsEnabled) {
                    Label(AppLocalization.string("settings.privacy.maskAmounts"), systemImage: "eye.slash")
                }
                .accessibilityIdentifier("settings-privacy-mask-toggle")
                Text(AppLocalization.string("settings.privacy.maskAmounts.hint")).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: appLockBiometricBinding) {
                    Label(AppLocalization.string("settings.privacy.appLock"), systemImage: "lock.shield")
                }
                .accessibilityIdentifier("settings-privacy-applock-toggle")
                .disabled(lockChange != nil)
                .onChange(of: lockScenePhase) { _, phase in
                    if phase == .background {
                        lockChange?.cancel()
                        lockChange = nil
                    }
                }
                .onDisappear {
                    lockChange?.cancel()
                    lockChange = nil
                }
                Text(AppLocalization.string("settings.privacy.appLock.hint")).font(.caption).foregroundStyle(.secondary)
                if !appLockStatusMessage.isEmpty {
                    Text(appLockStatusMessage).font(.caption).foregroundStyle(Color.appWarning)
                }
            }
        } header: {
            Text(AppLocalization.string("settings.privacy.section"))
        } footer: {
            Text(AppLocalization.string("应用锁仅保护本机界面。换机后请核对锁定设置。iCloud 云盘中的备份仍可在应用外访问，客户展示期间暂停自动备份。"))
        }
    }

    private var exportSection: some View {
        Section(AppLocalization.string("settings.export.section")) {
            VStack(alignment: .leading, spacing: 4) {
                Picker(selection: $currencyDisplayModeRaw) {
                    ForEach(ExportCurrencyDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode.rawValue)
                    }
                } label: {
                    Label(AppLocalization.string("settings.currency.label"), systemImage: "yensign.circle")
                }
                .accessibilityIdentifier("settings-currency-picker")
                Text(AppLocalization.string("settings.currency.hint")).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $pdfExportBrandingFooterEnabled) {
                    Label(AppLocalization.string("settings.export.pdfFooter"), systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("settings-export-pdf-footer-toggle")
                Text(AppLocalization.string("settings.export.pdfFooter.hint")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func refreshRepositoryCopyVisibility() {
        let storeURL = store.storeURL
        Task { @MainActor in
            let count = try? await FileIOTaskRunner.run {
                try RepositoryWorkspaceMaintenance.summary(beside: storeURL).count
            }
            guard storeURL == store.storeURL else { return }
            hasExistingRepositoryCopies = (count ?? 0) > 0
        }
    }

    private func updateDueNotifications(_ enabled: Bool) {
        guard !isUpdatingDueNotifications else { return }
        isUpdatingDueNotifications = true
        dueNotificationStatusMessage = ""
        let snapshot = DueReminderSnapshot(store: store)
        Task { @MainActor in
            if enabled {
                let granted = await DueReminderNotificationScheduler.shared
                    .requestAuthorizationAndRefresh(snapshot: snapshot)
                dueNotificationsEnabled = granted
                dueNotificationStatusMessage = granted
                    ? AppLocalization.string("到期通知已开启")
                    : AppLocalization.string("系统未授权通知，可在“设置—通知”中开启。")
            } else {
                dueNotificationsEnabled = false
                await DueReminderNotificationScheduler.shared.clearPendingNotifications()
                dueNotificationStatusMessage = AppLocalization.string("到期通知已关闭")
            }
            isUpdatingDueNotifications = false
        }
    }

    private func buildClearLocalDataPreview() async throws -> ClearLocalDataImpactPreview {
        let storeURL = store.storeURL
        let projects = store.projects
        let history = store.historyRecords.count
        let documents = store.projectDocuments
        let logs = store.dailyLogs
        let todos = store.siteTodos
        return try await SerialFileIO.incremental.run {
            let copies = try RepositoryWorkspaceMaintenance.summary(beside: storeURL)
            let tickets = documents.lazy.filter { Self.isTicketCategory($0.category) }.count
            return ClearLocalDataImpactPreview(
                projectCount: projects.count,
                photoCount: PhotoStorage.referencedFileNames(logs: logs, todos: todos, projects: projects).count,
                ticketCount: tickets,
                documentCount: documents.count - tickets,
                historyCount: history,
                photoFileCount: PhotoStorage.allStoredFileNames().count,
                drawingFileCount: DrawingStorage.allStoredFileNames().count,
                documentFileCount: ProjectDocumentStorage.allStoredFileNames().count,
                attachmentFileCount: QuickNoteAttachmentStorage.allStoredFileNames().count,
                repositoryCopyCount: copies.count,
                repositoryCopyBytes: copies.bytes,
                incrementalStore: try IncrementalBackupStore.localStoreSummary(),
                watermarkDrafts: try WatermarkCameraDraftStorage.withStableDrafts {
                    try WatermarkDraftInventory.read(beside: storeURL)
                }
            )
        }
    }

    nonisolated private static func isTicketCategory(_ category: ProjectDocumentCategory) -> Bool {
        switch category {
        case .invoice, .receipt, .paymentRequest:
            return true
        default:
            return false
        }
    }
}
