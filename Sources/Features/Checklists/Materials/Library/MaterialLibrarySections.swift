import SwiftUI

struct MaterialLibraryDefaultTargetBar: View {
    let draft: MaterialSheetDraft?
    let activeDrafts: [MaterialSheetDraft]
    let draftTitle: (MaterialSheetDraft) -> String
    let projectName: (UUID?) -> String?
    let recentlyAddedSummary: (MaterialSheetDraft) -> String
    let onSelectDraft: (UUID) -> Void
    let onCreateDraft: () -> Void
    let onOpenDraft: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            if let draft {
                HStack(alignment: .center, spacing: AppSpacing.tight) {
                    Label(AppLocalization.string("默认目标材料单"), systemImage: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                    Spacer()
                    Menu {
                        ForEach(activeDrafts) { item in
                            Button {
                                onSelectDraft(item.id)
                            } label: {
                                Label(
                                    draftTitle(item),
                                    systemImage: item.id == draft.id ? "checkmark.circle.fill" : "tray"
                                )
                            }
                        }
                        Divider()
                        Button(action: onCreateDraft) {
                            Label(AppLocalization.string("新建材料单"), systemImage: "plus.circle.fill")
                        }
                    } label: {
                        Label(AppLocalization.string("切换"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack(alignment: .top, spacing: AppSpacing.tight) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(draft.title.isEmpty ? AppLocalization.string("未命名材料单") : draft.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(
                            String(
                                format: AppLocalization.string("项目归属：%@ · 当前 %lld 项%@"),
                                projectName(draft.projectId) ?? AppLocalization.string("无归属"),
                                Int64(draft.items.count),
                                recentlyAddedSummary(draft)
                            )
                        )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: AppSpacing.tight)
                    HStack(spacing: 2) {
                        Button {
                            AppHaptics.impact(.light)
                            onCreateDraft()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.appPrimaryAction)
                        .accessibilityLabel(AppLocalization.string("新建默认材料单"))

                        Button {
                            AppHaptics.impact(.light)
                            onOpenDraft(draft.id)
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.appPrimaryAction)
                        .accessibilityLabel(AppLocalization.string("打开当前材料单"))
                    }
                    .padding(.vertical, -8)
                }
            } else {
                HStack(spacing: AppSpacing.tight) {
                    Label(AppLocalization.string("暂无默认材料单"), systemImage: "tray")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(action: onCreateDraft) {
                        Label(AppLocalization.string("创建"), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.appProminent())
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, AppSpacing.tight)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

struct MaterialLibraryMaterialRowContent: View {
    let name: String
    let spec: String
    let unit: String
    let hasPrice: Bool
    let price: MoneyValue?
    let isBatchSelectionMode: Bool
    let isSelected: Bool
    let onEdit: () -> Void
    let onAdd: () -> Void
    let onToggleSelection: () -> Void

    var body: some View {
        HStack {
            if isBatchSelectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.appPrimaryAction : .secondary)
                    .font(.title3)
            }

            Group {
                if isBatchSelectionMode {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.body.weight(.medium))
                        Text(spec).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Button(action: onEdit) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.body.weight(.medium))
                            Text(spec).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            Group {
                if hasPrice, let price {
                    Text("\(AppPrivacyMask.displayMoney("\(ExportCurrencyDisplayMode.preferred.currencySymbol)\(price)"))/\(unit)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.appPrimaryAction)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "tag").font(.caption)
                        Text(AppLocalization.string("标价")).font(.caption2)
                    }
                    .foregroundStyle(Color.appPrimaryAction)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.appPrimarySurfaceSubtle)
                    .clipShape(Capsule())
                }
            }
            .onTapGesture {
                guard !isBatchSelectionMode else { return }
                onEdit()
            }

            if isBatchSelectionMode {
                if isSelected {
                    Text(AppLocalization.string("已选"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                }
            } else {
                Button {
                    AppHaptics.impact(.light)
                    onAdd()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(Color.appPrimaryAction)
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -8)
                .padding(.vertical, -8)
                .accessibilityLabel(String(format: AppLocalization.string("添加%@到材料单"), name))
                .accessibilityValue(accessibilityValue)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isBatchSelectionMode else { return }
            onToggleSelection()
        }
    }

    private var accessibilityValue: String {
        var parts = [name]
        let trimmedSpec = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSpec.isEmpty {
            parts.append(String(format: AppLocalization.string("规格 %@"), trimmedSpec))
        }
        parts.append(String(format: AppLocalization.string("单位 %@"), unit))
        if let price, !price.isEmpty {
            parts.append(String(format: AppLocalization.string("参考价 %@ 元每 %@"), AppPrivacyMask.displayMoney("\(price)"), unit))
        } else {
            parts.append(AppLocalization.string("未标价"))
        }
        return parts.joined(separator: AppLocalization.string("，"))
    }
}

struct MaterialLibraryBatchAppendActionBar: View {
    let selectedCount: Int
    let onClear: () -> Void
    let onOpenBatchAppend: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(
                    selectedCount == 0
                        ? AppLocalization.string("多选模式：勾选后可批量加入材料单")
                        : String(format: AppLocalization.string("已选择 %lld 项材料"), Int64(selectedCount))
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                if selectedCount > 0 {
                    Button(AppLocalization.string("清空"), action: onClear)
                        .font(.footnote)
                }
            }
            Button(action: onOpenBatchAppend) {
                Label(AppLocalization.string("批量加入材料单"), systemImage: "square.and.arrow.down.on.square")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.appProminent())
            .disabled(selectedCount == 0)
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.regularMaterial)
    }
}

struct MaterialLibraryDeletedPresetRow: View {
    let key: String
    let onRestore: () -> Void

    var body: some View {
        let parts = key.components(separatedBy: "|")
        let name = parts.indices.contains(0) ? parts[0] : key
        let spec = parts.indices.contains(1) ? parts[1] : ""
        return HStack {
            Image(systemName: "trash").foregroundStyle(.secondary).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium)).foregroundStyle(.secondary)
                Text(spec).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(AppLocalization.string("恢复"), action: onRestore)
                .font(.caption)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(.appSuccess)
        }
    }
}

struct MaterialLibraryDeletedUserRow: View {
    let item: UserMaterial
    let onRestore: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "trash").foregroundStyle(.secondary).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body.weight(.medium)).foregroundStyle(.secondary)
                Text(item.specification).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(AppLocalization.string("恢复"), action: onRestore)
                .font(.caption)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(.appSuccess)
        }
    }
}
