import SwiftUI

struct RecordPageControls: View {
    let index: Int
    let count: Int
    @Binding var selection: Int

    var body: some View {
        if count > 1 {
            HStack(spacing: AppSpacing.tight) {
                Button {
                    AppHaptics.impact(.light)
                    selection = max(0, index - 1)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                        Text(AppLocalization.string("上一页"))
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(index == 0)

                Spacer(minLength: 4)

                Text(String(format: AppLocalization.string("第 %lld / %lld 页"), Int64(index + 1), Int64(count)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.appSubCardBackground, in: Capsule())

                Spacer(minLength: 4)

                Button {
                    AppHaptics.impact(.light)
                    selection = min(count - 1, index + 1)
                } label: {
                    HStack(spacing: 4) {
                        Text(AppLocalization.string("下一页"))
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(index + 1 >= count)
            }
            .buttonStyle(.borderless)
        }
    }
}
