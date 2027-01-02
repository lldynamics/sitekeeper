import SwiftUI

struct AppActionableEmptyState<Action: View>: View {
    let title: String
    let systemImage: String
    let message: Text
    @ViewBuilder let action: Action

    init(
        title: String,
        systemImage: String,
        message: String,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = Text(message)
        self.action = action()
    }

    init(
        title: String,
        systemImage: String,
        message: Text,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.action = action()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            HStack(alignment: .top, spacing: AppSpacing.tight) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                    message
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            action
        }
        .padding(.vertical, 4)
    }
}

extension AppActionableEmptyState where Action == EmptyView {
    init(
        title: String,
        systemImage: String,
        message: String
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = Text(message)
        self.action = EmptyView()
    }

    init(
        title: String,
        systemImage: String,
        message: Text
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.action = EmptyView()
    }
}

struct FilterChipBar<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isSelected = selection == option
                    Button {
                        if selection != option {
                            AppHaptics.impact(.light)
                            selection = option
                        }
                    } label: {
                        Text(title(option))
                            .font(.caption.weight(isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground)
                            )
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
                            )
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.appCard)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 1)
        }
    }
}

enum InlineNoticeTone {
    case info
    case success
    case warning
    case error

    var icon: String {
        switch self {
        case .info:
            "info.circle.fill"
        case .success:
            "checkmark.circle.fill"
        case .warning:
            "exclamationmark.triangle.fill"
        case .error:
            "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .info:
            .appPrimaryAction
        case .success:
            .appSuccess
        case .warning:
            .appWarning
        case .error:
            .appRisk
        }
    }

    var background: Color {
        switch self {
        case .info:
            .appPrimarySurfaceSubtle
        case .success:
            .appSuccessSurfaceSubtle
        case .warning:
            .appWarningSurface
        case .error:
            .appRiskSurface
        }
    }
}

struct InlineNotice: View {
    let title: String
    var message: String? = nil
    var tone: InlineNoticeTone = .info

    var body: some View {
        AppPanel(
            tone: .tinted(tone.background),
            cornerRadius: 10,
            padding: AppSpacing.normal,
            stroke: tone.tint.opacity(0.18)
        ) {
            HStack(alignment: .top, spacing: AppSpacing.tight) {
                Image(systemName: tone.icon)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tone.tint)
                    .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let message, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct DataSafetyStatusItem: Identifiable {
    let id = UUID()
    let title: String
    let value: String
    var tone: StatusChipTone = .neutral
}

struct DataSafetyStatusStrip: View {
    let items: [DataSafetyStatusItem]

    var body: some View {
        AppPanel(
            tone: .grouped,
            cornerRadius: AppCornerRadius.medium,
            padding: AppSpacing.normal,
            stroke: Color.appEngineeringStroke
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140), alignment: .topLeading)],
                alignment: .leading,
                spacing: AppSpacing.tight
            ) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(item.tone.tint)
                                .frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                            Text(item.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text(item.value)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(item.tone == .neutral ? Color.primary : item.tone.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small + 2, style: .continuous)
                            .fill(Color.appSubCardBackground)
                    )
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
