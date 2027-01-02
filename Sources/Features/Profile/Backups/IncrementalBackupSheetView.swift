import SwiftUI

struct IncrementalBackupSheetView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onRestorePreparedArchive: (URL) -> Void

    @AppStorage(UserPreferenceKeys.incrementalBackupUseCloud) private var useCloudStore = false
    @AppStorage(UserPreferenceKeys.incrementalBackupAutoEnabled) private var autoBackupEnabled = false
    @AppStorage(UserPreferenceKeys.incrementalBackupAutoIntervalHours) private var autoIntervalHours = IncrementalBackupIntervalOption.daily.rawValue
    @AppStorage(UserPreferenceKeys.incrementalCloudFullScopeAccepted) private var acceptedCloudScope = false
    @AppStorage(UserPreferenceKeys.incrementalBackupLastNotice) private var lastAutoNotice = ""
    @AppStorage(UserPreferenceKeys.incrementalBackupLastAutoAt) private var lastAutoAt = 0.0
    @AppStorage(UserPreferenceKeys.incrementalCloudBudgetGB) private var budgetGB = IncrementalCloudUsage.defaultGB
    @State private var cloudBytes: Int64?
    @State private var isCloudAvailable = false
    @State private var showCloudConfirmation = false
    @State private var listRequest = UUID()
    @State private var listIncomplete = false
    @State private var snapshots: [IncrementalSnapshotManifest] = []
    @State private var isWorking = false
    @State private var statusBanner: String?
    @State private var lastDelta: IncrementalBackupDelta?
    @State private var exportedArchiveURL: URL?
    @State private var showZIPExporter = false
    @State private var reloadTask: Task<Void, Never>?
    @State private var activeWorkTask: Task<Void, Never>?
    @State private var preparingID: UUID?
    @State private var preparationMessage = ""

    private var scopeDescription: String {
        AppLocalization.string("增量库会保存全部业务记录和附件原件，独立于普通 iCloud 备份的范围设置。为保护其他设备的快照，云端增量库不自动清理。")
    }

    private var targetSelection: Binding<Bool> {
        Binding(get: { useCloudStore }, set: { cloud in
            if cloud {
                showCloudConfirmation = true
            } else {
                useCloudStore = false
                acceptedCloudScope = false
            }
        })
    }

    var body: some View {
        NavigationStack {
            List {
                targetSection
                autoScheduleSection
                deltaSection
                if let statusBanner {
                    Section {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                historySection
            }
            .navigationTitle(AppLocalization.string("incremental_backup_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if preparingID != nil {
                        Button(AppLocalization.string("取消")) { activeWorkTask?.cancel() }
                    } else {
                        Button(AppLocalization.string("关闭")) { dismiss() }.disabled(isWorking)
                    }
                }
            }
            .sheet(isPresented: $showZIPExporter) {
                AppPreparedFileExporterSheet(fileURL: exportedArchiveURL) { result in
                    if case .success = result {
                        statusBanner = AppLocalization.string("incremental_backup_exported_zip")
                    }
                    showZIPExporter = false
                    cleanupExportedArchive()
                }
            }
            .interactiveDismissDisabled(isWorking)
            .alert(AppLocalization.string("将全部数据备份到 iCloud 增量库？"), isPresented: $showCloudConfirmation) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("确认使用 iCloud 增量库")) {
                    acceptedCloudScope = true
                    useCloudStore = true
                    lastAutoNotice = ""
                }
            } message: {
                Text(scopeDescription)
            }
            .onChange(of: useCloudStore) { _, _ in
                if preparingID != nil { activeWorkTask?.cancel() }
                IncrementalAutoBackupScheduler.resetFailures()
                lastAutoAt = 0
                lastAutoNotice = ""
                lastDelta = nil
                statusBanner = nil
                reloadSnapshots()
            }
            .onChange(of: budgetGB) { _, _ in
                IncrementalAutoBackupScheduler.resetFailures()
                statusBanner = nil
            }
            .onAppear { reloadSnapshots() }
            .onDisappear { cancelActiveTasks() }
        }
    }

    private var targetSection: some View {
        Section(AppLocalization.string("incremental_backup_target_section")) {
            if isCloudAvailable || useCloudStore {
                Picker(AppLocalization.string("incremental_backup_location"), selection: targetSelection) {
                    Text(AppLocalization.string("incremental_backup_loc_local")).tag(false)
                    Text(AppLocalization.string("incremental_backup_loc_icloud")).tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(isWorking)
            }
            if useCloudStore {
                IncrementalCloudBudgetView(budgetGB: $budgetGB, bytes: cloudBytes, incomplete: listIncomplete)
                    .disabled(isWorking)
                Text(scopeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !acceptedCloudScope {
                    Text(AppLocalization.string("请先确认云端增量备份范围，自动上传已暂停。"))
                    Button(AppLocalization.string("确认使用 iCloud 增量库")) { showCloudConfirmation = true }
                        .disabled(!isCloudAvailable || isWorking)
                }
            }
            Text(AppLocalization.string("incremental_backup_desc"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                runIncrementalBackup()
            } label: {
                Label(AppLocalization.string("incremental_backup_run_action"), systemImage: "arrow.triangle.2.circlepath.circle.fill")
            }
            .buttonStyle(.appProminent())
            .disabled(isWorking || (useCloudStore && (!isCloudAvailable || !acceptedCloudScope || listIncomplete)))
        }
    }

    private var autoScheduleSection: some View {
        Section(AppLocalization.string("incremental_auto_section")) {
            Toggle(AppLocalization.string("incremental_auto_toggle"), isOn: $autoBackupEnabled)
                .disabled(useCloudStore && !acceptedCloudScope && !autoBackupEnabled)
            if !lastAutoNotice.isEmpty {
                Text(String(format: AppLocalization.string("上次自动增量备份提示：%@"), lastAutoNotice))
                    .font(.caption)
                    .foregroundStyle(Color.appWarning)
            }
            if autoBackupEnabled {
                Picker(AppLocalization.string("incremental_auto_frequency"), selection: $autoIntervalHours) {
                    ForEach(IncrementalBackupIntervalOption.allCases) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                }
                Text(useCloudStore
                     ? AppLocalization.string("打开应用且数据有变更时自动备份，云端增量快照将保留。")
                     : AppLocalization.string("incremental_auto_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var deltaSection: some View {
        if let delta = lastDelta {
            Section(AppLocalization.string("incremental_backup_delta_section")) {
                LabeledContent(
                    AppLocalization.string("incremental_backup_written"),
                    value: "\(delta.writtenBlobCount) (\(QuickNoteAttachmentStorage.formattedFileSize(Int(min(delta.writtenBytes, Int64(Int.max))))))"
                )
                LabeledContent(
                    AppLocalization.string("incremental_backup_reused"),
                    value: "\(delta.reusedBlobCount) (\(QuickNoteAttachmentStorage.formattedFileSize(Int(min(delta.reusedBytes, Int64(Int.max))))))"
                )
                LabeledContent(
                    AppLocalization.string("incremental_backup_saved_ratio"),
                    value: "\(Int((delta.deduplicationRatio * 100).rounded()))%"
                )
            }
        }
    }

    private var historySection: some View {
        Section(AppLocalization.string("incremental_backup_history_section")) {
            Button(AppLocalization.string("刷新快照列表")) { reloadSnapshots() }
                .disabled(isWorking)
            if listIncomplete && !useCloudStore {
                Text(IncrementalBackupError.incompleteInventory.localizedDescription)
                    .foregroundStyle(Color.appWarning)
            }
            if snapshots.isEmpty && !listIncomplete {
                Text(AppLocalization.string("incremental_backup_empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snapshots) { snap in
                    snapshotRow(snap)
                }
                if snapshots.count > 5 && !useCloudStore && !listIncomplete {
                    Button(role: .destructive) {
                        pruneOldSnapshots()
                    } label: {
                        Label(AppLocalization.string("incremental_backup_prune_action"), systemImage: "trash")
                    }
                    .disabled(isWorking)
                }
            }
        }
    }

    private func snapshotRow(_ snap: IncrementalSnapshotManifest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Formatters.dateTime.string(from: snap.createdAt))
                .font(.subheadline.weight(.medium))
            Text(String(
                format: AppLocalization.string("incremental_backup_row_meta_fmt"),
                Int64(snap.projectCount),
                Int64(snap.recordCount),
                Int64(snap.attachments.count)
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if !snap.missingFiles.isEmpty {
                Text(String(format: AppLocalization.string("此快照缺少 %lld 个附件原件，仅可合并恢复。"), Int64(snap.missingFiles.count)))
                    .font(.caption)
                    .foregroundStyle(Color.appWarning)
            }
            if preparingID == snap.id {
                ProgressView(preparationMessage).accessibilityIdentifier("incremental-archive-progress")
            } else {
                HStack(spacing: 8) {
                    Button(AppLocalization.string("incremental_backup_restore_btn")) { prepareSnapshot(snap, export: false) }
                    Button(AppLocalization.string("incremental_backup_export_zip_btn")) { prepareSnapshot(snap, export: true) }
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)
            }
        }
        .padding(.vertical, 2)
    }
}

private extension IncrementalBackupSheetView {
    func targetDirectory() async throws -> URL {
        let cloud = useCloudStore
        return try await SerialFileIO.incremental.run {
            try cloud ? IncrementalBackupStore.cloudStoreDirectory() : IncrementalBackupStore.localStoreDirectory()
        }
    }

    func cancelActiveTasks() {
        listRequest = UUID()
        reloadTask?.cancel()
        reloadTask = nil
        activeWorkTask?.cancel()
        activeWorkTask = nil
        cleanupExportedArchive()
    }

    func reloadSnapshots() {
        let request = UUID()
        let cloud = useCloudStore
        listRequest = request
        snapshots = []
        cloudBytes = nil
        listIncomplete = false
        reloadTask?.cancel()
        reloadTask = Task {
            do {
                let dir = try await targetDirectory()
                let (list, used) = try await SerialFileIO.incremental.run {
                    let list = try IncrementalBackupStore.snapshotList(in: dir)
                    let bytes = cloud ? try? IncrementalCloudUsage(list: list).bytes : nil
                    return (list, bytes)
                }
                guard !Task.isCancelled, request == listRequest, cloud == useCloudStore else { return }
                cloudBytes = used
                snapshots = list.snapshots
                listIncomplete = list.incomplete || (cloud && used == nil)
            } catch {
                guard !Task.isCancelled, request == listRequest, cloud == useCloudStore else { return }
                statusBanner = error.localizedDescription
                listIncomplete = true
            }
            guard !Task.isCancelled else { return }
            let available = await Task.detached(priority: .utility) { CloudBackupService.containerRootURL() != nil }.cancellationLinkedValue
            if !Task.isCancelled, request == listRequest { isCloudAvailable = available }
        }
    }

    func startWork(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        statusBanner = nil
        activeWorkTask?.cancel()
        activeWorkTask = Task {
            defer { finishWork() }
            do {
                try await operation()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { statusBanner = error.localizedDescription }
            }
        }
    }

    func finishWork() {
        preparingID = nil
        isWorking = false
        activeWorkTask = nil
    }

    func runIncrementalBackup() {
        startWork {
            let cloud = useCloudStore
            let dir = try await targetDirectory()
            guard !Task.isCancelled, cloud == useCloudStore, !cloud || acceptedCloudScope else { return }
            let limit = cloud ? IncrementalCloudUsage.limitBytes(budgetGB) : nil
            let result = try await store.withBackupExport {
                let snapshot = store.makeSnapshot(includePhotoFiles: false)
                return try await SerialFileIO.incremental.run {
                    try IncrementalBackupStore.createSnapshot(from: snapshot, in: dir, cloudLimitBytes: limit)
                }
            }
            guard !Task.isCancelled else { return }
            IncrementalAutoBackupScheduler.resetFailures()
            lastAutoNotice = ""
            lastDelta = result.delta
            statusBanner = String(
                format: AppLocalization.string("incremental_backup_done_fmt"),
                Int64(result.delta.writtenBlobCount), Int64(result.delta.reusedBlobCount),
                Int64((result.delta.deduplicationRatio * 100).rounded())
            )
            reloadSnapshots()
        }
    }

    func prepareSnapshot(_ snap: IncrementalSnapshotManifest, export: Bool) {
        let cloud = useCloudStore
        startWork {
            if export { cleanupExportedArchive() }
            preparingID = snap.id
            let packaging = AppLocalization.string("正在生成备份 ZIP")
            preparationMessage = packaging
            let dir = try await targetDirectory()
            guard cloud == useCloudStore else { return }
            let archiveURL = try await IncrementalBackupStore.prepareArchive(
                for: snap, in: dir, cloudDownload: cloud ? IncrementalSnapshotDownload() : nil,
                temporaryFilePrefix: export ? "sitekeeper-snapshot-export" : "incremental-restore"
            ) { ready, total in
                preparationMessage = ready == total ? packaging : String(
                    format: AppLocalization.string("incremental.cloud.downloading"), Int64(ready), Int64(total)
                )
            }
            guard !Task.isCancelled, cloud == useCloudStore else {
                BackupTemporaryFileCleanup.schedule(archiveURL)
                return
            }
            if export {
                exportedArchiveURL = archiveURL
                showZIPExporter = true
            } else {
                dismiss()
                onRestorePreparedArchive(archiveURL)
            }
        }
    }

    func cleanupExportedArchive() {
        guard let url = exportedArchiveURL else { return }
        exportedArchiveURL = nil
        BackupTemporaryFileCleanup.schedule(url)
    }

    func pruneOldSnapshots() {
        guard !useCloudStore, !listIncomplete else { return }
        startWork {
            let report = try await SerialFileIO.incremental.run {
                try IncrementalBackupStore.pruneSnapshots(in: IncrementalBackupStore.localStoreDirectory(), keepMostRecent: 5)
            }
            guard !Task.isCancelled else { return }
            statusBanner = String(
                format: AppLocalization.string("incremental_backup_pruned_fmt"),
                Int64(report.removedSnapshots), Int64(report.reclaimedBlobs),
                QuickNoteAttachmentStorage.formattedFileSize(Int(min(report.reclaimedBytes, Int64(Int.max))))
            )
            reloadSnapshots()
        }
    }
}
