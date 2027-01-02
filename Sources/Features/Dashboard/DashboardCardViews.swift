import SwiftUI

struct DashboardProjectRow: Identifiable {
    var id: UUID { project.id }
    let project: Project
    let subtitle: String
    let color: Color
    let score: Int
    let activityDate: Date
}

struct DashboardProjectSignal {
    let subtitle: String
    let color: Color
    let score: Int
}

enum DashboardSubtitleBuilder {
    static func joined(_ parts: [String]) -> String {
        parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func datedAmount(_ date: String, amount: String, projectName: String? = nil) -> String {
        joined([date, amount, projectName ?? ""])
    }

    static func versionState(_ versionLabel: String, state: String) -> String {
        joined([versionLabel, state])
    }

    static func progress(_ completion: Double) -> String {
        String(format: AppLocalization.string("%lld%%"), Int64(completion.rounded(.towardZero)))
    }

    static func todoStatus(isDone: Bool) -> String {
        isDone ? AppLocalization.string("已完成") : AppLocalization.string("未完成")
    }

    static func labor(workers: String, hours: String, unitSuffix: String = "h") -> String {
        joined([
            String(format: AppLocalization.string("%@人"), workers),
            "\(hours)\(unitSuffix)"
        ])
    }

    static func document(category: String, pageCount: Int) -> String {
        joined([category, String(format: AppLocalization.string("%lld页"), Int64(pageCount))])
    }

    static func projectSignal(label: String, count: Int) -> String {
        String(format: AppLocalization.string("%@ %lld"), label, Int64(count))
    }

    static func overdue(_ count: Int) -> String {
        projectSignal(label: AppLocalization.string("延期"), count: count)
    }

    static func today(_ count: Int) -> String {
        projectSignal(label: AppLocalization.string("今日"), count: count)
    }

    static func missingReceipt(_ count: Int) -> String {
        projectSignal(label: AppLocalization.string("缺票"), count: count)
    }

    static func priceSpike(_ count: Int) -> String {
        projectSignal(label: AppLocalization.string("价格异动"), count: count)
    }

    static func openTodo(_ count: Int) -> String {
        projectSignal(label: AppLocalization.string("待办"), count: count)
    }
}

struct DashboardProjectChip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .caption) private var accessibleMinimumHeight: CGFloat = 76
    let title: String
    let subtitle: String
    let isSelected: Bool
    let color: Color
    var embeddedInUnifiedCard: Bool = false
    var fillsRow = false
    var isPaired = false

    private var narrowPair: Bool { isPaired && sizeClass == .compact }
    private var showsIconByTitle: Bool { !dynamicTypeSize.isAccessibilitySize && !narrowPair }
    private var selectedText: Color { Color.appOnPrimaryAction }

    private var minChipWidth: CGFloat {
        isSelected ? 136 : 116
    }

    private var maxChipWidth: CGFloat {
        isSelected ? 248 : 196
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight * 0.625) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if showsIconByTitle {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "building.2")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isSelected ? selectedText : color)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(fillsRow && !narrowPair ? .headline : .subheadline.weight(.semibold))
                    .foregroundStyle(isSelected ? selectedText : .primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !showsIconByTitle && isSelected {
                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                }
                Text(subtitle)
                    .monospacedDigit()
                    .appListSecondaryTextLayout()
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isSelected ? selectedText : color)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: fillsRow ? 0 : minChipWidth, maxWidth: fillsRow ? .infinity : maxChipWidth, alignment: .leading)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? accessibleMinimumHeight : 44, alignment: .leading)
        .padding(.horizontal, narrowPair ? AppSpacing.tight : AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight)
        .contentShape(Rectangle())
        .background {
            if !embeddedInUnifiedCard {
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .fill(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground)
            }
        }
        .overlay {
            if !embeddedInUnifiedCard {
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
            }
        }
    }
}

struct TimelineActivity {
    let id: String
    let projectId: UUID?
    let type: TimelineActivityType
    let title: String
    let date: BusinessDateValue
    let subtitle: String
}

