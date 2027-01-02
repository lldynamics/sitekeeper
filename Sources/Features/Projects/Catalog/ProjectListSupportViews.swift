import SwiftUI

enum ProjectOverviewFilter: String {
    case active
    case overdue
    case todo
    case missingReceipt
    case financialDue
    case missingTodayLog
    case priceSpike
    case contractPaid
    case contractUnpaid
    case receivableAging
    case recentCollection
    case costAnomaly
    case lowMarginRisk

    var displayName: String {
        switch self {
        case .active:
            return AppLocalization.string("进行中")
        case .overdue:
            return AppLocalization.string("延期")
        case .todo:
            return AppLocalization.string("待办")
        case .missingReceipt:
            return AppLocalization.string("缺票")
        case .financialDue:
            return AppLocalization.string("应收付")
        case .missingTodayLog:
            return AppLocalization.string("未写日志")
        case .priceSpike:
            return AppLocalization.string("价格异动")
        case .contractPaid:
            return AppLocalization.string("dashboard.kpi.collected")
        case .contractUnpaid:
            return AppLocalization.string("business_scope_contract_unpaid")
        case .receivableAging:
            return AppLocalization.string("business_scope_receivable_plans")
        case .recentCollection:
            return AppLocalization.string("project.business.recentCollection")
        case .costAnomaly:
            return AppLocalization.string("project.business.costException")
        case .lowMarginRisk:
            return AppLocalization.string("project.business.profitRisk")
        }
    }
}

enum ProjectSortOption: String, CaseIterable {
    case recentUpdate
    case expectedEnd
    case unpaidAmount

    var displayName: String {
        switch self {
        case .recentUpdate:
            return AppLocalization.string("最近更新")
        case .expectedEnd:
            return AppLocalization.string("预计完工")
        case .unpaidAmount:
            return AppLocalization.string("未收款")
        }
    }
}

struct ProjectRiskBadge {
    let title: String
    let systemImage: String
    let color: Color
}

