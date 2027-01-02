import SwiftUI

struct BackupCloudSectionView: View {
    @Binding var cloudIncludeBusinessRecords: Bool
    @Binding var cloudIncludeProjectRecords: Bool
    @Binding var cloudIncludeProjectFilesAndNotes: Bool
    @Binding var cloudIncludeKnowledgeBase: Bool
    @Binding var cloudIncludeAttachments: Bool
    @Binding var cloudAutoIntervalRawValue: String
    @Binding var cloudAutoBackupRequiresWiFi: Bool
    @Binding var cloudBackupRetentionCount: Int

    let isBusy: Bool
    let isRefreshingCloudBackups: Bool
    let cloudBackups: [CloudBackupFile]
    let cloudStatusMessage: String
    let cloudBackupScopeHint: String
    let cloudCellularTrafficHint: String
    let cloudAutoNetworkHint: String
    let cloudAutoInterval: CloudBackupAutoInterval
    let backupScope: CloudBackupScope?
    let nextBackup: String
    let autoStatus: String
    let onUploadBackup: () -> Void
    let onRefreshBackups: () -> Void
    let onRestoreBackup: (CloudBackupFile) -> Void

    private var cloudStatusHintColor: Color {
        if cloudStatusMessage.contains(AppLocalization.string("失败")) || cloudStatusMessage.contains(AppLocalization.string("未能")) {
            return .appWarning
        }
        return .secondary
    }

    var body: some View {
        Section(AppLocalization.string("iCloud 云备份")) {
            Button(action: onUploadBackup) {
                Label(AppLocalization.string("立即备份到 iCloud"), systemImage: "icloud.and.arrow.up")
            }
            .disabled(isBusy)

            Button(action: onRefreshBackups) {
                Label(AppLocalization.string("刷新云端备份列表"), systemImage: "arrow.clockwise")
            }
            .disabled(isBusy || isRefreshingCloudBackups)

            if isRefreshingCloudBackups {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(AppLocalization.string("正在读取 iCloud 备份…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(cloudCellularTrafficHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            LabeledContent(AppLocalization.string("备份范围"), value: backupScope?.displayName ?? CloudBackupContentError.noSelection.localizedDescription)
            DisclosureGroup {
                advancedSettings
            } label: {
                Label(AppLocalization.string("高级备份设置"), systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("backup-cloud-settings")

            if cloudBackups.isEmpty {
                if !isRefreshingCloudBackups && cloudStatusMessage.isEmpty {
                    Text(AppLocalization.string("iCloud 中还没有备份。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(cloudBackups.enumerated()), id: \.element.id) { index, file in
                    CloudBackupListRow(file: file, isLatest: index == 0) {
                        onRestoreBackup(file)
                    }
                }
            }

            if !cloudStatusMessage.isEmpty {
                Text(cloudStatusMessage)
                    .font(.caption)
                    .foregroundStyle(cloudStatusHintColor)
            }
        }
    }

    private var advancedSettings: some View {
        Group {
            Toggle(isOn: $cloudIncludeBusinessRecords) {
                Label(AppLocalization.string("业务数据"), systemImage: "briefcase")
            }
            Toggle(isOn: $cloudIncludeProjectRecords) {
                Label(AppLocalization.string("项目记录"), systemImage: "list.clipboard")
            }
            Toggle(isOn: $cloudIncludeProjectFilesAndNotes) {
                Label(AppLocalization.string("项目资料与随手记"), systemImage: "folder")
            }
            .disabled(!cloudIncludeProjectRecords)
            Toggle(isOn: $cloudIncludeAttachments) {
                Label(AppLocalization.string("原文件附件（照片/图纸/文档）"), systemImage: "paperclip")
            }
            .disabled(!cloudIncludeProjectRecords || !cloudIncludeProjectFilesAndNotes)
            Toggle(isOn: $cloudIncludeKnowledgeBase) {
                Label(AppLocalization.string("资料库（材料价/供应商/工艺）"), systemImage: "books.vertical")
            }

            Text(cloudBackupScopeHint)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Picker(AppLocalization.string("自动备份"), selection: $cloudAutoIntervalRawValue) {
                ForEach(CloudBackupAutoInterval.allCases, id: \.rawValue) { interval in
                    Text(interval.title).tag(interval.rawValue)
                }
            }

            Picker(AppLocalization.string("云端保留数量"), selection: $cloudBackupRetentionCount) {
                ForEach(CloudBackupRetentionCountOption.allCases) { option in
                    Text(option.title)
                        .tag(option.rawValue)
                }
            }
            .disabled(isBusy)
            Text(AppLocalization.string("仅在新备份及校验文件确认上传后，才清理超出保留数量的旧备份；等待同步或上传失败的文件会保留。"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(AppLocalization.string("额外保留最新一份已上传的完整备份。首次完整备份上传前，范围未知的旧备份会保留。"))
                .font(.caption2)
                .foregroundStyle(.secondary)

            if cloudAutoInterval != .disabled {
                Toggle(AppLocalization.string("仅在 Wi‑Fi 下自动备份"), isOn: $cloudAutoBackupRequiresWiFi)
                    .disabled(isBusy)
                Text(cloudAutoNetworkHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LabeledContent(AppLocalization.string("下次自动备份"), value: nextBackup)
            LabeledContent(AppLocalization.string("自动备份状态"), value: autoStatus)
        }
        .disabled(isBusy)
    }
}

struct IncrementalCloudBudgetView: View {
    @Binding var budgetGB: Int
    let bytes: Int64?
    let incomplete: Bool

    var body: some View {
        Picker(AppLocalization.string("incremental.cloud.limit"), selection: $budgetGB) {
            ForEach(IncrementalCloudUsage.choicesGB, id: \.self) { gb in
                Text(ByteCountFormatter.string(fromByteCount: IncrementalCloudUsage.limitBytes(gb), countStyle: .decimal))
                    .tag(gb)
            }
        }
        if incomplete {
            Text(AppLocalization.string("incremental.cloud.inventoryPending")).foregroundStyle(Color.appWarning)
        } else if let bytes {
            let limit = IncrementalCloudUsage.limitBytes(budgetGB)
            LabeledContent(
                AppLocalization.string("incremental.cloud.used"),
                value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
            )
            if bytes >= limit {
                Text(AppLocalization.string("incremental.cloud.limitReached")).foregroundStyle(Color.appWarning)
            } else if bytes >= limit * 4 / 5 {
                Text(AppLocalization.string("incremental.cloud.nearLimit")).foregroundStyle(Color.appWarning)
            }
        }
        Text(AppLocalization.string("incremental.cloud.budgetHint")).font(.footnote).foregroundStyle(.secondary)
    }
}
