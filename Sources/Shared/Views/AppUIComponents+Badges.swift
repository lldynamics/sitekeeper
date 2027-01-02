import SwiftUI

enum StatusChipTone: Equatable {
    case neutral
    case primary
    case success
    case warning
    case risk
    case doc
    case finance

    var tint: Color {
        switch self {
        case .neutral:
            .secondary
        case .primary:
            .appPrimaryText
        case .success:
            .appSuccess
        case .warning:
            .appWarning
        case .risk:
            .appRisk
        case .doc:
            .appDoc
        case .finance:
            .appFinance
        }
    }

    var foreground: Color {
        switch self {
        case .neutral:
            .secondary
        default:
            tint
        }
    }

    var onProminentForeground: Color {
        switch self {
        case .neutral:
            Color(light: .white, dark: .black)
        case .primary:
            .appOnPrimaryAction
        case .success:
            .appOnSuccess
        case .warning:
            .appOnWarning
        case .risk:
            .appOnRisk
        case .doc:
            .appOnDoc
        case .finance:
            .appOnFinance
        }
    }

    var background: Color {
        switch self {
        case .neutral:
            Color.appSubCardBackground
        case .primary:
            .appPrimarySurface
        case .success:
            .appSuccessSurfaceSubtle
        case .warning:
            .appWarningSurface
        case .risk:
            .appRiskSurface
        case .doc:
            .appDocSurfaceSubtle
        case .finance:
            .appFinanceSurface
        }
    }

    var strokeColor: Color {
        switch self {
        case .neutral:
            Color.appEngineeringStroke
        default:
            tint.opacity(0.35)
        }
    }
}

struct StatusChip: View {
    let text: String
    var tone: StatusChipTone = .neutral
    var compact: Bool = false
    var isProminent: Bool = false

    var body: some View {
        Text(text)
            .font((compact ? Font.caption : .footnote).weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isProminent ? tone.onProminentForeground : tone.foreground)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 5)
            .background(
                RoundedRectangle(cornerRadius: compact ? AppCornerRadius.small : AppCornerRadius.small + 2, style: .continuous)
                    .fill(isProminent ? tone.tint : tone.background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? AppCornerRadius.small : AppCornerRadius.small + 2, style: .continuous)
                    .stroke(isProminent ? tone.tint : tone.strokeColor, lineWidth: 1)
            )
    }
}