struct ProjectRowContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false

    private struct DetailPart: Identifiable {
        let id: String
        let text: String
        let emphasizesPrimaryColor: Bool
    }

    let project: Project
    let isSelected: Bool
    let unpaidAmount: MoneyValue
    let badges: [ProjectRiskBadge]
    var collectionProgress: Double? = nil
    var contractDetail: (filter: ProjectOverviewFilter, amount: MoneyValue)?

    // The split view highlights the entire selection with the app tint. Neither
    // an accent-colored amount nor a status of the same color is legible on it.
    private var selectedForeground: Color? { isSelected ? .appOnPrimaryAction : nil }

    private func detailColor(_ part: DetailPart) -> Color {
        selectedForeground ?? (part.emphasizesPrimaryColor ? .appPrimaryAction : .secondary)
    }

    private var riskColor: Color {
        if let selectedForeground { return selectedForeground }
        if badges.contains(where: { $0.color == .appRisk }) { return .appRisk }
        if badges.contains(where: { $0.color == .appPrimaryAction }) { return .appPrimaryAction }
        return .clear
    }

    private var detailParts: [DetailPart] {
        var parts: [DetailPart] = []
        if let contractDetail {
            let value = contractDetail.amount.isValid
                ? AppPrivacyMask.money(contractDetail.amount, masked: privacyMaskAmountsEnabled)
                : AppLocalization.string("cost_basis_unknown")
            parts.append(DetailPart(id: "contract-amount", text: "\(contractDetail.filter.displayName) \(value)", emphasizesPrimaryColor: true))
        } else if !unpaidAmount.isValid {
            parts.append(DetailPart(id: "unpaid-amount-review", text: AppLocalization.string("business_scope_receipts_review"), emphasizesPrimaryColor: true))
        } else if unpaidAmount > 0 {
            let moneyText = privacyMaskAmountsEnabled ? AppPrivacyMask.placeholder : Self.formattedCompactUnpaidAmount(unpaidAmount)
            parts.append(
                DetailPart(
                    id: "unpaid-amount",
                    text: String(format: AppLocalization.string("未收 %@"), moneyText),
                    emphasizesPrimaryColor: true
                )
            )
        }
        if !project.expectedEndDate.isEmpty {
            let dateText = Formatters.displayRelativeOrShortDate(project.expectedEndDate)
            parts.append(
                DetailPart(
                    id: "expected-end-date",
                    text: String(format: AppLocalization.string("完工 %@"), dateText),
                    emphasizesPrimaryColor: false
                )
            )
        }
        if !project.managerName.isEmpty {
            parts.append(
                DetailPart(
                    id: "manager-name",
                    text: String(format: AppLocalization.string("负责人 %@"), project.managerName),
                    emphasizesPrimaryColor: false
                )
            )
        }
        if !project.location.isEmpty {
            parts.append(
                DetailPart(
                    id: "project-location",
                    text: project.location,
                    emphasizesPrimaryColor: false
                )
            )
        }
        return parts
    }

    static func formattedCompactUnpaidAmount(
        _ amount: MoneyValue,
        language: AppLanguage = .current,
        currency: ExportCurrencyDisplayMode = .preferred
    ) -> String {
        guard amount >= 10_000 else {
            return ReportBuilder.money(amount, currencyDisplayMode: currency)
        }
        let value = amount.decimal
        let symbol = currency.currencySymbol
        if language.resourceLanguageCode.hasPrefix("zh") {
            let scaled = roundedOneDecimalString(value / Decimal(10_000))
            let template = AppLocalization.string("¥%@万", language: language)
            let formatted = String(format: template, scaled)
            return formatted.replacingOccurrences(of: "¥", with: symbol)
        }
        if value >= Decimal(1_000_000) {
            let scaled = roundedOneDecimalString(value / Decimal(1_000_000))
            let template = AppLocalization.string("project_unpaid_compact_m", language: language)
            return String(format: template, scaled).replacingOccurrences(of: "¥", with: symbol)
        }
        let scaled = roundedOneDecimalString(value / Decimal(1_000))
        let template = AppLocalization.string("project_unpaid_compact_k", language: language)
        return String(format: template, scaled).replacingOccurrences(of: "¥", with: symbol)
    }

    private static func roundedOneDecimalString(_ decimal: Decimal) -> String {
        var source = decimal
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 1, .plain)
        return NSDecimalNumber(decimal: rounded).stringValue
    }

    var body: some View {
        let details = detailParts
        HStack(alignment: .top, spacing: AppSpacing.normal) {
            RoundedRectangle(cornerRadius: 2)
                .fill(riskColor)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: AppSpacing.tight * 0.625) {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(project.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(selectedForeground ?? .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    ProjectStatusBadge(status: project.status, selectedForeground: selectedForeground)
                    ForEach(details) { part in
                        Text(part.text)
                            .font(.caption)
                            .foregroundStyle(detailColor(part))
                    }
                } else {
                    compactSummary(details)
                }

                if let progress = collectionProgress, !privacyMaskAmountsEnabled {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isSelected ? Color.appOnPrimaryAction.opacity(0.25) : Color.appEngineeringStroke.opacity(0.65))
                            Capsule()
                                .fill(isSelected ? Color.appOnPrimaryAction : (progress >= 1 ? Color.appSuccess : Color.appPrimaryAction))
                                .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                }

                if !badges.isEmpty {
                    riskSummary
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, 4)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: AppCornerRadius.small)
                    .fill(Color.appPrimaryAction)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(projectAccessibilityLabel(details))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var riskSummary: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(badges, id: \.systemImage) { ProjectRiskBadgeView(badge: $0, selectedForeground: selectedForeground) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                badgeRow(limit: 2).fixedSize()
                badgeRow(limit: 1)
            }
        }
    }

    private func badgeRow(limit: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(badges.prefix(limit), id: \.systemImage) { ProjectRiskBadgeView(badge: $0, selectedForeground: selectedForeground) }
            if badges.count > limit {
                Text("+\(badges.count - limit)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedForeground ?? .secondary)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func compactSummary(_ details: [DetailPart]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.tight) {
            Text(project.name)
                .font(.headline)
                .foregroundStyle(selectedForeground ?? .primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AppSpacing.tight)
            ProjectStatusBadge(status: project.status, selectedForeground: selectedForeground)
                .fixedSize()
        }

        if !details.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppSpacing.tight) {
                    ForEach(details) { part in
                        if part.id != details.first?.id {
                            Text("·")
                                .foregroundStyle(selectedForeground ?? Color(uiColor: .tertiaryLabel))
                        }
                        Text(part.text)
                            .monospacedDigit()
                            .fontWeight(part.emphasizesPrimaryColor ? .semibold : .regular)
                            .foregroundStyle(detailColor(part))
                    }
                    Spacer(minLength: 0)
                }
                .font(.subheadline)
                .lineLimit(1)

                VStack(alignment: .leading, spacing: 2) {
                    if let first = details.first {
                        Text(first.text)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(detailColor(first))
                    }
                    if details.count > 1 {
                        Text(details.dropFirst().map(\.text).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(selectedForeground ?? .secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func projectAccessibilityLabel(_ details: [DetailPart]) -> String {
        var parts = [project.name, project.status.displayName]
        if !project.location.isEmpty { parts.append(project.location) }
        if !project.customerName.isEmpty { parts.append(project.customerName) }
        if contractDetail == nil, unpaidAmount > 0 {
            let amount = privacyMaskAmountsEnabled ? AppPrivacyMask.placeholder : ReportBuilder.money(unpaidAmount)
            parts.append(String(format: AppLocalization.string("未收 %@"), amount))
        }
        parts += details.filter { $0.id != "unpaid-amount" && $0.id != "project-location" }.map(\.text)
        if !badges.isEmpty {
            parts.append(String(format: AppLocalization.string("风险 %@"), badges.map(\.title).joined(separator: "，")))
        }
        return parts.joined(separator: "，")
    }
}

struct ProjectStatusBadge: View {
    let status: ProjectStatus
    let selectedForeground: Color?

    private var color: Color {
        if let selectedForeground { return selectedForeground }
        switch status {
        case .active: return .appPrimaryAction
        case .paused: return .appWarning
        case .completed: return .appSuccess
        case .settled: return .appDoc
        case .archived: return .appMuted
        }
    }

    private var isOutlinedOnly: Bool {
        selectedForeground != nil || status == .paused || status == .archived
    }

    var body: some View {
        Text(status.displayName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, AppSpacing.tight)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(isOutlinedOnly ? Color.clear : color.opacity(0.14))
            )
            .overlay(
                Capsule()
                    .stroke(color.opacity(isOutlinedOnly ? 0.65 : 0.35), lineWidth: 1)
            )
    }
}

struct ProjectRiskBadgeView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let badge: ProjectRiskBadge
    let selectedForeground: Color?

    var body: some View {
        let color = selectedForeground ?? badge.color
        let shape = RoundedRectangle(cornerRadius: dynamicTypeSize.isAccessibilitySize ? AppCornerRadius.small : AppCornerRadius.pill)
        Label(badge.title, systemImage: badge.systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(selectedForeground == nil ? color.opacity(0.12) : .clear, in: shape)
            .overlay(shape.stroke(color.opacity(selectedForeground == nil ? 0.32 : 0.65), lineWidth: 0.75))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
    }
}

struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark").font(.caption.bold())
                        .accessibilityHidden(true)
                }
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(minWidth: 48, maxWidth: .infinity, minHeight: 36)
            .background(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground)
            .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
            )
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
