import SwiftUI

struct ProfileStorageStatusCard: View {
    let backupStatusText: String
    let localStorageUsageText: String
    let storageCaptionText: String
    let isRefreshing: Bool
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            HStack(alignment: .top, spacing: AppSpacing.normal) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                            .fill(Color.appPrimarySurfaceSubtle)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                            .stroke(Color.appPrimaryAction.opacity(0.32), lineWidth: 1)
                    )

                VStack(alignment: .leading, spacing: 5) {
                    Text(AppLocalization.string("备份与存储"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(backupStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(format: AppLocalization.string("本机占用：%@"), localStorageUsageText))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text(storageCaptionText)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 44, height: 44)
                } else {
                    Button {
                        AppHaptics.impact(.light)
                        onRefresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(AppLocalization.string("profile.storage.refresh"))
                }
            }
        }
        .padding(AppSpacing.normal)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
    }
}
