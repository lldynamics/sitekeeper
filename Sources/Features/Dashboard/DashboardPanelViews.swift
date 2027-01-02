import SwiftUI

private struct DashboardFlatSurfacesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var dashboardFlatSurfaces: Bool {
        get { self[DashboardFlatSurfacesKey.self] }
        set { self[DashboardFlatSurfacesKey.self] = newValue }
    }
}

struct DashboardRiskQuickAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var role: ButtonRole? = nil
    let action: () -> Void
}

struct DashboardRiskPin: Identifiable {
    let id: String
    let title: String
    let value: String
    let color: Color
    let hasRisk: Bool
    let priority: Int
    let destination: DashboardDestination
    var quickActions: [DashboardRiskQuickAction] = []
}

struct DashboardRiskPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let value: String
    let color: Color
    let hasRisk: Bool
    let destination: DashboardDestination
    var quickActions: [DashboardRiskQuickAction] = []

    var body: some View {
        NavigationLink {
            LazyDashboardDestinationView(destination: destination)
        } label: {
            HStack(spacing: 0) {
                if hasRisk {
                    Rectangle()
                        .fill(color)
                        .frame(width: 4)
                        .accessibilityHidden(true)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AppSpacing.tight * 0.75) {
                        Text(title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(hasRisk ? color : .primary)
                            .fixedSize()
                        Spacer(minLength: 4)
                        Text(value)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(hasRisk ? Color(light: .white, dark: .black) : color)
                            .padding(.horizontal, hasRisk ? 7 : 0)
                            .padding(.vertical, hasRisk ? 2 : 0)
                            .background(
                                RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                                    .fill(hasRisk ? color : Color.clear)
                            )
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: AppSpacing.tight * 0.375) {
                        Text(title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(hasRisk ? color : .primary)
                        Text(value)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(color)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, AppSpacing.normal - 2)
                .padding(.vertical, AppSpacing.tight)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .fill(
                        hasRisk
                            ? color.opacity(colorScheme == .dark ? 0.18 : 0.10)
                            : Color.appCardBackground
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(
                        hasRisk ? color.opacity(colorScheme == .dark ? 0.55 : 0.45) : Color.appEngineeringStroke,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.appCard)
        .contextMenu {
            if !quickActions.isEmpty {
                ForEach(quickActions) { action in
                    Button(role: action.role) {
                        action.action()
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                }
            }
        }
        .accessibilityLabel("\(title)：\(value)")
        .accessibilityHint(String(format: AppLocalization.string("打开%@详情"), title))
        .accessibilityActions {
            ForEach(quickActions) { action in
                Button(action.title) {
                    action.action()
                }
            }
        }
    }
}

struct DashboardInventoryPill: View {
    let title: String
    let value: String
    let color: Color
    var destination: DashboardDestination? = nil

    var body: some View {
        let content = VStack(alignment: .leading, spacing: AppSpacing.tight * 0.375) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.tight + 2)
        .background {
            AppSurface(
                tone: .tertiary,
                cornerRadius: AppCornerRadius.medium,
                stroke: Color.appEngineeringStroke,
                strokeWidth: 1
            ) {
                Color.clear
            }
        }

        if let destination {
            NavigationLink {
                LazyDashboardDestinationView(destination: destination)
            } label: {
                content
            }
            .buttonStyle(.appCard)
            .accessibilityElement(children: .combine)
            .accessibilityHint(String(format: AppLocalization.string("打开%@详情"), title))
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }
}

struct DashboardPanel<Content: View>: View {
    let title: String
    let systemImage: String
    var destination: DashboardDestination? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight + 2) {
            if let destination {
                NavigationLink {
                    LazyDashboardDestinationView(destination: destination)
                } label: {
                    HStack(spacing: AppSpacing.tight * 0.75) {
                        Label(title, systemImage: systemImage)
                            .font(.headline)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(format: AppLocalization.string("打开%@"), title))
            } else {
                Label(title, systemImage: systemImage)
                    .font(.headline)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(DashboardPanelSurfaceModifier())
    }
}

struct DashboardPanelSurfaceModifier: ViewModifier {
    @Environment(\.dashboardFlatSurfaces) private var flatSurfaces

    func body(content: Content) -> some View {
        AppPanel(
            tone: .grouped,
            cornerRadius: 16,
            padding: AppSpacing.normal,
            shadow: flatSurfaces ? .none : .card,
            stroke: AppSurfaceDefaults.stroke
        ) {
            content
        }
    }
}
