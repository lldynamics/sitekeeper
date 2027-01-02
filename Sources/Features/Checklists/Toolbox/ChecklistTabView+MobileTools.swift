import SwiftUI

extension ChecklistTabView {
    func mobileToolList(
        highlightedItemID: String? = nil,
        fillsExpandedPane: Bool = false,
        onSelect: @escaping (ToolboxItem) -> Void
    ) -> some View {
        List {
            Section {
                if fillsExpandedPane {
                    catalogSectionHeader(fillsExpandedPane: true) { quickToolsHeader }
                }
                ForEach(quickToolItems) { item in
                    mobileToolButton(item, highlightedItemID: highlightedItemID, fillsExpandedPane: fillsExpandedPane, onSelect: onSelect)
                }
            } header: {
                if !fillsExpandedPane {
                    catalogSectionHeader(fillsExpandedPane: false) { quickToolsHeader }
                }
            }
            if practicalUnselectedTools.isEmpty {
                Section {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.appSuccess)
                        Text(AppLocalization.string("toolbox.all_added_customize_hint"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(toolboxSections) { section in
                Section {
                    if fillsExpandedPane {
                        catalogSectionHeader(fillsExpandedPane: true) { Text(section.title) }
                    }
                    ForEach(section.items) { item in
                        mobileToolButton(item, highlightedItemID: highlightedItemID, fillsExpandedPane: fillsExpandedPane, onSelect: onSelect)
                    }
                } header: {
                    if !fillsExpandedPane {
                        catalogSectionHeader(fillsExpandedPane: false) { Text(section.title) }
                    }
                }
            }
        }
        .modifier(ToolboxCatalogListStyleModifier(isExpanded: fillsExpandedPane))
        .frame(maxWidth: fillsExpandedPane ? .infinity : nil, maxHeight: fillsExpandedPane ? .infinity : nil)
        // The outer workspace already stays within the screen's safe area. Its catalogue
        // is an interior pane, so it must not reserve the screen's trailing navigation rail again.
        .ignoresSafeArea(.container, edges: fillsExpandedPane ? .horizontal : [])
        .modifier(ExpandedPhoneSidebarScrollModifier(isExpanded: fillsExpandedPane))
    }

    private var quickToolsHeader: some View {
        HStack {
            Text(AppLocalization.string("快捷工具"))
            Spacer()
            Button {
                showQuickToolEditor = true
            } label: {
                Label(AppLocalization.string("自定义"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.appPrimaryAction)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

extension ChecklistTabView {
    private func catalogSectionHeader<Content: View>(
        fillsExpandedPane: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .font(fillsExpandedPane ? .subheadline : nil)
            .foregroundStyle(.secondary)
            .frame(maxWidth: fillsExpandedPane ? .infinity : nil, alignment: .leading)
            .listRowInsets(fillsExpandedPane ? EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12) : nil)
            .listRowBackground(fillsExpandedPane ? Color(.secondarySystemGroupedBackground) : nil)
            .listRowSeparator(fillsExpandedPane ? .hidden : .automatic)
            .accessibilityAddTraits(.isHeader)
    }

    private func mobileToolButton(
        _ item: ToolboxItem, highlightedItemID: String?, fillsExpandedPane: Bool,
        onSelect: @escaping (ToolboxItem) -> Void
    ) -> some View {
        Button {
            onSelect(item)
        } label: {
            ToolRow(icon: item.icon, title: item.title, desc: item.desc, color: item.color, showsChevron: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: fillsExpandedPane ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .listRowInsets(fillsExpandedPane ? EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12) : nil)
        .modifier(ToolboxCatalogRowBackgroundModifier(
            isSelected: highlightedItemID == item.id,
            fillsExpandedPane: fillsExpandedPane
        ))
        .accessibilityAddTraits(highlightedItemID == item.id ? .isSelected : [])
    }
}
