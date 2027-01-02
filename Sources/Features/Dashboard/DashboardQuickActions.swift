import SwiftUI

enum DashboardFocus: String, CaseIterable {
    case standard, finance, labor, quoting, field, tools

    var title: String {
        switch self {
        case .standard: AppLocalization.string("focus.standard")
        case .finance: AppLocalization.string("focus.finance")
        case .labor: AppLocalization.string("focus.labor")
        case .quoting: AppLocalization.string("focus.quoting")
        case .field: AppLocalization.string("focus.field")
        case .tools: AppLocalization.string("focus.tools")
        }
    }

    var systemImage: String {
        switch self {
        case .standard: "square.grid.2x2.fill"
        case .finance: AppSymbol.receiptFilled
        case .labor: "person.2.fill"
        case .quoting: "doc.text.fill"
        case .field: "camera.aperture"
        case .tools: "wrench.and.screwdriver.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .standard: AppLocalization.string("focus.standard.subtitle")
        case .finance: AppLocalization.string("focus.finance.subtitle")
        case .labor: AppLocalization.string("focus.labor.subtitle")
        case .quoting: AppLocalization.string("focus.quoting.subtitle")
        case .field: AppLocalization.string("focus.field.subtitle")
        case .tools: AppLocalization.string("focus.tools.subtitle")
        }
    }

    enum Shortcut: String, CaseIterable, Hashable {
        case log, todo, photo, book, note, scan, labor, quote, materials, calculators, drawings

        var title: String {
            switch self {
            case .log: AppLocalization.string("写日志")
            case .todo: AppLocalization.string("加待办")
            case .photo: AppLocalization.string("拍照片")
            case .book: AppLocalization.string("记账")
            case .note: AppLocalization.string("随手记")
            case .scan: AppLocalization.string("dashboard.quickAction.scanReceipt")
            case .labor: AppLocalization.string("toolbox.catalog.labor.title")
            case .quote: AppLocalization.string("toolbox.catalog.quotation.title")
            case .materials: AppLocalization.string("toolbox.catalog.materialCenter.title")
            case .calculators: AppLocalization.string("toolbox.catalog.calculators.title")
            case .drawings: AppLocalization.string("图纸台账")
            }
        }
    }

    func ranked(_ stored: String) -> [Shortcut] {
        let parts = stored.split(separator: ",").compactMap { Shortcut(rawValue: String($0)) }
        var seen = Set<Shortcut>()
        let defaults = self == .standard ? order : Array(order.prefix(2)) + [.log, .book, .todo] + order
        return (parts + defaults + Shortcut.allCases).filter { seen.insert($0).inserted }
    }

    var order: [Shortcut] {
        let common: [Shortcut] = [.log, .todo, .photo, .book, .note, .scan]
        let first: [Shortcut]
        switch self {
        case .standard: return common
        case .finance: first = [.book, .scan]
        case .labor: first = [.labor, .book]
        case .quoting: first = [.quote, .materials]
        case .field: first = [.log, .photo]
        case .tools: first = [.calculators, .drawings]
        }
        return first + common.filter { !first.contains($0) }
    }
}

struct DashboardFocusPicker: View {
    @AppStorage(UserPreferenceKeys.dashboardFavorites) private var favorites = ""
    @AppStorage(UserPreferenceKeys.dashboardFocus) private var focus = DashboardFocus.standard

    var body: some View {
        Picker(AppLocalization.string("focus.prompt"), selection: $focus) {
            ForEach(DashboardFocus.allCases, id: \.rawValue) { choice in
                Text(choice.title).tag(choice)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("dashboard-focus-picker")
        .onChange(of: focus) { _, _ in favorites = "" }
    }
}

struct DashboardQuickActionItem {
    let systemImage: String
    let color: Color
    let destination: DashboardDestination
    let quickActions: [TodayPrimaryQuickAction]
}

struct DashboardQuickActions: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UserPreferenceKeys.dashboardFavorites) private var favorites = ""
    @State private var expanded = false
    let focus: DashboardFocus
    let item: (DashboardFocus.Shortcut) -> DashboardQuickActionItem

