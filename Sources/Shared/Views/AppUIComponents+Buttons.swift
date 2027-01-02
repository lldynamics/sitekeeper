import SwiftUI

enum AppIconButtonTone {
    case normal
    case primary
    case destructive

    var iconColor: Color {
        switch self {
        case .normal:
            return .primary
        case .primary:
            return .appPrimaryText
        case .destructive:
            return .appRisk
        }
    }

    var backgroundColor: Color {
        switch self {
        case .normal:
            return Color(uiColor: .secondarySystemGroupedBackground)
        case .primary:
            return .appPrimarySurface
        case .destructive:
            return .appRiskSurface
        }
    }
}

struct AppIconButtonStyle: ButtonStyle {
    let tone: AppIconButtonTone

    init(tone: AppIconButtonTone = .normal) {
        self.tone = tone
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tone.iconColor)
            .padding(6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(tone.backgroundColor)
                    .opacity(configuration.isPressed ? 0.45 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == AppIconButtonStyle {
    static func appIcon(tone: AppIconButtonTone = .normal) -> AppIconButtonStyle {
        AppIconButtonStyle(tone: tone)
    }
}

struct AppProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    let tint: Color
    let foreground: Color
    let minimumHeight: CGFloat

    init(
        tint: Color = .appPrimaryButtonFill,
        foreground: Color? = nil,
        minimumHeight: CGFloat = 44
    ) {
        self.tint = tint
        self.foreground = foreground ?? (tint == .appPrimaryButtonFill ? .appOnPrimaryButton : .appOnPrimaryAction)
        self.minimumHeight = minimumHeight
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .symbolRenderingMode(.monochrome)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isEnabled ? foreground : Color.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: max(44, minimumHeight))
            .contentShape(shape)
            .background(shape.fill(isEnabled ? tint : Color(uiColor: .tertiarySystemFill)))
            .overlay {
                if isEnabled && (colorScheme == .dark || contrast == .increased || configuration.isPressed) {
                    shape.strokeBorder(foreground, lineWidth: configuration.isPressed ? 3 : 1)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == AppProminentButtonStyle {
    static func appProminent(
        tint: Color = .appPrimaryButtonFill,
        foreground: Color? = nil
    ) -> AppProminentButtonStyle {
        AppProminentButtonStyle(tint: tint, foreground: foreground)
    }
}

/// Tactile press feedback for interactive cards and tiles while preserving Reduce Motion.
struct AppCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.84 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == AppCardButtonStyle {
    static var appCard: AppCardButtonStyle { AppCardButtonStyle() }
}
