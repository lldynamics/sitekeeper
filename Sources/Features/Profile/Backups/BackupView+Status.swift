import SwiftUI

extension BackupView {
    private var zipHistory: BackupZIPHistory {
        BackupZIPHistory(
            exportedAt: localLastExportAt, verifiedAt: localBackupLastSuccessAt,
            uploadedAt: cloudLastSuccessAt, completeUploadAt: completeCloudBackupAt
        )
    }

    var backupSummary: some View {
        let history = zipHistory
        return VStack(alignment: .leading, spacing: 10) {
            Label(AppLocalization.string("本机数据的 ZIP 备份记录"), systemImage: "clock.arrow.circlepath")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            backupHistoryRow(AppLocalization.string("上次备份"), entry: history.latest)
                .accessibilityIdentifier("backup-history-latest")
            backupHistoryRow(AppLocalization.string("最近完整备份"), entry: history.complete)
                .accessibilityIdentifier("backup-history-complete")
            Divider()
            originalFilesStatus
                .accessibilityIdentifier("backup-originals-status")
        }
        .font(.subheadline)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func backupHistoryRow(_ title: String, entry: BackupZIPHistory.Entry?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if let entry {
                let location = entry.location == .files ? AppLocalization.string("导出到“文件”") : AppLocalization.string("iCloud 云备份")
                Text(verbatim: "\(location) · \(formatDataSafetyDate(entry.date))")
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(AppLocalization.string("尚未完成"))
                    .foregroundStyle(Color.appWarning)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var originalFilesStatus: some View {
        let estimate = estimateState.backupEstimate
        if store.loadState != .ready {
            Label(AppLocalization.string("原件未检查"), systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        } else if estimateState.isEstimatingBackup || estimateState.lastBackupEstimateSignature != backupEstimateSignature {
            Label(AppLocalization.string("正在检查原件…"), systemImage: "clock")
                .foregroundStyle(.secondary)
        } else if let error = estimate.encodingError {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.appRisk)
        } else if !estimate.missingFiles.isEmpty {
            DisclosureGroup {
                Text(verbatim: estimate.missingFiles.joined(separator: "\n"))
                    .font(.caption)
                    .textSelection(.enabled)
            } label: {
                Label(
                    String(format: AppLocalization.string("检测到 %lld 个原文件缺失"), Int64(estimate.missingFiles.count)),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(Color.appWarning)
            }
        } else {
            Label(AppLocalization.string("未发现缺失原件"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.appSuccess)
        }
    }

    var nextBackupDescription: String {
        guard cloudAutoInterval != .disabled else { return AppLocalization.string("已关闭") }
        guard let next = cloudNextAutoBackupDate else { return AppLocalization.string("等待首次成功") }
        return next <= Date() ? AppLocalization.string("自动备份已到期，将在满足条件时执行。") : formatDataSafetyDate(next)
    }

    var normalizedCloudAutoStatus: String {
        let trimmed = cloudAutoLastStatus.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppLocalization.string("未记录") : trimmed
    }
}
