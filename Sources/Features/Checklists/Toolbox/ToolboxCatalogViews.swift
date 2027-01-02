import SwiftUI

struct ToolboxCatalogListStyleModifier: ViewModifier {
    let isExpanded: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isExpanded {
            // This is a bounded catalogue pane, not a full-screen grouped settings list.
            // Its headers and rows share the same list viewport and explicit surface.
            content.listStyle(.plain)
        } else {
            content
        }
    }
}

struct ToolboxCatalogRowBackgroundModifier: ViewModifier {
    let isSelected: Bool
    let fillsExpandedPane: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if fillsExpandedPane {
            content.listRowBackground(
                Color(.secondarySystemGroupedBackground)
                    .overlay(isSelected ? Color.appPrimarySurfaceSubtle : Color.clear)
                    .overlay(alignment: .leading) {
                        if isSelected {
                            Rectangle()
                                .fill(Color.appPrimaryAction)
                                .frame(width: 3)
                        }
                    }
            )
        } else {
            content.listRowBackground(isSelected ? Color.appPrimarySurfaceSubtle : nil)
        }
    }
}

struct ToolboxSection: Identifiable {
    let title: String
    let items: [ToolboxItem]

    var id: String { title }
}

struct ToolboxItem: Identifiable {
    let id: String
    let icon: String
    let title: String
    let desc: String
    let color: Color
    let destination: ToolboxDestination

    init(icon: String, title: String, desc: String, color: Color, destination: ToolboxDestination) {
        self.id = title
        self.icon = icon
        self.title = title
        self.desc = desc
        self.color = color
        self.destination = destination
    }

    init(id: String, icon: String, title: String, desc: String, color: Color, destination: ToolboxDestination) {
        self.id = id
        self.icon = icon
        self.title = title
        self.desc = desc
        self.color = color
        self.destination = destination
    }
}

extension ToolboxItem: Hashable {
    static func == (lhs: ToolboxItem, rhs: ToolboxItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
