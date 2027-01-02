import SwiftUI

struct DrawingLibraryToolbar: ToolbarContent {
    let onImport: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: onImport) {
                Image(systemName: "plus").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("导入图纸"))
        }
    }
}

struct DrawingAvailabilityFilterChip: View {
    let filter: DrawingAvailabilityFilter
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            AppHaptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: filter.icon)
                Text(filter.title)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.appOnDoc.opacity(0.85) : .secondary)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(isSelected ? Color.appOnDoc : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isSelected ? Color.appDoc : Color.appSubCardBackground, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.appDoc : Color.appEngineeringStroke, lineWidth: 1)
            )
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.appCard)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(
            String(
                format: AppLocalization.string("%@，%lld 张图纸"),
                filter.title,
                Int64(count)
            )
        )
    }
}