    var body: some View {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let order = focus.ranked(favorites)
        let count = phone ? 4 : focus.order.count
        let main = Array(order.prefix(count))
        let remaining = Array(order.dropFirst(count))
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            header(hasMore: !remaining.isEmpty, order: order)
            buttons(main, useCompactIcons: phone && !dynamicTypeSize.isAccessibilitySize)
            if expanded && !remaining.isEmpty {
                buttons(remaining, useCompactIcons: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(DashboardPanelSurfaceModifier())
    }

    private func buttons(_ shortcuts: [DashboardFocus.Shortcut], useCompactIcons: Bool) -> some View {
        DashboardQuickActionLayout(prefersSingleColumn: dynamicTypeSize.isAccessibilitySize) {
            ForEach(shortcuts, id: \.self) { shortcut in
                let action = item(shortcut)
                TodayMiniAction(
                    title: shortcut.title, systemImage: action.systemImage, color: action.color,
                    destination: action.destination, quickActions: action.quickActions, useCompactIcon: useCompactIcons
                )
            }
        }
    }

    private func header(hasMore: Bool, order: [DashboardFocus.Shortcut]) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.tight))
            : AnyLayout(HStackLayout(spacing: AppSpacing.tight))
        return layout {
            Label(AppLocalization.string("快速录入"), systemImage: "bolt.fill")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: AppSpacing.tight) {
                if hasMore {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(AppLocalization.string(expanded ? "收起" : "更多"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppLocalization.string("dashboard.actions.more"))
                    .accessibilityValue(AppLocalization.string(expanded ? "已展开" : "已收起"))
                    .accessibilityIdentifier("dashboard-actions-more")
                }
                if stacked { Spacer(minLength: 0) }
                favoritesMenu(order)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.appPrimaryAction)
        }
    }

    private struct FavoriteSlot: Identifiable {
        let rank: Int
        var id: String { "slot-\(rank)" }
    }

    private static let favoriteSlots = [
        FavoriteSlot(rank: 0),
        FavoriteSlot(rank: 1),
        FavoriteSlot(rank: 2),
        FavoriteSlot(rank: 3)
    ]

    private func favoritesMenu(_ order: [DashboardFocus.Shortcut]) -> some View {
        Menu {
            ForEach(Self.favoriteSlots) { slot in
                let index = slot.rank
                Menu(String(format: AppLocalization.string("dashboard.actions.rank"),
                            Int64(index + 1), order[index].title)) {
                    ForEach(order, id: \.self) { action in
                        Button(action.title) {
                            var next = order
                            if let other = next.firstIndex(of: action) { next.swapAt(index, other) }
                            favorites = next.prefix(4).map(\.rawValue).joined(separator: ",")
                        }
                    }
                }
            }
            Button(AppLocalization.string("dashboard.actions.reset")) { favorites = "" }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppLocalization.string("dashboard.actions.custom"))
        .accessibilityIdentifier("dashboard-actions-custom")
    }
}

// A single layout keeps each NavigationLink's identity while the available width changes.
private struct DashboardQuickActionLayout: Layout {
    let prefersSingleColumn: Bool
    private let spacing = AppSpacing.tight

    struct Cache {
        let preferredCellWidth: CGFloat
        var lastMeasurement: Metrics?
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(preferredCellWidth: subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        metrics(width: proposal.width, subviews: subviews, cache: &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let layout = metrics(width: bounds.width, subviews: subviews, cache: &cache)
        var rowY = bounds.minY
        for row in layout.rowHeights.indices {
            let rowHeight = layout.rowHeights[row]
            for column in 0..<layout.columns {
                let index = row * layout.columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (layout.cellWidth + spacing), y: rowY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: layout.cellWidth, height: rowHeight)
                )
            }
            rowY += rowHeight + spacing
        }
    }

    private func metrics(width proposedWidth: CGFloat?, subviews: Subviews, cache: inout Cache) -> Metrics {
        guard !subviews.isEmpty else { return Metrics(size: .zero, columns: 1, cellWidth: 0, rowHeights: []) }
        // Unspecified sizing measures the current, dynamically scaled labels rather than a device preset.
        let preferredCellWidth = cache.preferredCellWidth
        let idealWidth = preferredCellWidth * CGFloat(subviews.count) + spacing * CGFloat(subviews.count - 1)
        let width = max(0, proposedWidth.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth)
        let candidates = prefersSingleColumn ? [1] : (subviews.count == 4 ? [4, 2, 1] : [subviews.count, min(3, subviews.count), min(2, subviews.count), 1])
        let columns = candidates.first { count in
            preferredCellWidth * CGFloat(count) + spacing * CGFloat(count - 1) <= width
        } ?? 1
        if let last = cache.lastMeasurement, last.size.width == width, last.columns == columns { return last }
        let cellWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var rowHeights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let end = min(start + columns, subviews.count)
            let height = (start..<end).map { index in
                subviews[index].sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            }.max() ?? 0
            rowHeights.append(height)
        }
        let height = rowHeights.reduce(0, +) + spacing * CGFloat(max(0, rowHeights.count - 1))
        let result = Metrics(size: CGSize(width: width, height: height), columns: columns, cellWidth: cellWidth, rowHeights: rowHeights)
        cache.lastMeasurement = result
        return result
    }

    struct Metrics {
        let size: CGSize
        let columns: Int
        let cellWidth: CGFloat
        let rowHeights: [CGFloat]
    }
}
