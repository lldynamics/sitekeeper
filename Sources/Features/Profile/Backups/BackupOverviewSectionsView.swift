import SwiftUI

struct BackupOverviewSectionsView: View {
    let isEstimatingBackup: Bool
    let backupEstimate: BackupArchiveEstimate

    private func formattedFileSize(_ size: Int) -> String {
        Formatters.fileSize(Int64(size))
    }

    var body: some View {
        Group {
            Section(AppLocalization.string("预计体积")) {
                if isEstimatingBackup {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(AppLocalization.string("正在后台估算备份体积…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let reason = backupEstimate.encodingError {
                    Text(reason).foregroundStyle(.appRisk)
                } else {
                    LabeledContent(AppLocalization.string("数据索引"), value: formattedFileSize(backupEstimate.metadataBytes))
                    LabeledContent(AppLocalization.string("原文件"), value: formattedFileSize(backupEstimate.rawFilesBytes))
                    LabeledContent(AppLocalization.string("预计合计"), value: formattedFileSize(backupEstimate.estimatedBytes))
                }
                Text(AppLocalization.string("备份采用 ZIP64 流式导出和恢复：单文件最多 1 GiB，合计最多 32 GiB，最多 100000 个文件。请为备份包、恢复暂存和原文件预留充足空间。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !backupEstimate.missingFiles.isEmpty {
                    DisclosureGroup {
                        Text(verbatim: backupEstimate.missingFiles.joined(separator: "\n"))
                            .font(.caption)
                            .textSelection(.enabled)
                    } label: {
                        Text(String(format: AppLocalization.string("发现 %lld 个原文件缺失，备份包会记录缺失清单。"), Int64(backupEstimate.missingFiles.count)))
                            .font(.caption)
                            .foregroundStyle(.appWarning)
                    }
                }
                if backupEstimate.estimatedBytes >= BackupArchiveService.largeArchiveWarningBytes {
                    Text(AppLocalization.string("预计体积较大，导出可能持续较久；请保持 App 在前台、电量充足，并预留导出包体积以上的可用空间。"))
                        .font(.caption)
                        .foregroundStyle(.appWarning)
                }
            }

            Section(AppLocalization.string("版本")) {
                HStack {
                    Text(AppLocalization.string("备份格式版本"))
                    Spacer()
                    Text("\(BackupSnapshot.currentSchemaVersion) · ZIP").foregroundStyle(.secondary)
                }
            }
        }
    }
}