enum TimelineActivityType {
    case log
    case todo
    case financial
    case progress
    case material
    case drawing
    case quote
    case labor
    case document
    case warehouse
    case note

    var projectDetailMode: ProjectDetailMode {
        switch self {
        case .log, .todo, .progress, .note:
            return .records
        case .drawing, .document:
            return .assets
        case .financial, .material, .quote, .labor, .warehouse:
            return .finance
        }
    }
}

struct TimelineActivityRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let activity: TimelineActivity
    let projectName: String?
    var showsChevron = false

    private var icon: String {
        switch activity.type {
        case .log: return "book.pages"
        case .todo: return "checkmark.circle"
        case .financial: return "yensign.circle"
        case .progress: return "checklist.checked"
        case .material: return "shippingbox"
        case .drawing: return "doc.richtext"
        case .quote: return "doc.text"
        case .labor: return "person.2"
        case .document: return "doc.viewfinder"
        case .warehouse: return "shippingbox.and.arrow.backward"
        case .note: return "square.and.pencil"
        }
    }

    private var tint: Color {
        switch activity.type {
        case .log: return .appDoc
        case .todo: return .appWarning
        case .financial: return .appSuccess
        case .progress: return .appWarning
        case .material: return .appInventory
        case .drawing: return .appDoc
        case .quote: return .appFinance
        case .labor: return .appFinance
        case .document: return .appDoc
        case .warehouse: return .appInventory
        case .note: return .appFinance
        }
    }

    private var activityDate: some View {
        Text(Formatters.displayRelativeOrShortDate(activity.date))
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
    }

    var body: some View {
        let largeText = dynamicTypeSize.isAccessibilitySize
        let metadata = largeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight * 0.35))
            : AnyLayout(HStackLayout(spacing: AppSpacing.tight * 0.75))
        HStack(alignment: largeText ? .top : .center, spacing: AppSpacing.normal) {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: largeText ? 28 : 32, height: largeText ? 28 : 32)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                        .fill(tint.opacity(0.12))
                )
            VStack(alignment: .leading, spacing: AppSpacing.tight * 0.35) {
                Text(activity.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(largeText ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                metadata {
                    if let name = projectName {
                        Text(name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(activity.subtitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                }
                .lineLimit(largeText ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
                if largeText { activityDate }
            }
            Spacer()
            if !largeText { activityDate }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight + 2)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(
                    Color.appEngineeringStroke.opacity(AppTheme.current == .highContrast ? 1 : 0.65),
                    lineWidth: AppTheme.current == .highContrast ? 1 : 0.5
                )
        )
    }
}

struct PanelSummaryLabel: View {
    let warehouse: Int
    let overdue: Int
    let todos: Int
    let logs: Int

    var body: some View {
        Group {
            if warehouse == 0, overdue == 0, todos == 0, logs == 0 {
                Text(AppLocalization.string("暂无数据"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    if warehouse > 0 {
                        tag(icon: "shippingbox.fill", count: warehouse, color: .appInventory, label: AppLocalization.string("库存情况"))
                    }
                    if overdue > 0 {
                        tag(icon: "exclamationmark.triangle.fill", count: overdue, color: .appRisk, label: AppLocalization.string("延期"))
                    }
                    if todos > 0 {
                        tag(icon: "checklist", count: todos, color: .appWarning, label: AppLocalization.string("待办"))
                    }
                    if logs > 0 {
                        tag(icon: "book.pages.fill", count: logs, color: .appDoc, label: AppLocalization.string("今日现场"))
                    }
                }
            }
        }
    }

    private func tag(icon: String, count: Int, color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text("\(count)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                .fill(color.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                .stroke(color.opacity(0.28), lineWidth: 0.75)
        )
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(count)")
    }
}

struct DashboardToastView: View {
    let message: String

    var body: some View {
        AppPanel(
            tone: .materialThin,
            cornerRadius: 999,
            padding: 0,
            shadow: .card,
            stroke: Color(uiColor: .separator).opacity(0.45)
        ) {
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, AppSpacing.normal)
                .padding(.vertical, AppSpacing.tight)
        }
    }
}
